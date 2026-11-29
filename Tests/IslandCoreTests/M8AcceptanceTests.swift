import Foundation
import Testing
@testable import IslandCore

@Suite("M8 Agent Activities & System Stats Acceptance")
struct M8AcceptanceTests {
    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Helpers

    private func makeAgentURL(
        scheme: String = "notchisland",
        host: String = "agent",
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

    private func parseEvent(
        kind: String = "claude",
        session: String = "sess-1",
        state: String? = "working",
        project: String? = nil,
        detail: String? = nil,
        host: String? = nil,
        action: String? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> AgentEvent {
        var items = [
            URLQueryItem(name: "kind", value: kind),
            URLQueryItem(name: "session", value: session),
        ]
        if let state { items.append(URLQueryItem(name: "state", value: state)) }
        if let project { items.append(URLQueryItem(name: "project", value: project)) }
        if let detail { items.append(URLQueryItem(name: "detail", value: detail)) }
        if let host { items.append(URLQueryItem(name: "host", value: host)) }
        if let action { items.append(URLQueryItem(name: "action", value: action)) }

        let url = try makeAgentURL(queryItems: items)
        switch AgentEvent.parse(url) {
        case .success(let event):
            return event
        case .failure(let error):
            Issue.record("Expected success for \(url.absoluteString), got \(error)", sourceLocation: sourceLocation)
            throw error
        }
    }

    private func expectParseError(
        _ url: URL,
        equals expected: AgentEventError,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        switch AgentEvent.parse(url) {
        case .success(let event):
            Issue.record(
                "Expected failure .\(expected) for \(url.absoluteString), got success: \(event)",
                sourceLocation: sourceLocation
            )
        case .failure(let actual):
            #expect(actual == expected, sourceLocation: sourceLocation)
        }
    }

    /// Builds an `AgentSession` via the public `AgentEvent.parse` + `AgentBoard.apply` pipeline
    /// so tests do not depend on internal `AgentSession` initializer signatures.
    private func makeSession(
        kind: AgentKind = .claude,
        sessionID: String = "s1",
        state: AgentState = .working,
        project: String? = "notch-island",
        detail: String? = nil,
        host: String? = "com.apple.Terminal",
        startedAt: Date = t0,
        finishedAt: Date? = nil
    ) throws -> AgentSession {
        var board = AgentBoard()
        let startEvent = try parseEvent(
            kind: kind.rawValue,
            session: sessionID,
            state: "working",
            project: project,
            detail: state == .working ? detail : nil,
            host: host
        )
        _ = board.apply(startEvent, now: startedAt)

        if state != .working {
            let nextTime = finishedAt ?? startedAt
            let nextEvent = try parseEvent(
                kind: kind.rawValue,
                session: sessionID,
                state: state.rawValue,
                project: project,
                detail: detail,
                host: host
            )
            _ = board.apply(nextEvent, now: nextTime)
        }

        return try #require(board.sessions.first)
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

    private func makeExternal(
        id: String = "build",
        title: String = "Building",
        state: ExternalActivity.State = .running,
        updated: Date = t0,
        isInternal: Bool? = nil
    ) -> ExternalActivity {
        ExternalActivity(
            id: id,
            title: title,
            state: state,
            updated: updated,
            isInternal: isInternal
        )
    }

    // MARK: - Part A: AgentEvent.parse(_:)

    @Test func parseAcceptsValidFullMinimalAndEndURLs() throws {
        // Full URL across all kinds and states
        let fullURL = try makeAgentURL(queryItems: [
            URLQueryItem(name: "kind", value: "claude"),
            URLQueryItem(name: "session", value: "abc-123_4.5"),
            URLQueryItem(name: "state", value: "needsInput"),
            URLQueryItem(name: "project", value: "notch-island"),
            URLQueryItem(name: "detail", value: "Needs permission"),
            URLQueryItem(name: "host", value: "com.mitchellh.ghostty"),
        ])
        let full = try AgentEvent.parse(fullURL).get()
        #expect(full.kind == .claude)
        #expect(full.sessionID == "abc-123_4.5")
        #expect(full.state == .needsInput)
        #expect(full.project == "notch-island")
        #expect(full.detail == "Needs permission")
        #expect(full.hostBundleID == "com.mitchellh.ghostty")
        #expect(full.end == false)

        // Idempotent repeat parse
        #expect(try AgentEvent.parse(fullURL).get() == full)

        // All AgentKind values
        for kind in AgentKind.allCases {
            let event = try parseEvent(kind: kind.rawValue, session: "k1", state: "working")
            #expect(event.kind == kind)
        }

        // All AgentState values
        let states: [(String, AgentState)] = [
            ("working", .working),
            ("needsInput", .needsInput),
            ("done", .done),
            ("failed", .failed),
        ]
        for (raw, expected) in states {
            let event = try parseEvent(kind: "codex", session: "s1", state: raw)
            #expect(event.state == expected)
            #expect(event.end == false)
        }

        // Minimal URL with omitted state and optional fields (valid so AgentBoard can default or preserve state)
        let minimal = try parseEvent(kind: "other", session: "min-1", state: nil)
        #expect(minimal.kind == .other)
        #expect(minimal.sessionID == "min-1")
        #expect(minimal.state == nil)
        #expect(minimal.project == nil)
        #expect(minimal.detail == nil)
        #expect(minimal.hostBundleID == nil)
        #expect(minimal.end == false)

        // End action with omitted state
        let endEvent = try parseEvent(kind: "claude", session: "done-1", state: nil, action: "end")
        #expect(endEvent.kind == .claude)
        #expect(endEvent.sessionID == "done-1")
        #expect(endEvent.state == nil)
        #expect(endEvent.end == true)
    }

    @Test func parseRejectsWrongSchemeHostOrPath() throws {
        let validItems = [
            URLQueryItem(name: "kind", value: "claude"),
            URLQueryItem(name: "session", value: "s1"),
            URLQueryItem(name: "state", value: "working"),
        ]

        expectParseError(try makeAgentURL(scheme: "https", host: "agent", queryItems: validItems), equals: .invalidURL)
        expectParseError(try makeAgentURL(scheme: "http", host: "agent", queryItems: validItems), equals: .invalidURL)
        expectParseError(try makeAgentURL(scheme: "other", host: "agent", queryItems: validItems), equals: .invalidURL)
        expectParseError(try makeAgentURL(scheme: "notchisland", host: "activity", queryItems: validItems), equals: .invalidURL)
        expectParseError(try makeAgentURL(scheme: "notchisland", host: "other", queryItems: validItems), equals: .invalidURL)
        expectParseError(try makeAgentURL(scheme: "notchisland", host: "", queryItems: validItems), equals: .invalidURL)
        expectParseError(try makeAgentURL(scheme: "notchisland", host: "agent", path: "/extra", queryItems: validItems), equals: .invalidURL)
    }

    @Test func parseRejectsMissingOrInvalidKind() throws {
        // Missing kind
        expectParseError(
            try makeAgentURL(queryItems: [
                URLQueryItem(name: "session", value: "s1"),
                URLQueryItem(name: "state", value: "working"),
            ]),
            equals: .invalidKind
        )

        for badKind in ["", "cursor", "gemini", "Claude", "CODEX", "agent"] {
            expectParseError(
                try makeAgentURL(queryItems: [
                    URLQueryItem(name: "kind", value: badKind),
                    URLQueryItem(name: "session", value: "s1"),
                    URLQueryItem(name: "state", value: "working"),
                ]),
                equals: .invalidKind
            )
        }
    }

    @Test func parseValidatesSessionIDRegexAndLengthBoundaries() throws {
        // Valid boundaries: 1 char, every allowed character class, exact 80 chars
        let validSessions = [
            "a",
            "Z",
            "0",
            ".",
            "_",
            "-",
            "AZaz09._-",
            String(repeating: "s", count: 80),
        ]
        for session in validSessions {
            let event = try parseEvent(kind: "claude", session: session, state: "working")
            #expect(event.sessionID == session)
        }

        // Missing session
        expectParseError(
            try makeAgentURL(queryItems: [
                URLQueryItem(name: "kind", value: "claude"),
                URLQueryItem(name: "state", value: "working"),
            ]),
            equals: .invalidSession
        )

        // Invalid sessions: empty, 81 chars, disallowed characters, unicode
        let invalidSessions = [
            "",
            String(repeating: "s", count: 81),
            "my session",
            "a/b",
            "a:b",
            "s@1",
            "s!1",
            "s?1",
            "s#1",
            "s\n1",
            "café",
            "sess🚀",
        ]
        for badSession in invalidSessions {
            expectParseError(
                try makeAgentURL(queryItems: [
                    URLQueryItem(name: "kind", value: "claude"),
                    URLQueryItem(name: "session", value: badSession),
                    URLQueryItem(name: "state", value: "working"),
                ]),
                equals: .invalidSession
            )
        }
    }

    @Test func parseRejectsInvalidState() throws {
        for badState in ["running", "succeeded", "error", "Working", "needs_input", "idle", "cancelled"] {
            expectParseError(
                try makeAgentURL(queryItems: [
                    URLQueryItem(name: "kind", value: "claude"),
                    URLQueryItem(name: "session", value: "s1"),
                    URLQueryItem(name: "state", value: badState),
                ]),
                equals: .invalidState
            )
        }
    }

    @Test func parseValidatesHostBundleIDRegexAndLengthBoundaries() throws {
        // Valid hosts: 1 char, dots/hyphens/alphanumerics, exact 120 chars
        let validHosts = [
            "a",
            "com.apple.Terminal",
            "dev.warp.Warp-Stable",
            "com.todesktop.230313mzl4w4u92",
            String(repeating: "h", count: 120),
        ]
        for host in validHosts {
            let event = try parseEvent(kind: "claude", session: "s1", state: "working", host: host)
            #expect(event.hostBundleID == host)
        }

        // Invalid hosts: 121 chars, spaces, underscores (not in ^[A-Za-z0-9.-]{1,120}$), slashes, symbols, unicode
        let invalidHosts = [
            String(repeating: "h", count: 121),
            "com.apple Terminal",
            "com.my_app",
            "com/apple/Terminal",
            "com:apple:Terminal",
            "com.app@1",
            "com.app!1",
            "café.app",
        ]
        for badHost in invalidHosts {
            expectParseError(
                try makeAgentURL(queryItems: [
                    URLQueryItem(name: "kind", value: "claude"),
                    URLQueryItem(name: "session", value: "s1"),
                    URLQueryItem(name: "state", value: "working"),
                    URLQueryItem(name: "host", value: badHost),
                ]),
                equals: .invalidHost
            )
        }
    }

    @Test func parseTrimsTruncatesAndStripsControlCharactersInProjectAndDetail() throws {
        // Leading/trailing whitespace trimmed and embedded ASCII control chars stripped
        let dirtyEvent = try parseEvent(
            kind: "claude",
            session: "clean-1",
            state: "needsInput",
            project: "  notch\u{0007}-\u{001B}island\n\r  ",
            detail: "\tNeeds\u{0001} \u{0008}permission\u{007F}\nplease  "
        )
        #expect(dirtyEvent.project == "notch-island")
        #expect(dirtyEvent.detail == "Needs permissionplease")

        // Exact limits (40 for project, 60 for detail) preserved in full
        let exactProject = String(repeating: "p", count: 40)
        let exactDetail = String(repeating: "d", count: 60)
        let exactEvent = try parseEvent(
            kind: "codex",
            session: "exact-1",
            state: "working",
            project: "  \(exactProject)  ",
            detail: "  \(exactDetail)  "
        )
        #expect(exactEvent.project == exactProject)
        #expect(exactEvent.detail == exactDetail)

        // Over-limit strings truncated to 40 / 60 characters
        let overEvent = try parseEvent(
            kind: "codex",
            session: "over-1",
            state: "working",
            project: exactProject + "EXTRA-PROJECT-TEXT",
            detail: exactDetail + "EXTRA-DETAIL-TEXT"
        )
        #expect(overEvent.project == exactProject)
        #expect(overEvent.detail == exactDetail)

        // Multi-byte Unicode truncates by Character count to 40 / 60
        let unicodeEvent = try parseEvent(
            kind: "other",
            session: "uni-1",
            state: "working",
            project: String(repeating: "é", count: 45),
            detail: String(repeating: "✨", count: 65)
        )
        #expect(unicodeEvent.project == String(repeating: "é", count: 40))
        #expect(unicodeEvent.detail == String(repeating: "✨", count: 60))

        // Contract ambiguity: after trimming/stripping control chars, an all-whitespace/control
        // project or detail might become nil or "". Either empty representation is acceptable.
        let blankEvent = try parseEvent(
            kind: "claude",
            session: "blank-1",
            state: "working",
            project: "  \u{0007}\n  ",
            detail: "\r\t\u{001B}  "
        )
        #expect((blankEvent.project ?? "").isEmpty)
        #expect((blankEvent.detail ?? "").isEmpty)
    }

    // MARK: - Part B: AgentBoard & AgentSession

    @Test func agentSessionMetadataIdentityAndCodableRoundTrip() throws {
        #expect(AgentKind.allCases == [.claude, .codex, .other])

        var board = AgentBoard()
        _ = board.apply(try parseEvent(kind: "claude", session: "shared-id", state: "working", project: nil), now: Self.t0)
        _ = board.apply(try parseEvent(kind: "codex", session: "shared-id", state: "working", project: "api"), now: Self.t0.addingTimeInterval(1))
        _ = board.apply(try parseEvent(kind: "other", session: "shared-id", state: "working", project: "cli"), now: Self.t0.addingTimeInterval(2))

        // Same session ID under different kinds produces distinct "<kind>:<session id>" entries
        #expect(board.sessions.count == 3)
        let byID = Dictionary(uniqueKeysWithValues: board.sessions.map { ($0.id, $0) })

        let claude = try #require(byID["claude:shared-id"])
        #expect(claude.displayName == "Claude")
        #expect(claude.symbol == "sparkle")
        #expect(claude.project == "")

        let codex = try #require(byID["codex:shared-id"])
        #expect(codex.displayName == "Codex")
        #expect(codex.symbol == "chevron.left.forwardslash.chevron.right")
        #expect(codex.project == "api")

        let other = try #require(byID["other:shared-id"])
        #expect(other.displayName == "Agent")
        #expect(other.symbol == "terminal.fill")
        #expect(other.project == "cli")

        // Hashable & Codable round-trip
        let set: Set<AgentSession> = [claude, codex, other]
        #expect(set.count == 3)

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(AgentSession.self, from: encoder.encode(codex))
        #expect(decoded == codex)
    }

    @Test func boardStateTransitionsStartedAtResetAndFinishNotices() throws {
        var board = AgentBoard()

        // 1. First event for unknown session with omitted state defaults to .working
        let n0 = board.apply(
            try parseEvent(kind: "claude", session: "run1", state: nil, project: "notch-island"),
            now: Self.t0
        )
        #expect(n0 == nil)
        let s0 = try #require(board.sessions.first)
        #expect(s0.id == "claude:run1")
        #expect(s0.state == .working)
        #expect(s0.startedAt == Self.t0)
        #expect(s0.updatedAt == Self.t0)
        #expect(s0.finishedAt == nil)

        // 2. working -> working keeps startedAt, no finish notice
        let t1 = Self.t0.addingTimeInterval(30)
        #expect(board.apply(try parseEvent(kind: "claude", session: "run1", state: "working"), now: t1) == nil)
        let s1 = try #require(board.sessions.first)
        #expect(s1.startedAt == Self.t0)
        #expect(s1.updatedAt == t1)
        #expect(s1.finishedAt == nil)

        // 3. working -> needsInput keeps startedAt, no finish notice
        let t2 = Self.t0.addingTimeInterval(60)
        #expect(board.apply(try parseEvent(kind: "claude", session: "run1", state: "needsInput", detail: "Needs permission"), now: t2) == nil)
        let s2 = try #require(board.sessions.first)
        #expect(s2.state == .needsInput)
        #expect(s2.startedAt == Self.t0)
        #expect(s2.updatedAt == t2)
        #expect(s2.finishedAt == nil)

        // 4. needsInput -> working keeps startedAt (must NOT reset)
        let t3 = Self.t0.addingTimeInterval(90)
        #expect(board.apply(try parseEvent(kind: "claude", session: "run1", state: "working"), now: t3) == nil)
        let s3 = try #require(board.sessions.first)
        #expect(s3.state == .working)
        #expect(s3.startedAt == Self.t0)
        #expect(s3.updatedAt == t3)
        #expect(s3.finishedAt == nil)

        // 5. working -> done returns finish notice and records finishedAt
        let t4 = Self.t0.addingTimeInterval(150)
        let doneNotice = board.apply(try parseEvent(kind: "claude", session: "run1", state: "done"), now: t4)
        let unwrappedDone = try #require(doneNotice)
        #expect(unwrappedDone.id == "claude:run1")
        #expect(unwrappedDone.state == .done)
        #expect(unwrappedDone.startedAt == Self.t0)
        #expect(unwrappedDone.finishedAt == t4)

        // 6. done -> done does NOT emit a second finish notice
        let t4b = Self.t0.addingTimeInterval(155)
        #expect(board.apply(try parseEvent(kind: "claude", session: "run1", state: "done"), now: t4b) == nil)

        // 7. done -> working starts a new run (startedAt reset to now, finishedAt cleared)
        let t5 = Self.t0.addingTimeInterval(200)
        #expect(board.apply(try parseEvent(kind: "claude", session: "run1", state: "working"), now: t5) == nil)
        let s5 = try #require(board.sessions.first)
        #expect(s5.state == .working)
        #expect(s5.startedAt == t5)
        #expect(s5.updatedAt == t5)
        #expect(s5.finishedAt == nil)

        // 8. working -> failed returns finish notice
        let t6 = Self.t0.addingTimeInterval(240)
        let failNotice = board.apply(try parseEvent(kind: "claude", session: "run1", state: "failed"), now: t6)
        let unwrappedFail = try #require(failNotice)
        #expect(unwrappedFail.state == .failed)
        #expect(unwrappedFail.startedAt == t5)
        #expect(unwrappedFail.finishedAt == t6)

        // 9. failed -> failed and failed -> done do NOT emit finish notices (not coming from working/needsInput)
        #expect(board.apply(try parseEvent(kind: "claude", session: "run1", state: "failed"), now: t6.addingTimeInterval(5)) == nil)
        #expect(board.apply(try parseEvent(kind: "claude", session: "run1", state: "done"), now: t6.addingTimeInterval(10)) == nil)

        // 10. failed -> working starts a new run (startedAt reset, finishedAt cleared)
        var failResetBoard = AgentBoard()
        _ = failResetBoard.apply(try parseEvent(kind: "codex", session: "r2", state: "working"), now: Self.t0)
        _ = failResetBoard.apply(try parseEvent(kind: "codex", session: "r2", state: "failed"), now: Self.t0.addingTimeInterval(10))
        let tRestart = Self.t0.addingTimeInterval(50)
        #expect(failResetBoard.apply(try parseEvent(kind: "codex", session: "r2", state: "working"), now: tRestart) == nil)
        let restarted = try #require(failResetBoard.sessions.first)
        #expect(restarted.state == .working)
        #expect(restarted.startedAt == tRestart)
        #expect(restarted.finishedAt == nil)

        // 11. needsInput -> done and needsInput -> failed both emit finish notices
        var niBoard = AgentBoard()
        _ = niBoard.apply(try parseEvent(kind: "claude", session: "ni-done", state: "needsInput"), now: Self.t0)
        let niDoneNotice = niBoard.apply(try parseEvent(kind: "claude", session: "ni-done", state: "done"), now: Self.t0.addingTimeInterval(20))
        #expect(niDoneNotice?.state == .done)
        #expect(niDoneNotice?.startedAt == Self.t0)
        #expect(niDoneNotice?.finishedAt == Self.t0.addingTimeInterval(20))

        _ = niBoard.apply(try parseEvent(kind: "codex", session: "ni-fail", state: "needsInput"), now: Self.t0)
        let niFailNotice = niBoard.apply(try parseEvent(kind: "codex", session: "ni-fail", state: "failed"), now: Self.t0.addingTimeInterval(25))
        #expect(niFailNotice?.state == .failed)
        #expect(niFailNotice?.startedAt == Self.t0)
        #expect(niFailNotice?.finishedAt == Self.t0.addingTimeInterval(25))

        // Contract ambiguity: when an unknown session's very first event is already .done
        // (e.g. Codex notify hook), the doc says "moves working/needsInput -> done/failed"
        // so whether a finish notice is emitted is ambiguous. We verify the session is created properly.
        var directDoneBoard = AgentBoard()
        _ = directDoneBoard.apply(try parseEvent(kind: "codex", session: "one-shot", state: "done", project: "api"), now: Self.t0)
        let direct = try #require(directDoneBoard.sessions.first)
        #expect(direct.state == .done)
        #expect(direct.finishedAt == Self.t0)
    }

    @Test func boardPreservesOmittedFieldsAndUpdatesProvidedFields() throws {
        var board = AgentBoard()

        _ = board.apply(
            try parseEvent(
                kind: "claude",
                session: "keep",
                state: "working",
                project: "notch-island",
                // Contract privacy rule: detail is a fixed vocabulary, so free text like "Editing tests" is dropped.
                detail: "Working",
                host: "com.apple.Terminal"
            ),
            now: Self.t0
        )

        // Omitting project, detail, and host keeps their previous values
        _ = board.apply(
            try parseEvent(kind: "claude", session: "keep", state: "working"),
            now: Self.t0.addingTimeInterval(10)
        )
        let kept = try #require(board.sessions.first)
        #expect(kept.project == "notch-island")
        #expect(kept.detail == "Working")
        #expect(kept.hostBundleID == "com.apple.Terminal")

        // Omitting state preserves existing state while updating provided fields
        _ = board.apply(
            try parseEvent(kind: "claude", session: "keep", state: "needsInput", detail: "Needs permission"),
            now: Self.t0.addingTimeInterval(20)
        )
        _ = board.apply(
            try parseEvent(kind: "claude", session: "keep", state: nil, project: "new-proj", host: "com.mitchellh.ghostty"),
            now: Self.t0.addingTimeInterval(30)
        )
        let updated = try #require(board.sessions.first)
        #expect(updated.state == .needsInput)
        #expect(updated.project == "new-proj")
        #expect(updated.detail == "Needs permission")
        #expect(updated.hostBundleID == "com.mitchellh.ghostty")
    }

    @Test func boardEndRemoveAndCounts() throws {
        var board = AgentBoard()
        #expect(board.needsInputCount == 0)
        #expect(board.workingCount == 0)

        // end=true on an unknown session does not create one
        #expect(board.apply(try parseEvent(kind: "claude", session: "ghost", state: nil, action: "end"), now: Self.t0) == nil)
        #expect(board.sessions.isEmpty)

        _ = board.apply(try parseEvent(kind: "claude", session: "w1", state: "working"), now: Self.t0)
        _ = board.apply(try parseEvent(kind: "codex", session: "w2", state: "working"), now: Self.t0.addingTimeInterval(1))
        _ = board.apply(try parseEvent(kind: "claude", session: "ni1", state: "needsInput"), now: Self.t0.addingTimeInterval(2))
        _ = board.apply(try parseEvent(kind: "other", session: "d1", state: "done"), now: Self.t0.addingTimeInterval(3))
        _ = board.apply(try parseEvent(kind: "other", session: "f1", state: "failed"), now: Self.t0.addingTimeInterval(4))

        #expect(board.workingCount == 2)
        #expect(board.needsInputCount == 1)

        // end=true removes matching session and returns nil
        #expect(board.apply(try parseEvent(kind: "claude", session: "w1", state: nil, action: "end"), now: Self.t0.addingTimeInterval(5)) == nil)
        #expect(!board.sessions.contains { $0.id == "claude:w1" })
        #expect(board.workingCount == 1)
        #expect(board.needsInputCount == 1)

        // remove(id:) removes existing and is idempotent on missing
        board.remove(id: "claude:ni1")
        board.remove(id: "claude:ni1")
        board.remove(id: "nonexistent:id")
        #expect(!board.sessions.contains { $0.id == "claude:ni1" })
        #expect(board.needsInputCount == 0)
        #expect(board.workingCount == 1)
    }

    @Test func boardSortsNewestUpdatedFirstAndCapsAtTwelveSessions() throws {
        var board = AgentBoard()

        // Insert 15 distinct working sessions at increasing timestamps
        for i in 0..<15 {
            let event = try parseEvent(kind: "claude", session: "s-\(i)", state: "working")
            _ = board.apply(event, now: Self.t0.addingTimeInterval(TimeInterval(i * 10)))
        }

        #expect(board.sessions.count == 12)
        // Newest updatedAt first: s-14 down to s-3; s-0, s-1, s-2 evicted
        let expectedIDs = (3..<15).reversed().map { "claude:s-\($0)" }
        #expect(board.sessions.map(\.id) == expectedIDs)

        // Updating the oldest surviving session moves it to the front
        _ = board.apply(
            try parseEvent(kind: "claude", session: "s-3", state: "working"),
            now: Self.t0.addingTimeInterval(200)
        )
        #expect(board.sessions.count == 12)
        #expect(board.sessions.first?.id == "claude:s-3")
    }

    @Test func boardExpiryWindowsForDoneFailedWorkingAndNeedsInput() throws {
        var board = AgentBoard()

        _ = board.apply(try parseEvent(kind: "claude", session: "done-s", state: "working"), now: Self.t0)
        _ = board.apply(try parseEvent(kind: "claude", session: "done-s", state: "done"), now: Self.t0.addingTimeInterval(10))

        _ = board.apply(try parseEvent(kind: "codex", session: "fail-s", state: "working"), now: Self.t0)
        _ = board.apply(try parseEvent(kind: "codex", session: "fail-s", state: "failed"), now: Self.t0.addingTimeInterval(10))

        _ = board.apply(try parseEvent(kind: "claude", session: "work-s", state: "working"), now: Self.t0)
        _ = board.apply(try parseEvent(kind: "codex", session: "ni-s", state: "needsInput"), now: Self.t0)

        // Just before 30 min after finishedAt (10 + 1799): all 4 survive
        board.expire(now: Self.t0.addingTimeInterval(10 + 1799))
        #expect(board.sessions.count == 4)

        // Just after 30 min after finishedAt (10 + 1801): done & failed dropped; working & needsInput survive
        board.expire(now: Self.t0.addingTimeInterval(10 + 1801))
        #expect(Set(board.sessions.map(\.id)) == ["claude:work-s", "codex:ni-s"])

        // Just before 2 h for working (7199): both survive
        board.expire(now: Self.t0.addingTimeInterval(7199))
        #expect(Set(board.sessions.map(\.id)) == ["claude:work-s", "codex:ni-s"])

        // Just after 2 h for working (7201): working dropped; needsInput survives
        board.expire(now: Self.t0.addingTimeInterval(7201))
        #expect(board.sessions.map(\.id) == ["codex:ni-s"])

        // Just before 6 h for needsInput (21599): survives
        board.expire(now: Self.t0.addingTimeInterval(21599))
        #expect(board.sessions.map(\.id) == ["codex:ni-s"])

        // Just after 6 h for needsInput (21601): dropped
        board.expire(now: Self.t0.addingTimeInterval(21601))
        #expect(board.sessions.isEmpty)

        // Refreshing a working session resets its 2 h expiry window
        var refreshBoard = AgentBoard()
        _ = refreshBoard.apply(try parseEvent(kind: "claude", session: "ref", state: "working"), now: Self.t0)
        let tRefresh = Self.t0.addingTimeInterval(3600)
        _ = refreshBoard.apply(try parseEvent(kind: "claude", session: "ref", state: "working"), now: tRefresh)
        refreshBoard.expire(now: Self.t0.addingTimeInterval(7201))
        #expect(refreshBoard.sessions.map(\.id) == ["claude:ref"])
        refreshBoard.expire(now: tRefresh.addingTimeInterval(7201))
        #expect(refreshBoard.sessions.isEmpty)
    }

    @Test func boardHeadlineUrgencyOrderAndEightSecondFinishWindow() throws {
        var board = AgentBoard()
        #expect(board.headline(now: Self.t0) == nil)

        // 1. Just-finished done/failed within 8 s of finishedAt
        for terminal in ["done", "failed"] {
            var finishBoard = AgentBoard()
            _ = finishBoard.apply(try parseEvent(kind: "claude", session: "fin", state: "working"), now: Self.t0)
            let tFin = Self.t0.addingTimeInterval(60)
            _ = finishBoard.apply(try parseEvent(kind: "claude", session: "fin", state: terminal), now: tFin)

            #expect(finishBoard.headline(now: tFin)?.id == "claude:fin")
            #expect(finishBoard.headline(now: tFin.addingTimeInterval(7.9))?.id == "claude:fin")
            #expect(finishBoard.headline(now: tFin.addingTimeInterval(8.1)) == nil)
        }

        // 2. working beats just-finished done/failed (even when done finished more recently)
        _ = board.apply(try parseEvent(kind: "claude", session: "w-old", state: "working"), now: Self.t0)
        _ = board.apply(try parseEvent(kind: "codex", session: "w-new", state: "working"), now: Self.t0.addingTimeInterval(10))
        _ = board.apply(try parseEvent(kind: "other", session: "just-done", state: "working"), now: Self.t0.addingTimeInterval(5))
        _ = board.apply(try parseEvent(kind: "other", session: "just-done", state: "done"), now: Self.t0.addingTimeInterval(20))

        // Most recent working wins over older working and over just-finished
        #expect(board.headline(now: Self.t0.addingTimeInterval(21))?.id == "codex:w-new")

        // Updating w-old makes it the most recent working
        _ = board.apply(try parseEvent(kind: "claude", session: "w-old", state: "working"), now: Self.t0.addingTimeInterval(25))
        #expect(board.headline(now: Self.t0.addingTimeInterval(26))?.id == "claude:w-old")

        // 3. needsInput beats working (even newer working) and just-finished; oldest needsInput first
        // Contract ambiguity: "needsInput (oldest first)" could sort by updatedAt or startedAt.
        // We construct ni-older with both earlier startedAt and earlier updatedAt than ni-newer.
        _ = board.apply(try parseEvent(kind: "claude", session: "ni-older", state: "needsInput"), now: Self.t0.addingTimeInterval(30))
        _ = board.apply(try parseEvent(kind: "codex", session: "ni-newer", state: "needsInput"), now: Self.t0.addingTimeInterval(40))
        _ = board.apply(try parseEvent(kind: "other", session: "w-newest", state: "working"), now: Self.t0.addingTimeInterval(50))

        #expect(board.headline(now: Self.t0.addingTimeInterval(51))?.id == "claude:ni-older")

        // Removing the oldest needsInput falls back to the next oldest needsInput
        board.remove(id: "claude:ni-older")
        #expect(board.headline(now: Self.t0.addingTimeInterval(52))?.id == "codex:ni-newer")

        // Removing the remaining needsInput falls back to the most recent working session
        board.remove(id: "codex:ni-newer")
        #expect(board.headline(now: Self.t0.addingTimeInterval(53))?.id == "other:w-newest")
    }

    // MARK: - Part C: ActivityCenter Priority with Agents & TransientEvent.agentFinished

    @Test func activityCenterAgentKindOrderedAndTransientEvent() throws {
        let session = try makeSession(kind: .claude, sessionID: "s1", state: .done, startedAt: Self.t0, finishedAt: Self.t0.addingTimeInterval(45))
        let live = LiveActivity.agent(session)
        #expect(live.kind == .agent)
        #expect(LiveActivityKind.allCases.contains(.agent))

        // TransientEvent.agentFinished maps to .activity with the same sizing/tier as .activityFinished
        let agentTransient = TransientEvent.agentFinished(session)
        let extTransient = TransientEvent.activityFinished(makeExternal(state: .succeeded))
        #expect(agentTransient.kind == .activity)
        #expect(agentTransient.kind == extTransient.kind)
        #expect(agentTransient.kind.islandWidth == extTransient.kind.islandWidth)
        #expect(agentTransient.kind.extraHeight == extTransient.kind.extraHeight)
        #expect(agentTransient.kind.tier == extTransient.kind.tier)

        var center = ActivityCenter()
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: true))
        center.update(playing, now: Self.t0)

        center.setAgentHeadline(session)
        #expect(center.ordered(now: Self.t0.addingTimeInterval(45)).contains(live))

        // Clearing via setAgentHeadline(nil) removes .agent while keeping other activities intact
        center.setAgentHeadline(nil)
        #expect(!center.ordered(now: Self.t0.addingTimeInterval(45)).contains(live))
        #expect(center.primary(now: Self.t0.addingTimeInterval(45)) == playing)

        // remove(.agent) is idempotent
        center.setAgentHeadline(session)
        center.remove(.agent)
        center.remove(.agent)
        #expect(!center.ordered(now: Self.t0.addingTimeInterval(45)).contains(live))
        #expect(center.primary(now: Self.t0.addingTimeInterval(45)) == playing)
    }

    @Test func activityCenterNeedsInputAgentOutranksEverything() throws {
        let now = Self.t0
        let needsInput = try makeSession(
            kind: .claude,
            sessionID: "perm",
            state: .needsInput,
            detail: "Needs permission",
            startedAt: now
        )
        let runningTimer = LiveActivity.timer(makeTimer(endDate: now.addingTimeInterval(120), totalDuration: 120))
        let runningExternal = LiveActivity.external(makeExternal(id: "ci", state: .running, updated: now))
        let internalExternal = LiveActivity.external(makeExternal(id: "awake", title: "Keep Awake", state: .running, updated: now, isInternal: true))
        let imminentEvent = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(60)))
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: now, isPlaying: true))

        var center = ActivityCenter()
        center.update(runningTimer, now: now)
        center.update(runningExternal, now: now)
        center.update(internalExternal, now: now)
        center.update(imminentEvent, now: now)
        center.update(playing, now: now)
        center.setAgentHeadline(needsInput)

        #expect(center.primary(now: now) == .agent(needsInput))
        #expect(center.ordered(now: now).contains(.agent(needsInput)))

        // Removing the needsInput agent restores the running timer as primary
        center.setAgentHeadline(nil)
        #expect(center.primary(now: now) == runningTimer)
    }

    @Test func activityCenterWorkingAgentRanksBelowExternalAndAboveUpcomingEventAndMedia() throws {
        let now = Self.t0
        let working = try makeSession(kind: .codex, sessionID: "w1", state: .working, startedAt: now)
        let runningTimer = LiveActivity.timer(makeTimer(endDate: now.addingTimeInterval(30), totalDuration: 30))
        let runningExternal = LiveActivity.external(makeExternal(id: "build", state: .running, updated: now))
        let imminentEvent = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(60)))
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: now, isPlaying: true))

        var center = ActivityCenter()
        center.update(runningTimer, now: now)
        center.update(runningExternal, now: now)
        center.update(imminentEvent, now: now)
        center.update(playing, now: now)
        center.setAgentHeadline(working)

        // 1. Running timer beats working agent
        #expect(center.primary(now: now) == runningTimer)

        // 2. Once timer finishes, active running external beats working agent
        #expect(center.primary(now: now.addingTimeInterval(35)) == runningExternal)

        // 3. Once external is removed, working agent beats imminent upcoming event and playing media
        center.remove(.external)
        #expect(center.primary(now: now.addingTimeInterval(35)) == .agent(working))

        // 4. Fresh finished external (< 8 s) also outranks working agent, then working wins after 8 s
        let finishedExt = LiveActivity.external(makeExternal(id: "deploy", state: .succeeded, updated: now.addingTimeInterval(40)))
        center.update(finishedExt, now: now.addingTimeInterval(40))
        #expect(center.primary(now: now.addingTimeInterval(45)) == finishedExt)
        #expect(center.primary(now: now.addingTimeInterval(48.5)) == .agent(working))

        // 5. Working agent also beats paused timer (< 30 s) and paused media (< 30 s)
        var pausedCenter = ActivityCenter()
        pausedCenter.update(.timer(makeTimer(endDate: now, pausedRemaining: 90, pausedAt: now)), now: now)
        pausedCenter.update(.nowPlaying(makeNowPlaying(timestamp: now, isPlaying: false)), now: now)
        pausedCenter.setAgentHeadline(working)
        #expect(pausedCenter.primary(now: now.addingTimeInterval(5)) == .agent(working))
    }

    @Test func activityCenterJustFinishedAgentWindowAndPriority() throws {
        // Contract ambiguity: between an active external activity and a just-finished agent,
        // the contract says a just-finished agent "ranks like external finished" without defining
        // a tie-breaker between the two. We test the unambiguous bounds: below running timer,
        // above imminent upcoming event & playing media within 8 s, and dropped after 8 s.
        for state: AgentState in [.done, .failed] {
            let tStart = Self.t0
            let tFinish = Self.t0.addingTimeInterval(60)
            let finished = try makeSession(
                kind: .claude,
                sessionID: "fin-\(state.rawValue)",
                state: state,
                startedAt: tStart,
                finishedAt: tFinish
            )
            let runningTimer = LiveActivity.timer(makeTimer(endDate: tFinish.addingTimeInterval(2), totalDuration: 60))
            let imminentEvent = LiveActivity.upcomingEvent(makeEvent(start: tFinish.addingTimeInterval(60)))
            let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: tFinish, isPlaying: true))

            var center = ActivityCenter()
            center.update(runningTimer, now: tFinish)
            center.update(imminentEvent, now: tFinish)
            center.update(playing, now: tFinish)
            center.setAgentHeadline(finished)

            // Running timer still beats just-finished agent
            #expect(center.primary(now: tFinish.addingTimeInterval(1)) == runningTimer)

            // Once timer ends, just-finished agent stays primary within 8 s of finishedAt
            #expect(center.primary(now: tFinish.addingTimeInterval(2)) == .agent(finished))
            #expect(center.primary(now: tFinish.addingTimeInterval(7.9)) == .agent(finished))

            // Past 8 s after finishedAt -> drops out of primary, falls back to imminent event
            #expect(center.primary(now: tFinish.addingTimeInterval(8.1)) == imminentEvent)

            // Solo just-finished agent returns nil after 8 s
            var solo = ActivityCenter()
            solo.setAgentHeadline(finished)
            #expect(solo.primary(now: tFinish) == .agent(finished))
            #expect(solo.primary(now: tFinish.addingTimeInterval(7.9)) == .agent(finished))
            #expect(solo.primary(now: tFinish.addingTimeInterval(8.1)) == nil)
        }
    }

    // MARK: - Part D: AgentFormat

    @Test func agentFormatElapsed() {
        // Negative & sub-minute
        #expect(AgentFormat.elapsed(-5) == "0s")
        #expect(AgentFormat.elapsed(0) == "0s")
        #expect(AgentFormat.elapsed(1) == "1s")
        #expect(AgentFormat.elapsed(12) == "12s")
        #expect(AgentFormat.elapsed(59) == "59s")

        // Minutes (< 1h): seconds omitted
        #expect(AgentFormat.elapsed(60) == "1m")
        #expect(AgentFormat.elapsed(240) == "4m")
        #expect(AgentFormat.elapsed(252) == "4m")
        #expect(AgentFormat.elapsed(3540) == "59m")

        // Hours (>= 1h): zero-padded minutes
        // Contract ambiguity: exact 3600s is not shown as an example; based on "1h 05m"(>=1h)
        // (unlike SystemStatsFormat.duration which explicitly lists "3h"), "1h 00m" is most consistent.
        #expect(AgentFormat.elapsed(3600) == "1h 00m")
        #expect(AgentFormat.elapsed(3900) == "1h 05m")
        #expect(AgentFormat.elapsed(4500) == "1h 15m")
        #expect(AgentFormat.elapsed(7500) == "2h 05m")
    }

    @Test func agentFormatFinished() throws {
        // Sub-minute
        let doneZero = try makeSession(state: .done, startedAt: Self.t0, finishedAt: Self.t0)
        // Contract amended after review #11: with no observed run start, no duration is claimed.
        #expect(AgentFormat.finished(doneZero) == "Done")

        let failed38 = try makeSession(state: .failed, startedAt: Self.t0, finishedAt: Self.t0.addingTimeInterval(38))
        #expect(AgentFormat.finished(failed38) == "Failed · 38s")

        let done59 = try makeSession(state: .done, startedAt: Self.t0, finishedAt: Self.t0.addingTimeInterval(59))
        #expect(AgentFormat.finished(done59) == "Done · 59s")

        // Between 1 min and < 10 min: shows minutes and seconds
        // Contract ambiguity: formatting of single-digit seconds (e.g. 4m 05s vs 4m 5s) and exact
        // whole minutes under 10m (e.g. 4m 00s vs 4m) is not spelled out; we test double-digit seconds
        // including the exact contract example "Done · 4m 12s".
        let done4m12s = try makeSession(state: .done, startedAt: Self.t0, finishedAt: Self.t0.addingTimeInterval(4 * 60 + 12))
        #expect(AgentFormat.finished(done4m12s) == "Done · 4m 12s")

        let failed9m59s = try makeSession(state: .failed, startedAt: Self.t0, finishedAt: Self.t0.addingTimeInterval(9 * 60 + 59))
        #expect(AgentFormat.finished(failed9m59s) == "Failed · 9m 59s")

        // >= 10 min: seconds omitted
        let done10m = try makeSession(state: .done, startedAt: Self.t0, finishedAt: Self.t0.addingTimeInterval(10 * 60))
        #expect(AgentFormat.finished(done10m) == "Done · 10m")

        let done10m45s = try makeSession(state: .done, startedAt: Self.t0, finishedAt: Self.t0.addingTimeInterval(10 * 60 + 45))
        #expect(AgentFormat.finished(done10m45s) == "Done · 10m")

        let failed25m = try makeSession(state: .failed, startedAt: Self.t0, finishedAt: Self.t0.addingTimeInterval(25 * 60 + 30))
        #expect(AgentFormat.finished(failed25m) == "Failed · 25m")

        let done1h05m = try makeSession(state: .done, startedAt: Self.t0, finishedAt: Self.t0.addingTimeInterval(3900))
        #expect(AgentFormat.finished(done1h05m) == "Done · 1h 05m")
    }

    // MARK: - Part E: SystemStatsMath

    @Test func cpuUsageComputesSingleAndMultiCoreSummedDeltas() throws {
        // Single core: 50% busy (user 30 + system 20, idle 50)
        let prev50 = [CPUTicks(user: 100, system: 50, idle: 200, nice: 10)]
        let curr50 = [CPUTicks(user: 130, system: 70, idle: 250, nice: 10)]
        let u50 = try #require(SystemStatsMath.cpuUsage(previous: prev50, current: curr50))
        #expect(abs(u50 - 0.5) < 1e-9)

        // Nice ticks count as active (25 / 100 = 0.25)
        let prevNice = [CPUTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let currNice = [CPUTicks(user: 0, system: 0, idle: 75, nice: 25)]
        let uNice = try #require(SystemStatsMath.cpuUsage(previous: prevNice, current: currNice))
        #expect(abs(uNice - 0.25) < 1e-9)

        // 0% usage (only idle advances)
        let u0 = try #require(SystemStatsMath.cpuUsage(
            previous: [CPUTicks(user: 10, system: 10, idle: 100, nice: 0)],
            current: [CPUTicks(user: 10, system: 10, idle: 300, nice: 0)]
        ))
        #expect(u0 == 0.0)

        // 100% usage (idle unchanged, active advances)
        let u100 = try #require(SystemStatsMath.cpuUsage(
            previous: [CPUTicks(user: 10, system: 10, idle: 100, nice: 0)],
            current: [CPUTicks(user: 60, system: 60, idle: 100, nice: 0)]
        ))
        #expect(u100 == 1.0)

        // Multi-core with unequal total deltas: per-core deltas are summed (80 / 300),
        // NOT averaged as per-core percentages ((0.6 + 0.1) / 2 = 0.35).
        let prevMulti = [
            CPUTicks(user: 10, system: 20, idle: 30, nice: 0),
            CPUTicks(user: 100, system: 50, idle: 200, nice: 5),
        ]
        let currMulti = [
            CPUTicks(user: 70, system: 20, idle: 70, nice: 0),     // active +60, total +100
            CPUTicks(user: 100, system: 70, idle: 380, nice: 5),   // active +20, total +200
        ]
        let uMulti = try #require(SystemStatsMath.cpuUsage(previous: prevMulti, current: currMulti))
        #expect(abs(uMulti - (80.0 / 300.0)) < 1e-9)

        // Large UInt64 baseline counters do not overflow when taking deltas
        let base: UInt64 = 10_000_000_000
        let uLarge = try #require(SystemStatsMath.cpuUsage(
            previous: [CPUTicks(user: base, system: base, idle: base, nice: base)],
            current: [CPUTicks(user: base + 30, system: base + 10, idle: base + 60, nice: base)]
        ))
        #expect(abs(uLarge - 0.4) < 1e-9)
    }

    @Test func cpuUsageHandlesEmptyZeroDeltaAndCounterReset() {
        // Empty arrays -> nil
        #expect(SystemStatsMath.cpuUsage(previous: [], current: []) == nil)

        // Zero delta -> nil
        let same = [
            CPUTicks(user: 500, system: 200, idle: 1000, nice: 5),
            CPUTicks(user: 300, system: 100, idle: 800, nice: 0),
        ]
        #expect(SystemStatsMath.cpuUsage(previous: same, current: same) == nil)

        // Full counter reset (current < previous on all fields) -> nil without UInt64 underflow
        let beforeReset = [CPUTicks(user: 1000, system: 500, idle: 2000, nice: 10)]
        let afterReset = [CPUTicks(user: 100, system: 50, idle: 200, nice: 0)]
        #expect(SystemStatsMath.cpuUsage(previous: beforeReset, current: afterReset) == nil)

        // Contract ambiguity: on a partial counter reset (one field regresses while others advance),
        // an implementation may either return nil or clamp the regressed delta to 0.
        // Either way it must not trap and any non-nil result must be clamped within 0...1.
        let partialPrev = [CPUTicks(user: 1000, system: 100, idle: 200, nice: 0)]
        let partialCurr = [CPUTicks(user: 50, system: 150, idle: 250, nice: 0)]
        if let partial = SystemStatsMath.cpuUsage(previous: partialPrev, current: partialCurr) {
            #expect((0.0...1.0).contains(partial))
        }

        // Contract ambiguity: mismatched core array counts may return nil or zip the shared prefix.
        // At minimum it must not trap and any non-nil value must remain clamped to 0...1.
        let oneCore = [CPUTicks(user: 10, system: 10, idle: 80, nice: 0)]
        let twoCores = [
            CPUTicks(user: 20, system: 20, idle: 160, nice: 0),
            CPUTicks(user: 10, system: 10, idle: 80, nice: 0),
        ]
        if let mismatched = SystemStatsMath.cpuUsage(previous: oneCore, current: twoCores) {
            #expect((0.0...1.0).contains(mismatched))
        }
    }

    @Test func rateComputesBytesPerSecondAndHandlesResetAndInvalidInterval() throws {
        // Normal transfer rates
        let r1 = try #require(SystemStatsMath.rate(previousBytes: 1_000, currentBytes: 3_500, interval: 2.0))
        #expect(abs(r1 - 1_250.0) < 1e-9)

        let r2 = try #require(SystemStatsMath.rate(previousBytes: 0, currentBytes: 1_000_000, interval: 0.5))
        #expect(abs(r2 - 2_000_000.0) < 1e-9)

        // Zero byte delta over valid positive interval -> 0.0 bytes/s
        let rZero = try #require(SystemStatsMath.rate(previousBytes: 5_000, currentBytes: 5_000, interval: 1.0))
        #expect(rZero == 0.0)

        // Counter reset (currentBytes < previousBytes) -> nil (no UInt64 underflow)
        #expect(SystemStatsMath.rate(previousBytes: 10_000, currentBytes: 500, interval: 1.0) == nil)

        // Zero, negative, and NaN intervals -> nil
        #expect(SystemStatsMath.rate(previousBytes: 1_000, currentBytes: 2_000, interval: 0) == nil)
        #expect(SystemStatsMath.rate(previousBytes: 1_000, currentBytes: 2_000, interval: -1.0) == nil)
        #expect(SystemStatsMath.rate(previousBytes: 1_000, currentBytes: 2_000, interval: .nan) == nil)
    }

    // MARK: - Part F: SystemStatsFormat

    @Test func systemStatsFormatPercent() {
        #expect(SystemStatsFormat.percent(0.0) == "0%")
        #expect(SystemStatsFormat.percent(0.37) == "37%")
        #expect(SystemStatsFormat.percent(0.374) == "37%")
        #expect(SystemStatsFormat.percent(0.376) == "38%")
        #expect(SystemStatsFormat.percent(1.0) == "100%")

        // Contract ambiguity: out-of-range inputs are not explicitly mentioned; clamping to 0...1
        // is the safest and most reasonable behavior for a 0...1 percentage formatter.
        #expect(SystemStatsFormat.percent(-0.1) == "0%")
        #expect(SystemStatsFormat.percent(1.5) == "100%")
    }

    @Test func systemStatsFormatRate() {
        // KB range (< 1,000,000 B/s): decimal units, 0 decimal places
        #expect(SystemStatsFormat.rate(0) == "0 KB/s")
        #expect(SystemStatsFormat.rate(-500) == "0 KB/s")
        #expect(SystemStatsFormat.rate(1_000) == "1 KB/s")
        #expect(SystemStatsFormat.rate(840_000) == "840 KB/s")
        #expect(SystemStatsFormat.rate(999_000) == "999 KB/s")

        // MB range (decimal 1e6): 1 decimal place below 100, 0 decimal places at >= 100
        #expect(SystemStatsFormat.rate(1_000_000) == "1.0 MB/s")
        #expect(SystemStatsFormat.rate(12_400_000) == "12.4 MB/s")
        #expect(SystemStatsFormat.rate(99_500_000) == "99.5 MB/s")
        #expect(SystemStatsFormat.rate(100_000_000) == "100 MB/s")
        #expect(SystemStatsFormat.rate(250_000_000) == "250 MB/s")

        // GB range (decimal 1e9): 1 decimal place below 100, 0 decimal places at >= 100
        #expect(SystemStatsFormat.rate(1_000_000_000) == "1.0 GB/s")
        #expect(SystemStatsFormat.rate(1_200_000_000) == "1.2 GB/s")
        #expect(SystemStatsFormat.rate(15_600_000_000) == "15.6 GB/s")
        #expect(SystemStatsFormat.rate(100_000_000_000) == "100 GB/s")
    }

    @Test func systemStatsFormatDuration() {
        #expect(SystemStatsFormat.duration(minutes: -10) == "0m")
        #expect(SystemStatsFormat.duration(minutes: 0) == "0m")
        #expect(SystemStatsFormat.duration(minutes: 1) == "1m")
        #expect(SystemStatsFormat.duration(minutes: 45) == "45m")
        #expect(SystemStatsFormat.duration(minutes: 59) == "59m")

        // Exact hours omit "0m"
        #expect(SystemStatsFormat.duration(minutes: 60) == "1h")
        #expect(SystemStatsFormat.duration(minutes: 180) == "3h")

        // Hours + minutes
        #expect(SystemStatsFormat.duration(minutes: 75) == "1h 15m")
        #expect(SystemStatsFormat.duration(minutes: 200) == "3h 20m")
        #expect(SystemStatsFormat.duration(minutes: 750) == "12h 30m")

        // Contract ambiguity: single-digit minutes when hours > 0 (e.g. 65m -> "1h 5m" vs "1h 05m")
        // is not shown in the examples ("45m", "3h 20m", "3h"). Unlike AgentFormat.elapsed which
        // explicitly specifies "1h 05m", unpadded "1h 5m" is the most natural reading here.
        #expect(SystemStatsFormat.duration(minutes: 65) == "1h 5m")
    }
}
