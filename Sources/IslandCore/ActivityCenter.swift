import Foundation

public struct ActivityCenter: Sendable, Equatable {
    public private(set) var activities: [LiveActivityKind: LiveActivity] = [:]
    private var pausedAt: Date?

    public init() {}

    public mutating func update(_ activity: LiveActivity, now: Date) {
        if case let .nowPlaying(info) = activity {
            pausedAt = info.isPlaying ? nil : (pausedAt ?? now)
        }
        activities[activity.kind] = activity
    }

    public mutating func remove(_ kind: LiveActivityKind) {
        activities.removeValue(forKey: kind)
        if kind == .nowPlaying { pausedAt = nil }
    }

    public func primary(now: Date) -> LiveActivity? {
        if case let .timer(timer) = activities[.timer], !timer.isPaused, timer.remaining(at: now) > 0 {
            return .timer(timer)
        }

        if case let .upcomingEvent(event) = activities[.upcomingEvent] {
            let sinceStart = now.timeIntervalSince(event.start)
            if (-300..<300).contains(sinceStart) { return .upcomingEvent(event) }
        }
        if case let .nowPlaying(info) = activities[.nowPlaying], info.isPlaying {
            return .nowPlaying(info)
        }
        if case let .upcomingEvent(event) = activities[.upcomingEvent],
           (-900 ..< -300).contains(now.timeIntervalSince(event.start)) {
            return .upcomingEvent(event)
        }
        if case let .timer(timer) = activities[.timer], timer.isPaused, timer.remaining(at: now) > 0,
           let pausedAt = timer.pausedAt, (0..<30).contains(now.timeIntervalSince(pausedAt)) {
            return .timer(timer)
        }
        if let pausedAt, (0..<30).contains(now.timeIntervalSince(pausedAt)) {
            return activities[.nowPlaying]
        }
        return nil
    }

    public func ordered(now: Date) -> [LiveActivity] {
        LiveActivityKind.allCases.compactMap { activities[$0] }
    }
}
