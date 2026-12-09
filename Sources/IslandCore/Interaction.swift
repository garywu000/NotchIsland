import CoreGraphics
import Foundation

public struct InteractionConfig: Sendable, Equatable {
    public var hoverOpenDwell: TimeInterval = 0.300
    public var anticipationDelay: TimeInterval = 0.100
    public var settleSpeed: Double = 180
    public var settleCheckDelay: TimeInterval = 0.050
    public var exitMargin: CGFloat = 22
    public var exitGrace: TimeInterval = 0.240
    public var swipeCommitDistance: CGFloat = 40
    public var swipeMaxStretch: CGFloat = 24
    public var tabSwipeDistance: CGFloat = 40
    public var simpleLayout = false
    public var hiddenStandardTabs: Set<String> = []
    public var tabOrder: [String] = []
    public var axisLockDistance: CGFloat = 8
    public var axisLockRatio: CGFloat = 1.5

    public init() {}
}

public enum ScrollPhase: Sendable, Equatable { case began, changed, ended, cancelled }
public enum TimerID: Hashable, Sendable { case settle, anticipation, dwellOpen, exitGrace, transientExpire }
public enum HapticKind: Sendable, Equatable { case alignment, levelChange }

public extension TransientKind {
    static func duration(for kind: TransientKind) -> TimeInterval {
        switch kind {
        case .volume, .brightness: 1.5
        case .charging: 2.5
        case .lowBattery: 4
        case .bluetooth: 3
        case .inputSource, .capsLock, .spaceSwitch: 1.2
        case .copied: 1.0
        case .systemAlert: 8
        case .timerFinished: 6
        case .screenshot: 6
        case .meeting: 10
        case .activity: 4
        case .privacy: 3
        case .notification: 6
        }
    }
}

public extension TransientEvent {
    /// How long this pop-up stays: its kind's time, except a ringing call, which stays about as long as it rings.
    var duration: TimeInterval {
        if case let .appNotification(note) = self, note.isCall { return 30 }
        return TransientKind.duration(for: kind)
    }
}

public enum IslandInput: Sendable, Equatable {
    case pointerMoved(CGPoint, time: TimeInterval, buttonsDown: Bool)
    case click(CGPoint)
    case togglePinned
    case backgroundTapped
    case collapseTapped
    case escape
    case scroll(dx: CGFloat, dy: CGFloat, phase: ScrollPhase)
    case selectTab(ExpandedTab)
    case timerFired(TimerID)
    case activityChanged(isLive: Bool)
    case transient(TransientEvent)
    case transientHover(Bool)
    /// Alert settings changed: alerts waiting in the queue may no longer apply (the visible one stays).
    case discardQueuedSystemAlerts
    /// The user dismissed a stuck-app alert: queued repeats for that process go too.
    case discardQueuedStuckAlerts(pid: Int32)
    case bluetoothBatteryUpdated(name: String, symbol: String, percent: Int)
    case fullScreenChanged(Bool)
    case compactStyleChanged(CompactStyle)
    case fileDragApproached
    case fileDragExited
    case filesDropped
    case preferencesChanged(InteractionConfig, disabledPopups: Set<String>)
}

public typealias IslandEvent = IslandInput

public enum IslandEffect: Sendable, Equatable {
    case schedule(TimerID, after: TimeInterval)
    case cancel(TimerID)
    case haptic(HapticKind)
}

public struct IslandStateMachine: Sendable {
    public private(set) var presentation: IslandPresentation = .idle
    public private(set) var stretch: CGFloat = 0
    public private(set) var hasLiveActivity = false
    public private(set) var currentTransient: TransientEvent?
    public private(set) var isFullScreen = false
    public private(set) var compactStyle: CompactStyle = .wings(leading: 67.5, trailing: 67.5)
    public var lastTab: ExpandedTab = .now
    public var notesStayOpen = true
    /// Height of the expanded card; set by the app from its content (M2).
    public var expandedHeight: CGFloat = 170
    public var dropTileCount = 1

    private let geometry: NotchGeometry
    private var config: InteractionConfig
    /// Read-only, for the app's own swipe routing (it locks direction the same way the island does).
    public var interactionConfig: InteractionConfig { config }
    public var standardTabs: [ExpandedTab] {
        TabOrder.ordered(geometry.tabs.filter { $0 == .now || !config.hiddenStandardTabs.contains($0.rawValue) },
                         by: config.tabOrder)
    }
    private var disabledPopups: Set<String> = []
    private var runningTimers: Set<TimerID> = []
    private var dragPrevious: IslandPresentation?
    private var pendingSystemAlerts: [TransientEvent] = []
    private var transientHovered = false
    private var pendingBluetooth: TransientEvent?
    private var pointer: PointerSample?
    private var gesture: Gesture?

