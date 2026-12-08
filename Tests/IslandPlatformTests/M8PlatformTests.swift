import Darwin
import Foundation
import IslandCore
import IslandPlatform
import Testing

private let cli = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/notchisland")

private struct TemporaryHome {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("M8 test \(UUID())")

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: url) }

    func write(_ text: String, to path: String) throws -> URL {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    func backups(for file: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(file.lastPathComponent + ".notchisland-backup-") }
    }
}

@MainActor struct M8InstallerTests {
    private func helperCommand(_ home: TemporaryHome, _ agent: String) -> String {
        "\"\(home.url.path)/Library/Application Support/NotchIsland/bin/notchisland-hook\" hook \(agent)"
    }

    @Test func claudePreservesOtherSettingsAndHooks() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let installer = AgentHookInstaller(homeDirectory: home.url, cliSource: cli)
        let original = """
        {"theme":"dark","permissions":{"allow":["Read"]},"hooks":{
          "SessionStart":[{"hooks":[{"type":"command","command":"other start"}]}],
          "PreToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"other tool","timeout":9}]}],
          "Stop":[]}}
        """
        let settings = try home.write(original, to: ".claude/settings.json")
        let prior = try #require(try JSONSerialization.jsonObject(with: Data(original.utf8)) as? NSDictionary)
        #expect(installer.claudeStatus() == .notInstalled)
        #expect(installer.installClaude() == .installed)
        #expect(installer.claudeStatus() == .installed)
        let installed = try Data(contentsOf: settings)
        let helper = home.url.appendingPathComponent("Library/Application Support/NotchIsland/bin/notchisland-hook")
        #expect(try Data(contentsOf: helper) == Data(contentsOf: cli))      // verified copy, app-owned path
        #expect(!FileManager.default.fileExists(atPath: home.url.appendingPathComponent(".local/bin/notchisland").path))
        let root = try #require(try JSONSerialization.jsonObject(with: installed) as? [String: Any])
        var hooks = try #require(root["hooks"] as? [String: [NSDictionary]])
        let before = try #require(prior["hooks"] as? [String: [NSDictionary]])
        #expect(root["theme"] as? String == "dark")
        #expect(root["permissions"] as? NSDictionary == prior["permissions"] as? NSDictionary)
        #expect(hooks.removeValue(forKey: "SessionStart") == before["SessionStart"])
        for event in ["UserPromptSubmit", "PreToolUse", "Notification", "Stop", "SessionEnd"] {
            let added: NSDictionary = ["hooks": [["type": "command", "command": helperCommand(home, "claude"),
                                                  "async": true, "timeout": 10]]]
            #expect(hooks.removeValue(forKey: event) == (before[event] ?? []) + [added])
        }
        #expect(hooks.isEmpty)
        #expect(installer.installClaude() == .installed)
        #expect(try Data(contentsOf: settings) == installed)                  // idempotent, no second write
        let backups = try home.backups(for: settings)
        #expect(backups.count == 1)
        #expect(try Data(contentsOf: #require(backups.first)) == Data(original.utf8))
        #expect(installer.uninstallClaude() == .notInstalled)
        #expect(installer.claudeStatus() == .notInstalled)
        let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? NSDictionary
        #expect(restored == prior)
        #expect(try home.backups(for: settings).count == 2)                   // uninstall backs up too
    }

    @Test func claudeUninstallRemovesOnlyContainersWeCreated() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let installer = AgentHookInstaller(homeDirectory: home.url, cliSource: cli)
        let settings = try home.write(#"{"model":"x"}"#, to: ".claude/settings.json")
        #expect(installer.installClaude() == .installed)
        // A repair after a partial removal must not forget which containers the first install made.
        var root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
        var hooks = try #require(root["hooks"] as? [String: Any])
        hooks["Stop"] = []
        root["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: root).write(to: settings)
        #expect(installer.installClaude() == .installed)
        #expect(installer.uninstallClaude() == .notInstalled)
        let after = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? NSDictionary)
        #expect(after == ["model": "x"])
    }

    @Test func symlinkedSettingsAreRefused() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let target = try home.write(#"{"theme":"dark"}"#, to: "dotfiles/claude.json")
        try FileManager.default.createDirectory(at: home.url.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        let link = home.url.appendingPathComponent(".claude/settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let installer = AgentHookInstaller(homeDirectory: home.url, cliSource: cli)
        guard case .conflict = installer.claudeStatus() else { Issue.record("expected conflict"); return }
        guard case .error = installer.installClaude() else { Issue.record("expected error"); return }
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == target.path)
        #expect(try String(contentsOf: target, encoding: .utf8) == #"{"theme":"dark"}"#)
    }

    @Test func invalidClaudeJSONIsUntouched() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let bytes = "{\"hooks\": [\n"
        let settings = try home.write(bytes, to: ".claude/settings.json")
        let installer = AgentHookInstaller(homeDirectory: home.url, cliSource: cli)
        for status in [installer.claudeStatus(), installer.installClaude(), installer.uninstallClaude()] {
            guard case .error = status else { Issue.record("Expected a JSON error, got \(status)"); continue }
        }
        #expect(try Data(contentsOf: settings) == Data(bytes.utf8))
        #expect(try home.backups(for: settings).isEmpty)
    }

    @Test func codexRepairRemovesOnlyOlderNotchIslandHooks() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let installer = AgentHookInstaller(homeDirectory: home.url, cliSource: cli)
        #expect(installer.installCodex() == .installed)
        let file = home.url.appendingPathComponent(".codex/hooks.json")
        var root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var events = try #require(root["hooks"] as? [String: [[String: Any]]])
        let installedHook = try #require(events["UserPromptSubmit"]?.first?["hooks"] as? [[String: Any]])
        let oldCommand = try #require(installedHook.first?["command"] as? String)
        let otherHook: [String: Any] = ["type": "command", "command": "/usr/bin/true"]
        events["PreToolUse"] = [["hooks": [otherHook, ["type": "command", "command": oldCommand, "async": true]]]]
        root["hooks"] = events
        try JSONSerialization.data(withJSONObject: root).write(to: file)
        #expect(installer.codexStatus() == .needsUpdate)
        #expect(installer.installCodex() == .installed)
        #expect(installer.codexStatus() == .installed)

        let repaired = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let repairedEvents = try #require(repaired["hooks"] as? [String: [[String: Any]]])
        let preTool = try #require(repairedEvents["PreToolUse"]?.first?["hooks"] as? [[String: Any]])
        #expect(preTool.compactMap { $0["command"] as? String } == ["/usr/bin/true"])
    }

    @Test func codexUsesNativeHooksAndRemovesLegacyNotify() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        // An earlier M8 build appended this; the new installer only ever removes it.
        let legacy = "model = \"test\"\n# NotchIsland agent hook\nnotify = [\"\(home.url.path)/.local/bin/notchisland\", \"hook\", \"codex\"]\n[tui]\nnotify = false"
        let config = try home.write(legacy, to: ".codex/config.toml")
        let installer = AgentHookInstaller(homeDirectory: home.url, cliSource: cli)
        #expect(installer.codexStatus() == .notInstalled)
        #expect(installer.installCodex() == .installed)
        #expect(installer.codexStatus() == .installed)
        let hooksFile = home.url.appendingPathComponent(".codex/hooks.json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: hooksFile)) as? [String: Any])
        let hooks = try #require(root["hooks"] as? [String: [[String: Any]]])
        #expect(Set(hooks.keys) == ["UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop", "Interrupt", "SessionEnd"])
        #expect(hooks.values.allSatisfy { $0.count == 1 && ($0[0]["hooks"] as? [[String: Any]])?.first?["async"] as? Bool == false })
        #expect(try String(contentsOf: config, encoding: .utf8) == legacy)   // install never edits config.toml
        #expect(installer.uninstallCodex() == .notInstalled)
        #expect(try String(contentsOf: config, encoding: .utf8) == "model = \"test\"\n[tui]\nnotify = false")
        let after = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: hooksFile)) as? NSDictionary)
        #expect(after.count == 0)
    }
}

