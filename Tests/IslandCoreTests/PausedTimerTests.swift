import Foundation
import Testing
@testable import IslandCore

@Suite struct PausedTimerTests {
    private let now = Date(timeIntervalSinceReferenceDate: 200_000)

    private func timer(pausedAt: Date?, remaining: TimeInterval? = 60) -> LiveActivity {
        .timer(TimerInfo(endDate: now.addingTimeInterval(60), totalDuration: 120,
                         pausedRemaining: remaining, pausedAt: pausedAt))
    }

    private func media(playing: Bool) -> LiveActivity {
        .nowPlaying(NowPlayingInfo(title: "Track", artist: "Artist", elapsedTimestamp: now, isPlaying: playing))
    }

    private func meeting(in seconds: TimeInterval) -> LiveActivity {
        .upcomingEvent(CalendarEventInfo(id: "meeting", title: "Meeting", start: now.addingTimeInterval(seconds),
                                         end: now.addingTimeInterval(seconds + 3600), calendarColor: RGB(r: 0, g: 0, b: 1)))
    }

    @Test func pauseGraceUsesTimerTimestampAndPreservesExpandedOrder() {
        var center = ActivityCenter()
        let paused = timer(pausedAt: now)
        center.update(paused, now: now.addingTimeInterval(10))
        #expect(center.primary(now: now) == paused)
        center.update(paused, now: now.addingTimeInterval(29))
        #expect(center.primary(now: now.addingTimeInterval(29.999)) == paused)
        #expect(center.primary(now: now.addingTimeInterval(30)) == nil)
        #expect(center.primary(now: now.addingTimeInterval(300)) == nil)
        #expect(center.ordered(now: now.addingTimeInterval(300)) == [paused])
    }

    @Test func pausedTimerRanksBelowCalendarAndPlayingMedia() {
        var center = ActivityCenter()
        let paused = timer(pausedAt: now)
        let playing = media(playing: true)
        let soon = meeting(in: 120)
        let later = meeting(in: 900)
        let distant = meeting(in: 3601)   // beyond the one-hour lead (user, 2026-11-30)
        center.update(paused, now: now)
        center.update(distant, now: now)
        #expect(center.primary(now: now) == paused)
        center.update(later, now: now)
        #expect(center.primary(now: now) == later)
        center.update(playing, now: now)
        #expect(center.primary(now: now) == playing)
        center.update(soon, now: now)
        #expect(center.primary(now: now) == soon)
        #expect(center.ordered(now: now) == [playing, paused, soon])
    }

    @Test func runningTimerAndResumeRestoreHighestPriority() {
        var center = ActivityCenter()
        let running = timer(pausedAt: nil, remaining: nil)
        let paused = timer(pausedAt: now)
        let soon = meeting(in: 120)
        for activity in [soon, media(playing: true), running] { center.update(activity, now: now) }
        #expect(center.primary(now: now) == running)
        center.update(paused, now: now)
        #expect(center.primary(now: now) == soon)
        center.update(running, now: now.addingTimeInterval(35))
        #expect(center.primary(now: now.addingTimeInterval(35)) == running)
        #expect(center.primary(now: now.addingTimeInterval(60)) == soon)
    }

    @Test func pausedTimerAndPausedMediaShareLowestRank() {
        var center = ActivityCenter()
        let paused = timer(pausedAt: now.addingTimeInterval(-20))
        let pausedMedia = media(playing: false)
        center.update(paused, now: now)
        center.update(pausedMedia, now: now)
        #expect(center.primary(now: now) == paused)
        #expect(center.primary(now: now.addingTimeInterval(10)) == pausedMedia)
        #expect(center.primary(now: now.addingTimeInterval(30)) == nil)
        #expect(center.ordered(now: now.addingTimeInterval(30)) == [pausedMedia, paused])
    }

    @Test func invalidPauseTimeOrFinishedTimerIsNeverPrimary() {
        for activity in [timer(pausedAt: nil), timer(pausedAt: now.addingTimeInterval(1)),
                         timer(pausedAt: now, remaining: 0), timer(pausedAt: now, remaining: -1)] {
            var center = ActivityCenter()
            center.update(activity, now: now)
            #expect(center.primary(now: now) == nil)
        }
    }
}
