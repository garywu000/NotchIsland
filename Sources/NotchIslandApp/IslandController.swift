import AppKit
import IslandCore
import IslandPlatform
import SwiftUI

/// Borderless, non-activating panel that sits above the menu bar, centred on the notch.
/// It never resizes and never becomes key (it must not steal typing from the frontmost app);
/// only the SwiftUI shape inside animates.
final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static let size = CGSize(width: 760, height: 452)   // room for the blur beside, and the shadow below, a ≤ 420 pt card (M7 meeting view)

    init(geometry: NotchGeometry) {
        super.init(contentRect: IslandPanel.frame(for: geometry),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        animationBehavior = .none   // no window-server animation when Spaces change
    }

    static func frame(for g: NotchGeometry) -> CGRect {
        CGRect(x: g.notchRect.midX - size.width / 2, y: g.notchRect.maxY - size.height,
               width: size.width, height: size.height)
    }
}

/// The springs for the current transition. Width and height use different springs so the island's
/// aspect ratio flexes as it moves (Gemini visual QA, compared against the iPhone recording).
struct Motion {
    var horizontal: Animation = .spring(response: 0.3, dampingFraction: 0.85)
    var vertical: Animation = .spring(response: 0.3, dampingFraction: 0.85)
    var veil: Animation = .easeOut(duration: 0.3)
}

/// Owns the interaction state machine and connects it to real input, timers, haptics and the panel.
@MainActor @Observable
final class IslandController: TrayHost {
    @ObservationIgnored private var storedMachine: IslandStateMachine
    private(set) var machine: IslandStateMachine {
        get {
            access(keyPath: \.machine)
            return storedMachine
        }
        set {
            // Pointer samples and dwell bookkeeping must advance without invalidating every
            // SwiftUI view that reads the island. Publish only changes visible to observers.
            if !visuallyChanged(from: storedMachine, to: newValue) {
                storedMachine = newValue
            } else {
                withMutation(keyPath: \.machine) { storedMachine = newValue }
            }
        }
    }
    private func visuallyChanged(from old: IslandStateMachine, to new: IslandStateMachine) -> Bool {
        old.presentation != new.presentation || old.stretch != new.stretch ||
            old.compactStyle != new.compactStyle || old.currentTransient != new.currentTransient ||
            old.lastTab != new.lastTab || old.expandedHeight != new.expandedHeight ||
            old.hasLiveActivity != new.hasLiveActivity || old.isFullScreen != new.isFullScreen
    }
    @ObservationIgnored var isMeasuringAnimation = false {
        didSet { if !isMeasuringAnimation { hub.deliverPendingCapture() } }
    }
    let geometry: NotchGeometry
    let displayID: CGDirectDisplayID
    /// Launch "ready" breath (design review #10): briefly draws the anticipation size.
    private(set) var launchPulse = false
    @ObservationIgnored private var pulseTask: Task<Void, Never>?
    /// Mouse is held down on a collapsed island: it squeezes, then opens on release (like a tap on iPhone).
    private(set) var pressed = false
    /// Debug: force a compact layout regardless of the menu bar (nil = measure the real menu bar).
    var compactOverride: CompactStyle? { didSet { refreshMenuBarLayout() } }
    var previewChin: Bool {
        get { compactOverride == .chin }
        set { compactOverride = newValue ? .chin : nil }
    }
    private(set) var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    @ObservationIgnored let panel: IslandPanel
    @ObservationIgnored private var timers: [TimerID: DispatchWorkItem] = [:]
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let scanner = MenuBarScanner()
    /// Keeps the island fixed during three-finger Space swipes (private API; `defaults write
    /// dev.notchisland.app StickyIsland -bool NO` turns it off).
    @ObservationIgnored private var sticky: StickySpace?
    @ObservationIgnored private var fileDragWatcher: FileDragWatcher?
    @ObservationIgnored private lazy var shelfDropPanel = ShelfDropPanel(controller: self)
    @ObservationIgnored private var shelfDropArmed = false
    @ObservationIgnored private var shelfDropSuppressed = false
    @ObservationIgnored private var dropIntakeID: UUID?
    let scrollRegions = TabScrollRegions()
    @ObservationIgnored private(set) var shelfApproaches = 0
    @ObservationIgnored private(set) var shelfDragCallbacks = 0

    var dropPreview: ShelfDropPreview?
    private(set) var shelfDropAccepting = false

    var presentation: IslandPresentation { machine.presentation }
    private(set) var motion = Motion()
    /// Live activities, pop-ups and the services behind them (M2). Owned by the app delegate so a
    /// running timer survives the notched display going away.
    let hub: ActivityHub
    /// The Menu Bar tab's model (M3).
    let tray = TrayController()