private struct HookOutput {
    let stderr: String

    func expectPost(_ fields: [String: String], sourceLocation: SourceLocation = #_sourceLocation) throws {
        let lines = stderr.split(separator: "\n")
        try #require(lines.count == 1, sourceLocation: sourceLocation)
        let line = try #require(lines.first, sourceLocation: sourceLocation)
        let url = try #require(URLComponents(string: String(line)), sourceLocation: sourceLocation)
        #expect(url.scheme == "notchisland" && url.host == "agent", sourceLocation: sourceLocation)
        #expect(url.user == nil && url.password == nil && url.port == nil, sourceLocation: sourceLocation)
        #expect(url.path.isEmpty && url.fragment == nil, sourceLocation: sourceLocation)
        let items = try #require(url.queryItems, sourceLocation: sourceLocation)
        var expected = fields
        expected["host"] = "com.apple.Terminal"
        #expect(items.count == expected.count, sourceLocation: sourceLocation)
        for (key, value) in expected {
            #expect(items.contains(URLQueryItem(name: key, value: value)), sourceLocation: sourceLocation)
        }
    }
}

private func hook(_ args: [String], stdin: String = "", home: TemporaryHome,
                  extraEnvironment: [String: String] = [:],
                  sourceLocation: SourceLocation = #_sourceLocation) throws -> HookOutput {
    let task = Process()
    task.executableURL = cli
    task.arguments = ["hook"] + args
    task.environment = ["PATH": "/usr/bin:/bin", "TMPDIR": home.url.path,
                        "NOTCHISLAND_DRY_RUN": "1", "__CFBundleIdentifier": "com.apple.Terminal"]
        .merging(extraEnvironment) { $1 }
    let input = Pipe(), output = Pipe(), errors = Pipe()
    task.standardInput = input
    task.standardOutput = output
    task.standardError = errors
    try task.run()
    try input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
    try input.fileHandleForWriting.close()
    task.waitUntilExit()
    #expect(task.terminationReason == .exit && task.terminationStatus == 0, sourceLocation: sourceLocation)
    #expect(output.fileHandleForReading.readDataToEndOfFile().isEmpty, sourceLocation: sourceLocation)
    return HookOutput(stderr: String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
}

struct M8HookTests {
    @Test func claudeMapsEventsAndKeepsPromptPrivate() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let secret = "PRIVATE-FIXTURE-427"
        func run(_ event: String, additional: [String: Any] = [:]) throws -> HookOutput {
            var fields = additional
            fields["hook_event_name"] = event
            fields["session_id"] = "s-123"
            fields["cwd"] = "/private/parent/Island Test"
            let fixture = try JSONSerialization.data(withJSONObject: fields)
            let result = try hook(["claude"], stdin: String(decoding: fixture, as: UTF8.self), home: home)
            #expect(!(result.stderr.removingPercentEncoding ?? result.stderr).contains(secret))
            return result
        }
        let common = ["kind": "claude", "session": "s-123", "project": "Island Test"]
        func expectState(_ result: HookOutput, _ state: String, detail: String? = nil) throws {
            var expected = common
            expected["state"] = state
            expected["detail"] = detail
            try result.expectPost(expected)
        }
        #expect(try run("SessionStart").stderr.isEmpty)
        try expectState(run("UserPromptSubmit", additional: ["prompt": secret]), "working")
        let cache = home.url.appendingPathComponent("notchisland-agents-\(getuid())/claude-s-123")
        #expect(try String(contentsOf: cache, encoding: .utf8).hasPrefix("working "))
        #expect(try run("PreToolUse", additional: ["tool_input": ["cwd": "/evil/\(secret)"]]).stderr.isEmpty)   // de-duplicated
        try expectState(run("Notification", additional: ["message": secret, "notification_type": "permission_prompt"]),
                        "needsInput", detail: "Needs permission")
        try expectState(run("PreToolUse"), "working")
        try expectState(run("Notification", additional: ["message": secret, "notification_type": "idle_prompt"]),
                        "needsInput", detail: "Waiting for you")
        // Informational notifications never mark a session as needing you.
        #expect(try run("Notification", additional: ["notification_type": "auth_success"]).stderr.isEmpty)
        #expect(try run("Notification", additional: ["message": "needs permission"]).stderr.isEmpty)
        #expect(try run("SubagentStop").stderr.isEmpty)
        try expectState(run("Stop"), "done")
        var end = common
        end["action"] = "end"
        try run("SessionEnd").expectPost(end)
        #expect(!FileManager.default.fileExists(atPath: cache.path))
    }

    @Test func staleWorkingCacheSendsHeartbeat() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let dir = home.url.appendingPathComponent("notchisland-agents-\(getuid())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try "working \(Int(Date().timeIntervalSince1970) - 600)\n".write(to: dir.appendingPathComponent("claude-s-9"), atomically: true, encoding: .utf8)
        let payload = #"{"hook_event_name":"PreToolUse","session_id":"s-9"}"#
        try hook(["claude"], stdin: payload, home: home).expectPost(["kind": "claude", "session": "s-9", "state": "working"])
    }

    @Test func codexNativeHooksMapEvents() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        func run(_ event: String) throws -> HookOutput {
            let payload = #"{"hook_event_name":"\#(event)","session_id":"thr_42","cwd":"/private/src/api","prompt":"PRIVATE","last_assistant_message":"PRIVATE"}"#
            let result = try hook(["codex"], stdin: payload, home: home)
            #expect(!result.stderr.contains("PRIVATE"))
            return result
        }
        try run("UserPromptSubmit").expectPost(["kind": "codex", "session": "thr_42", "project": "api", "state": "working"])
        try run("PermissionRequest").expectPost(["kind": "codex", "session": "thr_42", "project": "api", "state": "needsInput", "detail": "Needs permission"])
        try run("PostToolUse").expectPost(["kind": "codex", "session": "thr_42", "project": "api", "state": "working"])
        #expect(try run("PostToolUse").stderr.isEmpty)
        try run("Stop").expectPost(["kind": "codex", "session": "thr_42", "project": "api", "state": "done"])
        try run("Interrupt").expectPost(["kind": "codex", "session": "thr_42", "project": "api", "action": "end"])
    }

    @Test func nestedLookAlikeFieldsAreNeverUsed() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let nested = #"{"tool_input":{"hook_event_name":"PermissionRequest","session_id":"s","cwd":"/evil/SECRET"}}"#
        #expect(try hook(["claude"], stdin: nested, home: home).stderr.isEmpty)
    }

    @Test func nonASCIIProjectNamesAreValidUTF8() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let payload = #"{"hook_event_name":"Stop","session_id":"u-1","cwd":"/src/caf\u00e9 \u5de5\u4f5c"}"#
        try hook(["claude"], stdin: payload, home: home)
            .expectPost(["kind": "claude", "session": "u-1", "project": "café 工作", "state": "done"])
    }

    @Test func malformedInputsPostNothing() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        #expect(try hook(["claude"], stdin: "{broken", home: home).stderr.isEmpty)
        #expect(try hook(["codex"], stdin: "", home: home).stderr.isEmpty)
        #expect(try hook(["other"], stdin: "{}", home: home).stderr.isEmpty)
    }

    @Test func largePayloadIsFullyDrainedAndXtraceLeaksNothing() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let big = #"{"session_id":"big-1","hook_event_name":"Stop","cwd":"/a/big","last_assistant_message":""# + String(repeating: "S", count: 3_000_000) + #""}"#
        try hook(["claude"], stdin: big, home: home).expectPost(["kind": "claude", "session": "big-1", "project": "big", "state": "done"])
        let traced = try hook(["claude"], stdin: #"{"session_id":"t","hook_event_name":"Stop","prompt":"LEAK-ME"}"#, home: home,
                              extraEnvironment: ["SHELLOPTS": "xtrace"])
        #expect(!traced.stderr.contains("LEAK-ME"))
    }
}

