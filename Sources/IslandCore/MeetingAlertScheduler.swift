import Foundation

public struct MeetingAlertScheduler: Sendable {
    private var alerted: [String: Date] = [:]
    public init() {}
    public mutating func due(_ events: [CalendarEventInfo], minutes: Int, now: Date) -> [CalendarEventInfo] {
        alerted = alerted.filter { $0.value > now.addingTimeInterval(-86400) }
        guard minutes > 0 else { return [] }
        return events.filter { event in
            guard event.joinURL != nil, event.start > now, event.start.timeIntervalSince(now) <= Double(minutes) * 60 else { return false }
            let key = event.id + ":" + String(event.start.timeIntervalSinceReferenceDate)
            guard alerted[key] == nil else { return false }
            alerted[key] = event.start
            return true
        }
    }
}