    private struct PointerSample: Sendable {
        let point: CGPoint
        let time: TimeInterval
        let buttonsDown: Bool
    }

    private enum Axis: Sendable { case horizontal, vertical }

    private struct Gesture: Sendable {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var axis: Axis?
        var committed = false
    }

    public init(geometry: NotchGeometry, config: InteractionConfig = .init()) {
        self.geometry = geometry
        self.config = config
    }

    public var currentSpec: IslandShapeSpec {
        IslandLayout.spec(for: presentation, geometry: geometry, compactStyle: compactStyle, stretch: stretch,
                          expandedHeight: expandedHeight, dropTileCount: dropTileCount)
    }

    /// Capture starts wait for a usable surface and their turn behind higher-priority notices.
    public var canPresentCaptureStart: Bool {
        guard !isFullScreen, presentation != .dropTarget, !disabledPopups.contains(TransientKind.privacy.rawValue) else { return false }
        guard let currentTransient else { return true }
        // A hovered pop-up of the same tier won't give way, so the capture start would be lost (Codex review r1 #4).
        if transientHovered && currentTransient.kind.tier == TransientKind.privacy.tier { return false }
        return currentTransient.kind != .privacy && currentTransient.kind.tier <= TransientKind.privacy.tier
    }

    private var rest: IslandPresentation {
        hasLiveActivity && !isFullScreen ? .compact : .idle
    }

    private var isExpanded: Bool {
        if case .expanded = presentation { return true }
        return false
    }

