import Foundation
import Testing
@testable import IslandCore

@Test func m5ExternalPriorityAndExpiry() {
    let now = Date(timeIntervalSince1970: 10000)
    var center = ActivityCenter()
    let event = CalendarEventInfo(id: "meeting", title: "Meeting", start: now.addingTimeInterval(60), end: now.addingTimeInterval(3600), calendarColor: RGB(r: 1, g: 0, b: 0))
    center.update(.upcomingEvent(event), now: now)
    let old = ExternalActivity(id: "old", title: "Old", updated: now.addingTimeInterval(-100))
    let recent = ExternalActivity(id: "recent", title: "Recent", state: .succeeded, updated: now)
    center.setExternalActivities([old, recent])
    #expect(center.primary(now: now) == .external(recent))
    let timer = TimerInfo(endDate: now.addingTimeInterval(2), totalDuration: 2)
    center.update(.timer(timer), now: now)
    #expect(center.primary(now: now) == .timer(timer))
    #expect(center.primary(now: now.addingTimeInterval(8)) == .external(old))
    // Once the externals expire, the meeting under way is what's left (shown until it ends, user 2026-11-30).
    #expect(center.primary(now: now.addingTimeInterval(500)) == .upcomingEvent(event))
    #expect(center.primary(now: now.addingTimeInterval(3600)) == nil)
    #expect(center.ordered(now: now.addingTimeInterval(1800)).allSatisfy { $0.kind != .external })
}

@Test func m5ActivityRequestValidation() throws {
    func parse(_ query: String) throws -> ExternalActivityRequest {
        try ExternalActivityRequest.parse(URL(string: "notchisland://activity?" + query)!).get()
    }
    let request = try parse("id=build&title=%20Building%20&progress=0.4&state=running&open=file%3A%2F%2F%2Ftmp%2Ffile")
    #expect(request.id == "build")
    #expect(request.title == "Building")
    #expect(request.progress == 0.4)
    #expect(request.openURL?.isFileURL == true)
    #expect(try parse("id=build&action=end").action == .end)
    for query in ["title=T", "id=bad%20id&title=T", "id=x", "id=x&title=T&progress=1.1", "id=x&title=T&state=unknown", "id=x&title=T&open=javascript%3Aalert", "id=x&title=T&action=unknown"] {
        #expect(throws: ExternalActivityRequest.Error.self) { try parse(query) }
    }
}

@Test func m5SettingsAndMeetingScheduler() throws {
    let settings = try AppSettings.decode(Data("{\"version\":1}".utf8))
    #expect(settings.clipboardEnabled && settings.clipboardLimit == 30)
    #expect(!settings.clipboardPersistHistory && settings.clipboardPasteDirectly)
    #expect(settings.activityAPIEnabled && settings.screenshotsEnabled)
    #expect(settings.screenshotTidyDays == 7 && settings.meetingAlertMinutes == 2)
    #expect(settings.watchedCalendarIDs == nil)
    #expect(!ExpandedTab.visibleTabs.contains(.mirror))
    var scheduler = MeetingAlertScheduler()
    let now = Date(timeIntervalSince1970: 10000)
    let event = CalendarEventInfo(id: "event", title: "Meeting", start: now.addingTimeInterval(120), end: now.addingTimeInterval(1800), calendarColor: RGB(r: 1, g: 1, b: 1), joinURL: URL(string: "https://meet.google.com/abc"))
    #expect(scheduler.due([event], minutes: 2, now: now.addingTimeInterval(-1)).isEmpty)
    #expect(scheduler.due([event], minutes: 0, now: now).isEmpty)
    #expect(scheduler.due([event], minutes: 2, now: now) == [event])
    #expect(scheduler.due([event], minutes: 2, now: now.addingTimeInterval(1)).isEmpty)
}

@Test func m5TransientGeometryAndDismissal() throws {
    let meeting = CalendarEventInfo(id: "meeting", title: "Meeting", start: .now, end: .now.addingTimeInterval(600), calendarColor: RGB(r: 1, g: 1, b: 1))
    let cases: [(TransientEvent, CGFloat, CGFloat, TimeInterval)] = [
        (.screenshotTaken(url: URL(fileURLWithPath: "/tmp/sample.png")), 272, 88, 6),
        // M7 adds a Notes control beside Join, so the meeting popup needs more room.
        (.meetingStarting(meeting), 360, 32, 10),
        (.activityFinished(ExternalActivity(id: "build", title: "Build", state: .succeeded)), 272, 32, 4)
    ]
    for (event, width, height, duration) in cases {
        #expect(event.kind.islandWidth == width)
        #expect(event.kind.extraHeight == height)
        #expect(event.kind.acceptsClicks)
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        #expect(machine.send(.transient(event)).contains(.schedule(.transientExpire, after: duration)))
        #expect(machine.presentation == .transient(event.kind))
        _ = machine.send(.collapseTapped)
        #expect(machine.presentation == .idle)
    }
}
