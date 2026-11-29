import Foundation
import IslandCore
import Testing

struct M8Tests {
    private let start = Date(timeIntervalSince1970: 1000)

    @Test func parsesMetadataAndCleansDisplayStrings() throws {
        var url = URLComponents(string: "notchisland://agent")!
        let folder = String(repeating: "界", count: 45)
        url.queryItems = [
            .init(name: "kind", value: "claude"), .init(name: "session", value: "abc._-123"),
            .init(name: "project", value: "/parent/ \u{7}\(folder) /"),
            .init(name: "detail", value: "  Ne\u{0}eds " + String(repeating: "a", count: 80)),
            .init(name: "state", value: "needsInput"), .init(name: "host", value: "com.apple.Terminal")
        ]
        let e = try AgentEvent.parse(#require(url.url)).get()
        #expect(e == AgentEvent(kind: .claude, sessionID: "abc._-123", state: .needsInput,
                                project: String(folder.prefix(40)), detail: "Needs " + String(repeating: "a", count: 54),
                                hostBundleID: "com.apple.Terminal"))
        let end = try AgentEvent.parse(URL(string: "notchisland://agent?kind=codex&session=s&action=end")!).get()
        #expect(end.end && end.state == nil)
    }

    @Test func rejectsInvalidURLsAndIdentifiers() {
        let base = "notchisland://agent?kind=other&session=s"
        let examples: [(String, AgentEventError)] = [
            ("https://agent?kind=other&session=s", .invalidURL),
            ("notchisland://activity?kind=other&session=s", .invalidURL),
            ("notchisland://agent/path?kind=other&session=s", .invalidURL),
            (base + "&action=bad", .invalidURL),
            ("notchisland://agent?kind=unknown&session=s", .invalidKind),
            ("notchisland://agent?kind=other", .invalidSession),
            ("notchisland://agent?kind=other&session=a%2Fb", .invalidSession),
            ("notchisland://agent?kind=other&session=" + String(repeating: "x", count: 81), .invalidSession),
            (base + "&state=bogus", .invalidState), (base + "&state=", .invalidState),
            (base + "&host=app%0A", .invalidHost), (base + "&host=a_b", .invalidHost),
            (base + "&host=" + String(repeating: "a", count: 121), .invalidHost)
        ]
        for (raw, error) in examples {
            #expect(AgentEvent.parse(URL(string: raw)!) == .failure(error))
        }
    }

    @Test func runTransitionsAndMetadata() throws {
        var board = AgentBoard()
        var event = AgentEvent(kind: .claude, sessionID: "a", project: "/parent/api", detail: "Waiting for you",
                               hostBundleID: "com.apple.Terminal")
        let created = board.apply(event, now: start)
        #expect(created == nil)
        #expect(board.sessions.first?.state == .working)
        event = AgentEvent(kind: .claude, sessionID: "a", state: .working)
        for state in [AgentState.working, .needsInput, .working, .needsInput] {
            event.state = state
            let result = board.apply(event, now: start + 1)
            #expect(result == nil)
            #expect(board.sessions.first?.startedAt == start)
        }
        event.state = .failed
        let notice = board.apply(event, now: start + 38)
        let result = try #require(notice)
        #expect(result.id == "claude:a" && result.finishedAt == start + 38 && result.project == "api")
        #expect(result.detail == "Waiting for you" && result.hostBundleID == "com.apple.Terminal")
        let repeated = board.apply(event, now: start + 43)
        #expect(repeated == nil)
        #expect(board.sessions.first?.finishedAt == start + 38)
        event.state = .working
        event.detail = "arbitrary text from caller"
        board.apply(event, now: start + 60)
        #expect(board.sessions.first?.startedAt == start + 60 && board.sessions.first?.finishedAt == nil)
        #expect(board.sessions.first?.detail == nil)
        event.state = .done
        let done = board.apply(event, now: start + 75)
        #expect(done?.state == .done)
        event.state = .working
        board.apply(event, now: start + 80)
        #expect(board.sessions.first?.startedAt == start + 80)
        event.end = true
        board.apply(event, now: start + 80)
        #expect(board.sessions.isEmpty)
        let initialDone = board.apply(.init(kind: .codex, sessionID: "a", state: .done), now: start)
        #expect(initialDone == nil && board.sessions.count == 1)
        board.remove(id: "codex:a")
        #expect(board.sessions.isEmpty)
    }

    @Test func expiresAtEachBoundary() {
        for (state, ttl) in [(AgentState.working, 7200.0), (.needsInput, 21600.0), (.done, 1800.0), (.failed, 1800.0)] {
            var board = AgentBoard()
            let event = AgentEvent(kind: .other, sessionID: "a", state: state)
            board.apply(event, now: start)
            board.apply(event, now: start + 100)
            let expiry = start + ttl + (state == .working || state == .needsInput ? 100 : 0)
            board.expire(now: expiry - 0.01)
            #expect(board.sessions.count == 1)
            board.expire(now: expiry)
            #expect(board.sessions.isEmpty)
        }
    }

    @Test func headlineOrderAndCapacity() {
        var board = AgentBoard()
        for i in 0..<14 {
            board.apply(.init(kind: .codex, sessionID: String(i), state: .working), now: start + Double(i))
        }
        #expect(board.sessions.map(\.id) == (2..<14).reversed().map { "codex:\($0)" })
        #expect(board.workingCount == 12)
        #expect(board.headline(now: start + 15)?.id == "codex:13")
        for id in ["4", "5"] {
            board.apply(.init(kind: .codex, sessionID: id, state: .needsInput), now: start + Double(Int(id)! + 15))
        }
        #expect(board.needsInputCount == 2 && board.workingCount == 10)
        #expect(board.headline(now: start + 20)?.id == "codex:4")
        board = AgentBoard()
        board.apply(.init(kind: .other, sessionID: "done", state: .done), now: start)
        #expect(board.headline(now: start + 8)?.id == "other:done")
        #expect(board.headline(now: start + 8.01) == nil)
    }

    @Test func activityPrioritiesAndFinishTransient() throws {
        var center = ActivityCenter()
        var board = AgentBoard()
        center.update(.nowPlaying(.init(title: "Track", artist: "Artist", isPlaying: true)), now: start)
        let timer = TimerInfo(endDate: start + 90, totalDuration: 90)
        center.update(.timer(timer), now: start)
        for (state, winner) in [(AgentState.needsInput, LiveActivityKind.agent), (.working, .timer)] {
            board.apply(.init(kind: .codex, sessionID: "a", state: state), now: start)
            center.setAgentHeadline(board.headline(now: start))
            #expect(center.primary(now: start)?.kind == winner)
            #expect(center.ordered(now: start).contains { $0.kind == .agent })
        }
        center.remove(.timer)
        #expect(center.primary(now: start)?.kind == .agent)
        let external = ExternalActivity(id: "build", title: "Build", updated: start)
        center.setExternalActivities([external])
        #expect(center.primary(now: start)?.kind == .external)
        center.remove(.external)
        let notice = board.apply(.init(kind: .codex, sessionID: "a", state: .done), now: start)
        let finished = try #require(notice)
        center.setAgentHeadline(finished)
        #expect(center.primary(now: start + 8)?.kind == .agent)
        #expect(center.primary(now: start + 8.01)?.kind == .nowPlaying)
        #expect(TransientEvent.agentFinished(finished).kind == TransientEvent.activityFinished(external).kind)
        center.setAgentHeadline(nil)
        #expect(center.ordered(now: start).allSatisfy { $0.kind != .agent })
    }

    @Test func agentLabelsAndDurations() {
        for (kind, name, symbol) in [(AgentKind.claude, "Claude", "sparkle"), (.codex, "Codex", "chevron.left.forwardslash.chevron.right"), (.other, "Agent", "terminal.fill")] {
            var session = AgentSession(id: "\(kind):a", kind: kind, project: "", state: .done,
                                       startedAt: start, updatedAt: start + 252, finishedAt: start + 252)
            #expect(session.displayName == name && session.symbol == symbol)
            #expect(AgentFormat.finished(session) == "Done · 4m 12s")
            session.state = .failed
            session.finishedAt = start + 38
            #expect(AgentFormat.finished(session) == "Failed · 38s")
            session.finishedAt = start + 615
            #expect(AgentFormat.finished(session) == "Failed · 10m")
        }
        #expect(AgentFormat.elapsed(12.9) == "12s")
        #expect(AgentFormat.elapsed(252) == "4m")
        #expect(AgentFormat.elapsed(3900) == "1h 05m")
    }

    @Test func statsUnits() {
        #expect(SystemStatsFormat.percent(0.371) == "37%")
        for (bytes, string) in [(0.0, "0 KB/s"), (840_000, "840 KB/s"), (12_400_000, "12.4 MB/s"),
                               (1_200_000_000, "1.2 GB/s"), (120_400_000, "120 MB/s")] {
            #expect(SystemStatsFormat.rate(bytes) == string)
        }
        #expect(SystemStatsFormat.duration(minutes: 45) == "45m")
        #expect(SystemStatsFormat.duration(minutes: 200) == "3h 20m")
        #expect(SystemStatsFormat.duration(minutes: 180) == "3h")
    }

    @Test func counterDeltas() {
        let old = CPUTicks(user: 5, system: 10, idle: 15, nice: 2)
        let new = CPUTicks(user: 6, system: 12, idle: 18, nice: 4)
        let idle = CPUTicks(user: 5, system: 10, idle: 17, nice: 2)
        #expect(SystemStatsMath.cpuUsage(previous: [old, old], current: [new, idle]) == 0.5)
        #expect(SystemStatsMath.cpuUsage(previous: [old], current: [old]) == nil)
        #expect(SystemStatsMath.cpuUsage(previous: [new], current: [old]) == nil)
        #expect(SystemStatsMath.cpuUsage(previous: [], current: [old]) == nil)
        #expect(SystemStatsMath.rate(previousBytes: 2, currentBytes: 14, interval: 0.5) == 24)
        #expect(SystemStatsMath.rate(previousBytes: 14, currentBytes: 2, interval: 1) == nil)
        #expect(SystemStatsMath.rate(previousBytes: 2, currentBytes: 2, interval: 0) == nil)
    }

    @Test func settingsMigration() throws {
        var settings = try AppSettings.decode(Data("{}".utf8))
        #expect(settings.agentsEnabled && settings.systemStatsEnabled)
        settings.agentsEnabled = false
        settings.systemStatsEnabled = false
        #expect(try AppSettings.decode(JSONEncoder().encode(settings)) == settings)
    }
}

@Test func firstPermissionRequestAfterCompletionStartsAFreshRun() throws {
    let start = Date(timeIntervalSince1970: 1000)
    var board = AgentBoard()
    var event = AgentEvent(kind: .codex, sessionID: "sample", state: .done)
    board.apply(event, now: start)
    event.state = .needsInput
    board.apply(event, now: start.addingTimeInterval(600))
    event.state = .working
    board.apply(event, now: start.addingTimeInterval(602))
    event.state = .done
    let finished = board.apply(event, now: start.addingTimeInterval(605))
    let result = try #require(finished)
    #expect(AgentFormat.finished(result) == "Done · 5s")
}