    public mutating func send(_ input: IslandInput) -> [IslandEffect] {
        if case let .preferencesChanged(next, disabled) = input {
            var effects: [IslandEffect] = []
            if next != config {
                let switchingToSimple = next.simpleLayout && !config.simpleLayout
                let tabsChanged = config.hiddenStandardTabs != next.hiddenStandardTabs
                config = next
                if switchingToSimple { resetTabSelection(keeping: [.now]) }
                else if tabsChanged { resetTabSelection(keeping: standardTabs) }
                effects += cancel(.settle) + cancel(.anticipation) + cancel(.dwellOpen)
                if case .anticipation = presentation { presentation = rest }
            }
            disabledPopups = disabled
            if let pendingBluetooth, disabled.contains(pendingBluetooth.kind.rawValue) { self.pendingBluetooth = nil }
            if disabled.contains(TransientKind.systemAlert.rawValue) { pendingSystemAlerts.removeAll() }
            if let currentTransient, disabled.contains(currentTransient.kind.rawValue) {
                effects += cancel(.transientExpire)
                effects += endTransient()
            }
            return effects
        }
        if case let .fullScreenChanged(full) = input {
            guard full != isFullScreen else { return [] }
            pendingSystemAlerts.removeAll()
            isFullScreen = full
            dropTileCount = 1
            dragPrevious = nil
            gesture = nil
            pointer = nil
            return close()
        }
        if isFullScreen {
            switch input {
            case .activityChanged(let live): hasLiveActivity = live
            case .compactStyleChanged(let style): compactStyle = style
            default: break
            }
            return []
        }
        if presentation == .dropTarget {
            switch input {
            case .fileDragExited, .escape:
                dropTileCount = 1
                presentation = dragPrevious ?? rest
                if !isExpanded { presentation = rest }
                dragPrevious = nil
                if case .expanded(.hover, _) = presentation, let pointer {
                    return movePointer(to: pointer.point, time: pointer.time, buttonsDown: pointer.buttonsDown)
                }
                return []
            case let .pointerMoved(point, time, buttonsDown):
                pointer = PointerSample(point: point, time: time, buttonsDown: buttonsDown)
            case .filesDropped:
                dropTileCount = 1
                dragPrevious = nil
                lastTab = .shelf
                return open(.pinned)
            case .activityChanged(let live):
                hasLiveActivity = live
            case .compactStyleChanged(let style):
                compactStyle = style
            default: break
            }
            return []
        }
        switch input {
        case .fileDragApproached:
            dragPrevious = isExpanded ? presentation : nil
            pendingSystemAlerts.removeAll()
            transientHovered = false
            presentation = .dropTarget
            currentTransient = nil
            pendingBluetooth = nil
            gesture = nil
            stretch = 0
            return cancelAll()
        case .fileDragExited, .filesDropped, .preferencesChanged:
            return []
        case let .pointerMoved(point, time, buttonsDown):
            return movePointer(to: point, time: time, buttonsDown: buttonsDown)
        case let .click(point):
            if presentation == .expanded(.pinned, .notes), notesStayOpen, !currentSpec.frame.contains(point) { return [] }
            if isExpanded { return close() }
            // A5 (visual QA #9): Timer Done shows an ✕, so a click on it dismisses rather than opens.
            if case .transient(.timerFinished) = presentation, currentSpec.frame.contains(point) { return close() }
            if currentSpec.frame.contains(point) {
                return open(.pinned) + [.haptic(.levelChange)]
            }
        case .backgroundTapped:
            if case let .expanded(.hover, tab) = presentation {
                presentation = .expanded(.pinned, tab)
                return cancel(.exitGrace)
            }
        case .escape where currentTransient?.kind.acceptsClicks == true:
            return cancel(.transientExpire) + endTransient()
        case .collapseTapped, .escape:
            if isExpanded { return close() }
            if case let .transient(kind) = presentation, kind.hasInteractiveControls { return close() }
        case let .scroll(dx, dy, phase):
            return scroll(dx: dx, dy: dy, phase: phase)
        case let .selectTab(tab):
            guard [.mirror, .notes, .audio].contains(tab) || geometry.tabs.contains(tab) else { return [] }
            lastTab = tab
            if case let .expanded(mode, _) = presentation {
                presentation = .expanded(mode, tab)
            }
        case let .timerFired(id):
            return timerFired(id)
        case .discardQueuedSystemAlerts:
            pendingSystemAlerts.removeAll()
            return []
        case let .discardQueuedStuckAlerts(pid):
            pendingSystemAlerts.removeAll {
                if case let .systemAlert(.stuckApp(app, _)) = $0 { return app.pid == pid }
                return false
            }
            return []
        case let .transientHover(hovered):
            guard currentTransient?.kind.acceptsClicks == true, transientHovered != hovered else { return [] }
            transientHovered = hovered
            return hovered ? cancel(.transientExpire) : schedule(.transientExpire, after: 2)
        case let .transient(event):
            guard !disabledPopups.contains(event.kind.rawValue) else { return [] }
            if case let .appNotification(current) = currentTransient, case let .appNotification(incoming) = event {
                guard current.id != incoming.id else { return [] }
                if current.isCall, !incoming.isCall { return [] }
                if incoming.isCall, !current.isCall { transientHovered = false }
                if let grouped = current.grouping(incoming, keepCurrent: transientHovered) {
                    currentTransient = .appNotification(grouped)
                    return transientHovered ? [] : schedule(.transientExpire, after: event.duration)
                }
            }
            if let showing = currentTransient {
                if showing.kind == .systemAlert && event.kind == .systemAlert {
                    enqueueSystemAlert(event)
                    return []
                }
                let priority = event.kind.tier, currentPriority = showing.kind.tier
                if priority < currentPriority || (transientHovered && priority == currentPriority) {
                    if event.kind == .systemAlert { enqueueSystemAlert(event) }
                    if event.kind == .bluetooth { pendingBluetooth = event }
                    return []
                }
                if showing.kind == .systemAlert { enqueueSystemAlert(showing, atHead: true) }
                if showing.kind == .bluetooth && priority > currentPriority { pendingBluetooth = showing }
            }
            if event.kind == .bluetooth { pendingBluetooth = nil }
            var effects: [IslandEffect] = []
            if !isExpanded {
                effects += cancel(.settle)
                effects += cancel(.anticipation)
                effects += cancel(.dwellOpen)
                presentation = .transient(event.kind)
                gesture = nil
                stretch = 0
            }
            currentTransient = event
            if transientHovered && event.kind.acceptsClicks { return effects }
            transientHovered = false
            return effects + schedule(.transientExpire, after: event.duration)
        case let .bluetoothBatteryUpdated(name, symbol, percent):
            guard (0...100).contains(percent) else { return [] }
            let updated = TransientEvent.bluetoothConnected(name: name, symbol: symbol, batteryPercent: percent)
            if case let .bluetoothConnected(currentName, currentSymbol, _) = currentTransient,
               currentName == name, currentSymbol == symbol { currentTransient = updated }
            if case let .bluetoothConnected(pendingName, pendingSymbol, _) = pendingBluetooth,
               pendingName == name, pendingSymbol == symbol { pendingBluetooth = updated }
        case let .activityChanged(isLive):
            hasLiveActivity = isLive
            if presentation == .idle || presentation == .compact {
                presentation = rest
            }
        case .fullScreenChanged:
            break
        case .togglePinned:
            return isExpanded ? close() : open(.pinned)
        case let .compactStyleChanged(style):
            compactStyle = style
        }
        return []
    }

