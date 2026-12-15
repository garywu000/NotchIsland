import AppKit
import Carbon
import IslandCore
import IslandPlatform
import SwiftUI

/// Borderless, non-activating panel that sits above the menu bar, centred on the notch.
/// Keyboard actions, inline editing and deliberate clicks in an open Shelf can make the panel key.
final class IslandPanel: NSPanel {
    var acceptsKeyboard = false
    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }

    static let size = CGSize(width: 760, height: 452)   // room for the blur beside, and the shadow below, a ≤ 420 pt card (M7 meeting view)

    init(geometry: NotchGeometry) {
        super.init(contentRect: IslandPanel.frame(for: geometry),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = Self.islandLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        animationBehavior = .none   // no window-server animation when Spaces change
    }

    static let islandLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)

    static func frame(for g: NotchGeometry) -> CGRect {
        CGRect(x: g.notchRect.midX - size.width / 2, y: g.notchRect.maxY - size.height,
               width: size.width, height: size.height)
    }

    static func isShelfShortcut(_ event: NSEvent, windowNumber: Int, isKeyWindow: Bool) -> Bool {
        isKeyWindow && event.windowNumber == windowNumber
            && (event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter)
            && event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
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
            old.lastTab != new.lastTab || old.expandedHeight != new.expandedHeight || old.dropTileCount != new.dropTileCount ||
            old.hasLiveActivity != new.hasLiveActivity || old.isFullScreen != new.isFullScreen ||
            old.interactionConfig.hiddenStandardTabs != new.interactionConfig.hiddenStandardTabs ||
            old.interactionConfig.tabOrder != new.interactionConfig.tabOrder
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
    /// Who a two-finger swipe belongs to: the island, a scrollable area inside it, or still undecided.
    enum ScrollGesture { case released, owned, deciding(region: ScrollAxis, dx: CGFloat, dy: CGFloat) }
    @ObservationIgnored var scrollGesture: ScrollGesture = .released
    @ObservationIgnored private(set) var shelfApproaches = 0
    @ObservationIgnored private(set) var shelfDragCallbacks = 0

    var dropPreview: ShelfDropPreview?
    private(set) var dropActions: [DropAction] = []
    private(set) var dropHover: Int?
    private(set) var shelfDropAccepting = false
    private(set) var dropInterface: DropActionInterface?
    private(set) var keyboardTile = 0
    @ObservationIgnored private var shelfHadKeyboard = false

    private var acceptsShelfShortcut: Bool {
        guard !machine.isFullScreen, case .expanded(_, .shelf) = presentation else { return false }
        return dropInterface == nil
    }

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
        if dropInterface != nil { return 1 }
        return switch presentation {
        case .expanded: 1
        case .transient: 0.85   // pop-ups are wider than the notch: soften the icons they overlap
        case .dropTarget where dropActions.count > 1: 1   // the 480 pt action grid spreads like the open island
        default: 0   // only when the card actually spreads into the menu bar (visual QA r2 #6)
        }
    }
    /// How far the blur reaches beyond the island; animated outward with the expand (a "push" wave).
    var veilReach: CGFloat {
        guard !geometry.isFloating else { return 0 }
        if dropInterface != nil { return 120 }
        return switch presentation {
        case .expanded: 120
        case .transient: 48
        case .dropTarget where dropActions.count > 1: 120
        default: 0
        }
    }
    var isPinned: Bool { if case .expanded(.pinned, _) = presentation { true } else { false } }

    /// The shape to draw: the machine's target spec, or the anticipation size during the launch breath.
    var spec: IslandShapeSpec {
        if let dropInterface {
            return IslandLayout.spec(for: .expanded(.pinned, .shelf), geometry: geometry,
                                     compactStyle: machine.compactStyle, expandedHeight: dropInterface.height(notch: geometry.notchRect.height))
        }
        if launchPulse, presentation == .idle {
            return IslandLayout.spec(for: .anticipation(compactUnderneath: false), geometry: geometry,
                                     compactStyle: machine.compactStyle)
        }
        // Reduce Motion: no rubber-band stretch (Codex review M1 #13).
        return IslandLayout.spec(for: presentation, geometry: geometry, compactStyle: machine.compactStyle,
                                 stretch: reduceMotion ? 0 : machine.stretch, expandedHeight: machine.expandedHeight,
                                 dropTileCount: machine.dropTileCount)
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
        // Right-click anywhere on the island: Settings without the menu bar icon, which macOS hides behind the
        // notch when the menu bar is crowded (user report). Menus inside the island (shelf tiles…) still win.
        IslandContextMenu.shared.hub = hub
        host.menu = IslandContextMenu.shared.menu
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
                && !self.shelfDropSuppressed && self.dropIntakeID == nil && self.dropInterface == nil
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
        if presentation == .dropTarget { return spec.frame }
        if case .expanded(_, .shelf) = presentation { return spec.frame }
        return IslandLayout.spec(for: .dropTarget, geometry: geometry, compactStyle: machine.compactStyle).frame
    }

    func isShelfDropPoint(_ point: CGPoint) -> Bool {
        guard !machine.isFullScreen, !isMeasuringAnimation, !shelfDropSuppressed,
              dropIntakeID == nil, dropInterface == nil, shelfDropRegion.contains(point) else { return false }
        return presentation != .dropTarget || contains(point, in: spec)
    }

    func recordNativeShelfDrag() { shelfDragCallbacks += 1 }

    func enterShelfDrop(preview: ShelfDropPreview, kinds: Set<DropItemKind>, at point: CGPoint) {
        if dropPreview != preview { dropPreview = preview }
        if !shelfDropAccepting {
            shelfDropAccepting = true
            if hub.settings.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
        let configured = [DropAction(.shelf)] + hub.settings.dropActions.filter { $0.kind != .shelf }
        let actions = hub.settings.dropGridEnabled && !hub.dropActions.isRunning && geometry.screenFrame.width >= DropGridLayout.width
            ? DropActionRules.fitGrid(DropActionRules.applicable(configured, to: kinds, count: preview.count, onGrid: true,
                                               trashOnGrid: hub.settings.trashOnDropGrid,
                                               includesTextFile: kinds == [.text] && [.file, .promisedFile].contains(preview.kind)),
                capacity: 2 * DropGridLayout.columns)
            : [DropAction(.shelf)]
        let target = IslandLayout.spec(for: .dropTarget, geometry: geometry, compactStyle: machine.compactStyle,
                                       dropTileCount: actions.count)
        if case .expanded(_, .shelf) = presentation, actions.count <= 1 || !target.frame.contains(point) { return }
        if dropActions != actions { dropActions = actions }
        if machine.dropTileCount != actions.count { machine.dropTileCount = actions.count }
        if presentation != .dropTarget { send(.fileDragApproached) }
        shelfDropPanel.show(covering: shelfDropRegion)
    }

    /// The tile exactly under the drag (nil in gutters and outside the grid).
    private func dropTile(at point: CGPoint) -> Int? {
        let frame = shelfDropRegion
        let islandPoint = CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
        return presentation == .dropTarget && dropActions.count > 1
            ? DropGridLayout(count: dropActions.count).hitTest(islandPoint) : nil
    }
    @ObservationIgnored private var dropHoverRelease: DispatchWorkItem?

    /// Display hover: crossing the 8 pt gutters between tiles holds the last tile for 60 ms so the grid and
    /// caption glide from tile to tile instead of strobing; each new tile gives a light haptic detent.
    func updateDropHover(at point: CGPoint) {
        let index = dropTile(at: point)
        if index == nil, dropHover != nil, shelfDropRegion.contains(point) {
            guard dropHoverRelease == nil else { return }
            let release = DispatchWorkItem { [weak self] in self?.dropHover = nil; self?.dropHoverRelease = nil }
            dropHoverRelease = release
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: release)
            return
        }
        dropHoverRelease?.cancel(); dropHoverRelease = nil
        guard dropHover != index else { return }
        dropHover = index
        if let index, dropActions.indices.contains(index) {
            if hub.settings.haptics { NSHapticFeedbackManager.defaultPerformer.perform(dropActions[index].kind == .trash ? .levelChange : .alignment,
                                                            performanceTime: .now) }
        }
    }

    /// The drop always uses the tile exactly under the pointer, never the held display hover.
    func actionAtDropPoint(_ point: CGPoint) -> DropAction? {
        updateDropHover(at: point)
        guard let index = dropTile(at: point), dropActions.indices.contains(index), hub.settings.dropGridEnabled,
              !hub.dropActions.isRunning else { return nil }
        return dropActions[index]
    }

    func acceptShelfDrop(_ payload: ShelfService.DropPayload, action: DropAction?) -> Bool {
        guard !machine.isFullScreen, !isMeasuringAnimation, dropIntakeID == nil, dropInterface == nil else { return false }
        if let action, action.kind != .shelf {
            hub.dropActions.run(action, on: self, expectedCount: payload.preview.count) { [shelf = hub.shelf] in
                await shelf.materialize(payload)
            }
            cancelDrop()
            return true
        }
        if presentation != .dropTarget { send(.fileDragApproached) }
        let intakeID = UUID()
        dropIntakeID = intakeID
        shelfDropSuppressed = true
        // Capture the native drag pasteboard before returning from the callback.
        Task.immediate { @MainActor in
            let count = hub.shelf.addItems(await hub.shelf.materialize(payload))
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

    func openShelfActionGrid() {
        guard !machine.isFullScreen, !isMeasuringAnimation, dropInterface == nil, !hub.dropActions.isRunning else { return }
        if shelfDropArmed || presentation == .dropTarget { cancelDrop(abandonIntake: true) }
        let shelf = hub.shelf
        shelf.refreshMissingInBackground()
        let selection = shelf.shelf.selection
        let ids = selection.isEmpty ? Set(shelf.shelf.items.map(\.id)) : selection
        let items = shelf.available(ids)
        guard !items.isEmpty else {
            let title = shelf.shelf.items.isEmpty ? "Shelf is empty" : "No available Shelf items"
            showTransient(.notice(title: title, symbol: "tray"))
            return
        }
        send(.backgroundTapped)
        keyboardTile = 0
        setDropInterface(.grid(actions: hub.dropActions.gridActions(for: items, settings: hub.settings), items: items))
    }

    func showRenameSheet(items: [ShelfItem], folder: String?) {
        guard !machine.isFullScreen, !isMeasuringAnimation else { return }
        setDropInterface(.rename(.init(items: items, folder: folder)))
    }

    func submitRename(_ request: RenameSheetRequest, pattern: String, folder: String?) {
        guard !hub.dropActions.isRunning else { return }
        dismissDropInterface()
        hub.dropActions.submit(.init(.rename(pattern: pattern, folder: folder)), items: request.items,
                               renameDate: request.date, on: self)
    }

    func dismissDropInterface() {
        guard dropInterface != nil else { return }
        setDropInterface(nil)
        hub.dropActions.resumeQueuedJobs()
    }

    private func setDropInterface(_ value: DropActionInterface?) {
        if dropInterface == nil, value != nil {
            shelfHadKeyboard = acceptsShelfShortcut && panel.isKeyWindow
        }
        let expanded = IslandPresentation.expanded(.pinned, .shelf)
        motion = Self.motion(from: dropInterface == nil ? presentation : expanded,
                             to: value == nil ? presentation : expanded, swiping: false, reduceMotion: reduceMotion, feel: hub.settings.motionFeel)
        transitionHitSpec = nil
        releasePress()
        withAnimation(motion.horizontal) { dropInterface = value }
        updateKeyboardAccess()
        if value != nil {
            panel.makeKeyAndOrderFront(nil)
        } else if !shelfHadKeyboard {
            releaseKeyboardFocus()
        }
        updateMouseHandling()
    }

    private func updateKeyboardAccess() {
        panel.acceptsKeyboard = dropInterface != nil || acceptsShelfShortcut
        if !panel.acceptsKeyboard { releaseKeyboardFocus() }
    }

    private func releaseKeyboardFocus() {
        guard panel.isKeyWindow else { return }
        // Ordering out returns key focus to the previous window.
        panel.orderOut(nil)
        if !machine.isFullScreen { panel.orderFrontRegardless() }
    }

    private func handleShelfKey(_ event: NSEvent) -> Bool {
        guard acceptsShelfShortcut, panel.isKeyWindow, event.windowNumber == panel.windowNumber else { return false }
        if IslandPanel.isShelfShortcut(event, windowNumber: panel.windowNumber, isKeyWindow: panel.isKeyWindow) {
            if !event.isARepeat { openShelfActionGrid() }
            return true
        }
        guard event.keyCode == kVK_Delete else { return false }
        // Delete in a text field edits the text; it never removes or trashes a file.
        if panel.firstResponder is NSText { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers.isEmpty || modifiers == .command else { return false }
        let selection = hub.shelf.shelf.selection
        guard !event.isARepeat, !selection.isEmpty, !hub.dropActions.isRunning else { return true }
        if modifiers.isEmpty {
            send(.backgroundTapped)
            hub.shelf.remove(selection)
        } else if hub.dropActions.canTrashSelection(selection) {
            hub.dropActions.run(.init(.trash), selected: selection, on: self)
        }
        return true
    }

    private func handleDropKey(_ event: NSEvent) -> Bool {
        guard let dropInterface else { return false }
        if event.keyCode == kVK_Escape {
            dismissDropInterface()
            return true
        }
        guard case let .grid(actions, items) = dropInterface,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        let columns = DropGridLayout.columns
        let rowStart = keyboardTile / columns * columns
        switch Int(event.keyCode) {
        case kVK_LeftArrow: keyboardTile = max(rowStart, keyboardTile - 1)
        case kVK_RightArrow: keyboardTile = min(actions.count - 1, rowStart + columns - 1, keyboardTile + 1)
        case kVK_UpArrow: if rowStart > 0 { keyboardTile -= columns }
        case kVK_DownArrow:
            if rowStart + columns < actions.count { keyboardTile = min(actions.count - 1, keyboardTile + columns) }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat { runKeyboardTile(keyboardTile, actions: actions, items: items) }
        default:
            guard let key = event.charactersIgnoringModifiers, let number = Int(key), (1...9).contains(number) else { return false }
            if !event.isARepeat { runKeyboardTile(number - 1, actions: actions, items: items) }
        }
        return true
    }

    private func runKeyboardTile(_ index: Int, actions: [DropAction], items: [ShelfItem]) {
        guard actions.indices.contains(index), !hub.dropActions.isRunning else { return }
        if actions[index] == DropActionsController.interactiveRename {
            showRenameSheet(items: items.filter { $0.kind != .text && $0.kind != .link }, folder: nil)
        } else {
            dismissDropInterface()
            hub.dropActions.run(actions[index], on: self) { items }
        }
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
        dropActions = []
        dropHoverRelease?.cancel(); dropHoverRelease = nil; dropHover = nil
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
        // The dot count, not just "any dots": two dots need a wider wing than one (Codex bug scan #2).
        let dots = Self.dotCount(hub.compactPrivacyUsage)
        let idle = wantsIdleWings
        if kind != lastPrimaryKind || dots != lastDotCount || idle != lastWantsIdleWings {
            lastPrimaryKind = kind
            lastDotCount = dots
            lastWantsIdleWings = idle
            applyMeasuredStyle()
        }
        // macOS adds its own microphone / camera / screen-recording indicator to the menu bar, which pushes the
        // status items towards the notch with no notification. Until the next periodic scan the wing then sat
        // over those icons ("pops out of the black edges, then corrects itself"). Re-measure once the indicator
        // has slid in, whatever the island's own privacy setting is.
        let capture = hub.privacy.usage
        let captureKey = [capture.microphoneOn, capture.cameraOn, capture.screenRecording]
        if captureKey != lastCaptureKey {
            lastCaptureKey = captureKey
            scheduleSettleRescans()
        }
        // A call with nothing else playing still shows the compact island so its privacy dots are visible.
        // While Siri listens the island steps back to exactly the hardware notch, and the glow traces it;
        // the activity returns when Siri is done.
        updateLiveness()
        updateExpandedHeight()
    }

    @ObservationIgnored private var lastWantsIdleWings = false

    /// 0.10.0: the idle wings are wanted (nothing else on, no privacy dots, something chosen).
    private var wantsIdleWings: Bool {
        hub.primary == nil && Self.dotCount(hub.compactPrivacyUsage) == 0 && hub.idleWingContent != nil
    }

    /// The idle wings are always on, so unlike a passing activity they never drop below the menu bar (the chin
    /// would cover the top of every window). Narrow symmetric wings when the menu bar is crowded; none at all when
    /// even those don't fit beside the frontmost app's menus.
    private func idleWingStyle() -> CompactStyle {
        if geometry.isFloating { return .wings(leading: 50, trailing: 50) }
        let g = geometry
        let right = measuredRightMinX ?? .some(MenuBarLayout.uncertainRightBoundary(readable: [], geometry: g))
        let leftMaxX = measuredLeftMaxX ?? g.notchRect.minX
        return MenuBarLayout.narrowWings(geometry: g, leftMaxX: leftMaxX, rightMinX: right, minimum: 28, maximum: 67.5) ?? .chin
    }

    /// Whether the closed island shows something: an activity, privacy dots, or idle wings that fit.
    private func updateLiveness() {
        var idleFits = false
        if wantsIdleWings, case let .wings(l, t) = idleWingStyle(), l > 0, t > 0 { idleFits = true }
        let live = VoiceAssistant.showsCompactActivity(privacy: hub.compactPrivacyUsage, hasActivity: hub.primary != nil || idleFits,
                                                      glow: hub.siriListening)
        if live != machine.hasLiveActivity {
            send(.activityChanged(isLive: live))
            refreshMenuBarLayout()   // starts/stops periodic re-measuring
        }
    }

    /// Pop-ups: shown by the state machine; announced for VoiceOver because they replace system HUDs.
    func showTransient(_ event: TransientEvent) {
        guard !isMeasuringAnimation, hub.settings.shows(event.kind),
              event.kind != .privacy || hub.settings.privacyIndicatorEnabled else { return }
        send(.transient(event))   // announced by send() when it is actually presented
    }

    /// Shows a repeated notification and says whether the island took it now (shown, or grouped into the row on
    /// screen). A queued, rejected or full-screen-suppressed one returns false, so its macOS banner is left alone.
    @discardableResult
    func showNotification(_ event: TransientEvent) -> Bool {
        let before = machine.currentTransient
        showTransient(event)
        guard case let .appNotification(note) = event, machine.currentTransient != before else { return false }
        return isShowingNotification(note)
    }

    /// Whether this notification (or the row it was grouped into) is on screen now: not replaced by another
    /// pop-up, and not covered by the drop grid or rename sheet (Codex review r2 #2).
    func isShowingNotification(_ note: MirroredNotification) -> Bool {
        guard dropInterface == nil, case let .appNotification(current)? = machine.currentTransient else { return false }
        return current.id == note.id || current.matchesSource(name: note.app, bundleIdentifier: note.bundleID)
    }

    /// VoiceOver hears a pop-up when it appears on screen, whether it arrived now or waited in the queue; a rejected
    /// one is never announced (review #12, Codex review r1 #7). VoiceOver speaks Caps Lock itself.
    @ObservationIgnored private var lastAnnounced: TransientEvent?
    private func announcePresented(_ event: TransientEvent?, previously: TransientEvent?) {
        // send() can re-enter (a held capture start delivered on hover exit): announce each presentation once
        // (Codex review r2 #7).
        guard let event else { lastAnnounced = nil; return }
        guard event != previously, event != lastAnnounced else { return }
        lastAnnounced = event
        if case let .appNotification(current) = event, case let .appNotification(previous) = previously,
           current.id == previous.id { return }
        if case .capsLock = event, NSWorkspace.shared.isVoiceOverEnabled { return }
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: TransientAnnouncement.text(for: event),
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func applySettings(_ settings: AppSettings) {
        machine.notesStayOpen = settings.cameraNotesStayOpen
        updateSharingType()
        hub.updateAppVolumeVisibility()
        updateExpandedHeight()   // the Simple layout has less chrome
        send(.preferencesChanged(settings.interaction, disabledPopups: settings.interactionDisabledPopups))
    }

    func close() { dismissDropInterface(); send(.collapseTapped) }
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
    @ObservationIgnored private var lastDotCount = 0
    static func dotCount(_ u: PrivacyUsage) -> Int { [u.cameraOn, u.microphoneOn, u.screenRecording].filter { $0 }.count }
    @ObservationIgnored private var lastCaptureKey = [false, false, false]
    @ObservationIgnored private var settleRescans: [DispatchWorkItem] = []

    /// Two quick re-measures after the menu bar changes on its own: one once its slide-in animation has
    /// mostly settled, and one after it surely has.
    private func scheduleSettleRescans() {
        settleRescans.forEach { $0.cancel() }
        settleRescans = [0.6, 1.8].map { delay in
            let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refreshMenuBarLayout() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        }
    }

    /// Natural height of each tab's content, measured by the view. Kept across launches: a tab measures itself
    /// only once it's on screen (up to a second later), and the first visit used to open at the minimum height
    /// and cut the content off until then (friend's report: "only shows the bottom half").
    @ObservationIgnored private var contentHeights: [ExpandedTab: CGFloat] = IslandController.savedContentHeights()
    private static let contentHeightsKey = "TabContentHeights"

    private static func savedContentHeights() -> [ExpandedTab: CGFloat] {
        let saved = UserDefaults.standard.dictionary(forKey: contentHeightsKey) as? [String: Double] ?? [:]
        return Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
            ExpandedTab(rawValue: key).flatMap { value.isFinite && value > 0 && value < 2000 ? ($0, CGFloat(value)) : nil }
        })
    }

    func contentHeightChanged(_ h: CGFloat, tab: ExpandedTab) {
        guard h > 0, abs((contentHeights[tab] ?? 0) - h) > 0.5 else { return }
        contentHeights[tab] = h
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: contentHeights.map { ($0.key.rawValue, Double($0.value)) }),
                                  forKey: Self.contentHeightsKey)
        updateExpandedHeight()
    }

    /// Routes one two-finger scroll event: to the island (tab swipes, open/close), or left to the scrollable area
    /// under the pointer. True when the island took it. The debug bridge drives this to check swipes.
    @discardableResult
    func routeScroll(dx: CGFloat, dy: CGFloat, phase: IslandCore.ScrollPhase, location: CGPoint, onIsland: Bool) -> Bool {
        if phase == .began {
            if onIsland {
                let axis = scrollRegions.axis(presentation, location: location, window: panel)
                scrollGesture = axis.map { .deciding(region: $0, dx: 0, dy: 0) } ?? .owned
            } else {
                scrollGesture = .released
            }
        }
        let finished = phase == .ended || phase == .cancelled
        defer { if finished { scrollGesture = .released } }
        switch scrollGesture {
        case .released:
            return false
        case .owned:
            send(.scroll(dx: dx, dy: dy, phase: phase))
            return true
        case let .deciding(region, x, y):
            // Over a scrollable area: let it see the start of the swipe until the direction is clear.
            // Along its axis it keeps the swipe; across it, the island takes over (tabs, close).
            let (ax, ay) = (x + dx, y + dy)
            let lock = machine.interactionConfig.axisLockDistance, ratio = machine.interactionConfig.axisLockRatio
            guard !finished, max(abs(ax), abs(ay)) >= lock else {
                scrollGesture = .deciding(region: region, dx: ax, dy: ay)
                return false
            }
            let axis: ScrollAxis? = abs(ax) >= ratio * abs(ay) ? .horizontal : abs(ay) >= ratio * abs(ax) ? .vertical : nil
            guard let axis else {
                scrollGesture = .deciding(region: region, dx: ax, dy: ay)
                return false
            }
            if axis == region { scrollGesture = .released; return false }
            scrollGesture = .owned
            send(.scroll(dx: ax, dy: ay, phase: .began))
            return true
        }
    }

    /// Card height follows its measured content: header + tabs + grabber chrome (112 pt) + content,
    /// between 176 and 330 pt (Gemini design review #1, refined after the first integration capture).
    /// Card cap 420 minus 96 pt of chrome: the Now tab scrolls beyond this instead of clipping (M8).
    static let expandedContentBudget: CGFloat = 324

    private func updateExpandedHeight() {
        // A tab never measured on this Mac: keep the card as it is until it reports (a moment later), rather than
        // dropping to the minimum and cutting the content off.
        guard machine.lastTab == .mirror || contentHeights[machine.lastTab] != nil else { return }
        let content = contentHeights[machine.lastTab] ?? 64
        // Simple layout: no tab row, so about 30 pt less chrome, and no 176 pt floor (it made a tall empty bottom).
        let simple = hub.settings.simpleLayout && machine.lastTab == .now
        let chrome: CGFloat = simple ? 66 : 96
        // 420 fits a meeting: in-use row + event row + Now Playing + controls (319 + 96, M7 QA).
        let h = machine.lastTab == .mirror ? 300
            : min(96 + Self.expandedContentBudget, max(simple ? 120 : 176, (content + chrome).rounded()))   // tighter chrome (QA #3)
        guard abs(h - machine.expandedHeight) > 0.5 else { return }
        let tuned = hub.settings.motionFeel.tune(response: 0.34, damping: 0.82)
        let animation: Animation = reduceMotion ? .easeOut(duration: 0.18)
            : .spring(response: tuned.response, dampingFraction: tuned.damping)
        if reduceMotion { motion = Self.motion(from: presentation, to: presentation, swiping: false, reduceMotion: true, feel: hub.settings.motionFeel) }
        withAnimation(animation) { machine.expandedHeight = h }
    }

    /// A single wing narrower than 56 pt can't hold an activity: use the chin (design review #5).
    private func effectiveStyle(_ s: CompactStyle) -> CompactStyle {
        // A lone wing needs 56 pt for an icon and a label like "12:34"; narrower than that, the chin.
        if case let .wings(l, t) = s, (l == 0) != (t == 0), max(l, t) < MenuBarLayout.singleWingMinimum { return .chin }
        return s
    }

    // MARK: Input → state machine → effects

    // MARK: Live tour

    /// While the tour shows the island, the pointer doesn't move it: a click on the callout would otherwise close
    /// what is being shown. Escape ends the tour.
    var tourHold = false
    @ObservationIgnored var onTourEscape: (() -> Void)?

    /// The tour's sample pop-ups show whatever the Pop-ups settings say.
    func tourPopup(_ event: TransientEvent) {
        guard !isMeasuringAnimation else { return }
        send(.transient(event))
    }

    /// External pill only: menu bar icons reach under it (set by the app delegate from ExternalMenuBar). While idle it
    /// then fades out and lets the pointer through, so those icons stay visible and clickable (0.8.1, user request:
    /// it stays in the bar and must not hide icons). Activities, pop-ups and ⌥⌘N still bring it back.
    var pillCrowded = false { didSet { if pillCrowded != oldValue { applyYield() } } }
    var yieldsToIcons: Bool { geometry.isFloating && pillCrowded && presentation == .idle }

    private func applyYield() {
        let alpha: CGFloat = yieldsToIcons ? 0 : 1
        guard panel.alphaValue != alpha else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : 0.2
            panel.animator().alphaValue = alpha
        }
        updateMouseHandling()
    }

    func send(_ input: IslandInput) {
        defer { if geometry.isFloating { applyYield() } }
        if yieldsToIcons {
            switch input {
            case .pointerMoved, .click, .scroll, .fileDragApproached: return   // the icons underneath get these
            default: break
            }
        }
        if tourHold {
            switch input {
            case .escape: onTourEscape?(); return
            case .pointerMoved, .click, .scroll, .backgroundTapped, .transientHover, .fileDragApproached: return
            default: break
            }
        }
        if dropInterface != nil {
            switch input {
            case .click(let point):
                guard !isOnIsland(point) else { return }
                dismissDropInterface()
            case .scroll, .fileDragApproached:
                return
            default: break
            }
        }
        if isMeasuringAnimation {
            switch input {
            case .pointerMoved, .click, .fileDragApproached, .scroll: return
            default: break
            }
        }
        if machine.isFullScreen, case .pointerMoved = input { return }
        // Escape on a stuck-app alert is a dismissal: don't bring it back for that process (Codex review r1 #3).
        if input == .escape, case let .systemAlert(alert)? = machine.currentTransient { hub.acknowledgeAlert(alert) }
        var next = storedMachine
        let effects = next.send(input)
        let changesAppearance = visuallyChanged(from: storedMachine, to: next)
        if case let .pointerMoved(point, _, _) = input, !changesAppearance {
            storedMachine = next
            effects.forEach(apply)
            updateMouseHandling(at: point)
            if storedMachine.canPresentCaptureStart { hub.deliverPendingCapture() }
            return
        }
        let transientBefore = storedMachine.currentTransient
        defer { announcePresented(machine.currentTransient, previously: transientBefore) }
        let before = storedMachine.presentation
        let lastTabBefore = storedMachine.lastTab
        if next.presentation != before {
            let beforeSpec = spec
            // While the shape animates, hit-test against the SMALLER of the old and new shapes: the visible
            // island always contains it, so a click is never caught outside what's drawn (Codex r2 #1).
            let afterSpec = IslandLayout.spec(for: next.presentation, geometry: geometry, compactStyle: next.compactStyle,
                                               dropTileCount: next.dropTileCount)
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
            motion = Self.motion(from: before, to: next.presentation, swiping: swiping, reduceMotion: reduceMotion, feel: hub.settings.motionFeel)
        }
        // Motion is scoped to visible changes. A pointer update still records
        // dwell and velocity state without starting a SwiftUI transaction.
        if changesAppearance {
            withAnimation(motion.horizontal) { machine = next }
        } else {
            storedMachine = next
        }
        effects.forEach(apply)
        if before != presentation {
            updateKeyboardAccess()
            updateSharingType()
            hub.updateAppVolumeVisibility()
            hub.updateCameraVisibility()
            if case .expanded(_, .now) = presentation { hub.refreshQuickControlsSoon() }
            if presentation.isExpanded, !before.isExpanded { hub.wallpaper.refresh() }
            if case .expanded(_, .clipboard) = presentation {} else {
                clipboardSearchPanel?.close()
                clipboardSearchPanel = nil
                clipboardSearchTarget = nil
            }
        }
        if case .expanded(_, .shelf) = presentation,
           before != .expanded(.hover, .shelf), before != .expanded(.pinned, .shelf) {
            hub.shelf.refreshMissingInBackground()
        }
        // A tab button or a two-finger swipe: the card takes the new tab's height either way. Swipes used to keep
        // the old tab's height, cutting off Now after Clipboard until something else resized it (friend's report).
        if case .selectTab = input { updateExpandedHeight() } else if machine.lastTab != lastTabBefore { updateExpandedHeight() }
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
                    guard let self else { return }
                    self.timers[id] = nil
                    // A stuck-app alert left to time out twice stops coming back for that process (design review #5).
                    if id == .transientExpire, case let .systemAlert(.stuckApp(app, _))? = self.machine.currentTransient {
                        self.hub.systemAlerts.expiredUntouched(pid: app.pid)
                    }
                    self.send(.timerFired(id))
                }
            }
            timers[id] = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        case let .cancel(id):
            timers[id]?.cancel()
            timers[id] = nil
        case let .haptic(kind):
            if hub.settings.haptics { NSHapticFeedbackManager.defaultPerformer.perform(kind == .alignment ? .alignment : .levelChange,
                                                             performanceTime: .now) }
        }
    }

    /// True only inside the drawn silhouette (rounded corners and ears included, transparent corners excluded),
    /// so a click 1 pt beside the island still reaches whatever is underneath (Codex review M1 #1).
    private var pointerOverIsland: Bool { isOnIsland(NSEvent.mouseLocation) }

    @ObservationIgnored private var hitPath: (spec: IslandShapeSpec, path: Path)?
    @ObservationIgnored private var transitionHitSpec: IslandShapeSpec?
    @ObservationIgnored private var transitionHitUntil: TimeInterval = 0
    @ObservationIgnored private var hitExpiry: DispatchWorkItem?

    func isOnIsland(_ p: CGPoint) -> Bool {
        guard !machine.isFullScreen else { return false }
        // Passive pop-ups (volume, charging…) never take clicks: they pass through to what's below (review #4).
        if dropInterface != nil { return contains(p, in: spec) }
        if case let .transient(kind) = presentation, !kind.acceptsClicks && !(kind == .volume && hub.settings.perAppVolumeEnabled) { return false }
        let s = (ProcessInfo.processInfo.systemUptime < transitionHitUntil ? transitionHitSpec : nil) ?? spec
        return contains(p, in: s)
    }

    private func contains(_ p: CGPoint, in s: IslandShapeSpec) -> Bool {
        guard s.frame.insetBy(dx: -s.earRadius - 1, dy: -1).contains(p) else { return false }
        let top = geometry.notchRect.maxY
        // Silhouette in top-down coordinates, exactly as IslandRootView draws it.
        let rect = CGRect(x: s.frame.minX - s.earRadius, y: 0, width: s.frame.width + 2 * s.earRadius, height: s.frame.height)
        if hitPath?.spec != s {
            let path = IslandSilhouette(bottomRadius: s.bottomRadius, earRadius: s.earRadius,
                                        minBodyWidth: geometry.notchRect.width, minHeight: geometry.notchRect.height,
                                        isFloating: geometry.isFloating).path(in: rect)
            hitPath = (s, path)
        }
        return hitPath?.path.contains(CGPoint(x: p.x, y: top - p.y)) ?? false
    }

    /// Clicks pass through everywhere except the island itself.
    func updateMouseHandling(at point: CGPoint? = nil) {
        let ignore = isMeasuringAnimation || shelfDropArmed || yieldsToIcons || !isOnIsland(point ?? NSEvent.mouseLocation)
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }

    static func motion(from: IslandPresentation, to: IslandPresentation, swiping: Bool, reduceMotion: Bool,
                       feel: MotionFeel = .natural) -> Motion {
        // 0.10.0: every spring here goes through the chosen feel (Natural leaves them as they were).
        func spring(_ response: Double, _ damping: Double) -> Animation {
            let t = feel.tune(response: response, damping: damping)
            return .spring(response: t.response, dampingFraction: t.damping)
        }
        if reduceMotion {
            let e = Animation.easeOut(duration: 0.18)
            return Motion(horizontal: e, vertical: e, veil: e)
        }
        if swiping {
            let s = Animation.interactiveSpring(response: 0.15, dampingFraction: 0.86)
            return Motion(horizontal: s, vertical: s, veil: .easeOut(duration: 0.2))
        }
        if to == .transient(.privacy) || (from == .transient(.privacy) && (to == .idle || to == .compact)) {
            let settled = spring(0.34, 0.96)
            return Motion(horizontal: settled, vertical: settled, veil: settled)
        }
        // The action grid blooms like the open island: width leads, height follows with a little flex.
        if to == .dropTarget && from != .dropTarget {
            return Motion(horizontal: spring(0.32, 0.78),
                          vertical: spring(0.36, 0.74),
                          veil: spring(0.32, 0.9))
        }
        if to == .transient(.bluetooth) && !from.isExpanded {
            // The shallow shell, its edges and the veil should settle together.
            let inMotion = spring(0.33, 0.91)
            return Motion(horizontal: inMotion, vertical: inMotion, veil: inMotion)
        }
        // The ⌘C check is a small sideways bloom like the AirPods one: quick out, soft back.
        if to == .transient(.copied) && !from.isExpanded {
            let out = spring(0.36, 0.74)
            return Motion(horizontal: out, vertical: out, veil: out)
        }
        if from == .transient(.copied) && !to.isExpanded {
            let back = spring(0.42, 0.88)
            return Motion(horizontal: back, vertical: back, veil: .easeOut(duration: 0.25))
        }
        if from == .transient(.bluetooth) && (to == .idle || to == .compact) {
            let outMotion = spring(0.36, 0.94)
            return Motion(horizontal: outMotion, vertical: outMotion, veil: outMotion)
        }
        switch (from.isExpanded, to.isExpanded) {
        case (false, true):   // springs out of the notch, overshooting a little; height lags width slightly
            return Motion(horizontal: spring(0.33, 0.76),
                          vertical: spring(0.38, 0.72),
                          veil: spring(0.33, 0.9))
        case (true, false) where to == .compact:   // tucks back into the wings with a visible squish
            return Motion(horizontal: spring(0.38, 0.72),
                          vertical: spring(0.38, 0.72),
                          veil: .easeOut(duration: 0.3))
        case (true, false):   // tucks into the bare notch: sides pull in first, no rebound (it would hide behind the bezel)
            return Motion(horizontal: spring(0.28, 0.88),
                          vertical: spring(0.34, 0.84),
                          veil: .easeOut(duration: 0.3))
        default:              // anticipation, compact changes, tabs
            let s = spring(0.25, 0.85)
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
                if event.type == .leftMouseDown, !self.machine.isFullScreen, self.dropInterface == nil {
                    self.shelfDropSuppressed = false
                    self.fileDragWatcher?.begin()
                }
                self.send(.pointerMoved(NSEvent.mouseLocation, time: uptime(), buttonsDown: true))
                // Clicks that went *through* a passive pop-up belong to the app underneath (Codex review M2 #7).
                if self.dropInterface == nil, case let .transient(kind) = self.presentation, !kind.acceptsClicks { return }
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
                if self.dropInterface != nil {
                    if !onIsland, e.window !== self.panel, e.type == .leftMouseDown { self.dismissDropInterface() }
                    return
                }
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
                    if self.acceptsShelfShortcut, e.window === self.panel, !self.panel.isKeyWindow {
                        self.panel.makeKey()
                    }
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
                return self.routeScroll(dx: e.scrollingDeltaX * sign, dy: e.scrollingDeltaY * sign, phase: phase,
                                        location: e.locationInWindow, onIsland: e.window === self.panel && self.pointerOverIsland)
            }
            return consumed ? nil : e
        })
        // Escape cancels the native drop or closes an expanded island under the pointer.
        let escape: @MainActor (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == kVK_Escape, let self, self.dropInterface == nil else { return }
            if self.shelfDropArmed || self.presentation == .dropTarget || self.dropIntakeID != nil {
                self.cancelDrop(abandonIntake: true)
            } else if self.pointerOverIsland,
                      self.presentation.isExpanded || self.machine.currentTransient?.kind.acceptsClicks == true {
                self.send(.escape)   // also an interactive pop-up the pointer is resting on (Codex review r1 #3)
            }
        }
        add(NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { event in MainActor.assumeIsolated { escape(event) } })
        add(NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                if self?.handleShelfKey(event) == true { return true }
                if let self, event.window === self.panel || self.panel.isKeyWindow,
                   self.handleDropKey(event) { return true }
                escape(event)
                return false
            }
            return consumed ? nil : event
        })
    }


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
    /// Asking every app for its menu bar icons wakes them all, so the blind re-scan backs off while nothing moves.
    @ObservationIgnored private var periodicScanInterval: TimeInterval = IslandController.minPeriodicScanInterval
    static let minPeriodicScanInterval: TimeInterval = 10
    static let maxPeriodicScanInterval: TimeInterval = 60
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
        dismissDropInterface()
        panel.orderOut(nil)
        cancelDrop(abandonIntake: true)
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        pendingRefresh?.cancel()
        cancelMenuBarScan()
        settleRescans.forEach { $0.cancel() }
        hitExpiry?.cancel()
        sticky?.invalidate()
        sticky = nil
        tray.detach()   // the hub (and its timers) keeps running
        panel.contentView = nil
    }

    func setFullScreen(_ full: Bool) {
        guard full != machine.isFullScreen else { return }
        if full {
            cancelMenuBarScan()
            stopLaunchPulse()
            dismissDropInterface()
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            cancelDrop(abandonIntake: true)
            pressed = false
            scrollGesture = .released
        }
        send(.fullScreenChanged(full))
        updateKeyboardAccess()
        transitionHitSpec = nil
        if !full {
            panel.orderFrontRegardless()
            hub.deliverPendingCapture()
            updateMouseHandling()
            refreshMenuBarLayout()   // scans were paused while hidden
        }
    }

    /// Right-side occupancy from a complete scan or the measured system overflow boundary.
    @ObservationIgnored private var measuredRightMinX: CGFloat??
    /// Right edge of the frontmost app's menus (nil = unreadable → treated as touching the notch).
    @ObservationIgnored private var measuredLeftMaxX: CGFloat?
    @ObservationIgnored private var scanDiagnostics = "not yet scanned"

    var diagnosticSummary: String {
        "presentation=\(presentation), expandedHeight=\(machine.expandedHeight), lastTab=\(machine.lastTab), contentHeights=\(contentHeights.map { "\($0.key.rawValue):\(Int($0.value))" }.sorted()), transient=\(String(describing: machine.currentTransient?.kind)), layout=\(machine.compactStyle), override=\(String(describing: compactOverride)), activity=\(String(describing: hub.primary?.kind)), event=\(eventSourceDiagnostic), \(scanDiagnostics)"
    }

    /// Compact layout for what's actually showing. Now Playing gets the iPhone layout — cover on the
    /// left, waveform on the right — in two equal wings that may be as narrow as 28 pt (the waveform is
    /// 15 pt wide), so it still fits beside the « button on a crowded menu bar (user request).
    /// Everything else uses the general rules (≥ 36 pt wings, or one ≥ 56 pt wing; the chin only when neither side has room).
    private func measuredStyle() -> CompactStyle {
        if wantsIdleWings { return idleWingStyle() }
        let kind = hub.primary?.kind
        let dots = Self.dotCount(hub.compactPrivacyUsage)
        if geometry.isFloating {
            return kind == nil && dots > 0
                ? IslandLayout.privacyCompactStyle(leftRoom: 50, rightRoom: 50, dotCount: dots)
                : .wings(leading: 50, trailing: 50)
        }
        // Nothing measured yet, or no Accessibility: modest wings, never the chin (it hangs over window tabs).
        let right = measuredRightMinX ?? .some(MenuBarLayout.uncertainRightBoundary(readable: [], geometry: geometry))
        let g = geometry
        let leftMaxX = measuredLeftMaxX ?? g.notchRect.minX
        let accessory = dots > 0
        if kind == nil, accessory {
            return IslandLayout.privacyCompactStyle(leftRoom: g.notchRect.minX - leftMaxX - 12,
                                                     rightRoom: right.map { $0 - g.notchRect.maxX - 12 } ?? 44,
                                                     dotCount: dots)
        }
        if kind == .timer, accessory {
            return MenuBarLayout.timerWithPrivacyStyle(leftRoom: g.notchRect.minX - leftMaxX - 12,
                                                        rightRoom: right.map { $0 - g.notchRect.maxX - 12 } ?? 44,
                                                        dotCount: dots)
        }
        if kind == .nowPlaying {
            // The iPhone layout: cover on the left, waveform on the right, in two equal wings. With privacy dots
            // the right wing holds the small waveform (14.5 pt), 3 pt, the dots (6 pt each, 3 pt apart) and
            // ~2 pt either side.
            let dots = CGFloat(Self.dotCount(hub.compactPrivacyUsage))
            let needed: CGFloat = dots == 0 ? 28 : max(28, 14.5 + 3 + dots * 6 + (dots - 1) * 3 + 4)
            let leftRoom = g.notchRect.minX - leftMaxX - 12
            let rightRoom = right.map { $0 - g.notchRect.maxX - 12 } ?? 44
            let w = min(44, leftRoom, rightRoom)
            if w >= needed { return .wings(leading: w, trailing: w) }
            if let narrow = MenuBarLayout.narrowWings(geometry: g, leftMaxX: leftMaxX, rightMinX: right,
                                                      minimum: max(needed - 9, MenuBarLayout.narrowestWing(for: kind, hasAccessory: accessory)),
                                                      maximum: max(28, needed)) {
                return narrow
            }
        }
        // Split across both sides when it fits, even narrowly; one side only when the other is full; below the
        // menu bar (it covers window tabs and toolbars) only when both are (user request).
        let measured = effectiveStyle(g.compactStyle(leftMaxX: leftMaxX, rightMinX: right))
        let narrow = MenuBarLayout.narrowWings(geometry: g, leftMaxX: leftMaxX, rightMinX: right,
                                               minimum: MenuBarLayout.narrowestWing(for: kind, hasAccessory: accessory))
        return MenuBarLayout.preferSplit(measured: measured, narrow: narrow)
    }

    private func applyMeasuredStyle() {
        guard compactOverride == nil else { return }
        let style = measuredStyle()
        if style != machine.compactStyle { send(.compactStyleChanged(style)) }
        // A new measurement can make the idle wings fit, or stop fitting.
        if lastWantsIdleWings { updateLiveness() }
    }

    @ObservationIgnored private var leftReadToken = 0

    private func remeasureLeftSide() {
        guard !machine.isFullScreen, compactOverride == nil, measuredRightMinX != nil else { return }
        let g = geometry
        // Only the newest read may land: a slow read for the previous app arriving after a quick second switch
        // used to widen the wing over the new app's menus (Codex bug scan #4).
        leftReadToken += 1
        let token = leftReadToken
        let generation = scanGeneration
        Task { [scanner, weak self] in
            let left = await Task.detached(priority: .userInitiated) { scanner.frontmostMenusMaxX(geometry: g) }.value
            await MainActor.run {
                guard let self, token == self.leftReadToken,
                      generation == self.scanGeneration || generation + 1 == self.scanGeneration,
                      g == self.geometry, !self.machine.isFullScreen, self.compactOverride == nil else { return }
                self.measuredLeftMaxX = left
                self.applyMeasuredStyle()
            }
        }
    }

    private func cancelMenuBarScan() {
        scanGeneration += 1
        periodicScan?.cancel()
        periodicScan = nil
        scanTask?.cancel()
        scanTask = nil
    }

    /// Wing clearance from the real menu bar (needs Accessibility; otherwise the chin).
    private func refreshMenuBarLayout() {
        if let forced = compactOverride {
            cancelMenuBarScan()
            if machine.compactStyle != forced { send(.compactStyleChanged(forced)) }
            return
        }
        // Full-screen panels resume scanning when shown again.
        guard !geometry.isFloating, !machine.isFullScreen else { return }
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
                if let overflow = MenuBarLayout.overflowBoundary(snapshot.items, geometry: g), snapshot.unreadableFrameCount == 0 {
                    return .some(overflow)
                }
                // Partly readable: what was read, with a capped wing for what wasn't (not the chin; user request).
                return .some(MenuBarLayout.uncertainRightBoundary(readable: snapshot.items, geometry: g))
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
                // Blind re-scans slow down while the menu bar stays the same: 10 s, 20 s, 40 s, then once a minute.
                // Any change, and every app launch, quit, switch or capture indicator, scans again at once.
                let unchanged = self.measuredRightMinX == right && self.measuredLeftMaxX == left
                self.periodicScanInterval = unchanged ? min(self.periodicScanInterval * 2, Self.maxPeriodicScanInterval)
                                                      : Self.minPeriodicScanInterval
                // nil (no Accessibility) → modest wings from measuredStyle, not the chin.
                self.measuredRightMinX = right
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
            DispatchQueue.main.asyncAfter(deadline: .now() + periodicScanInterval, execute: item)
        }
    }

    /// Where the meeting in the island comes from, without its details: sample, calendar or none.
    private var eventSourceDiagnostic: String {
        guard case let .upcomingEvent(event)? = hub.center.activities[.upcomingEvent] else { return "none" }
        return event.id == "sample-event" ? "sample" : "calendar(starts in \(Int(event.start.timeIntervalSinceNow / 60))m)"
    }

    // MARK: Debug actions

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


