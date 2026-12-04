import Foundation
import IslandCore

// Dismissing a meeting: it leaves the closed island for the rest of its time (user, 2026-11-30), stays listed when
// the island is open with "Show Again", and survives a relaunch until the meeting ends.
extension ActivityHub {
    private static let dismissalsKey = "MeetingDismissals"

    func loadMeetingDismissals() {
        guard let data = UserDefaults.standard.data(forKey: Self.dismissalsKey),
              var saved = try? JSONDecoder().decode(MeetingDismissals.self, from: data) else { return }
        saved.prune(now: .now)
        calendar.dismissals = saved
    }

    func dismissMeeting(_ event: CalendarEventInfo) {
        calendar.dismissals.dismiss(event)
        saveMeetingDismissals()
        if sampleEvent != nil { applySampleEvent() } else { changed() }
    }

    func restoreMeeting(_ event: CalendarEventInfo) {
        calendar.dismissals.restore(event)
        saveMeetingDismissals()
        if sampleEvent != nil { applySampleEvent() } else { changed() }
    }

    /// Called on the hub's tick: dismissals of meetings that are over are forgotten.
    func pruneMeetingDismissals() {
        var dismissals = calendar.dismissals
        guard dismissals.prune(now: .now) else { return }
        calendar.dismissals = dismissals
        saveMeetingDismissals()
    }

    var dismissedMeeting: CalendarEventInfo? {
        if let sampleEvent { return calendar.dismissals.contains(sampleEvent) ? sampleEvent : nil }
        return calendar.dismissedMeeting
    }

    /// Debug (`event-sample`): a sample meeting replaces the calendar's, with the same window and dismissal rules.
    func setSampleEvent(_ event: CalendarEventInfo?) {
        sampleEvent = event
        applySampleEvent()
    }

    func applySampleEvent() {
        guard let sampleEvent else { center.remove(.upcomingEvent); changed(); return }
        if MeetingWindow.isVisible(sampleEvent, now: .now), !calendar.dismissals.contains(sampleEvent) {
            center.update(.upcomingEvent(sampleEvent), now: .now)
        } else { center.remove(.upcomingEvent) }
        changed()
    }

    private func saveMeetingDismissals() {
        let value = calendar.dismissals
        if value.isEmpty { UserDefaults.standard.removeObject(forKey: Self.dismissalsKey) }
        else if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: Self.dismissalsKey) }
    }
}