    private mutating func schedule(_ id: TimerID, after delay: TimeInterval) -> [IslandEffect] {
        runningTimers.insert(id)
        return [.schedule(id, after: delay)]
    }

    private mutating func cancel(_ id: TimerID) -> [IslandEffect] {
        guard runningTimers.remove(id) != nil else { return [] }
        return [.cancel(id)]
    }

    private mutating func cancelAll() -> [IslandEffect] {
        var effects: [IslandEffect] = []
        for id: TimerID in [.settle, .anticipation, .dwellOpen, .exitGrace, .transientExpire] {
            effects += cancel(id)
        }
        return effects
    }

    private mutating func enqueueSystemAlert(_ event: TransientEvent, atHead: Bool = false) {
        if pendingSystemAlerts.count == 3 { pendingSystemAlerts.removeFirst() }
        if atHead { pendingSystemAlerts.insert(event, at: 0) }
        else { pendingSystemAlerts.append(event) }
    }

    private mutating func nextSystemAlert() -> [IslandEffect] {
        guard !pendingSystemAlerts.isEmpty else { return [] }
        return send(.transient(pendingSystemAlerts.removeFirst()))
    }

    private mutating func endTransient() -> [IslandEffect] {
        currentTransient = nil
        if case .transient = presentation { presentation = rest }
        if !pendingSystemAlerts.isEmpty { return nextSystemAlert() }
        transientHovered = false
        if let pending = pendingBluetooth {
            pendingBluetooth = nil
            return send(.transient(pending))
        }
        return []
    }

    private mutating func resetTabSelection(keeping tabs: [ExpandedTab]) {
        if geometry.tabs.contains(lastTab), !tabs.contains(lastTab) { lastTab = .now }
        if case let .expanded(mode, tab) = presentation, geometry.tabs.contains(tab), !tabs.contains(tab) {
            presentation = .expanded(mode, .now)
        }
        if case let .expanded(mode, tab)? = dragPrevious, geometry.tabs.contains(tab), !tabs.contains(tab) {
            dragPrevious = .expanded(mode, .now)
        }
    }

    private mutating func close() -> [IslandEffect] {
        gesture = nil
        currentTransient = nil
        transientHovered = false
        pendingBluetooth = nil
        presentation = rest
        if config.simpleLayout || !standardTabs.contains(lastTab) { lastTab = .now }
        stretch = 0
        return cancelAll() + nextSystemAlert()
    }

    private mutating func open(_ mode: OpenMode) -> [IslandEffect] {
        gesture = nil
        currentTransient = nil
        transientHovered = false
        pendingBluetooth = nil
        presentation = .expanded(mode, lastTab)
        stretch = 0
        return cancelAll() + nextSystemAlert()
    }

    private mutating func startDwell() -> [IslandEffect] {
        var effects = cancel(.settle)
        effects += schedule(.anticipation, after: config.anticipationDelay)
        effects += schedule(.dwellOpen, after: config.hoverOpenDwell)
        return effects
    }