    /// Menu bar blur beside the island: fully when expanded, a little while it notices the pointer or is pressed.
    var veilIntensity: CGFloat {
        guard !geometry.isFloating else { return 0 }
        return switch presentation {
        case .expanded: 1
        case .transient: 0.85   // pop-ups are wider than the notch: soften the icons they overlap
        default: 0   // only when the card actually spreads into the menu bar (visual QA r2 #6)
        }
    }
    /// How far the blur reaches beyond the island; animated outward with the expand (a "push" wave).
    var veilReach: CGFloat {
        guard !geometry.isFloating else { return 0 }
        return switch presentation {
        case .expanded: 120
        case .transient: 48
        default: 0
        }
    }
    var isPinned: Bool { if case .expanded(.pinned, _) = presentation { true } else { false } }

    /// The shape to draw: the machine's target spec, or the anticipation size during the launch breath.
    var spec: IslandShapeSpec {
        if launchPulse, presentation == .idle {
            return IslandLayout.spec(for: .anticipation(compactUnderneath: false), geometry: geometry,
                                     compactStyle: machine.compactStyle)
        }
        // Reduce Motion: no rubber-band stretch (Codex review M1 #13).
        return IslandLayout.spec(for: presentation, geometry: geometry, compactStyle: machine.compactStyle,
                                 stretch: reduceMotion ? 0 : machine.stretch, expandedHeight: machine.expandedHeight)
    }

    init(geometry: NotchGeometry, displayID: CGDirectDisplayID, fullScreen: Bool, hub: ActivityHub) {
        self.displayID = displayID
        self.hub = hub
        self.geometry = geometry
        var m = IslandStateMachine(geometry: geometry, config: hub.settings.interaction)
        _ = m.send(.fullScreenChanged(fullScreen))
        _ = m.send(.compactStyleChanged(geometry.isFloating ? .wings(leading: 50, trailing: 50) : .chin))   // nothing measured yet: never start with wings (Codex r2 #2)
        _ = m.send(.preferencesChanged(hub.settings.interaction, disabledPopups: hub.settings.disabledPopups))
        m.notesStayOpen = hub.settings.cameraNotesStayOpen
        self.storedMachine = m
        self.panel = IslandPanel(geometry: geometry)
        let host = NSHostingView(rootView: IslandRootView(controller: self))
        host.safeAreaRegions = []
        host.sizingOptions = []
        panel.contentView = host
        if !fullScreen { panel.orderFrontRegardless() }
        if UserDefaults.standard.object(forKey: "StickyIsland") as? Bool ?? true {
            sticky = StickySpace()   // nil → keep the public all-Spaces behaviour
            if sticky?.attach(panel) == false { sticky?.invalidate(); sticky = nil }
            UserDefaults.standard.set(sticky == nil ? "fallback" : "attached", forKey: "LastStickyStatus")   // diagnostics
        }
        fileDragWatcher = FileDragWatcher { [weak self] point in
            guard let self else { return }
            let armed = point.map { self.shelfDropRegion.insetBy(dx: -18, dy: -22).contains($0) } == true
                && !self.machine.isFullScreen && !self.isMeasuringAnimation
                && !self.shelfDropSuppressed && self.dropIntakeID == nil
            if armed {
                if !self.shelfDropArmed {
                    self.shelfDropArmed = true
                    self.shelfApproaches += 1
                    self.updateMouseHandling()
                }
                self.shelfDropPanel.show(covering: self.shelfDropRegion)
            } else {
                self.cancelDrop(allowReentry: point != nil)
            }
        }
        installMonitors()
        installObservers()
        refreshMenuBarLayout()
        if !fullScreen && !reduceMotion {
            pulseTask = Self.launchPulseTask { [weak self] active in self?.launchPulse = active }
        }
        if !geometry.isFloating { tray.attach(self) }
        activitiesChanged()
    }

    // MARK: Shelf drops

    private var shelfDropRegion: CGRect {
        if case .expanded(_, .shelf) = presentation { return spec.frame }
        return IslandLayout.spec(for: .dropTarget, geometry: geometry, compactStyle: machine.compactStyle).frame
    }

    func isShelfDropPoint(_ point: CGPoint) -> Bool {
        !machine.isFullScreen && !isMeasuringAnimation && !shelfDropSuppressed
            && dropIntakeID == nil && shelfDropRegion.contains(point)
    }

    func recordNativeShelfDrag() { shelfDragCallbacks += 1 }

