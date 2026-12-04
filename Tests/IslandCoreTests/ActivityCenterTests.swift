import Foundation
import Testing
@testable import IslandCore

private let start = Date(timeIntervalSinceReferenceDate: 100_000)
private let playing = LiveActivity.nowPlaying(NowPlayingInfo(
    title: "Track", artist: "Artist", elapsedTimestamp: start, isPlaying: true))
private let paused = LiveActivity.nowPlaying(NowPlayingInfo(
    title: "Track", artist: "Artist", elapsedTimestamp: start, isPlaying: false))
private let meeting = LiveActivity.upcomingEvent(CalendarEventInfo(
    id: "1", title: "Design review", start: start, end: start.addingTimeInterval(3600),
    calendarColor: RGB(r: 0, g: 0, b: 1)))

@Test func primaryUsesTimerUntilItsDeadlineThenFallsBack() {
    var center = ActivityCenter()
    let timer = LiveActivity.timer(TimerInfo(endDate: start, totalDuration: 60))
    let before = start.addingTimeInterval(-1)
    #expect(center.primary(now: before) == nil)
    for activity in [timer, playing, meeting] { center.update(activity, now: before) }
    #expect(center.primary(now: before) == timer)
    #expect(center.primary(now: start) == meeting)
    center.remove(.upcomingEvent)
    #expect(center.primary(now: start) == playing)
    center.remove(.nowPlaying)
    #expect(center.primary(now: start) == nil)
    #expect(center.ordered(now: start) == [timer])
}

@Test func meetingPriorityChangesAtEachWindowBoundary() {
    // Shown from an hour before until it ends (the meeting lasts an hour); urgent from 10 min before to 5 min after.
    for offset: TimeInterval in [-3601, -3600, -601, -600, 0, 299, 300, 3599, 3600] {
        let now = start.addingTimeInterval(offset)
        var center = ActivityCenter()
        center.update(meeting, now: now)
        let inWindow = (-3600..<3600).contains(offset)
        #expect(center.primary(now: now) == (inWindow ? meeting : nil))
        center.update(paused, now: now)
        #expect(center.primary(now: now) == (inWindow ? meeting : paused))
        center.update(playing, now: now)
        #expect(center.primary(now: now) == ((-600..<300).contains(offset) ? meeting : playing))
    }
}

@Test func pauseGraceStartsOnceAndResetsOnResumeOrRemoval() {
    var center = ActivityCenter()
    center.update(paused, now: start)
    center.update(paused, now: start.addingTimeInterval(28))
    #expect(center.primary(now: start.addingTimeInterval(29.9)) == paused)
    #expect(center.primary(now: start.addingTimeInterval(30)) == nil)
    #expect(center.ordered(now: start.addingTimeInterval(30)) == [paused])

    center.update(playing, now: start.addingTimeInterval(31))
    center.update(paused, now: start.addingTimeInterval(32))
    #expect(center.primary(now: start.addingTimeInterval(61)) == paused)
    #expect(center.primary(now: start.addingTimeInterval(62)) == nil)
    center.remove(.nowPlaying)
    center.update(paused, now: start.addingTimeInterval(63))
    #expect(center.primary(now: start.addingTimeInterval(63)) == paused)
}

@Test func expandedActivitiesKeepTheirOrderAcrossReplacementAndRemoval() {
    var center = ActivityCenter()
    let timer = LiveActivity.timer(TimerInfo(endDate: start, totalDuration: 60))
    for activity in [meeting, timer, playing, paused] { center.update(activity, now: start) }
    let later = start.addingTimeInterval(3600)
    #expect(center.activities == [.upcomingEvent: meeting, .timer: timer, .nowPlaying: paused])
    #expect(center.ordered(now: later) == [paused, timer, meeting])
    center.remove(.timer)
    #expect(center.ordered(now: later) == [paused, meeting])
}
