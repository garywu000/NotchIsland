import Foundation
import Testing
@testable import IslandCore

/// User, 2026-11-30: any timed event shows from an hour before until it ends; dismissed ones stay out.
@Suite struct MeetingWindowTests {
    let start = Date(timeIntervalSinceReferenceDate: 50_000)
    var event: CalendarEventInfo {
        CalendarEventInfo(id: "evt", title: "Standup", start: start, end: start.addingTimeInterval(1_800), calendarColor: RGB(r: 1, g: 0, b: 0))
    }

    @Test func visibleFromAnHourBeforeUntilTheEnd() {
        #expect(!MeetingWindow.isVisible(event, now: start.addingTimeInterval(-3_601)))
        #expect(MeetingWindow.isVisible(event, now: start.addingTimeInterval(-3_600)))
        #expect(MeetingWindow.isVisible(event, now: start.addingTimeInterval(1_799)))
        #expect(!MeetingWindow.isVisible(event, now: start.addingTimeInterval(1_800)))
    }

    @Test func urgentFromTenMinutesBeforeToFiveAfter() {
        #expect(!MeetingWindow.isUrgent(event, now: start.addingTimeInterval(-601)))
        #expect(MeetingWindow.isUrgent(event, now: start.addingTimeInterval(-600)))
        #expect(MeetingWindow.isUrgent(event, now: start.addingTimeInterval(299)))
        #expect(!MeetingWindow.isUrgent(event, now: start.addingTimeInterval(300)))
        let short = CalendarEventInfo(id: "s", title: "", start: start, end: start.addingTimeInterval(120), calendarColor: RGB(r: 0, g: 0, b: 0))
        #expect(!MeetingWindow.isUrgent(short, now: start.addingTimeInterval(200)))   // already over
    }

    @Test func dismissalsArePerOccurrenceAndForgottenAfterTheEnd() {
        var dismissals = MeetingDismissals()
        dismissals.dismiss(event)
        #expect(dismissals.contains(event))
        var nextWeek = event
        nextWeek.start = start.addingTimeInterval(7 * 86_400)
        nextWeek.end = nextWeek.start.addingTimeInterval(1_800)
        #expect(!dismissals.contains(nextWeek))   // same series, next occurrence still shows
        let early = dismissals.prune(now: start.addingTimeInterval(1_799))
        #expect(!early)
        #expect(dismissals.contains(event))
        let after = dismissals.prune(now: start.addingTimeInterval(1_800))
        #expect(after)
        #expect(dismissals.isEmpty)
        dismissals.dismiss(event)
        dismissals.restore(event)
        #expect(!dismissals.contains(event))
    }

    @Test func dismissedMeetingLeavesTheClosedIsland() throws {
        var dismissals = MeetingDismissals()
        dismissals.dismiss(event)
        let data = try JSONEncoder().encode(dismissals)
        #expect(try JSONDecoder().decode(MeetingDismissals.self, from: data) == dismissals)   // survives a relaunch
    }
}