    func enterShelfDrop() {
        if !shelfDropAccepting {
            shelfDropAccepting = true
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if case .expanded(_, .shelf) = presentation { return }
        if presentation != .dropTarget { send(.fileDragApproached) }
    }

    func acceptShelfDrop(pasteboard: NSPasteboard) -> Bool {
        guard !machine.isFullScreen, !isMeasuringAnimation, dropIntakeID == nil else { return false }
        if presentation != .dropTarget { send(.fileDragApproached) }
        let intakeID = UUID()
        dropIntakeID = intakeID
        shelfDropSuppressed = true
        // Capture the native drag pasteboard before returning from the callback.
        Task.immediate { @MainActor in
            let count = await hub.shelf.accept(pasteboard)
            await Task.yield()
            guard dropIntakeID == intakeID else { return }
            dropIntakeID = nil
            if count > 0 {
                send(.filesDropped)
                cancelDrop()
                showTransient(.notice(title: count == 1 ? "Added to Shelf" : "Added \(count) items to Shelf",
                                      symbol: "tray.and.arrow.down.fill"))
            } else {
                cancelDrop()
                showTransient(.notice(title: "Couldn't add to Shelf", symbol: "exclamationmark.triangle"))
            }
        }
        return true
    }

    /// Native exit can arrive while an accepted drop is still being read. Keep its presentation
    /// until intake finishes; Escape and display teardown explicitly abandon that presentation.
    func cancelDrop(allowReentry: Bool = false, abandonIntake: Bool = false) {
        if abandonIntake { dropIntakeID = nil }
        if !allowReentry {
            fileDragWatcher?.stop()
            shelfDropSuppressed = true
        }
        if shelfDropArmed {
            shelfDropArmed = false
            shelfDropPanel.orderOut(nil)
        }
        dropPreview = nil
        shelfDropAccepting = false
        if presentation == .dropTarget, dropIntakeID == nil {
            send(.pointerMoved(NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime,
                               buttonsDown: NSEvent.pressedMouseButtons != 0))
            send(.fileDragExited)
        }
        updateMouseHandling()
    }

    // MARK: Activities (M2)

    /// Called by the hub whenever activities change (and every few seconds for time windows).
    func activitiesChanged() {
        let kind = hub.primary?.kind
        // Layout depends on the activity, and on privacy dots (they need a wider right wing).
        let privacyEmpty = hub.compactPrivacyUsage.isEmpty
        if kind != lastPrimaryKind || privacyEmpty != lastPrivacyEmpty {
            lastPrimaryKind = kind
            lastPrivacyEmpty = privacyEmpty
            applyMeasuredStyle()
        }
        // A call with nothing else playing still shows the compact island so its privacy dots are visible.
        // While Siri listens the island steps back to exactly the hardware notch, and the glow traces it;
        // the activity returns when Siri is done.
        let live = VoiceAssistant.showsCompactActivity(privacy: hub.compactPrivacyUsage, hasActivity: kind != nil,
                                                      glow: hub.siriListening)
        if live != machine.hasLiveActivity {
            send(.activityChanged(isLive: live))
            refreshMenuBarLayout()   // starts/stops periodic re-measuring
        }
        updateExpandedHeight()
    }

    /// Pop-ups: shown by the state machine; announced for VoiceOver because they replace system HUDs.
    func showTransient(_ event: TransientEvent) {
        guard !isMeasuringAnimation, hub.settings.shows(event.kind),
              event.kind != .privacy || hub.settings.privacyIndicatorEnabled else { return }
        send(.transient(event))
        guard machine.currentTransient == event else { return }   // rejected by priority: don't announce (review #12)
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: TransientAnnouncement.text(for: event),
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func applySettings(_ settings: AppSettings) {
        machine.notesStayOpen = settings.cameraNotesStayOpen
        updateSharingType()
        hub.updateAppVolumeVisibility()
        send(.preferencesChanged(settings.interaction, disabledPopups: settings.disabledPopups))
    }

    func close() { send(.collapseTapped) }
    func openTab(_ tab: ExpandedTab) {
        if tab == .audio {
            guard hub.settings.perAppVolumeEnabled else { return }
        }
        send(.selectTab(tab))
        if !presentation.isExpanded { send(.togglePinned) }
        else if tab == .notes || tab == .audio { send(.backgroundTapped) }
    }
    /// Debug only (`notes-capture:on`): lets visual QA screenshot the Camera Notes view.
    var debugAllowNotesCapture = false { didSet { updateSharingType() } }
    private func updateSharingType() {
        if case .expanded(_, .notes) = presentation, hub.settings.cameraNotesConfig.hideFromScreenShare, !debugAllowNotesCapture {
            panel.sharingType = .none
        } else { panel.sharingType = .readOnly }
    }
    var clipboardQuery: String {
        get { clipboardSearchQuery }
        set { clipboardSearchQuery = newValue }
    }
    private var clipboardSearchQuery = ""
    @ObservationIgnored private var clipboardSearchPanel: NSPanel?
    @ObservationIgnored private var clipboardSearchTarget: ClipboardSearchTarget?
    func beginClipboardSearch() {
        if let panel = clipboardSearchPanel { panel.makeKeyAndOrderFront(nil); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 66),
                            styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Search Clipboard"
        panel.isReleasedWhenClosed = false
        let field = NSSearchField(frame: NSRect(x: 12, y: 18, width: 276, height: 28))
        field.stringValue = clipboardQuery
        let target = ClipboardSearchTarget { [weak self] query in self?.clipboardQuery = query }
        clipboardSearchTarget = target
        field.target = target
        field.action = #selector(ClipboardSearchTarget.changed(_:))
        field.sendsSearchStringImmediately = true
        panel.contentView?.addSubview(field)
        clipboardSearchPanel = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }


    @ObservationIgnored private var lastPrimaryKind: LiveActivityKind?
    @ObservationIgnored private var lastPrivacyEmpty = true

    /// Natural height of each tab's content, measured by the view.
    @ObservationIgnored private var contentHeights: [ExpandedTab: CGFloat] = [:]

    func contentHeightChanged(_ h: CGFloat, tab: ExpandedTab) {
        guard h > 0, abs((contentHeights[tab] ?? 0) - h) > 0.5 else { return }
        contentHeights[tab] = h
        updateExpandedHeight()
    }

    /// Card height follows its measured content: header + tabs + grabber chrome (112 pt) + content,
    /// between 176 and 330 pt (Gemini design review #1, refined after the first integration capture).
    /// Card cap 420 minus 96 pt of chrome: the Now tab scrolls beyond this instead of clipping (M8).
    static let expandedContentBudget: CGFloat = 324

    private func updateExpandedHeight() {
        let content = contentHeights[machine.lastTab] ?? 64
        // 420 fits a meeting: in-use row + event row + Now Playing + controls (319 + 96, M7 QA).
        let h = machine.lastTab == .mirror ? 300 : min(96 + Self.expandedContentBudget, max(176, (content + 96).rounded()))   // tighter chrome (QA #3)
        guard abs(h - machine.expandedHeight) > 0.5 else { return }
        let animation: Animation = reduceMotion ? .easeOut(duration: 0.18)
            : .spring(response: 0.34, dampingFraction: 0.82)
        if reduceMotion { motion = Self.motion(from: presentation, to: presentation, swiping: false, reduceMotion: true) }
        withAnimation(animation) { machine.expandedHeight = h }
    }

    /// A single wing narrower than 56 pt can't hold an activity: use the chin (design review #5).
    private func effectiveStyle(_ s: CompactStyle) -> CompactStyle {
        if case let .wings(l, t) = s, (l == 0) != (t == 0), max(l, t) < 56 { return .chin }
        return s
    }

    // MARK: Input → state machine → effects

    func send(_ input: IslandInput) {
        if isMeasuringAnimation {
            switch input {
            case .pointerMoved, .click, .fileDragApproached, .scroll: return
            default: break
            }
        }
        if machine.isFullScreen, case .pointerMoved = input { return }
        let before = machine.presentation
        var next = machine
        let effects = next.send(input)
        if next.presentation != before {
            let beforeSpec = spec
            // While the shape animates, hit-test against the SMALLER of the old and new shapes: the visible
            // island always contains it, so a click is never caught outside what's drawn (Codex r2 #1).
            let afterSpec = IslandLayout.spec(for: next.presentation, geometry: geometry, compactStyle: next.compactStyle)
            transitionHitSpec = beforeSpec.frame.area <= afterSpec.frame.area ? beforeSpec : afterSpec
            transitionHitUntil = ProcessInfo.processInfo.systemUptime + 0.5
            hitExpiry?.cancel()
            let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.updateMouseHandling() } }
            hitExpiry = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.52, execute: item)
        }
        let swiping = next.stretch != machine.stretch
        // Pointer and battery updates must not replace the timing of a morph already in flight.
        if next.presentation != before || next.compactStyle != machine.compactStyle || swiping {
            motion = Self.motion(from: before, to: next.presentation, swiping: swiping, reduceMotion: reduceMotion)
        }
        // Motion is scoped to visible changes. A pointer update still records
        // dwell and velocity state without starting a SwiftUI transaction.
        if visuallyChanged(from: storedMachine, to: next) {
            withAnimation(motion.horizontal) { machine = next }
        } else {
            storedMachine = next
        }
        effects.forEach(apply)
        if before != presentation {
            updateSharingType()
            hub.updateAppVolumeVisibility()
            hub.updateCameraVisibility()
            if case .expanded(_, .now) = presentation { hub.quickControls.refresh() }
            if case .expanded(_, .clipboard) = presentation {} else {
                clipboardSearchPanel?.close()
                clipboardSearchPanel = nil
                clipboardSearchTarget = nil
            }
        }
        if case .expanded(_, .shelf) = presentation,
           before != .expanded(.hover, .shelf), before != .expanded(.pinned, .shelf) {
            hub.shelf.refreshMissing()
        }
        if case .selectTab = input { updateExpandedHeight() }
        if case .filesDropped = input { updateExpandedHeight() }
        updateMouseHandling()
        if next.canPresentCaptureStart { hub.deliverPendingCapture() }
    }

    private func apply(_ effect: IslandEffect) {
        switch effect {
        case let .schedule(id, delay):
            timers[id]?.cancel()
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.timers[id] = nil
                    self?.send(.timerFired(id))
                }
            }
            timers[id] = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        case let .cancel(id):
            timers[id]?.cancel()
            timers[id] = nil
        case let .haptic(kind):
            NSHapticFeedbackManager.defaultPerformer.perform(kind == .alignment ? .alignment : .levelChange,
                                                             performanceTime: .now)
        }
    }

    /// True only inside the drawn silhouette (rounded corners and ears included, transparent corners excluded),
    /// so a click 1 pt beside the island still reaches whatever is underneath (Codex review M1 #1).
    private var pointerOverIsland: Bool { isOnIsland(NSEvent.mouseLocation) }

    @ObservationIgnored private var transitionHitSpec: IslandShapeSpec?
    @ObservationIgnored private var transitionHitUntil: TimeInterval = 0
    @ObservationIgnored private var hitExpiry: DispatchWorkItem?

    func isOnIsland(_ p: CGPoint) -> Bool {
        guard !machine.isFullScreen else { return false }
        // Passive pop-ups (volume, charging…) never take clicks: they pass through to what's below (review #4).
        if case let .transient(kind) = presentation, !kind.acceptsClicks && !(kind == .volume && hub.settings.perAppVolumeEnabled) { return false }
        let s = (ProcessInfo.processInfo.systemUptime < transitionHitUntil ? transitionHitSpec : nil) ?? spec
        guard s.frame.insetBy(dx: -s.earRadius - 1, dy: -1).contains(p) else { return false }
        let top = geometry.notchRect.maxY
        // Silhouette in top-down coordinates, exactly as IslandRootView draws it.
        let rect = CGRect(x: s.frame.minX - s.earRadius, y: 0, width: s.frame.width + 2 * s.earRadius, height: s.frame.height)
        let path = IslandSilhouette(bottomRadius: s.bottomRadius, earRadius: s.earRadius,
                                    minBodyWidth: geometry.notchRect.width, minHeight: geometry.notchRect.height,
                                    isFloating: geometry.isFloating).path(in: rect)
        return path.contains(CGPoint(x: p.x, y: top - p.y))
    }

    /// Clicks pass through everywhere except the island itself.
    func updateMouseHandling() {
        let ignore = isMeasuringAnimation || shelfDropArmed || !pointerOverIsland
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }

    static func motion(from: IslandPresentation, to: IslandPresentation, swiping: Bool, reduceMotion: Bool) -> Motion {
        if reduceMotion {
            let e = Animation.easeOut(duration: 0.18)
            return Motion(horizontal: e, vertical: e, veil: e)
        }
        if swiping {
            let s = Animation.interactiveSpring(response: 0.15, dampingFraction: 0.86)
            return Motion(horizontal: s, vertical: s, veil: .easeOut(duration: 0.2))
        }
        // A connection alert and a live activity are two sizes of the same island.
        // Move both edges, height, corner radii and menu bar veil on the same curve.
        // Springs, not ease-in-out: momentum carries the edges out and settles them like Apple's island.
        // Out to the AirPods bloom with a hint of overshoot; back to the wings a little softer.
        if from == .compact && to == .transient(.bluetooth) {
            let out = Animation.spring(response: 0.46, dampingFraction: 0.80)
            return Motion(horizontal: out, vertical: out, veil: out)
        }
        if from == .transient(.bluetooth) && to == .compact {
            let back = Animation.spring(response: 0.50, dampingFraction: 0.86)
            return Motion(horizontal: back, vertical: back, veil: .easeOut(duration: 0.3))
        }
        switch (from.isExpanded, to.isExpanded) {
        case (false, true):   // springs out of the notch, overshooting a little; height lags width slightly
            return Motion(horizontal: .spring(response: 0.33, dampingFraction: 0.76),
                          vertical: .spring(response: 0.38, dampingFraction: 0.72),
                          veil: .spring(response: 0.33, dampingFraction: 0.9))
        case (true, false) where to == .compact:   // tucks back into the wings with a visible squish
            return Motion(horizontal: .spring(response: 0.38, dampingFraction: 0.72),
                          vertical: .spring(response: 0.38, dampingFraction: 0.72),
                          veil: .easeOut(duration: 0.3))
        case (true, false):   // tucks into the bare notch: sides pull in first, no rebound (it would hide behind the bezel)
            return Motion(horizontal: .spring(response: 0.28, dampingFraction: 0.88),
                          vertical: .spring(response: 0.34, dampingFraction: 0.84),
                          veil: .easeOut(duration: 0.3))
        default:              // anticipation, compact changes, tabs
            let s = Animation.spring(response: 0.25, dampingFraction: 0.85)
            return Motion(horizontal: s, vertical: s, veil: .easeOut(duration: 0.25))
        }
    }

    static func launchPulseTask(_ setActive: @escaping @MainActor (Bool) -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(400))
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { setActive(true) }
                try await Task.sleep(for: .milliseconds(600))
                withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { setActive(false) }
            } catch { return }
        }
    }

    private func stopLaunchPulse() {
        pulseTask?.cancel()
        pulseTask = nil
        launchPulse = false
    }

    // MARK: Event sources

    private func installMonitors() {
        let uptime = { ProcessInfo.processInfo.systemUptime }
        let moved: @MainActor (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            if event.type == .leftMouseDragged, !self.machine.isFullScreen, !self.shelfDropSuppressed { self.fileDragWatcher?.begin() }
            self.send(.pointerMoved(NSEvent.mouseLocation, time: uptime(), buttonsDown: NSEvent.pressedMouseButtons != 0))
        }
        // Pointer moves: global while the panel ignores the mouse, local while it doesn't.
        let moveTypes: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        add(NSEvent.addGlobalMonitorForEvents(matching: moveTypes) { event in MainActor.assumeIsolated { moved(event) } })
        add(NSEvent.addLocalMonitorForEvents(matching: moveTypes) { e in MainActor.assumeIsolated { moved(e) }; return e })

        // Any button going down cancels a pending hover dwell (R5), even if the pointer doesn't move
        // (Codex review M1 #5). Clicks in other apps are never consumed but close an open island.
        let downTypes: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        add(NSEvent.addGlobalMonitorForEvents(matching: downTypes) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.type == .leftMouseDown, !self.machine.isFullScreen {
                    self.shelfDropSuppressed = false
                    self.fileDragWatcher?.begin()
                }
                self.send(.pointerMoved(NSEvent.mouseLocation, time: uptime(), buttonsDown: true))
                // Clicks that went *through* a passive pop-up belong to the app underneath (Codex review M2 #7).
                if case let .transient(kind) = self.presentation, !kind.acceptsClicks { return }
                self.send(.click(NSEvent.mouseLocation))
            }
        })
        add(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp, .otherMouseUp]) { [weak self] _ in
            MainActor.assumeIsolated { self?.releasePress() }
        })
        // Clicks on our panel. On a collapsed island: mouse-down squeezes it, mouse-up opens it (tap feel).
        // On an expanded island the views handle clicks.
        add(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, !self.machine.isFullScreen else { return }
                let onIsland = self.pointerOverIsland
                if e.type == .rightMouseDown || e.type == .otherMouseDown {
                    // Other buttons on the island just cancel a pending dwell (Codex r2 #7); a right-click on an
                    // expanded island pins it so a context menu can't lose it to hover-close (M3 review #9).
                    self.send(.pointerMoved(NSEvent.mouseLocation, time: uptime(), buttonsDown: true))
                    if onIsland, self.presentation.isExpanded { self.send(.backgroundTapped) }
                    return
                }
                if onIsland, case let .transient(kind) = self.presentation, kind.hasInteractiveControls {
                    self.releasePress()
                    return
                }
                if e.type == .leftMouseDown {
                    self.shelfDropSuppressed = false
                    self.send(.pointerMoved(NSEvent.mouseLocation, time: uptime(), buttonsDown: true))
                    if self.presentation.isExpanded && onIsland { return }
                    if onIsland {
                        withAnimation(.spring(response: 0.2, dampingFraction: 0.8)) { self.pressed = true }
                    } else {
                        self.send(.click(NSEvent.mouseLocation))
                    }
                } else {
                    let wasPressed = self.pressed
                    self.releasePress()
                    // The press started on the island, so the tap counts even if mouse-down shrank the shape
                    // (e.g. pressing the anticipation lip cancels it). Aim at the notch centre, which is always
                    // inside the rest shape (Codex r2 #5).
                    if wasPressed, !self.presentation.isExpanded, onIsland || self.geometry.notchRect.insetBy(dx: -24, dy: -16).contains(NSEvent.mouseLocation) {
                        if self.presentation == .transient(.volume), self.hub.settings.perAppVolumeEnabled { self.openTab(.audio) }
                        else { self.send(.click(CGPoint(x: self.geometry.notchRect.midX, y: self.geometry.notchRect.midY))) }
                    }
                }
            }
            return e
        })
        // Two-finger trackpad swipes that START over the island. Wheel mice and momentum are ignored;
        // gestures that start elsewhere are left alone (Codex review M1 #7).
        add(NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] e in
            guard e.hasPreciseScrollingDeltas, e.momentumPhase.isEmpty, let phase = IslandCore.ScrollPhase(e.phase) else { return e }
            let sign: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1   // dy > 0 = fingers moving down
            let consumed: Bool = MainActor.assumeIsolated {
                guard let self else { return false }
                if phase == .began {
                    self.scrollOwned = e.window === self.panel && self.pointerOverIsland &&
                        !self.scrollRegions.handles(self.presentation, location: e.locationInWindow, window: e.window)
                }
                guard self.scrollOwned else { return false }
                self.send(.scroll(dx: e.scrollingDeltaX * sign, dy: e.scrollingDeltaY * sign, phase: phase))
                if phase == .ended || phase == .cancelled { self.scrollOwned = false }
                return true
            }
            return consumed ? nil : e
        })
        // Escape cancels the native drop or closes an expanded island under the pointer.
        let escape: @MainActor (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == 53, let self else { return }
            if self.shelfDropArmed || self.presentation == .dropTarget || self.dropIntakeID != nil {
                self.cancelDrop(abandonIntake: true)
            } else if self.presentation.isExpanded && self.pointerOverIsland {
                self.send(.escape)
            }
        }
        add(NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { event in MainActor.assumeIsolated { escape(event) } })
        add(NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            MainActor.assumeIsolated { escape(event) }
            return event
        })
    }

    @ObservationIgnored private var scrollOwned = false

    private func add(_ monitor: Any?) { if let monitor { monitors.append(monitor) } }

    private func releasePress() {
        guard pressed else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { pressed = false }
    }

    private func installObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                if self?.reduceMotion == true { self?.stopLaunchPulse() }
            }
        })
        // Space switches (three-finger swipe) and app switches: wait until the transition has settled,
        // coalesce bursts, then re-check once, so the island never re-lays itself out mid-swipe.
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleEnvironmentRefresh() }
            })
        }
        // App switch: the left side (app menus) changes instantly, so re-measure just the new app's menus
        // right away (one app, a few ms) and fix the left wing without waiting for the full scan (Codex r2 #3).
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.remeasureLeftSide() }
        })

    }

    @ObservationIgnored private var pendingRefresh: DispatchWorkItem?
    @ObservationIgnored private var periodicScan: DispatchWorkItem?
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    private func scheduleEnvironmentRefresh() {
        scanGeneration += 1   // whatever is in flight now describes the old environment (Codex r2 #3)
        pendingRefresh?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.refreshMenuBarLayout() }
        }
        pendingRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
    }

    /// Removes every monitor, observer, timer and the private space, and breaks the panel ↔ controller cycle.
    /// The app delegate calls this when the notched display goes away (Codex review M1 #9, #10).
    func shutdown() {
        stopLaunchPulse()
        panel.orderOut(nil)
        cancelDrop(abandonIntake: true)
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        pendingRefresh?.cancel()
        periodicScan?.cancel()
        hitExpiry?.cancel()
        scanTask?.cancel()
        scanGeneration += 1
        sticky?.invalidate()
        sticky = nil
        tray.detach()   // the hub (and its timers) keeps running
        panel.contentView = nil
    }

    func setFullScreen(_ full: Bool) {
        guard full != machine.isFullScreen else { return }
        if full {
            stopLaunchPulse()
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            cancelDrop(abandonIntake: true)
            pressed = false
            scrollOwned = false
        }
        send(.fullScreenChanged(full))
        transitionHitSpec = nil
        if !full {
            panel.orderFrontRegardless()
            hub.deliverPendingCapture()
            updateMouseHandling()
        }
    }

    /// Right-side occupancy from a complete scan or the measured system overflow boundary.
    @ObservationIgnored private var measuredRightMinX: CGFloat??
    /// Right edge of the frontmost app's menus (nil = unreadable → treated as touching the notch).
    @ObservationIgnored private var measuredLeftMaxX: CGFloat?
    @ObservationIgnored private var scanDiagnostics = "not yet scanned"

    var diagnosticSummary: String {
        "presentation=\(presentation), expandedHeight=\(machine.expandedHeight), lastTab=\(machine.lastTab), contentHeights=\(contentHeights.map { "\($0.key.rawValue):\(Int($0.value))" }.sorted()), transient=\(String(describing: machine.currentTransient?.kind)), layout=\(machine.compactStyle), override=\(String(describing: compactOverride)), activity=\(String(describing: hub.primary?.kind)), \(scanDiagnostics)"
    }

    /// Compact layout for what's actually showing. Now Playing gets the iPhone layout — cover on the
    /// left, waveform on the right — in two equal wings that may be as narrow as 28 pt (the waveform is
    /// 15 pt wide), so it still fits beside the « button on a crowded menu bar (user request).
    /// Everything else uses the general rules (≥ 36 pt wings, single wing ≥ 56 pt, otherwise the chin).
    private func measuredStyle() -> CompactStyle {
        if geometry.isFloating { return .wings(leading: 50, trailing: 50) }
        guard let right = measuredRightMinX else { return .chin }   // nothing measured yet: never cover icons
        let g = geometry
        let leftMaxX = measuredLeftMaxX ?? g.notchRect.minX
        if hub.primary?.kind == .nowPlaying {
            let leftRoom = g.notchRect.minX - leftMaxX - 12
            let rightRoom = right.map { $0 - g.notchRect.maxX - 12 } ?? 44
            let w = min(44, leftRoom, rightRoom)
            if w >= 28 { return .wings(leading: w, trailing: w) }
            // Crowded menu bar: macOS parks its « overflow button right against the notch. Status-item
            // frames include ~8 pt of their own padding, so a 2 pt gap still reads as clear space; that
            // leaves room for the 14.5 pt waveform on the right with the artwork on the left (user request).
            let tightRight = right.map { $0 - g.notchRect.maxX - 2 } ?? 44
            // Kept symmetric like Apple's island: both wings shrink to what the right side allows.
            let t = min(28, tightRight, leftRoom)
            if hub.compactPrivacyUsage.isEmpty, t >= 19 { return .wings(leading: t, trailing: t) }
        }
        return effectiveStyle(g.compactStyle(leftMaxX: leftMaxX, rightMinX: right))
    }

    private func applyMeasuredStyle() {
        guard compactOverride == nil else { return }
        let style = measuredStyle()
        if style != machine.compactStyle { send(.compactStyleChanged(style)) }
    }

    private func remeasureLeftSide() {
        guard compactOverride == nil, let right = measuredRightMinX else { return }
        let g = geometry
        let generation = scanGeneration
        Task { [scanner, weak self] in
            let left = await scanner.frontmostMenusMaxX(geometry: g)
            await MainActor.run {
                guard let self, generation == self.scanGeneration || generation + 1 == self.scanGeneration,
                      g == self.geometry, self.compactOverride == nil else { return }
                _ = right
                self.measuredLeftMaxX = left
                self.applyMeasuredStyle()
            }
        }
    }

    /// Wing clearance from the real menu bar (needs Accessibility; otherwise the chin).
    private func refreshMenuBarLayout() {
        if let forced = compactOverride {
            if machine.compactStyle != forced { send(.compactStyleChanged(forced)) }
            return
        }
        guard !geometry.isFloating else { return }
        let g = geometry
        scanGeneration += 1
        let generation = scanGeneration
        scanTask?.cancel()
        scanTask = Task { [scanner, weak self] in
            let snapshot = await scanner.scan(geometry: g)
            // A visible system overflow control bounds the status items even when hidden apps
            // cannot be queried. Otherwise a partial scan cannot establish free space.
            guard !Task.isCancelled else { return }
            let right: CGFloat?? = snapshot.flatMap { snapshot -> CGFloat?? in
                if snapshot.isComplete { return .some(MenuBarLayout.rightOccupancy(snapshot.items, geometry: g)) }
                guard snapshot.unreadableFrameCount == 0 else { return nil }
                return MenuBarLayout.overflowBoundary(snapshot.items, geometry: g).map { .some($0) }
            }
            let left = snapshot?.appMenusMaxX
            await MainActor.run {
                // Drop results from an older scan or a different display (Codex review M1 #3).
                guard let self, generation == self.scanGeneration, g == self.geometry else { return }
                if let snapshot {
                    self.scanDiagnostics = "scanComplete=\(snapshot.isComplete), items=\(snapshot.items.count), unreadableApps=\(snapshot.incompleteAppCount), unavailableBackground=\(snapshot.unavailableBackgroundCount), reasons=\(snapshot.incompleteReasons), unreadableFrames=\(snapshot.unreadableFrameCount), leftRoom=\(String(describing: snapshot.appMenusMaxX.map { g.notchRect.minX - $0 })), overflowBoundary=\(String(describing: MenuBarLayout.overflowBoundary(snapshot.items, geometry: g))), rightRoom=\(String(describing: MenuBarLayout.rightOccupancy(snapshot.items, geometry: g).map { $0 - g.notchRect.maxX }))"
                } else {
                    self.scanDiagnostics = "scan unavailable (Accessibility)"
                }
                self.measuredRightMinX = right          // nil (no reliable boundary) → chin
                self.measuredLeftMaxX = left
                self.applyMeasuredStyle()
            }
        }
        // While something is showing in the wings, re-measure periodically: menu bar items can appear
        // without any notification (Control Center indicators, apps adding icons).
        periodicScan?.cancel()
        if machine.hasLiveActivity {
            let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refreshMenuBarLayout() } }
            periodicScan = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: item)
        }
    }

    // MARK: Debug actions

    /// Debug: a 5 min timer stands in for the M1 demo activity.
    func setDemoActivity(_ live: Bool) {
        if live { hub.startTimer(300) } else { hub.cancelTimer() }
    }
    func togglePinned() {
        send(.togglePinned)
    }
}

extension IslandPresentation {
    var isExpanded: Bool { if case .expanded = self { true } else { false } }
    var isAnticipation: Bool { if case .anticipation = self { true } else { false } }
}

extension IslandCore.ScrollPhase {
    init?(_ p: NSEvent.Phase) {
        if p.contains(.began) { self = .began }
        else if p.contains(.changed) { self = .changed }
        else if p.contains(.ended) { self = .ended }
        else if p.contains(.cancelled) { self = .cancelled }
        else { return nil }
    }
}

extension CGRect {
    var area: CGFloat { width * height }
}

@MainActor private final class ClipboardSearchTarget: NSObject {
    let onChange: (String) -> Void
    init(onChange: @escaping (String) -> Void) { self.onChange = onChange }
    @objc func changed(_ field: NSSearchField) { onChange(field.stringValue) }
}
