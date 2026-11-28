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

    static let size = CGSize(width: 760, height: 360)   // room for the blur beside, and the shadow below, a ≤ 330 pt card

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
        CGRect(x: g.notchRect.midX - size.width / 2, y: g.screenFrame.maxY - size.height,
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
final class IslandController {
    private(set) var machine: IslandStateMachine
    private(set) var geometry: NotchGeometry
    /// Launch "ready" breath (design review #10): briefly draws the anticipation size.
    private(set) var launchPulse = false
    /// Mouse is held down on a collapsed island: it squeezes, then opens on release (like a tap on iPhone).
    private(set) var pressed = false
    /// Debug: force a compact layout regardless of the menu bar (nil = measure the real menu bar).
    var compactOverride: CompactStyle? { didSet { refreshMenuBarLayout() } }
    var previewChin: Bool {
        get { compactOverride == .chin }
        set { compactOverride = newValue ? .chin : nil }
    }
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    @ObservationIgnored let panel: IslandPanel
    @ObservationIgnored private var timers: [TimerID: DispatchWorkItem] = [:]
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let scanner = MenuBarScanner()
    /// Keeps the island fixed during three-finger Space swipes (private API; `defaults write
    /// dev.notchisland.app StickyIsland -bool NO` turns it off).
    @ObservationIgnored private var sticky: StickySpace?
    @ObservationIgnored private var fileDragWatcher: FileDragWatcher?

    var presentation: IslandPresentation { machine.presentation }
    private(set) var motion = Motion()
    /// Live activities, pop-ups and the services behind them (M2). Owned by the app delegate so a
    /// running timer survives the notched display going away.
    let hub: ActivityHub
    /// The Menu Bar tab's model (M3).
    let tray = TrayController()

    /// Menu bar blur beside the island: fully when expanded, a little while it notices the pointer or is pressed.
    var veilIntensity: CGFloat {
        switch presentation {
        case .expanded: 1
        case .transient: 0.85   // pop-ups are wider than the notch: soften the icons they overlap
        default: 0   // only when the card actually spreads into the menu bar (visual QA r2 #6)
        }
    }
    /// How far the blur reaches beyond the island; animated outward with the expand (a "push" wave).
    var veilReach: CGFloat {
        switch presentation {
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

    init(geometry: NotchGeometry, hub: ActivityHub) {
        self.hub = hub
        self.geometry = geometry
        var m = IslandStateMachine(geometry: geometry, config: hub.settings.interaction)
        _ = m.send(.compactStyleChanged(.chin))   // nothing measured yet: never start with wings (Codex r2 #2)
        _ = m.send(.preferencesChanged(hub.settings.interaction, disabledPopups: hub.settings.disabledPopups))
        self.machine = m
        self.panel = IslandPanel(geometry: geometry)
        let host = NSHostingView(rootView: IslandRootView(controller: self))
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()
        if UserDefaults.standard.object(forKey: "StickyIsland") as? Bool ?? true {
            sticky = StickySpace()   // nil → keep the public all-Spaces behaviour
            if sticky?.attach(panel) == false { sticky?.invalidate(); sticky = nil }
            UserDefaults.standard.set(sticky == nil ? "fallback" : "attached", forKey: "LastStickyStatus")   // diagnostics
        }
        fileDragWatcher = FileDragWatcher { [weak self] point in
            guard let self else { return }
            let approach = IslandLayout.spec(for: .dropTarget, geometry: self.geometry,
                                              compactStyle: self.machine.compactStyle).frame
            let region = self.presentation == .dropTarget ? approach.insetBy(dx: -12, dy: -12)
                : self.geometry.notchRect.insetBy(dx: -12, dy: -24)
            if let point, region.contains(point) {
                if self.presentation != .dropTarget { self.send(.fileDragApproached) }
                self.updateMouseHandling()
            } else if self.presentation == .dropTarget {
                self.send(.fileDragExited)
            }
        }
        installMonitors()
        installObservers()
        refreshFullScreen()
        refreshMenuBarLayout()
        playLaunchPulse()
        hub.island = self
        tray.attach(self)
        activitiesChanged()
    }

    // MARK: Activities (M2)

    /// Called by the hub whenever activities change (and every few seconds for time windows).
    func activitiesChanged() {
        let kind = hub.primary?.kind
        if kind != lastPrimaryKind { lastPrimaryKind = kind; applyMeasuredStyle() }   // layout depends on the activity
        let live = hub.primary != nil
        if live != machine.hasLiveActivity {
            send(.activityChanged(isLive: live))
            refreshMenuBarLayout()   // starts/stops periodic re-measuring
        }
        updateExpandedHeight()
    }

    /// Pop-ups: shown by the state machine; announced for VoiceOver because they replace system HUDs.
    func showTransient(_ event: TransientEvent) {
        guard hub.settings.shows(event.kind) else { return }
        send(.transient(event))
        guard machine.currentTransient == event else { return }   // rejected by priority: don't announce (review #12)
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: TransientAnnouncement.text(for: event),
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func applySettings(_ settings: AppSettings) {
        send(.preferencesChanged(settings.interaction, disabledPopups: settings.disabledPopups))
    }

    func close() { if presentation.isExpanded { send(.collapseTapped) } }

    @ObservationIgnored private var lastPrimaryKind: LiveActivityKind?

    /// Natural height of each tab's content, measured by the view.
    @ObservationIgnored private var contentHeights: [ExpandedTab: CGFloat] = [:]

    func contentHeightChanged(_ h: CGFloat, tab: ExpandedTab) {
        guard h > 0, abs((contentHeights[tab] ?? 0) - h) > 0.5 else { return }
        contentHeights[tab] = h
        updateExpandedHeight()
    }

    /// Card height follows its measured content: header + tabs + grabber chrome (112 pt) + content,
    /// between 176 and 330 pt (Gemini design review #1, refined after the first integration capture).
    private func updateExpandedHeight() {
        let content = contentHeights[machine.lastTab] ?? 64
        let h = min(330, max(176, (content + 96).rounded()))   // tighter chrome (QA #3)
        guard abs(h - machine.expandedHeight) > 0.5 else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { machine.expandedHeight = h }
    }

    /// A single wing narrower than 56 pt can't hold an activity: use the chin (design review #5).
    private func effectiveStyle(_ s: CompactStyle) -> CompactStyle {
        if case let .wings(l, t) = s, (l == 0) != (t == 0), max(l, t) < 56 { return .chin }
        return s
    }

    // MARK: Input → state machine → effects

    func send(_ input: IslandInput) {
        let before = machine.presentation
        let beforeSpec = spec
        var next = machine
        let effects = next.send(input)
        if next.presentation != before {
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
        withAnimation(motion.horizontal) { machine = next }
        hub.setDropTargetActive(next.presentation == .dropTarget)
        effects.forEach(apply)
        if case .selectTab = input { updateExpandedHeight() }
        if case .filesDropped = input { updateExpandedHeight() }
        updateMouseHandling()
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
        // Passive pop-ups (volume, charging…) never take clicks: they pass through to what's below (review #4).
        if case let .transient(kind) = presentation, !kind.acceptsClicks { return false }
        let s = (ProcessInfo.processInfo.systemUptime < transitionHitUntil ? transitionHitSpec : nil) ?? spec
        guard s.frame.insetBy(dx: -s.earRadius - 1, dy: -1).contains(p) else { return false }
        let top = geometry.screenFrame.maxY
        // Silhouette in top-down coordinates, exactly as IslandRootView draws it.
        let rect = CGRect(x: s.frame.minX - s.earRadius, y: 0, width: s.frame.width + 2 * s.earRadius, height: s.frame.height)
        let path = IslandSilhouette(bottomRadius: s.bottomRadius, earRadius: s.earRadius,
                                    minBodyWidth: geometry.notchRect.width, minHeight: geometry.notchRect.height).path(in: rect)
        return path.contains(CGPoint(x: p.x, y: top - p.y))
    }

    /// Clicks pass through everywhere except the island itself.
    private func updateMouseHandling() {
        let ignore = !pointerOverIsland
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

    private func playLaunchPulse() {
        guard !reduceMotion else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { launchPulse = true }
            try? await Task.sleep(for: .milliseconds(600))
            withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { launchPulse = false }
        }
    }

    // MARK: Event sources

    private func installMonitors() {
        let uptime = { ProcessInfo.processInfo.systemUptime }
        let moved: @MainActor () -> Void = { [weak self] in
            self?.send(.pointerMoved(NSEvent.mouseLocation, time: uptime(), buttonsDown: NSEvent.pressedMouseButtons != 0))
        }
        // Pointer moves: global while the panel ignores the mouse, local while it doesn't.
        let moveTypes: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        add(NSEvent.addGlobalMonitorForEvents(matching: moveTypes) { _ in MainActor.assumeIsolated { moved() } })
        add(NSEvent.addLocalMonitorForEvents(matching: moveTypes) { e in MainActor.assumeIsolated { moved() }; return e })

        // Any button going down cancels a pending hover dwell (R5), even if the pointer doesn't move
        // (Codex review M1 #5). Clicks in other apps are never consumed but close an open island.
        let downTypes: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        add(NSEvent.addGlobalMonitorForEvents(matching: downTypes) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.fileDragWatcher?.begin()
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
                guard let self else { return }
                let onIsland = self.pointerOverIsland
                if e.type == .rightMouseDown || e.type == .otherMouseDown {
                    // Other buttons on the island just cancel a pending dwell (Codex r2 #7); a right-click on an
                    // expanded island pins it so a context menu can't lose it to hover-close (M3 review #9).
                    self.send(.pointerMoved(NSEvent.mouseLocation, time: uptime(), buttonsDown: true))
                    if onIsland, self.presentation.isExpanded { self.send(.backgroundTapped) }
                    return
                }
                if e.type == .leftMouseDown {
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
                        self.send(.click(CGPoint(x: self.geometry.notchRect.midX, y: self.geometry.notchRect.midY)))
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
                // In the Menu Bar tab two-finger scrolling belongs to the icon list (review decision #1).
                let listScrolls = self.presentation == .expanded(.pinned, .menuBar) || self.presentation == .expanded(.hover, .menuBar)
                if phase == .began { self.scrollOwned = e.window === self.panel && self.pointerOverIsland && !listScrolls }
                guard self.scrollOwned else { return false }
                self.send(.scroll(dx: e.scrollingDeltaX * sign, dy: e.scrollingDeltaY * sign, phase: phase))
                if phase == .ended || phase == .cancelled { self.scrollOwned = false }
                return true
            }
            return consumed ? nil : e
        })
        // Esc closes the island only while the pointer is over it (needs Accessibility; never consumed).
        add(NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            guard e.keyCode == 53 else { return }
            MainActor.assumeIsolated {
                guard let self, self.presentation == .dropTarget || (self.presentation.isExpanded && self.pointerOverIsland) else { return }
                self.send(.escape)
            }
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
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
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
            MainActor.assumeIsolated { self?.refreshFullScreen(); self?.refreshMenuBarLayout() }
        }
        pendingRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
    }

    /// Removes every monitor, observer, timer and the private space, and breaks the panel ↔ controller cycle.
    /// The app delegate calls this when the notched display goes away (Codex review M1 #9, #10).
    func shutdown() {
        fileDragWatcher?.stop()
        hub.setDropTargetActive(false)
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
        if hub.island === self { hub.island = nil }
        tray.detach()   // the hub (and its timers) keeps running
        panel.orderOut(nil)
        panel.contentView = nil
    }

    private func screensChanged() {
        guard let g = NotchGeometry.builtIn else { return }   // the app delegate tears us down
        geometry = g
        var fresh = IslandStateMachine(geometry: g, config: hub.settings.interaction)
        _ = fresh.send(.preferencesChanged(hub.settings.interaction, disabledPopups: hub.settings.disabledPopups))
        _ = fresh.send(.compactStyleChanged(machine.compactStyle))
        _ = fresh.send(.activityChanged(isLive: machine.hasLiveActivity))
        machine = fresh
        hub.setDropTargetActive(false)
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        panel.setFrame(IslandPanel.frame(for: g), display: true)
        panel.orderFrontRegardless()
        sticky?.attach(panel)
        refreshFullScreen()
        refreshMenuBarLayout()
    }

    /// Full screen = the frontmost app has a window covering the whole notched screen.
    private func refreshFullScreen() {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return }
        // Compare full bounds in CoreGraphics' top-left global space, so a full-screen window on another
        // display of the same size doesn't count (Codex review M1 #8).
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        let f = geometry.screenFrame
        let target = CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
        let full = list.contains { w in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowLayer as String] as? Int) == 0,
                  let d = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: d) else { return false }
            return abs(b.minX - target.minX) < 1 && abs(b.minY - target.minY) < 1
                && abs(b.width - target.width) < 1 && abs(b.height - target.height) < 1
        }
        if full != machine.isFullScreen { send(.fullScreenChanged(full)) }
    }

    /// Right-side occupancy from a complete scan or the measured system overflow boundary.
    @ObservationIgnored private var measuredRightMinX: CGFloat??
    /// Right edge of the frontmost app's menus (nil = unreadable → treated as touching the notch).
    @ObservationIgnored private var measuredLeftMaxX: CGFloat?
    @ObservationIgnored private var scanDiagnostics = "not yet scanned"

    var diagnosticSummary: String {
        "presentation=\(presentation), transient=\(String(describing: machine.currentTransient?.kind)), layout=\(machine.compactStyle), override=\(String(describing: compactOverride)), activity=\(String(describing: hub.primary?.kind)), \(scanDiagnostics)"
    }

    /// Compact layout for what's actually showing. Now Playing gets the iPhone layout — cover on the
    /// left, waveform on the right — in two equal wings that may be as narrow as 28 pt (the waveform is
    /// 15 pt wide), so it still fits beside the « button on a crowded menu bar (user request).
    /// Everything else uses the general rules (≥ 36 pt wings, single wing ≥ 56 pt, otherwise the chin).
    private func measuredStyle() -> CompactStyle {
        guard let right = measuredRightMinX else { return .chin }   // nothing measured yet: never cover icons
        let g = geometry
        let leftMaxX = measuredLeftMaxX ?? g.notchRect.minX
        if hub.primary?.kind == .nowPlaying {
            let leftRoom = g.notchRect.minX - leftMaxX - 12
            let rightRoom = right.map { $0 - g.notchRect.maxX - 12 } ?? 44
            let w = min(44, leftRoom, rightRoom)
            if w >= 28 { return .wings(leading: w, trailing: w) }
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
        if presentation.isExpanded { send(.collapseTapped) }
        else { send(.click(CGPoint(x: spec.frame.midX, y: spec.frame.midY))) }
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
