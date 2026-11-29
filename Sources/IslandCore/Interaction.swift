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
        case .inputSource: 1.2
        case .timerFinished: 6
        case .screenshot: 6
        case .meeting: 10
        case .activity: 4
        case .privacy: 3
        }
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
    case bluetoothBatteryUpdated(name: String, symbol: String, percent: Int)
    case fullScreenChanged(Bool)
    case compactStyleChanged(CompactStyle)
    case fileDragApproached
    case fileDragExited
    case filesDropped
    case preferencesChanged(InteractionConfig, disabledPopups: Set<String>)
}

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

    private let geometry: NotchGeometry
    private var config: InteractionConfig
    private var disabledPopups: Set<String> = []
    private var runningTimers: Set<TimerID> = []
    private var dragPrevious: IslandPresentation?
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
                          expandedHeight: expandedHeight)
    }

    /// Capture starts wait for a usable surface and their turn behind higher-priority notices.
    public var canPresentCaptureStart: Bool {
        guard !isFullScreen, presentation != .dropTarget, !disabledPopups.contains(TransientKind.privacy.rawValue) else { return false }
        guard let currentTransient else { return true }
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
                config = next
                effects += cancel(.settle) + cancel(.anticipation) + cancel(.dwellOpen)
                if case .anticipation = presentation { presentation = rest }
            }
            disabledPopups = disabled
            if let pendingBluetooth, disabled.contains(pendingBluetooth.kind.rawValue) { self.pendingBluetooth = nil }
            if let currentTransient, disabled.contains(currentTransient.kind.rawValue) {
                effects += cancel(.transientExpire)
                self.currentTransient = nil
                if case .transient = presentation { presentation = rest }
                if let pending = pendingBluetooth {
                    pendingBluetooth = nil
                    effects += send(.transient(pending))
                }
            }
            return effects
        }
        if case let .fullScreenChanged(full) = input {
            guard full != isFullScreen else { return [] }
            isFullScreen = full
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
        case .collapseTapped, .escape:
            if isExpanded { return close() }
            if case let .transient(kind) = presentation, [.screenshot, .meeting, .activity].contains(kind) { return close() }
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
        case let .transient(event):
            guard !disabledPopups.contains(event.kind.rawValue) else { return [] }
            // Priority tiers (design review #4): a lower tier never cuts short a higher one still showing.
            if let showing = currentTransient, showing.kind != event.kind, event.kind.tier < showing.kind.tier {
                // Output switches can coincide with a volume HUD. Show the connection as soon
                // as the higher-priority HUD expires instead of silently losing it.
                if event.kind == .bluetooth { pendingBluetooth = event }
                return []
            }
            if event.kind == .bluetooth { pendingBluetooth = nil }
            else if let showing = currentTransient, showing.kind == .bluetooth, event.kind.tier > showing.kind.tier {
                pendingBluetooth = showing
            }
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
            return effects + schedule(.transientExpire, after: TransientKind.duration(for: event.kind))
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

    private mutating func close() -> [IslandEffect] {
        gesture = nil
        currentTransient = nil
        pendingBluetooth = nil
        presentation = rest
        if [.mirror, .notes, .audio].contains(lastTab) { lastTab = .now }
        stretch = 0
        return cancelAll()
    }

    private mutating func open(_ mode: OpenMode) -> [IslandEffect] {
        gesture = nil
        currentTransient = nil
        pendingBluetooth = nil
        presentation = .expanded(mode, lastTab)
        stretch = 0
        return cancelAll()
    }

    private mutating func startDwell() -> [IslandEffect] {
        var effects = cancel(.settle)
        effects += schedule(.anticipation, after: config.anticipationDelay)
        effects += schedule(.dwellOpen, after: config.hoverOpenDwell)
        return effects
    }

    private mutating func movePointer(to point: CGPoint, time: TimeInterval, buttonsDown: Bool) -> [IslandEffect] {
        var speed: Double = 0
        // A clock that went backwards (never with systemUptime) is treated like a first sample.
        if let previous = pointer, time >= previous.time {
            let distance = hypot(point.x - previous.point.x, point.y - previous.point.y)
            let elapsed = time - previous.time
            speed = elapsed > 0 ? Double(distance) / elapsed : (distance == 0 ? 0 : .infinity)
        }
        pointer = PointerSample(point: point, time: time, buttonsDown: buttonsDown)

        switch presentation {
        case .transient, .expanded(.pinned, _):
            return []
        case .expanded(.hover, _):
            let target = IslandLayout.spec(for: presentation, geometry: geometry, compactStyle: compactStyle,
                                           expandedHeight: expandedHeight).frame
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
                return close()
            }
            guard !runningTimers.contains(.dwellOpen) else { return [] }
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
            if !isExpanded, !isFullScreen { return open(.hover) }
        case .exitGrace:
            if case .expanded(.hover, _) = presentation { return close() }
        case .transientExpire:
            currentTransient = nil
            if let pending = pendingBluetooth {
                pendingBluetooth = nil
                return send(.transient(pending))
            }
            if case .transient = presentation { presentation = rest }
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
                let tabs = geometry.tabs
                let index = tabs.firstIndex(of: tab) ?? 0
                let nextIndex = max(0, min(tabs.count - 1, index + (active.x > 0 ? -1 : 1)))
                if nextIndex != index || tab == .mirror {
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
