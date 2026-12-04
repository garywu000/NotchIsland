import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M2 ActivityCenter")
struct AcceptanceActivityCenterTests {
    private static let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func makeNowPlaying(
        title: String = "Track",
        artist: String = "Artist",
        album: String = "Album",
        duration: TimeInterval? = 240,
        elapsed: TimeInterval = 30,
        timestamp: Date = t0,
        isPlaying: Bool,
        bundleID: String? = "com.spotify.client"
    ) -> NowPlayingInfo {
        NowPlayingInfo(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            elapsed: elapsed,
            elapsedTimestamp: timestamp,
            isPlaying: isPlaying,
            bundleID: bundleID,
            artwork: nil,
            artworkTint: nil
        )
    }

    private func makeTimer(
        id: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        label: String = "Focus",
        endDate: Date,
        totalDuration: TimeInterval = 300
    ) -> TimerInfo {
        TimerInfo(id: id, label: label, endDate: endDate, totalDuration: totalDuration)
    }

    private func makeEvent(
        id: String = "evt-1",
        title: String = "Standup",
        start: Date,
        end: Date? = nil,
        joinURL: URL? = nil
    ) -> CalendarEventInfo {
        CalendarEventInfo(
            id: id,
            title: title,
            start: start,
            end: end ?? start.addingTimeInterval(1800),
            calendarColor: RGB(r: 0.2, g: 0.6, b: 1.0),
            joinURL: joinURL
        )
    }

    // MARK: - Empty State, CRUD & Idempotency

    @Test func acceptanceM2ActivityCenterEmptyStateAndIdempotentRemove() {
        var center = ActivityCenter()
        #expect(center.activities.isEmpty)
        #expect(center.primary(now: Self.t0) == nil)
        #expect(center.ordered(now: Self.t0).isEmpty)

        // Removing absent kinds is an idempotent no-op
        for kind in LiveActivityKind.allCases {
            center.remove(kind)
            center.remove(kind)
        }
        #expect(center.activities.isEmpty)
        #expect(center.primary(now: Self.t0) == nil)
        #expect(center.ordered(now: Self.t0).isEmpty)
    }

    @Test func acceptanceM2ActivityCenterInsertReplaceAndRemoveByKind() {
        var center = ActivityCenter()

        let track1 = LiveActivity.nowPlaying(makeNowPlaying(title: "One", isPlaying: true))
        let track2 = LiveActivity.nowPlaying(makeNowPlaying(title: "Two", isPlaying: true))
        let timer = LiveActivity.timer(makeTimer(endDate: Self.t0.addingTimeInterval(300)))
        let event = LiveActivity.upcomingEvent(makeEvent(start: Self.t0.addingTimeInterval(120)))

        center.update(track1, now: Self.t0)
        #expect(center.activities.count == 1)
        #expect(center.activities[.nowPlaying] == track1)

        // Updating the same kind replaces instead of duplicating
        center.update(track2, now: Self.t0.addingTimeInterval(5))
        #expect(center.activities.count == 1)
        #expect(center.activities[.nowPlaying] == track2)

        center.update(timer, now: Self.t0.addingTimeInterval(6))
        center.update(event, now: Self.t0.addingTimeInterval(7))
        #expect(center.activities.count == 3)
        #expect(center.activities[.timer] == timer)
        #expect(center.activities[.upcomingEvent] == event)

        // Removing one kind leaves the others intact; second remove is idempotent
        center.remove(.timer)
        #expect(center.activities.count == 2)
        #expect(center.activities[.timer] == nil)
        #expect(center.activities[.nowPlaying] == track2)
        #expect(center.activities[.upcomingEvent] == event)

        center.remove(.timer)
        #expect(center.activities.count == 2)
    }

    // MARK: - Ordered (Expanded Now Tab)

