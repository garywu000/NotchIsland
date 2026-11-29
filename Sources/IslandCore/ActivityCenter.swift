import Foundation

public struct ActivityCenter: Sendable, Equatable {
    public private(set) var activities: [LiveActivityKind: LiveActivity] = [:]
    private var pausedAt: Date?
    public private(set) var externalActivities: [ExternalActivity] = []

    public init() {}

    public mutating func update(_ activity: LiveActivity, now: Date) {
        if case let .external(info) = activity {
            setExternalActivities(externalActivities.filter { $0.id != info.id } + [info])
            return
        }
        if case let .nowPlaying(info) = activity {
            pausedAt = info.isPlaying ? nil : (pausedAt ?? now)
        }
        activities[activity.kind] = activity
    }

    public mutating func remove(_ kind: LiveActivityKind) {
        activities.removeValue(forKey: kind)
        if kind == .external { externalActivities = [] }
        if kind == .nowPlaying { pausedAt = nil }
    }

    public mutating func setExternalActivities(_ values: [ExternalActivity]) {
        externalActivities = values.sorted { $0.updated > $1.updated }
        activities[.external] = externalActivities.first.map(LiveActivity.external)
    }

    public mutating func setAgentHeadline(_ s: AgentSession?) {
        activities[.agent] = s.map(LiveActivity.agent)
    }

    public func primary(now: Date) -> LiveActivity? {
        if case let .agent(session) = activities[.agent], session.state == .needsInput { return .agent(session) }
        if case let .timer(timer) = activities[.timer], !timer.isPaused, timer.remaining(at: now) > 0 {
            return .timer(timer)
        }

        if let external = externalActivities.first(where: {
            let age = now.timeIntervalSince($0.updated)
            return $0.isInternal == true || age >= 0 && age < ($0.state == .running ? 600 : 8)
        }) { return .external(external) }

        if case let .agent(session) = activities[.agent], session.state == .working || session.recentlyFinished(at: now) {
            return .agent(session)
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
        LiveActivityKind.allCases.filter { $0 != .external }.compactMap { activities[$0] }
            + externalActivities.filter { $0.isInternal == true || now.timeIntervalSince($0.updated) < 1800 }.map(LiveActivity.external)
    }
}
