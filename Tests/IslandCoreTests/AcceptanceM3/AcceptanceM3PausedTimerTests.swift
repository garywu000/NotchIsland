import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M3 Paused Timer Priority")
struct AcceptanceM3PausedTimerTests {
    private static let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private static let timerID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A3")!

    private func makeRunningTimer(
        label: String = "Focus",
        endDate: Date,
        totalDuration: TimeInterval = 300,
        pausedAt: Date? = nil
    ) -> TimerInfo {
        TimerInfo(
            id: Self.timerID,
            label: label,
            endDate: endDate,
            totalDuration: totalDuration,
            pausedRemaining: nil,
            pausedAt: pausedAt
        )
    }

    private func makePausedTimer(
        label: String = "Focus",
        endDate: Date = t0.addingTimeInterval(-600),
        totalDuration: TimeInterval = 300,
        pausedRemaining: TimeInterval = 180,
        pausedAt: Date?
    ) -> TimerInfo {
        TimerInfo(
            id: Self.timerID,
            label: label,
            endDate: endDate,
            totalDuration: totalDuration,
            pausedRemaining: pausedRemaining,
            pausedAt: pausedAt
        )
    }

    private func makeNowPlaying(
        title: String = "Track",
        timestamp: Date = t0,
        isPlaying: Bool
    ) -> NowPlayingInfo {
        NowPlayingInfo(
            title: title,
            artist: "Artist",
            album: "Album",
            duration: 240,
            elapsed: 30,
            elapsedTimestamp: timestamp,
            isPlaying: isPlaying,
            bundleID: "com.spotify.client"
        )
    }

    private func makeEvent(
        id: String = "evt-1",
        title: String = "Standup",
        start: Date
    ) -> CalendarEventInfo {
        CalendarEventInfo(
            id: id,
            title: title,
            start: start,
            end: start.addingTimeInterval(1800),
            calendarColor: RGB(r: 0.2, g: 0.6, b: 1.0)
        )
    }

    // MARK: - TimerInfo Paused Contract

    @Test func acceptanceM3TimerInfoPausedSemantics() {
        let running = makeRunningTimer(endDate: Self.t0.addingTimeInterval(120), totalDuration: 300)
        #expect(!running.isPaused)
        #expect(running.remaining(at: Self.t0) == 120)
        #expect(running.remaining(at: Self.t0.addingTimeInterval(120)) == 0)
        #expect(running.remaining(at: Self.t0.addingTimeInterval(200)) == 0)

        // While paused, remaining(at:) stays frozen regardless of endDate or how much time passes
        let paused = makePausedTimer(
            endDate: Self.t0.addingTimeInterval(-500),
            totalDuration: 300,
            pausedRemaining: 125,
            pausedAt: Self.t0
        )
        #expect(paused.isPaused)
        #expect(paused.remaining(at: Self.t0) == 125)
        #expect(paused.remaining(at: Self.t0.addingTimeInterval(15)) == 125)
        #expect(paused.remaining(at: Self.t0.addingTimeInterval(600)) == 125)

        // Negative pausedRemaining clamps to 0
        let negative = makePausedTimer(pausedRemaining: -5, pausedAt: Self.t0)
        #expect(negative.isPaused)
        #expect(negative.remaining(at: Self.t0) == 0)
    }

    // MARK: - 30-Second Grace Boundary

    @Test func acceptanceM3PausedTimerExact30SecondPrimaryBoundary() {
        var center = ActivityCenter()
        let pauseTime = Self.t0.addingTimeInterval(10)
        // endDate is intentionally in the past to verify endDate is ignored while paused
        let paused = LiveActivity.timer(makePausedTimer(
            endDate: Self.t0.addingTimeInterval(-600),
            pausedRemaining: 180,
            pausedAt: pauseTime
        ))

        center.update(paused, now: pauseTime)

        // 0 s since pause -> primary
        #expect(center.primary(now: pauseTime) == paused)
        // Mid-window (15 s) -> primary
        #expect(center.primary(now: pauseTime.addingTimeInterval(15)) == paused)
        // Just before 30 s (29.999 s) -> primary
        #expect(center.primary(now: pauseTime.addingTimeInterval(29.999)) == paused)
        // Exact 30.0 s ("< 30 s ago" is strict) -> leaves compact (nil)
        #expect(center.primary(now: pauseTime.addingTimeInterval(30.0)) == nil)
        // Past 30 s -> nil
        #expect(center.primary(now: pauseTime.addingTimeInterval(30.001)) == nil)
        #expect(center.primary(now: pauseTime.addingTimeInterval(300)) == nil)

        // Still present in activities and ordered(now:) after leaving compact
        #expect(center.activities[.timer] == paused)
        #expect(center.ordered(now: pauseTime.addingTimeInterval(300)) == [paused])
    }