    private mutating func movePointer(to point: CGPoint, time: TimeInterval, buttonsDown: Bool) -> [IslandEffect] {
        let previous = pointer
        pointer = PointerSample(point: point, time: time, buttonsDown: buttonsDown)

        switch presentation {
        case .transient, .expanded(.pinned, _):
            return []
        case .expanded(.hover, _):
            let target = IslandLayout.spec(for: presentation, geometry: geometry, compactStyle: compactStyle,
                                           expandedHeight: expandedHeight, dropTileCount: dropTileCount).frame
            if target.insetBy(dx: -config.exitMargin, dy: -config.exitMargin).contains(point) {
                return cancel(.exitGrace)
            }
            // R6 applies whatever the buttons are doing: a drag that ends outside must still close it.
            if !runningTimers.contains(.exitGrace) {
                return schedule(.exitGrace, after: config.exitGrace)
            }
            return []
        default:
            guard !isFullScreen, !buttonsDown, currentSpec.frame.contains(point) else {
                // At rest, desktop mouse moves only need to save the sample for the next entry.
                // Still run close when a dwell, gesture, or queued alert needs handling.
                if presentation == rest, lastTab == .now, runningTimers.isEmpty,
                   gesture == nil, stretch == 0, currentTransient == nil, !transientHovered,
                   pendingBluetooth == nil, pendingSystemAlerts.isEmpty { return [] }
                return close()
            }
            guard !runningTimers.contains(.dwellOpen) else { return [] }
            var speed: Double = 0
            // A clock that went backwards is treated like a first sample.
            if let previous, time >= previous.time {
                let distance = hypot(point.x - previous.point.x, point.y - previous.point.y)
                let elapsed = time - previous.time
                speed = elapsed > 0 ? Double(distance) / elapsed : (distance == 0 ? 0 : .infinity)
            }
            if speed > config.settleSpeed {
                return schedule(.settle, after: config.settleCheckDelay)
            }
            return startDwell()
        }
    }

    private mutating func timerFired(_ id: TimerID) -> [IslandEffect] {
        guard runningTimers.remove(id) != nil else { return [] }
        switch id {
        case .settle:
            if !isExpanded, !isFullScreen, let pointer, !pointer.buttonsDown,
               currentSpec.frame.contains(pointer.point), !runningTimers.contains(.dwellOpen) {
                return startDwell()
            }
        case .anticipation:
            if !isExpanded, !isFullScreen, runningTimers.contains(.dwellOpen) {
                presentation = .anticipation(compactUnderneath: hasLiveActivity && !isFullScreen)
            }
        case .dwellOpen:
            // The layout can change under a resting pointer (a scan moves the wings below the menu bar):
            // only open if the pointer is still on the island.
            if !isExpanded, !isFullScreen, pointer.map({ currentSpec.frame.contains($0.point) }) ?? true { return open(.hover) }
            if !isExpanded, case .anticipation = presentation { presentation = rest }
        case .exitGrace:
            if case .expanded(.hover, _) = presentation { return close() }
        case .transientExpire:
            return endTransient()
        }
        return []
    }

    private mutating func scroll(dx: CGFloat, dy: CGFloat, phase: ScrollPhase) -> [IslandEffect] {
        if case .transient = presentation { return [] }
        if phase == .cancelled {
            gesture = nil
            stretch = 0
            return []
        }
        if phase == .began {
            gesture = Gesture()
            stretch = 0
        }
        guard var active = gesture else { return [] }
        defer {
            gesture = phase == .ended ? nil : active
            if phase == .ended { stretch = 0 }
        }
        guard !active.committed else { return [] }

        // Until the axis is locked, accumulate both components. Once locked, ignore the other.
        if active.axis != .vertical { active.x += dx }
        if active.axis != .horizontal { active.y += dy }
        if active.axis == nil {
            let x = abs(active.x)
            let y = abs(active.y)
            if max(x, y) >= config.axisLockDistance {
                if x >= config.axisLockRatio * y {
                    active.axis = .horizontal
                } else if y >= config.axisLockRatio * x {
                    active.axis = .vertical
                }
            }
        }

        switch active.axis {
        case .vertical:
            if isExpanded {
                if active.y <= -config.swipeCommitDistance {
                    active.committed = true
                    return close() + [.haptic(.alignment)]
                }
            } else {
                if active.y >= config.swipeCommitDistance {
                    active.committed = true
                    return open(.pinned) + [.haptic(.alignment)]
                }
                let limit = config.swipeMaxStretch
                stretch = active.y > 0 && limit > 0
                    ? limit * (1 - 1 / (active.y * 0.55 / limit + 1))
                    : 0
            }
        case .horizontal:
            if case let .expanded(mode, tab) = presentation, abs(active.x) >= config.tabSwipeDistance {
                active.committed = true
                let tabs = standardTabs
                let index = tabs.firstIndex(of: tab) ?? 0
                let nextIndex = max(0, min(tabs.count - 1, index + (active.x > 0 ? -1 : 1)))
                if nextIndex != index || tab == .mirror || (geometry.tabs.contains(tab) && !tabs.contains(tab)) {
                    let nextTab = tabs[nextIndex]
                    presentation = .expanded(mode, nextTab)
                    lastTab = nextTab
                    return [.haptic(.alignment)]
                }
            }
        case nil:
            break
        }
        return []
    }
}
