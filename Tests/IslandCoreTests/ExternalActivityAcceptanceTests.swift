import Foundation
import Testing
@testable import IslandCore

@Suite("External Activity Acceptance (M5)")
struct ExternalActivityAcceptanceTests {
    private static let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    // MARK: - Helpers

    private func makeActivityURL(
        scheme: String = "notchisland",
        host: String = "activity",
        path: String = "",
        queryItems: [URLQueryItem]?
    ) throws -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        if !path.isEmpty {
            components.path = path
        }
        components.queryItems = queryItems
        return try #require(components.url)
    }

    private func parseSuccess(
        _ url: URL,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> ExternalActivityRequest {
        switch ExternalActivityRequest.parse(url) {
        case .success(let request):
            return request
        case .failure(let error):
            Issue.record("Expected success for \(url.absoluteString), got error: \(error)", sourceLocation: sourceLocation)
            throw error
        }
    }

    private func expectFailure(
        _ url: URL,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        if case .success(let request) = ExternalActivityRequest.parse(url) {
            Issue.record(
                "Expected failure for \(url.absoluteString), got success: \(request)",
                sourceLocation: sourceLocation
            )
        }
    }

    private func makeExternal(
        id: String = "build",
        title: String = "Building",
        subtitle: String? = nil,
        symbol: String = "hammer",
        progress: Double? = nil,
        state: ExternalActivity.State = .running,
        openURL: URL? = nil,
        updated: Date = t0
    ) -> ExternalActivity {
        ExternalActivity(
            id: id,
            title: title,
            subtitle: subtitle,
            symbol: symbol,
            progress: progress,
            state: state,
            openURL: openURL,
            updated: updated
        )
    }

    private func makeTimer(
        label: String = "Focus",
        endDate: Date,
        totalDuration: TimeInterval = 300,
        pausedRemaining: TimeInterval? = nil,
        pausedAt: Date? = nil
    ) -> TimerInfo {
        TimerInfo(
            label: label,
            endDate: endDate,
            totalDuration: totalDuration,
            pausedRemaining: pausedRemaining,
            pausedAt: pausedAt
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

    private func makeNowPlaying(
        title: String = "Track",
        timestamp: Date = t0,
        isPlaying: Bool
    ) -> NowPlayingInfo {
        NowPlayingInfo(
            title: title,
            artist: "Artist",
            elapsedTimestamp: timestamp,
            isPlaying: isPlaying
        )
    }

    // MARK: - Part A: ExternalActivityRequest.parse(_:)

    @Test func parseMinimalAndFullUpdateRequests() throws {
        // Minimal valid update: id + title; action defaults to .update, state defaults to .running
        let minimalURL = try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "build"),
            URLQueryItem(name: "title", value: "Building"),
        ])
        let minimal = try parseSuccess(minimalURL)
        #expect(minimal.id == "build")
        #expect(minimal.action == .update)
        #expect(minimal.title == "Building")
        #expect(minimal.subtitle == nil)
        #expect(minimal.progress == nil)
        #expect(minimal.state == .running)
        #expect(minimal.openURL == nil)

        // Idempotent repeated parse of the same URL
        let minimalRepeat = try parseSuccess(minimalURL)
        #expect(minimalRepeat.id == minimal.id)
        #expect(minimalRepeat.action == minimal.action)
        #expect(minimalRepeat.title == minimal.title)
        #expect(minimalRepeat.state == minimal.state)

        // Full valid update with all optional parameters, including an open URL that has query params
        let targetURL = "https://ci.example.com/builds/42?tab=logs&follow=1"
        let fullURL = try makeActivityURL(queryItems: [
            URLQueryItem(name: "action", value: "update"),
            URLQueryItem(name: "id", value: "claude-code_1.0"),
            URLQueryItem(name: "title", value: "Running tests"),
            URLQueryItem(name: "subtitle", value: "12 of 30 passed"),
            URLQueryItem(name: "symbol", value: "hammer"),
            URLQueryItem(name: "progress", value: "0.4"),
            URLQueryItem(name: "state", value: "running"),
            URLQueryItem(name: "open", value: targetURL),
        ])
        let full = try parseSuccess(fullURL)
        #expect(full.id == "claude-code_1.0")
        #expect(full.action == .update)
        #expect(full.title == "Running tests")
        #expect(full.subtitle == "12 of 30 passed")
        #expect(full.symbol == "hammer")
        #expect(full.progress == 0.4)
        #expect(full.state == .running)
        #expect(full.openURL == URL(string: targetURL))
    }

    @Test func parseRejectsWrongSchemeHostOrEmptyQuery() throws {
        let validItems = [
            URLQueryItem(name: "id", value: "build"),
            URLQueryItem(name: "title", value: "Building"),
        ]

        expectFailure(try makeActivityURL(scheme: "https", host: "activity", queryItems: validItems))
        expectFailure(try makeActivityURL(scheme: "http", host: "activity", queryItems: validItems))
        expectFailure(try makeActivityURL(scheme: "other", host: "activity", queryItems: validItems))
        expectFailure(try makeActivityURL(scheme: "notchisland", host: "other", queryItems: validItems))
        expectFailure(try makeActivityURL(scheme: "notchisland", host: "", queryItems: validItems))
        expectFailure(try makeActivityURL(scheme: "notchisland", host: "activity", queryItems: nil))
        expectFailure(try makeActivityURL(scheme: "notchisland", host: "activity", queryItems: []))
    }

    @Test func parseValidatesIDPatternAndLengthBoundaries() throws {
        // Valid boundaries: 1 char, all allowed character classes, exact 64 chars
        let validIDs = [
            "a",
            "Z",
            "0",
            ".",
            "_",
            "-",
            "AZaz09._-",
            String(repeating: "a", count: 64),
        ]
        for id in validIDs {
            let url = try makeActivityURL(queryItems: [
                URLQueryItem(name: "id", value: id),
                URLQueryItem(name: "title", value: "Task"),
            ])
            let req = try parseSuccess(url)
            #expect(req.id == id)
        }

        // Missing id
        expectFailure(try makeActivityURL(queryItems: [
            URLQueryItem(name: "title", value: "Task"),
        ]))

        // Invalid ids: empty, 65 chars, disallowed characters, unicode
        let invalidIDs = [
            "",
            String(repeating: "a", count: 65),
            "my build",
            "a/b",
            "a:b",
            "build@1",
            "build!1",
            "build?1",
            "build#1",
            "build\n1",
            "build🚀",
            "café",
            "   ",
        ]
        for id in invalidIDs {
            let url = try makeActivityURL(queryItems: [
                URLQueryItem(name: "id", value: id),
                URLQueryItem(name: "title", value: "Task"),
            ])
            expectFailure(url)
        }
    }

    @Test func parseValidatesActionAndTitleRequirement() throws {
        // action=end succeeds without title
        let endNoTitle = try makeActivityURL(queryItems: [
            URLQueryItem(name: "action", value: "end"),
            URLQueryItem(name: "id", value: "build"),
        ])
        let endReq = try parseSuccess(endNoTitle)
        #expect(endReq.id == "build")
        #expect(endReq.action == .end)

        // action=end also succeeds with empty title
        let endEmptyTitle = try makeActivityURL(queryItems: [
            URLQueryItem(name: "action", value: "end"),
            URLQueryItem(name: "id", value: "build"),
            URLQueryItem(name: "title", value: ""),
        ])
        let endEmptyReq = try parseSuccess(endEmptyTitle)
        #expect(endEmptyReq.id == "build")
        #expect(endEmptyReq.action == .end)

        // action=end still requires a valid id
        expectFailure(try makeActivityURL(queryItems: [
            URLQueryItem(name: "action", value: "end"),
        ]))
        expectFailure(try makeActivityURL(queryItems: [
            URLQueryItem(name: "action", value: "end"),
            URLQueryItem(name: "id", value: "bad id!"),
        ]))

        // Update (default or explicit) fails when title is missing, empty, or whitespace-only
        expectFailure(try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "build"),
        ]))
        expectFailure(try makeActivityURL(queryItems: [
            URLQueryItem(name: "action", value: "update"),
            URLQueryItem(name: "id", value: "build"),
        ]))
        expectFailure(try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "build"),
            URLQueryItem(name: "title", value: ""),
        ]))
        expectFailure(try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "build"),
            URLQueryItem(name: "title", value: "   \t\n  "),
        ]))

        // Unknown action values fail
        for badAction in ["delete", "remove", "start", "stop", "cancel"] {
            expectFailure(try makeActivityURL(queryItems: [
                URLQueryItem(name: "action", value: badAction),
                URLQueryItem(name: "id", value: "build"),
                URLQueryItem(name: "title", value: "Building"),
            ]))
        }
    }

    @Test func parseTrimsAndTruncatesTitleAndSubtitleToContractLimits() throws {
        // Trimming whitespace
        let trimmedURL = try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "trim"),
            URLQueryItem(name: "title", value: "  \tBuilding app\n  "),
            URLQueryItem(name: "subtitle", value: "\n  Step 2 of 5 \t "),
        ])
        let trimmed = try parseSuccess(trimmedURL)
        #expect(trimmed.title == "Building app")
        #expect(trimmed.subtitle == "Step 2 of 5")

        // Exact boundaries (60 and 80) preserved in full, even with surrounding whitespace
        let exactTitle = String(repeating: "t", count: 60)
        let exactSubtitle = String(repeating: "s", count: 80)
        let exactURL = try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "exact"),
            URLQueryItem(name: "title", value: "   \(exactTitle)   "),
            URLQueryItem(name: "subtitle", value: "  \(exactSubtitle)  "),
        ])
        let exact = try parseSuccess(exactURL)
        #expect(exact.title == exactTitle)
        #expect(exact.subtitle == exactSubtitle)

        // Over-limit strings truncated to 60 / 80 characters
        let overTitle = exactTitle + "EXTRA-TITLE-CHARS"
        let overSubtitle = exactSubtitle + "EXTRA-SUBTITLE-CHARS"
        let overURL = try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "over"),
            URLQueryItem(name: "title", value: overTitle),
            URLQueryItem(name: "subtitle", value: overSubtitle),
        ])
        let over = try parseSuccess(overURL)
        #expect(over.title == exactTitle)
        #expect(over.subtitle == exactSubtitle)

        // Multi-byte / Unicode characters truncate cleanly to 60 / 80 characters
        let emojiTitle = String(repeating: "🚀", count: 65)
        let emojiSubtitle = String(repeating: "é", count: 85)
        let unicodeURL = try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "unicode"),
            URLQueryItem(name: "title", value: emojiTitle),
            URLQueryItem(name: "subtitle", value: emojiSubtitle),
        ])
        let unicode = try parseSuccess(unicodeURL)
        #expect(unicode.title == String(repeating: "🚀", count: 60))
        #expect(unicode.subtitle == String(repeating: "é", count: 80))

        // Whitespace-only subtitle does not retain whitespace
        let blankSubURL = try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "blank-sub"),
            URLQueryItem(name: "title", value: "Build"),
            URLQueryItem(name: "subtitle", value: "   \t  "),
        ])
        let blankSub = try parseSuccess(blankSubURL)
        #expect((blankSub.subtitle ?? "").isEmpty)
    }

    @Test func parseValidatesProgressRangeAndFormatting() throws {
        // Valid values across 0...1 including exact endpoints
        let validProgress: [(String, Double)] = [
            ("0", 0.0),
            ("0.0", 0.0),
            ("0.25", 0.25),
            ("0.5", 0.5),
            ("0.999", 0.999),
            ("1", 1.0),
            ("1.0", 1.0),
        ]
        for (raw, expected) in validProgress {
            let url = try makeActivityURL(queryItems: [
                URLQueryItem(name: "id", value: "prog"),
                URLQueryItem(name: "title", value: "Working"),
                URLQueryItem(name: "progress", value: raw),
            ])
            let req = try parseSuccess(url)
            #expect(req.progress == expected)
        }

        // Invalid / out-of-range values
        let invalidProgress = ["-0.001", "-1", "1.001", "2", "100", "abc", "50%", "nan", "NaN", "inf", "-inf", "infinity"]
        for raw in invalidProgress {
            let url = try makeActivityURL(queryItems: [
                URLQueryItem(name: "id", value: "prog"),
                URLQueryItem(name: "title", value: "Working"),
                URLQueryItem(name: "progress", value: raw),
            ])
            expectFailure(url)
        }
    }

    @Test func parseValidatesStateValues() throws {
        let validStates: [(String, ExternalActivity.State)] = [
            ("running", .running),
            ("succeeded", .succeeded),
            ("failed", .failed),
        ]
        for (raw, expected) in validStates {
            let url = try makeActivityURL(queryItems: [
                URLQueryItem(name: "id", value: "st"),
                URLQueryItem(name: "title", value: "Job"),
                URLQueryItem(name: "state", value: raw),
            ])
            let req = try parseSuccess(url)
            #expect(req.state == expected)
        }

        for badState in ["done", "success", "error", "pending", "cancelled", "unknown"] {
            let url = try makeActivityURL(queryItems: [
                URLQueryItem(name: "id", value: "st"),
                URLQueryItem(name: "title", value: "Job"),
                URLQueryItem(name: "state", value: badState),
            ])
            expectFailure(url)
        }
    }

    @Test func parseValidatesOpenURLSchemesAndRejectsDisallowedSchemes() throws {
        let allowedOpenURLs = [
            "https://example.com/builds/1",
            "http://localhost:3000/status",
            "file:///Users/test/output.log",
        ]
        for raw in allowedOpenURLs {
            let url = try makeActivityURL(queryItems: [
                URLQueryItem(name: "id", value: "open-ok"),
                URLQueryItem(name: "title", value: "Openable"),
                URLQueryItem(name: "open", value: raw),
            ])
            let req = try parseSuccess(url)
            #expect(req.openURL == URL(string: raw))
        }

        // Forbidden schemes (lowercase and mixed/uppercase) + scheme-less / malformed values
        let rejectedOpenURLs = [
            "vscode://file/Users/test/project",
            "slack://open?team=T123",
            "zed://file/tmp/main.swift",
            "zoommtg://zoom.us/join?confno=123",
            "msteams:/l/meetup-join/abc",
            "notchisland://activity?id=loop&title=Loop",
            "NotchIsland://activity?id=loop&title=Loop",
            "NOTCHISLAND://settings",
            "javascript:alert(1)",
            "JavaScript:void(0)",
            "JAVASCRIPT:alert(document.cookie)",
            "data:text/html,<script>alert(1)</script>",
            "DATA:text/plain;base64,SGVsbG8=",
            "Data:text/plain,hello",
            "/Users/test/file.txt",
            "example.com/no-scheme",
            "not a valid url",
        ]
        for raw in rejectedOpenURLs {
            let url = try makeActivityURL(queryItems: [
                URLQueryItem(name: "id", value: "open-bad"),
                URLQueryItem(name: "title", value: "Blocked"),
                URLQueryItem(name: "open", value: raw),
            ])
            expectFailure(url)
        }
    }

    @Test func parseSupportsConcurrentCallsSafely() async throws {
        let validURL = try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "concurrent-ok"),
            URLQueryItem(name: "title", value: "Parallel build"),
            URLQueryItem(name: "progress", value: "0.75"),
            URLQueryItem(name: "state", value: "running"),
        ])
        let invalidURL = try makeActivityURL(queryItems: [
            URLQueryItem(name: "id", value: "concurrent-bad"),
            URLQueryItem(name: "title", value: "Blocked"),
            URLQueryItem(name: "open", value: "javascript:alert(1)"),
        ])

        let outcomes = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<24 {
                let isValid = i.isMultiple(of: 2)
                let url = isValid ? validURL : invalidURL
                group.addTask {
                    switch ExternalActivityRequest.parse(url) {
                    case .success(let req):
                        return isValid && req.id == "concurrent-ok" && req.progress == 0.75
                    case .failure:
                        return !isValid
                    }
                }
            }
            var collected: [Bool] = []
            for await ok in group {
                collected.append(ok)
            }
            return collected
        }

        #expect(outcomes.count == 24)
        #expect(outcomes.allSatisfy { $0 })
    }

    // MARK: - Part B: ActivityCenter Priority & Expiry for .external

    @Test func externalKindIntegrationEmptyStateAndIdempotentRemove() {
        let ext = makeExternal(id: "job", title: "Job", updated: Self.t0)
        let live = LiveActivity.external(ext)
        #expect(live.kind == .external)
        #expect(LiveActivityKind.allCases.contains(.external))

        var center = ActivityCenter()
        #expect(center.primary(now: Self.t0) == nil)
        #expect(center.ordered(now: Self.t0).isEmpty)

        // Idempotent remove when absent
        center.remove(.external)
        center.remove(.external)
        #expect(center.primary(now: Self.t0) == nil)

        // Adding external alongside another activity, then removing .external leaves other intact
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: true))
        center.update(playing, now: Self.t0)
        center.update(live, now: Self.t0)
        #expect(center.primary(now: Self.t0) == live)

        center.remove(.external)
        center.remove(.external)
        #expect(center.primary(now: Self.t0) == playing)
        #expect(!center.ordered(now: Self.t0).contains(live))
    }

    @Test func runningExternalRanksAfterTimerAndBeforeUpcomingEventAndMedia() {
        let now = Self.t0
        let runningTimer = LiveActivity.timer(makeTimer(endDate: now.addingTimeInterval(60), totalDuration: 60))
        let external = LiveActivity.external(makeExternal(id: "build", title: "Compiling", state: .running, updated: now))
        let imminentEvent = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(60)))
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: now, isPlaying: true))

        var center = ActivityCenter()
        center.update(imminentEvent, now: now)
        center.update(playing, now: now)
        center.update(external, now: now)
        center.update(runningTimer, now: now)

        // 1. Running timer beats running external
        #expect(center.primary(now: now) == runningTimer)

        // 2. Once timer reaches 0, running external beats imminent event (and playing media)
        let afterTimer = now.addingTimeInterval(60)
        #expect(center.primary(now: afterTimer) == external)

        // 3. Also beats upcoming event in [-15m, -5m), paused timer (< 30 s), and paused media (< 30 s)
        var centerPaused = ActivityCenter()
        let pausedTimer = LiveActivity.timer(makeTimer(endDate: now, pausedRemaining: 120, pausedAt: now))
        let pausedMedia = LiveActivity.nowPlaying(makeNowPlaying(timestamp: now, isPlaying: false))
        let farEvent = LiveActivity.upcomingEvent(makeEvent(id: "evt-2", start: now.addingTimeInterval(600)))
        centerPaused.update(pausedTimer, now: now)
        centerPaused.update(pausedMedia, now: now)
        centerPaused.update(farEvent, now: now)
        centerPaused.update(external, now: now)
        #expect(centerPaused.primary(now: now.addingTimeInterval(5)) == external)
    }

    @Test func runningExternalPrimaryTenMinuteWindowAndRefresh() {
        let t0 = Self.t0
        let external = LiveActivity.external(makeExternal(id: "build", title: "Build", state: .running, updated: t0))
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: t0, isPlaying: true))

        var center = ActivityCenter()
        center.update(playing, now: t0)
        center.update(external, now: t0)

        // Within 10 minutes -> primary
        #expect(center.primary(now: t0) == external)
        #expect(center.primary(now: t0.addingTimeInterval(300)) == external)
        #expect(center.primary(now: t0.addingTimeInterval(599.9)) == external)

        // Past 10 minutes -> drops out of primary, falls back to playing media
        #expect(center.primary(now: t0.addingTimeInterval(600.1)) == playing)
        #expect(center.primary(now: t0.addingTimeInterval(900)) == playing)

        // Still present in ordered(now:) between 10 min and 30 min (not yet expired)
        #expect(center.ordered(now: t0.addingTimeInterval(900)).contains(external))

        // Solo external past 10 minutes -> primary is nil
        var solo = ActivityCenter()
        solo.update(external, now: t0)
        #expect(solo.primary(now: t0.addingTimeInterval(600.1)) == nil)
        #expect(solo.ordered(now: t0.addingTimeInterval(600.1)).contains(external))

        // Refreshing the same id resets its 10-minute primary window
        let refreshedTime = t0.addingTimeInterval(900)
        let refreshed = LiveActivity.external(makeExternal(id: "build", title: "Build step 2", state: .running, updated: refreshedTime))
        center.update(refreshed, now: refreshedTime)
        #expect(center.primary(now: refreshedTime) == refreshed)
        #expect(center.primary(now: refreshedTime.addingTimeInterval(599.9)) == refreshed)
        #expect(center.primary(now: refreshedTime.addingTimeInterval(600.1)) == playing)
    }

    @Test func succeededAndFailedExternalStayPrimaryForEightSecondsThenDropOut() {
        for terminalState: ExternalActivity.State in [.succeeded, .failed] {
            let t0 = Self.t0
            let runningTimer = LiveActivity.timer(makeTimer(endDate: t0.addingTimeInterval(2), totalDuration: 60))
            let imminentEvent = LiveActivity.upcomingEvent(makeEvent(start: t0.addingTimeInterval(60)))
            let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: t0, isPlaying: true))
            let finished = LiveActivity.external(makeExternal(
                id: "deploy",
                title: "Deploy",
                state: terminalState,
                updated: t0
            ))

            var center = ActivityCenter()
            center.update(runningTimer, now: t0)
            center.update(imminentEvent, now: t0)
            center.update(playing, now: t0)
            center.update(finished, now: t0)

            // Still loses to a running timer
            #expect(center.primary(now: t0.addingTimeInterval(1)) == runningTimer)

            // Once timer ends, stays primary up to 8 s after updated (beating imminent event & playing media)
            #expect(center.primary(now: t0.addingTimeInterval(2)) == finished)
            #expect(center.primary(now: t0.addingTimeInterval(7.9)) == finished)

            // Past 8 s after updated -> drops out of primary, falls back to imminent event
            #expect(center.primary(now: t0.addingTimeInterval(8.1)) == imminentEvent)

            // Still present in ordered(now:) before 30-minute expiry
            #expect(center.ordered(now: t0.addingTimeInterval(60)).contains(finished))

            // Solo finished activity returns nil after 8 s
            var solo = ActivityCenter()
            solo.update(finished, now: t0)
            #expect(solo.primary(now: t0) == finished)
            #expect(solo.primary(now: t0.addingTimeInterval(7.9)) == finished)
            #expect(solo.primary(now: t0.addingTimeInterval(8.1)) == nil)
        }
    }

    @Test func transitionFromRunningToFinishedStartsEightSecondWindowFromNewUpdate() {
        let t0 = Self.t0
        let running = LiveActivity.external(makeExternal(id: "ci", title: "CI", state: .running, updated: t0))
        let tFinish = t0.addingTimeInterval(120)
        let succeeded = LiveActivity.external(makeExternal(id: "ci", title: "CI", state: .succeeded, updated: tFinish))

        var center = ActivityCenter()
        center.update(running, now: t0)
        #expect(center.primary(now: t0.addingTimeInterval(60)) == running)

        center.update(succeeded, now: tFinish)
        #expect(center.primary(now: tFinish) == succeeded)
        #expect(center.primary(now: tFinish.addingTimeInterval(7.9)) == succeeded)
        #expect(center.primary(now: tFinish.addingTimeInterval(8.1)) == nil)
    }

    @Test func multipleExternalsMostRecentlyUpdatedWinsAndFallsBackWhenOtherDropsOut() {
        let t0 = Self.t0
        let a = LiveActivity.external(makeExternal(id: "a", title: "Build A", state: .running, updated: t0))
        let b = LiveActivity.external(makeExternal(id: "b", title: "Build B", state: .running, updated: t0.addingTimeInterval(10)))
        let c = LiveActivity.external(makeExternal(id: "c", title: "Build C", state: .running, updated: t0.addingTimeInterval(5)))

        // Insertion order must not matter: most recently updated wins
        var center = ActivityCenter()
        center.update(b, now: t0.addingTimeInterval(10))
        center.update(a, now: t0.addingTimeInterval(10))
        center.update(c, now: t0.addingTimeInterval(10))
        #expect(center.primary(now: t0.addingTimeInterval(10)) == b)

        // Updating an older id with an even newer timestamp makes it win
        let aUpdated = LiveActivity.external(makeExternal(id: "a", title: "Build A v2", state: .running, updated: t0.addingTimeInterval(20)))
        center.update(aUpdated, now: t0.addingTimeInterval(20))
        #expect(center.primary(now: t0.addingTimeInterval(20)) == aUpdated)

        // When the newest activity finishes and ages past 8 s, primary falls back to the next eligible running external
        let aDone = LiveActivity.external(makeExternal(id: "a", title: "Build A v2", state: .succeeded, updated: t0.addingTimeInterval(30)))
        center.update(aDone, now: t0.addingTimeInterval(30))
        #expect(center.primary(now: t0.addingTimeInterval(38.1)) == b)

        // Multiple finished externals within 8 s: most recently updated wins
        var finishedCenter = ActivityCenter()
        let f1 = LiveActivity.external(makeExternal(id: "f1", title: "First", state: .succeeded, updated: t0))
        let f2 = LiveActivity.external(makeExternal(id: "f2", title: "Second", state: .failed, updated: t0.addingTimeInterval(3)))
        finishedCenter.update(f2, now: t0.addingTimeInterval(3))
        finishedCenter.update(f1, now: t0.addingTimeInterval(3))
        #expect(finishedCenter.primary(now: t0.addingTimeInterval(5)) == f2)
        #expect(finishedCenter.primary(now: t0.addingTimeInterval(10.9)) == f2)
        #expect(finishedCenter.primary(now: t0.addingTimeInterval(11.1)) == nil)

        // Stale running external (> 10 min) loses to a fresh finished external (< 8 s)
        var mixedCenter = ActivityCenter()
        let staleRunning = LiveActivity.external(makeExternal(id: "stale", title: "Stale", state: .running, updated: t0))
        let freshDone = LiveActivity.external(makeExternal(id: "fresh", title: "Fresh", state: .succeeded, updated: t0.addingTimeInterval(650)))
        mixedCenter.update(staleRunning, now: t0)
        mixedCenter.update(freshDone, now: t0.addingTimeInterval(650))
        #expect(mixedCenter.primary(now: t0.addingTimeInterval(652)) == freshDone)
        #expect(mixedCenter.primary(now: t0.addingTimeInterval(658.1)) == nil)
    }

    @Test func externalActivitiesExpireAfterThirtyMinutes() {
        for state: ExternalActivity.State in [.running, .succeeded, .failed] {
            let t0 = Self.t0
            let ext = LiveActivity.external(makeExternal(id: "exp-\(state.rawValue)", title: "Task", state: state, updated: t0))
            let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: t0, isPlaying: true))

            var center = ActivityCenter()
            center.update(playing, now: t0)
            center.update(ext, now: t0)

            // Just before 30 minutes (1799.9 s): still present in ordered(now:)
            #expect(center.ordered(now: t0.addingTimeInterval(1799.9)).contains(ext))

            // Past 30 minutes (1800.1 s): expired and gone from ordered(now:) & primary(now:); other activities unaffected
            let afterExpiry = t0.addingTimeInterval(1800.1)
            #expect(!center.ordered(now: afterExpiry).contains(ext))
            #expect(center.primary(now: afterExpiry) == playing)
            #expect(center.ordered(now: afterExpiry).contains(playing))
        }

        // Independent expiry across multiple externals + expiry reset on refresh
        let t0 = Self.t0
        let oldExt = LiveActivity.external(makeExternal(id: "old", title: "Old", state: .running, updated: t0))
        let newerExt = LiveActivity.external(makeExternal(id: "new", title: "New", state: .running, updated: t0.addingTimeInterval(1200)))

        var multi = ActivityCenter()
        multi.update(oldExt, now: t0)
        multi.update(newerExt, now: t0.addingTimeInterval(1200))

        // At t0 + 1805: oldExt (> 30 min) is expired; newerExt (10 min 5 s) is still alive in ordered(now:)
        let tCheck = t0.addingTimeInterval(1805)
        let orderedMid = multi.ordered(now: tCheck)
        #expect(!orderedMid.contains(oldExt))
        #expect(orderedMid.contains(newerExt))

        // Refreshing newerExt before its 30-min mark extends its lifetime
        let tRefresh = t0.addingTimeInterval(2900)
        let newerRefreshed = LiveActivity.external(makeExternal(id: "new", title: "New v2", state: .running, updated: tRefresh))
        multi.update(newerRefreshed, now: tRefresh)
        #expect(multi.ordered(now: t0.addingTimeInterval(3100)).contains(newerRefreshed))
        #expect(multi.primary(now: t0.addingTimeInterval(3100)) == newerRefreshed)

        // Past 30 min after refresh -> expired
        #expect(multi.ordered(now: tRefresh.addingTimeInterval(1800.1)).isEmpty)
        #expect(multi.primary(now: tRefresh.addingTimeInterval(1800.1)) == nil)
    }

    @Test func activityCenterExternalValueSemanticsAndConcurrentReads() async {
        let t0 = Self.t0
        let running = LiveActivity.external(makeExternal(id: "run", title: "Running", state: .running, updated: t0))
        let done = LiveActivity.external(makeExternal(id: "done", title: "Done", state: .succeeded, updated: t0))

        var original = ActivityCenter()
        original.update(running, now: t0)

        var copy = original
        #expect(copy == original)
        copy.update(done, now: t0.addingTimeInterval(1))
        #expect(copy != original)
        #expect(original.ordered(now: t0) == [running])

        let snapshot = original
        let offsets: [TimeInterval] = [0, 60, 599.9, 600.1, 1799.9, 1800.1]
        let results = await withTaskGroup(of: (TimeInterval, Bool, Bool).self) { group in
            for offset in offsets {
                group.addTask {
                    let query = t0.addingTimeInterval(offset)
                    let isPrimary = snapshot.primary(now: query) == running
                    let inOrdered = snapshot.ordered(now: query).contains(running)
                    return (offset, isPrimary, inOrdered)
                }
            }
            var collected: [(TimeInterval, Bool, Bool)] = []
            for await row in group {
                collected.append(row)
            }
            return collected
        }

        #expect(results.count == offsets.count)
        for (offset, isPrimary, inOrdered) in results {
            #expect(isPrimary == (offset < 600))
            #expect(inOrdered == (offset < 1800))
        }
    }
}