    @Test func acceptanceM3PausedTimerUsesTimerPausedAtNotUpdateTimestamp() {
        var center = ActivityCenter()
        let pauseTime = Self.t0
        let paused = LiveActivity.timer(makePausedTimer(pausedRemaining: 120, pausedAt: pauseTime))

        // Insert 25 s after pauseTime, then re-update at 28 s with the same pausedAt
        center.update(paused, now: pauseTime.addingTimeInterval(25))
        center.update(paused, now: pauseTime.addingTimeInterval(28))

        // 29.5 s after pausedAt -> still primary
        #expect(center.primary(now: pauseTime.addingTimeInterval(29.5)) == paused)
        // 30.0 s after pausedAt (only 2 s after second update) -> must expire
        #expect(center.primary(now: pauseTime.addingTimeInterval(30.0)) == nil)
    }

    // MARK: - Priority Ranking vs Other Activities

    @Test func acceptanceM3PausedTimerPriorityRankBelowEventsAndPlayingMedia() {
        let pauseTime = Self.t0
        let now = pauseTime.addingTimeInterval(5) // 5 s paused (< 30 s)
        let pausedTimer = LiveActivity.timer(makePausedTimer(pausedRemaining: 180, pausedAt: pauseTime))

        // Loses to P2 imminent event [-5m, +5m)
        do {
            var center = ActivityCenter()
            let imminent = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(120)))
            center.update(pausedTimer, now: pauseTime)
            center.update(imminent, now: pauseTime)
            #expect(center.primary(now: now) == imminent)
        }

        // Loses to P3 playing Now Playing
        do {
            var center = ActivityCenter()
            let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: pauseTime, isPlaying: true))
            center.update(pausedTimer, now: pauseTime)
            center.update(playing, now: pauseTime)
            #expect(center.primary(now: now) == playing)
        }

        // Loses to P4 upcoming event within 15 min [-15m, -5m), exact boundary at -900 s
        do {
            // Meeting windows changed (user, 2026-11-30): an event shows from 60 min before its start.
            let eventStart = pauseTime.addingTimeInterval(3_605)
            let upcoming = LiveActivity.upcomingEvent(makeEvent(start: eventStart))
            var center = ActivityCenter()
            center.update(pausedTimer, now: pauseTime)
            center.update(upcoming, now: pauseTime)

            // 3600.001 s before event (> 60 min) and timer paused 4.999 s ago -> paused timer wins
            #expect(center.primary(now: eventStart.addingTimeInterval(-3_600.001)) == pausedTimer)
            // Exact 3600 s before event (== 60 min) and timer paused 5 s ago -> event wins
            #expect(center.primary(now: eventStart.addingTimeInterval(-3_600.0)) == upcoming)
            // 600 s before event (10 min) -> event wins
            #expect(center.primary(now: eventStart.addingTimeInterval(-600.0)) == upcoming)
        }

        // Wins over an event that already passed its +5 min window (start + 300)
        do {
            // An event that has ended (30 min long, started 31 min ago); one under way would now show until it ends.
            let endedEvent = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(-1_860)))
            var center = ActivityCenter()
            center.update(pausedTimer, now: pauseTime)
            center.update(endedEvent, now: pauseTime)
            #expect(center.primary(now: now) == pausedTimer)
        }
    }

    @Test func acceptanceM3PausedTimerAndPausedNowPlayingCoexistence() {
        // Both within 30 s -> one of the two paused activities is primary (non-nil)
        do {
            var center = ActivityCenter()
            let pausedTimer = LiveActivity.timer(makePausedTimer(pausedRemaining: 120, pausedAt: Self.t0))
            let pausedNP = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: false))
            center.update(pausedTimer, now: Self.t0)
            center.update(pausedNP, now: Self.t0)

            let primary = center.primary(now: Self.t0.addingTimeInterval(10))
            #expect(primary == pausedTimer || primary == pausedNP)
        }

        // Now Playing pause expired (>= 30 s), paused timer still fresh (< 30 s) -> paused timer wins
        do {
            var center = ActivityCenter()
            let pausedNP = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: false))
            let pausedTimer = LiveActivity.timer(makePausedTimer(
                pausedRemaining: 120,
                pausedAt: Self.t0.addingTimeInterval(20)
            ))
            center.update(pausedNP, now: Self.t0)
            center.update(pausedTimer, now: Self.t0.addingTimeInterval(20))

            #expect(center.primary(now: Self.t0.addingTimeInterval(35)) == pausedTimer)
            #expect(center.primary(now: Self.t0.addingTimeInterval(50)) == nil)
        }

        // Timer pause expired (>= 30 s), paused Now Playing still fresh (< 30 s) -> paused Now Playing wins
        do {
            var center = ActivityCenter()
            let pausedTimer = LiveActivity.timer(makePausedTimer(pausedRemaining: 120, pausedAt: Self.t0))
            let pausedNP = LiveActivity.nowPlaying(makeNowPlaying(
                timestamp: Self.t0.addingTimeInterval(20),
                isPlaying: false
            ))
            center.update(pausedTimer, now: Self.t0)
            center.update(pausedNP, now: Self.t0.addingTimeInterval(20))

            #expect(center.primary(now: Self.t0.addingTimeInterval(35)) == pausedNP)
            #expect(center.primary(now: Self.t0.addingTimeInterval(50)) == nil)
        }
    }

    // MARK: - Running Timer Rank 1 & Pause/Resume Lifecycle

    @Test func acceptanceM3RunningTimerKeepsRank1AndPauseResumeLifecycle() {
        var center = ActivityCenter()
        let event = LiveActivity.upcomingEvent(makeEvent(start: Self.t0.addingTimeInterval(60)))
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: true))
        let running = LiveActivity.timer(makeRunningTimer(endDate: Self.t0.addingTimeInterval(300)))

        center.update(event, now: Self.t0)
        center.update(playing, now: Self.t0)
        center.update(running, now: Self.t0)

        // Running timer holds rank 1 over imminent event and playing media
        #expect(center.primary(now: Self.t0) == running)

        // Pause at t0 + 10 -> immediately drops below imminent event (P2)
        let tPause1 = Self.t0.addingTimeInterval(10)
        let paused1 = LiveActivity.timer(makePausedTimer(pausedRemaining: 290, pausedAt: tPause1))
        center.update(paused1, now: tPause1)
        #expect(center.primary(now: tPause1) == event)

        // Remove event -> paused timer still loses to playing media (P3)
        center.remove(.upcomingEvent)
        #expect(center.primary(now: tPause1) == playing)

        // Resume at t0 + 50 (after > 30 s paused) -> immediately reclaims rank 1 over playing media & new imminent event
        let tResume = Self.t0.addingTimeInterval(50)
        let resumed = LiveActivity.timer(makeRunningTimer(endDate: tResume.addingTimeInterval(290)))
        let event2 = LiveActivity.upcomingEvent(makeEvent(id: "evt-2", start: tResume.addingTimeInterval(60)))
        center.update(event2, now: tResume)
        center.update(resumed, now: tResume)
        #expect(center.primary(now: tResume) == resumed)

        // Pause a second time at t0 + 60 with no other activities -> fresh 30 s window
        center.remove(.upcomingEvent)
        center.remove(.nowPlaying)
        let tPause2 = Self.t0.addingTimeInterval(60)
        let paused2 = LiveActivity.timer(makePausedTimer(pausedRemaining: 280, pausedAt: tPause2))
        center.update(paused2, now: tPause2)
        #expect(center.primary(now: tPause2.addingTimeInterval(29.9)) == paused2)
        #expect(center.primary(now: tPause2.addingTimeInterval(30.0)) == nil)

        // Running timer (pausedRemaining == nil, so isPaused == false) keeps rank 1 even if a stray pausedAt is present
        let runningWithStrayPausedAt = LiveActivity.timer(makeRunningTimer(
            endDate: tPause2.addingTimeInterval(200),
            pausedAt: Self.t0
        ))
        center.update(playing, now: tPause2)
        center.update(runningWithStrayPausedAt, now: tPause2)
        #expect(center.primary(now: tPause2) == runningWithStrayPausedAt)
    }

    // MARK: - Invalid & Edge Inputs

    @Test func acceptanceM3PausedTimerInvalidAndEdgeInputs() {
        // Zero remaining while paused -> never primary
        do {
            var center = ActivityCenter()
            let zeroPaused = LiveActivity.timer(makePausedTimer(pausedRemaining: 0, pausedAt: Self.t0))
            center.update(zeroPaused, now: Self.t0)
            #expect(center.primary(now: Self.t0) == nil)
            #expect(center.primary(now: Self.t0.addingTimeInterval(5)) == nil)
        }

        // Negative remaining while paused -> remaining clamps to 0 -> never primary
        do {
            var center = ActivityCenter()
            let negPaused = LiveActivity.timer(makePausedTimer(pausedRemaining: -10, pausedAt: Self.t0))
            center.update(negPaused, now: Self.t0)
            #expect(center.primary(now: Self.t0) == nil)
        }

        // Paused timer with missing pausedAt (nil) -> never primary
        do {
            var center = ActivityCenter()
            let noPausedAt = LiveActivity.timer(makePausedTimer(pausedRemaining: 120, pausedAt: nil))
            center.update(noPausedAt, now: Self.t0)
            #expect(center.primary(now: Self.t0) == nil)
            #expect(center.primary(now: Self.t0.addingTimeInterval(10)) == nil)
        }

        // Future pausedAt (query before pausedAt) -> not "< 30 s ago" -> nil until pausedAt arrives
        do {
            var center = ActivityCenter()
            let futurePause = Self.t0.addingTimeInterval(10)
            let paused = LiveActivity.timer(makePausedTimer(pausedRemaining: 120, pausedAt: futurePause))
            center.update(paused, now: Self.t0)
            #expect(center.primary(now: Self.t0) == nil)
            #expect(center.primary(now: futurePause) == paused)
            #expect(center.primary(now: futurePause.addingTimeInterval(30)) == nil)
        }

        // Removing .timer is idempotent and does not disturb paused .nowPlaying (and vice versa)
        do {
            var center = ActivityCenter()
            let pausedNP = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: false))
            let pausedTimer = LiveActivity.timer(makePausedTimer(pausedRemaining: 120, pausedAt: Self.t0))
            center.update(pausedNP, now: Self.t0)
            center.update(pausedTimer, now: Self.t0)

            center.remove(.timer)
            center.remove(.timer)
            #expect(center.activities[.timer] == nil)
            #expect(center.primary(now: Self.t0.addingTimeInterval(10)) == pausedNP)

            center.update(pausedTimer, now: Self.t0.addingTimeInterval(10))
            center.remove(.nowPlaying)
            center.remove(.nowPlaying)
            #expect(center.primary(now: Self.t0.addingTimeInterval(15)) == pausedTimer)
        }
    }

    // MARK: - ordered(now:) Unchanged

    @Test func acceptanceM3OrderedUnchangedWithPausedTimer() {
        let now = Self.t0
        let np = LiveActivity.nowPlaying(makeNowPlaying(timestamp: now, isPlaying: false))
        let pausedTimer = LiveActivity.timer(makePausedTimer(pausedRemaining: 180, pausedAt: now))
        let event = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(3600)))

        // Insert out of canonical order
        var center = ActivityCenter()
        center.update(event, now: now)
        center.update(pausedTimer, now: now)
        center.update(np, now: now)

        // Canonical order [.nowPlaying, .timer, .upcomingEvent] both within and past the 30 s window
        #expect(center.ordered(now: now.addingTimeInterval(10)) == [np, pausedTimer, event])
        #expect(center.ordered(now: now.addingTimeInterval(120)) == [np, pausedTimer, event])

        // Even a paused timer with 0 remaining stays in ordered(now:) until explicitly removed
        let zeroPaused = LiveActivity.timer(makePausedTimer(pausedRemaining: 0, pausedAt: now))
        center.update(zeroPaused, now: now)
        #expect(center.ordered(now: now) == [np, zeroPaused, event])

        center.remove(.nowPlaying)
        #expect(center.ordered(now: now) == [zeroPaused, event])
    }

    // MARK: - Value Semantics & Concurrency

    @Test func acceptanceM3PausedTimerValueSemanticsAndConcurrentReads() async {
        let pauseTime = Self.t0
        let paused = LiveActivity.timer(makePausedTimer(pausedRemaining: 120, pausedAt: pauseTime))
        let running = LiveActivity.timer(makeRunningTimer(endDate: pauseTime.addingTimeInterval(120)))

        var original = ActivityCenter()
        original.update(paused, now: pauseTime)

        var copy = original
        #expect(copy == original)
        copy.update(running, now: pauseTime.addingTimeInterval(40))
        #expect(copy != original)
        #expect(original.primary(now: pauseTime.addingTimeInterval(40)) == nil)
        #expect(copy.primary(now: pauseTime.addingTimeInterval(40)) == running)

        let snapshot = original
        let offsets: [TimeInterval] = [0, 5, 15, 29.999, 30.0, 30.001, 60, 120]
        let results = await withTaskGroup(of: (TimeInterval, Bool, Int).self) { group in
            for offset in offsets {
                group.addTask {
                    let queryTime = pauseTime.addingTimeInterval(offset)
                    let isPrimary = snapshot.primary(now: queryTime) == paused
                    let orderedCount = snapshot.ordered(now: queryTime).count
                    return (offset, isPrimary, orderedCount)
                }
            }
            var collected: [(TimeInterval, Bool, Int)] = []
            for await row in group {
                collected.append(row)
            }
            return collected
        }

        #expect(results.count == offsets.count)
        for (offset, isPrimary, orderedCount) in results {
            #expect(isPrimary == (offset < 30.0))
            #expect(orderedCount == 1)
        }
    }
}