/// The island's own right-click menu. Rebuilt as it opens so the Profile list is current.
@MainActor final class IslandContextMenu: NSObject, NSMenuDelegate {
    static let shared = IslandContextMenu()
    let menu = NSMenu()
    weak var hub: ActivityHub?

    private override init() {
        super.init()
        menu.delegate = self
        menuNeedsUpdate(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let hub, let profiles = ProfileMenu.make(hub: hub) {
            let item = NSMenuItem(title: "Profile", action: nil, keyEquivalent: "")
            item.submenu = profiles
            menu.addItem(item)
            menu.addItem(.separator())
        }
        for (title, action) in [("Settings…", #selector(openSettings)), ("Take the Tour…", #selector(openTour))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit NotchIsland", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
    }

    @objc private func openSettings() { NotificationCenter.default.post(name: .notchIslandOpenSettings, object: nil) }
    @objc private func openTour() { NotificationCenter.default.post(name: .notchIslandStartTour, object: nil) }
}

/// 0.10.0: Default plus each profile, the one that's on checked. Nil when there are no profiles yet.
@MainActor final class ProfileMenu: NSObject {
    private static let target = ProfileMenu()
    private weak var hub: ActivityHub?

    static func make(hub: ActivityHub) -> NSMenu? {
        let settings = hub.settings
        guard !settings.profiles.isEmpty else { return nil }
        target.hub = hub
        let menu = NSMenu()
        let entries: [(UUID?, String)] = [(nil, "Default")] + settings.profiles.map { ($0.id, $0.name) }
        for (id, name) in entries {
            let item = NSMenuItem(title: name, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = target
            item.representedObject = id?.uuidString
            item.state = settings.activeProfileID == id ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func choose(_ item: NSMenuItem) {
        hub?.switchProfile(to: (item.representedObject as? String).flatMap(UUID.init(uuidString:)))
    }
}