@MainActor struct M8AgentServiceTests {
    @Test func routesAndYieldsOneFinishPerTransition() async throws {
        func run() throws -> AsyncStream<TransientEvent> {
            let service = AgentService()
            let api = ActivityAPIService()
            api.agentHandler = service.handle
            let base = "notchisland://agent?kind=codex&session=thread1&project=api&state="
            for state in ["working", "needsInput", "done", "done"] {
                api.handle(try #require(URL(string: base + state)))
                let session = try #require(service.board.sessions.first)
                #expect(session.id == "codex:thread1" && session.state.rawValue == state)
                #expect(session.project == "api")
            }
            #expect(api.activities.isEmpty)
            return service.events
        }

        // Releasing the service finishes its buffered stream, including any duplicate notices.
        let events = try run()
        var sessions: [AgentSession] = []
        for await event in events {
            if case let .agentFinished(session) = event { sessions.append(session) }
            else { Issue.record("Unexpected transient event") }
        }
        #expect(sessions.map(\.id) == ["codex:thread1"])
        #expect(sessions.first?.state == .done)
    }

    @Test func enforcesThirtyEventsPerRollingSecond() throws {
        var now = Date.now
        var elapsed: TimeInterval = 0
        let service = AgentService(uptime: { elapsed }, now: { now })
        defer { service.stop() }
        let base = "notchisland://agent?kind=claude&session=test&state="
        let working = try #require(URL(string: base + "working"))
        let waiting = try #require(URL(string: base + "needsInput"))
        let done = try #require(URL(string: base + "done"))
        for _ in 0..<29 { service.handle(working) }
        service.handle(waiting)
        #expect(service.board.sessions.first?.state == .needsInput)
        now.addTimeInterval(-3600) // Wall time moves backwards while the rate window keeps advancing.
        elapsed += 0.75
        service.handle(done)
        #expect(service.board.sessions.first?.state == .needsInput)
        elapsed += 0.25
        service.handle(done)
        #expect(service.board.sessions.first?.state == .done)
    }

    @Test func clearSkipsASessionThatRestartedSinceShown() throws {
        var now = Date.now
        let service = AgentService(now: { now })
        defer { service.stop() }
        let base = "notchisland://agent?kind=claude&state="
        for id in ["a", "b"] {
            service.handle(try #require(URL(string: base + "working&session=" + id)))
            now.addTimeInterval(2)
            service.handle(try #require(URL(string: base + "done&session=" + id)))
        }
        let shown = service.board.sessions
        now.addTimeInterval(2)
        service.handle(try #require(URL(string: base + "working&session=a")))   // a restarts before the click
        service.dismissFinished(shown)
        #expect(service.board.sessions.map(\.id) == ["claude:a"] || service.board.sessions.map(\.id) == ["a"])
        #expect(service.board.sessions.first?.state == .working)
    }
}

// Probe host APIs independently so a regression producing a nil snapshot still fails on capable hosts.
private func canReadCPUTicks() -> Bool {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var cores: natural_t = 0
    var count: mach_msg_type_number_t = 0
    var info: processor_info_array_t?
    guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count) == KERN_SUCCESS,
          let info else { return false }
    vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
    return cores > 0
}

private func canReadMemoryCounters() -> Bool {
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    var size: vm_size_t = 0
    var physical: UInt64 = 0
    var length = MemoryLayout.size(ofValue: physical)
    guard host_page_size(host, &size) == KERN_SUCCESS,
          sysctlbyname("hw.memsize", &physical, &length, nil, 0) == 0 else { return false }
    var vm = vm_statistics64()
    let capacity = MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size
    var count = mach_msg_type_number_t(capacity)
    return withUnsafeMutablePointer(to: &vm) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) {
            host_statistics64(host, HOST_VM_INFO64, $0, &count) == KERN_SUCCESS
        }
    }
}

@MainActor struct M8SystemStatsTests {
    private func afterTwoTicks() async throws -> SystemSnapshot {
        let service = SystemStatsService()
        service.start()
        defer { service.stop() }
        let deadline = ContinuousClock.now + .seconds(5)
        while service.history.count < 3 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(service.history.count >= 3)
        return service.snapshot
    }

