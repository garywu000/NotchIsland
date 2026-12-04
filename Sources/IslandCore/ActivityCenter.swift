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

    public func primary(now: Date, suppressNowPlaying: Bool = false) -> LiveActivity? {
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
        // Meetings (user, 2026-11-30): within 10 min of the start (and its first 5 min) a meeting outranks music.
        if case let .upcomingEvent(event) = activities[.upcomingEvent], MeetingWindow.isUrgent(event, now: now) {
            return .upcomingEvent(event)
        }
        if !suppressNowPlaying, case let .nowPlaying(info) = activities[.nowPlaying], info.isPlaying {
            return .nowPlaying(info)
        }
        // From an hour before until it ends, a meeting shows when nothing more important is on.
        if case let .upcomingEvent(event) = activities[.upcomingEvent], MeetingWindow.isVisible(event, now: now) {
            return .upcomingEvent(event)
        }
        if case let .timer(timer) = activities[.timer], timer.isPaused, timer.remaining(at: now) > 0,
           let pausedAt = timer.pausedAt, (0..<30).contains(now.timeIntervalSince(pausedAt)) {
            return .timer(timer)
        }
        if !suppressNowPlaying, let pausedAt, (0..<30).contains(now.timeIntervalSince(pausedAt)) {
            return activities[.nowPlaying]
        }
        return nil
    }

    public func ordered(now: Date) -> [LiveActivity] {
        LiveActivityKind.allCases.filter { $0 != .external }.compactMap { activities[$0] }
            + externalActivities.filter { $0.isInternal == true || now.timeIntervalSince($0.updated) < 1800 }.map(LiveActivity.external)
    }
}

/// When a calendar event belongs in the closed island (user, 2026-11-30: "start showing it up an hr prior to the
/// meeting … anytime else … show nothing").
public enum MeetingWindow {
    public static let leadTime: TimeInterval = 3600
    public static let urgentBefore: TimeInterval = 600
    public static let urgentAfter: TimeInterval = 300

    /// From an hour before the start until the end.
    public static func isVisible(_ event: CalendarEventInfo, now: Date) -> Bool {
        now >= event.start.addingTimeInterval(-leadTime) && now < event.end
    }

    /// The last 10 minutes before and the first 5 after the start: the meeting outranks music.
    public static func isUrgent(_ event: CalendarEventInfo, now: Date) -> Bool {
        let sinceStart = now.timeIntervalSince(event.start)
        return sinceStart >= -urgentBefore && sinceStart < urgentAfter && now < event.end
    }
}

/// Meetings the user dismissed from the closed island, one occurrence at a time (an event ID plus its start, so a
/// repeating meeting's next occurrence still shows). Each is forgotten once its meeting has ended.
public struct MeetingDismissals: Codable, Sendable, Equatable {
    private var ends: [String: Date] = [:]
    public init() {}

    public static func key(_ event: CalendarEventInfo) -> String { "\(event.id)@\(Int(event.start.timeIntervalSince1970))" }

    public func contains(_ event: CalendarEventInfo) -> Bool { ends[Self.key(event)] != nil }
    public mutating func dismiss(_ event: CalendarEventInfo) { ends[Self.key(event)] = event.end }
    public mutating func restore(_ event: CalendarEventInfo) { ends[Self.key(event)] = nil }
    /// Drops dismissals of meetings that are over; returns whether anything changed.
    @discardableResult public mutating func prune(now: Date) -> Bool {
        let before = ends.count
        ends = ends.filter { $0.value > now }
        return ends.count != before
    }
    public var isEmpty: Bool { ends.isEmpty }
}