    @Test func acceptanceM2ActivityCenterOrderedCanonicalOrderAndSubsets() {
        let now = Self.t0
        let np = LiveActivity.nowPlaying(makeNowPlaying(isPlaying: true))
        let timer = LiveActivity.timer(makeTimer(endDate: now.addingTimeInterval(300)))
        let event = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(600)))

        // Insert in reverse order to verify ordering does not depend on insertion order
        var center = ActivityCenter()
        center.update(event, now: now)
        #expect(center.ordered(now: now) == [event])

        center.update(timer, now: now)
        #expect(center.ordered(now: now) == [timer, event])

        center.update(np, now: now)
        #expect(center.ordered(now: now) == [np, timer, event])

        // Remove middle item (timer)
        center.remove(.timer)
        #expect(center.ordered(now: now) == [np, event])

        // Remove upcomingEvent
        center.remove(.upcomingEvent)
        #expect(center.ordered(now: now) == [np])

        // Only timer
        center.remove(.nowPlaying)
        center.update(timer, now: now)
        #expect(center.ordered(now: now) == [timer])
    }

    @Test func acceptanceM2ActivityCenterPausedOver30sRemainsInOrderedAndActivities() {
        var center = ActivityCenter()
        let paused = LiveActivity.nowPlaying(makeNowPlaying(isPlaying: false))
        center.update(paused, now: Self.t0)

        let later = Self.t0.addingTimeInterval(120)
        #expect(center.primary(now: later) == nil)
        #expect(center.activities[.nowPlaying] == paused)
        #expect(center.ordered(now: later) == [paused])
    }

    // MARK: - Priority Rule 1: Running Timer

    @Test func acceptanceM2Priority1RunningTimerWinsOverAllAndFinishedNeverPrimary() {
        let now = Self.t0
        var center = ActivityCenter()

        let imminentEvent = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(60)))
        let playing = LiveActivity.nowPlaying(makeNowPlaying(isPlaying: true))
        let timer = LiveActivity.timer(makeTimer(endDate: now.addingTimeInterval(10), totalDuration: 10))

        center.update(imminentEvent, now: now)
        center.update(playing, now: now)
        center.update(timer, now: now)

        // Running timer beats imminent event (P2) and playing nowPlaying (P3)
        #expect(center.primary(now: now) == timer)

        // Just before endDate (remaining == 0.001 > 0) -> still primary
        #expect(center.primary(now: now.addingTimeInterval(9.999)) == timer)

        // Exact endDate (remaining == 0) -> never primary, falls through to P2 imminent event
        #expect(center.primary(now: now.addingTimeInterval(10.0)) == imminentEvent)

        // After endDate (remaining == 0) -> still falls through
        #expect(center.primary(now: now.addingTimeInterval(15.0)) == imminentEvent)

        // Finished timer alone -> nil
        var solo = ActivityCenter()
        let zeroTimer = LiveActivity.timer(makeTimer(endDate: now, totalDuration: 0))
        solo.update(zeroTimer, now: now)
        #expect(solo.primary(now: now) == nil)
        #expect(solo.primary(now: now.addingTimeInterval(1)) == nil)

        // Timer whose endDate is already in the past -> never primary
        let pastTimer = LiveActivity.timer(makeTimer(endDate: now.addingTimeInterval(-5), totalDuration: 60))
        solo.update(pastTimer, now: now)
        #expect(solo.primary(now: now) == nil)
    }

    // MARK: - Priority Rule 2: Imminent / In-Progress Event [start - 5m, start + 5m)

    @Test func acceptanceM2Priority2EventWithinFiveMinutesExactBoundariesAndBeatsPlaying() {
        let start = Self.t0.addingTimeInterval(1_000)
        let event = LiveActivity.upcomingEvent(makeEvent(start: start))
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: start, isPlaying: true))

        var center = ActivityCenter()
        center.update(event, now: Self.t0)
        center.update(playing, now: Self.t0)

        // Meeting windows changed (user, 2026-11-30): shown from 60 min before until the end; urgent (beats music) from 10 min before to 5 min after the start.
        // Just before start - 10 min -> event loses to playing
        #expect(center.primary(now: start.addingTimeInterval(-600.001)) == playing)

        // Exact start - 10 min (inclusive) -> event beats playing
        #expect(center.primary(now: start.addingTimeInterval(-600)) == event)

        // At start -> P2 event beats P3 playing
        #expect(center.primary(now: start) == event)

        // Just before start + 5 min -> P2 event beats P3 playing
        #expect(center.primary(now: start.addingTimeInterval(299.999)) == event)

        // Exact start + 5 min (exclusive) -> event no longer eligible, P3 playing wins
        #expect(center.primary(now: start.addingTimeInterval(300)) == playing)

        // Solo event: shown until it ends (30 min long), then nothing
        var solo = ActivityCenter()
        solo.update(event, now: Self.t0)
        #expect(solo.primary(now: start.addingTimeInterval(300)) == event)
        #expect(solo.primary(now: start.addingTimeInterval(1_799)) == event)
        #expect(solo.primary(now: start.addingTimeInterval(1_800)) == nil)
    }

    // MARK: - Priority Rule 3: Now Playing (Playing)

    @Test func acceptanceM2Priority3PlayingBeats15MinEventAndLosesToTimerAnd5MinEvent() {
        let start = Self.t0.addingTimeInterval(1_200) // 20 min from t0 (shown, below playing)
        let event = LiveActivity.upcomingEvent(makeEvent(start: start))
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: true))

        var center = ActivityCenter()
        center.update(event, now: Self.t0)
        center.update(playing, now: Self.t0)

        // At t0 (10 min before start): P3 playing beats P4 event
        #expect(center.primary(now: Self.t0) == playing)

        // At start - 10 min: the event overtakes playing
        #expect(center.primary(now: start.addingTimeInterval(-600)) == event)

        // Adding a running timer overtakes both
        let timer = LiveActivity.timer(makeTimer(endDate: start.addingTimeInterval(60)))
        center.update(timer, now: start.addingTimeInterval(-600))
        #expect(center.primary(now: start.addingTimeInterval(-600)) == timer)
    }

    // MARK: - Priority Rule 4: Upcoming Event [start - 15m, start - 5m)

    @Test func acceptanceM2Priority4EventWithin15MinutesExactBoundariesAndBeatsPausedNowPlaying() {
        // Meeting windows changed (user, 2026-11-30): shown from 60 min before until the end; urgent (beats music) from 10 min before to 5 min after the start.
        let start = Self.t0.addingTimeInterval(5_000)
        let event = LiveActivity.upcomingEvent(makeEvent(start: start))

        var solo = ActivityCenter()
        solo.update(event, now: Self.t0)

        // More than 60 min ahead -> nil
        #expect(solo.primary(now: start.addingTimeInterval(-3_600.001)) == nil)

        // Exact start - 60 min (inclusive) -> primary
        #expect(solo.primary(now: start.addingTimeInterval(-3_600)) == event)

        // Mid-window (20 min ahead) -> primary
        #expect(solo.primary(now: start.addingTimeInterval(-1_200)) == event)

        // Just before -10 min -> still primary
        #expect(solo.primary(now: start.addingTimeInterval(-600.001)) == event)

        // Beats recently paused Now Playing, while > 60 min ahead loses to it
        let tBeforeWindow = start.addingTimeInterval(-3_605)
        var combined = ActivityCenter()
        let paused = LiveActivity.nowPlaying(makeNowPlaying(timestamp: tBeforeWindow, isPlaying: false))
        combined.update(event, now: tBeforeWindow)
        combined.update(paused, now: tBeforeWindow)

        // At start - 3601 (paused 4 s ago, event > 60 min away) -> paused wins
        #expect(combined.primary(now: start.addingTimeInterval(-3_601)) == paused)

        // At start - 3600 (paused 5 s ago, event == 60 min away) -> event wins over paused
        #expect(combined.primary(now: start.addingTimeInterval(-3_600)) == event)
    }

    // MARK: - Priority Rule 5: Paused Now Playing (< 30 s)

    @Test func acceptanceM2Priority5PausedNowPlayingExact30SecondBoundary() {
        var center = ActivityCenter()
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: true))
        let paused = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0.addingTimeInterval(10), isPlaying: false))

        center.update(playing, now: Self.t0)
        let pauseTime = Self.t0.addingTimeInterval(10)
        center.update(paused, now: pauseTime)

        // 0 s since pause -> primary
        #expect(center.primary(now: pauseTime) == paused)
        // 29.999 s since pause -> primary
        #expect(center.primary(now: pauseTime.addingTimeInterval(29.999)) == paused)
        // Exact 30.0 s since pause ("less than 30 s ago") -> nil
        #expect(center.primary(now: pauseTime.addingTimeInterval(30.0)) == nil)
        // 30.001 s since pause -> nil
        #expect(center.primary(now: pauseTime.addingTimeInterval(30.001)) == nil)
    }

    @Test func acceptanceM2Priority5FirstUpdateArrivingPausedRecordsPauseTime() {
        var center = ActivityCenter()
        let paused = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: false))
        center.update(paused, now: Self.t0)

        #expect(center.primary(now: Self.t0) == paused)
        #expect(center.primary(now: Self.t0.addingTimeInterval(29.9)) == paused)
        #expect(center.primary(now: Self.t0.addingTimeInterval(30.0)) == nil)
    }

    @Test func acceptanceM2Priority5RepeatedPausedUpdatesDoNotResetPauseClock() {
        var center = ActivityCenter()
        let playing = LiveActivity.nowPlaying(makeNowPlaying(title: "A", timestamp: Self.t0, isPlaying: true))
        let paused1 = LiveActivity.nowPlaying(makeNowPlaying(title: "A", timestamp: Self.t0.addingTimeInterval(10), isPlaying: false))
        let paused2 = LiveActivity.nowPlaying(makeNowPlaying(title: "A (updated)", timestamp: Self.t0.addingTimeInterval(25), isPlaying: false))

        let firstPause = Self.t0.addingTimeInterval(10)
        center.update(playing, now: Self.t0)
        center.update(paused1, now: firstPause)
        // Another paused update 15 s later must keep the original pause time (t0 + 10)
        center.update(paused2, now: firstPause.addingTimeInterval(15))

        // At 29 s after firstPause: still primary, returning the updated payload
        #expect(center.primary(now: firstPause.addingTimeInterval(29)) == paused2)
        // At 30 s after firstPause (only 15 s after paused2): must expire!
        #expect(center.primary(now: firstPause.addingTimeInterval(30)) == nil)
    }

    @Test func acceptanceM2Priority5ResumeThenPauseStartsFresh30SecondWindow() {
        var center = ActivityCenter()
        let playing1 = LiveActivity.nowPlaying(makeNowPlaying(title: "A", timestamp: Self.t0, isPlaying: true))
        let paused1 = LiveActivity.nowPlaying(makeNowPlaying(title: "A", timestamp: Self.t0.addingTimeInterval(10), isPlaying: false))
        let playing2 = LiveActivity.nowPlaying(makeNowPlaying(title: "A", timestamp: Self.t0.addingTimeInterval(60), isPlaying: true))
        let paused2 = LiveActivity.nowPlaying(makeNowPlaying(title: "A", timestamp: Self.t0.addingTimeInterval(100), isPlaying: false))

        center.update(playing1, now: Self.t0)
        center.update(paused1, now: Self.t0.addingTimeInterval(10))
        #expect(center.primary(now: Self.t0.addingTimeInterval(50)) == nil)

        // Resume clears old pause time
        center.update(playing2, now: Self.t0.addingTimeInterval(60))
        #expect(center.primary(now: Self.t0.addingTimeInterval(60)) == playing2)

        // Second pause starts a new 30 s window from t0 + 100
        let secondPause = Self.t0.addingTimeInterval(100)
        center.update(paused2, now: secondPause)
        #expect(center.primary(now: secondPause.addingTimeInterval(29.5)) == paused2)
        #expect(center.primary(now: secondPause.addingTimeInterval(30.0)) == nil)
    }

    @Test func acceptanceM2Priority5RemoveNowPlayingClearsPauseTimestamp() {
        var center = ActivityCenter()
        let paused1 = LiveActivity.nowPlaying(makeNowPlaying(title: "Old", timestamp: Self.t0, isPlaying: false))
        center.update(paused1, now: Self.t0)
        #expect(center.primary(now: Self.t0.addingTimeInterval(40)) == nil)

        // Removing .nowPlaying clears pause tracking so a new paused track gets a fresh window
        center.remove(.nowPlaying)
        let tNew = Self.t0.addingTimeInterval(50)
        let paused2 = LiveActivity.nowPlaying(makeNowPlaying(title: "New", timestamp: tNew, isPlaying: false))
        center.update(paused2, now: tNew)

        #expect(center.primary(now: tNew.addingTimeInterval(10)) == paused2)
        #expect(center.primary(now: tNew.addingTimeInterval(30)) == nil)
    }

    @Test func acceptanceM2Priority5OtherActivityUpdatesDoNotDisturbPauseClock() {
        var center = ActivityCenter()
        let paused = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: false))
        center.update(paused, now: Self.t0)

        let timer = LiveActivity.timer(makeTimer(endDate: Self.t0.addingTimeInterval(100)))
        center.update(timer, now: Self.t0.addingTimeInterval(20))
        center.remove(.timer)

        // Original pause timestamp (t0) still governs
        #expect(center.primary(now: Self.t0.addingTimeInterval(29)) == paused)
        #expect(center.primary(now: Self.t0.addingTimeInterval(30)) == nil)
    }

    // MARK: - Full Timeline Waterfall & Edge Payloads

    @Test func acceptanceM2ActivityCenterFullPriorityTimelineSweep() {
        let base = Self.t0
        let eventStart = base.addingTimeInterval(1_000) // event at +1000s
        let timerEnd = base.addingTimeInterval(100)     // timer ends at +100s

        let timer = LiveActivity.timer(makeTimer(endDate: timerEnd, totalDuration: 100))
        let event = LiveActivity.upcomingEvent(makeEvent(start: eventStart))
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: base, isPlaying: true))
        let paused = LiveActivity.nowPlaying(makeNowPlaying(timestamp: base.addingTimeInterval(120), isPlaying: false))

        var center = ActivityCenter()
        center.update(timer, now: base)
        center.update(event, now: base)
        center.update(playing, now: base)

        // +50s: timer running -> P1 timer
        #expect(center.primary(now: base.addingTimeInterval(50)) == timer)

        // +100s: timer finished, event 900s (15 min) away -> P3 playing beats P4 event
        #expect(center.primary(now: base.addingTimeInterval(100)) == playing)

        // +120s: playback pauses -> event is 880s away (inside P4 [start-15m, start-5m)) -> P4 event beats P5 paused
        center.update(paused, now: base.addingTimeInterval(120))
        #expect(center.primary(now: base.addingTimeInterval(120)) == event)

        // +700s: resume playing at exact start - 5 min -> P2 event beats P3 playing
        let playingAgain = LiveActivity.nowPlaying(makeNowPlaying(timestamp: base.addingTimeInterval(700), isPlaying: true))
        center.update(playingAgain, now: base.addingTimeInterval(700))
        #expect(center.primary(now: base.addingTimeInterval(700)) == event)

        // +1300s (start + 5 min): no longer urgent -> playing wins again
        #expect(center.primary(now: base.addingTimeInterval(1_300)) == playingAgain)

        // +1310s: playback pauses -> the meeting under way shows (it ranks above a paused track) until it ends at +2800s
        let pausedAgain = LiveActivity.nowPlaying(makeNowPlaying(timestamp: base.addingTimeInterval(1_310), isPlaying: false))
        center.update(pausedAgain, now: base.addingTimeInterval(1_310))
        #expect(center.primary(now: base.addingTimeInterval(1_339)) == event)
        #expect(center.primary(now: base.addingTimeInterval(2_800)) == nil)
    }

    @Test func acceptanceM2ActivityCenterEdgePayloadsZeroLengthEventAndMinimalNowPlaying() {
        var center = ActivityCenter()
        let start = Self.t0.addingTimeInterval(120)
        // Zero-duration event (end == start) still obeys start-based priority window
        let zeroEvent = LiveActivity.upcomingEvent(makeEvent(id: "zero", title: "", start: start, end: start))
        center.update(zeroEvent, now: Self.t0)
        #expect(center.primary(now: Self.t0) == zeroEvent)
        #expect(center.primary(now: start.addingTimeInterval(300)) == nil)

        // Minimal NowPlaying (empty strings, nil duration, nil bundleID)
        let minimalNP = LiveActivity.nowPlaying(makeNowPlaying(
            title: "",
            artist: "",
            album: "",
            duration: nil,
            elapsed: 0,
            timestamp: Self.t0,
            isPlaying: true,
            bundleID: nil
        ))
        center.update(minimalNP, now: Self.t0)
        #expect(center.primary(now: start.addingTimeInterval(300)) == minimalNP)
    }

    // MARK: - Equatable, Value Semantics & Concurrency

    @Test func acceptanceM2ActivityCenterEquatableValueSemanticsAndSendableConcurrency() async {
        let now = Self.t0
        let np = LiveActivity.nowPlaying(makeNowPlaying(timestamp: now, isPlaying: true))
        let timer = LiveActivity.timer(makeTimer(endDate: now.addingTimeInterval(60)))

        var a = ActivityCenter()
        var b = ActivityCenter()
        a.update(np, now: now)
        b.update(np, now: now)
        #expect(a == b)

        // Value semantics: mutating copy does not mutate original
        var copy = a
        copy.update(timer, now: now)
        #expect(a != copy)
        #expect(a.activities.count == 1)
        #expect(copy.activities.count == 2)

        let snapshot = copy
        let results = await withTaskGroup(of: LiveActivity?.self) { group in
            for i in 0..<16 {
                group.addTask {
                    var local = snapshot
                    if i.isMultiple(of: 2) {
                        local.remove(.timer)
                    }
                    return local.primary(now: now)
                }
            }
            var collected: [LiveActivity?] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        #expect(snapshot.activities.count == 2)
        #expect(results.filter { $0 == np }.count == 8)
        #expect(results.filter { $0 == timer }.count == 8)
    }
}