    @Test(.enabled(if: canReadCPUTicks(), "Host processor counters unavailable"))
    func liveCPU() async throws {
        let snapshot = try await afterTwoTicks()
        let value = try #require(snapshot.cpu)
        #expect((0...1).contains(value))
    }

    @Test(.enabled(if: canReadMemoryCounters(), "Host VM or physical-memory counters unavailable"))
    func liveMemory() async throws {
        let snapshot = try await afterTwoTicks()
        let value = try #require(snapshot.memoryUsed)
        #expect((0...1).contains(value))
    }
}

@MainActor struct M8ReviewRegressionTests {
    @Test func activityAPIOptOutAlsoBlocksAgentURLs() throws {
        let service = AgentService()
        let api = ActivityAPIService()
        api.agentHandler = service.handle
        api.enabled = false
        api.handle(try #require(URL(string: "notchisland://agent?kind=claude&session=a&state=working")))
        #expect(service.board.sessions.isEmpty)
        api.enabled = true
        api.handle(try #require(URL(string: "notchisland://agent?kind=claude&session=a&state=working")))
        #expect(service.board.sessions.count == 1)
    }

    @Test func finishWithoutObservedStartOmitsDuration() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let s = AgentSession(id: "codex:x", kind: .codex, project: "api", state: .done, startedAt: t, updatedAt: t, finishedAt: t)
        #expect(AgentFormat.finished(s) == "Done")
    }
}
