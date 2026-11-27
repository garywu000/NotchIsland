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

    static let size = CGSize(width: 760, height: 300)   // room for the menu bar blur beside an expanded card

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

    var presentation: IslandPresentation { machine.presentation }
    private(set) var motion = Motion()

    /// Menu bar blur beside the island: fully when expanded, a little while it notices the pointer or is pressed.
    var veilIntensity: CGFloat {
        switch presentation {
        case .expanded: 1
        case .anticipation: 0.45
        default: pressed ? 0.3 : 0
        }
    }
    /// How far the blur reaches beyond the island; animated outward with the expand (a "push" wave).
    var veilReach: CGFloat {
        switch presentation {
        case .expanded: 120
        case .anticipation: 50
        default: pressed ? 40 : 0
        }
    }
    var isPinned: Bool { if case .expanded(.pinned, _) = presentation { true } else { false } }

    /// The shape to draw: the machine's target spec, or the anticipation size during the launch breath.
    var spec: IslandShapeSpec {
        if launchPulse, presentation == .idle {
            return IslandLayout.spec(for: .anticipation(compactUnderneath: false), geometry: geometry,
                                     compactStyle: machine.compactStyle)
        }
        return machine.currentSpec
    }

    init(geometry: NotchGeometry) {
        self.geometry = geometry
        self.machine = IslandStateMachine(geometry: geometry)
        self.panel = IslandPanel(geometry: geometry)
        let host = NSHostingView(rootView: IslandRootView(controller: self))
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()
        if UserDefaults.standard.object(forKey: "StickyIsland") as? Bool ?? true {
            sticky = StickySpace()
            sticky?.attach(panel)
        }
        installMonitors()
        installObservers()
        refreshFullScreen()
        refreshMenuBarLayout()
        playLaunchPulse()
    }

    // MARK: Input → state machine → effects

    func send(_ input: IslandInput) {
        let before = machine.presentation
        var next = machine
        let effects = next.send(input)
        let swiping = next.stretch != machine.stretch
        motion = Self.motion(from: before, to: next.presentation, swiping: swiping, reduceMotion: reduceMotion)
        withAnimation(motion.horizontal) { machine = next }
        effects.forEach(apply)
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

    private var pointerOverIsland: Bool { spec.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) }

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
        if let m = NSEvent.addGlobalMonitorForEvents(matching: moveTypes, handler: { _ in
            MainActor.assumeIsolated { moved() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: moveTypes, handler: { e in
            MainActor.assumeIsolated { moved() }
            return e
        }) { monitors.append(m) }
        // Clicks in other apps: never consumed (they pass through), but they close an open island.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.send(.click(NSEvent.mouseLocation)) }
        }) { monitors.append(m) }
        // Clicks on our panel. On a collapsed island: mouse-down squeezes it, mouse-up opens it (tap feel).
        // On an expanded island the views handle clicks.
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return }
                let onIsland = self.pointerOverIsland
                if self.presentation.isExpanded && onIsland { return }
                if e.type == .leftMouseDown {
                    if onIsland {
                        withAnimation(.spring(response: 0.2, dampingFraction: 0.8)) { self.pressed = true }
                    } else {
                        self.send(.click(NSEvent.mouseLocation))
                    }
                } else if self.pressed {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { self.pressed = false }
                    if onIsland { self.send(.click(NSEvent.mouseLocation)) }
                }
            }
            return e
        }) { monitors.append(m) }
        // Two-finger trackpad swipes over the island. Wheel mice and momentum are ignored (design review #8).
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel], handler: { [weak self] e in
            guard e.hasPreciseScrollingDeltas, e.momentumPhase.isEmpty, let phase = IslandCore.ScrollPhase(e.phase) else { return e }
            // Normalise so dy > 0 means fingers moving down, dx > 0 fingers moving right, whatever the scroll setting.
            let sign: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1
            MainActor.assumeIsolated {
                self?.send(.scroll(dx: e.scrollingDeltaX * sign, dy: e.scrollingDeltaY * sign, phase: phase))
            }
            return nil
        }) { monitors.append(m) }
        // Esc closes the island only while the pointer is over it (needs Accessibility; never consumed).
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown], handler: { [weak self] e in
            guard e.keyCode == 53 else { return }
            MainActor.assumeIsolated {
                guard let self, self.presentation.isExpanded, self.pointerOverIsland else { return }
                self.send(.escape)
            }
        }) { monitors.append(m) }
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
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        })
    }

    @ObservationIgnored private var pendingRefresh: DispatchWorkItem?

    private func scheduleEnvironmentRefresh() {
        pendingRefresh?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.refreshFullScreen(); self?.refreshMenuBarLayout() }
        }
        pendingRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
    }

    private func screensChanged() {
        guard let g = NotchGeometry.builtIn else { panel.orderOut(nil); return }
        geometry = g
        var fresh = IslandStateMachine(geometry: g)
        _ = fresh.send(.compactStyleChanged(machine.compactStyle))
        _ = fresh.send(.activityChanged(isLive: machine.hasLiveActivity))
        machine = fresh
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
        let size = geometry.screenFrame.size
        let full = list.contains { w in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return b["Width"] == size.width && b["Height"] == size.height
        }
        if full != machine.isFullScreen { send(.fullScreenChanged(full)) }
    }

    /// Wing clearance from the real menu bar (needs Accessibility; otherwise default wings).
    private func refreshMenuBarLayout() {
        if let forced = compactOverride {
            if machine.compactStyle != forced { send(.compactStyleChanged(forced)) }
            return
        }
        let g = geometry
        Task { [scanner, weak self] in
            let snapshot = await scanner.scan(geometry: g)
            let style = snapshot.map {
                // padding 12 = ear radius (8) + 4 pt breathing room, so the ears never touch an icon (visual QA #8)
                g.compactStyle(leftMaxX: $0.appMenusMaxX, rightMinX: MenuBarLayout.rightOccupancy($0.items, geometry: g), padding: 12)
            } ?? .chin   // can't see the menu bar without Accessibility: never risk covering icons
            await MainActor.run {
                guard let self, self.compactOverride == nil, style != self.machine.compactStyle else { return }
                self.send(.compactStyleChanged(style))
            }
        }
    }

    // MARK: Debug actions

    func setDemoActivity(_ live: Bool) { send(.activityChanged(isLive: live)) }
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
