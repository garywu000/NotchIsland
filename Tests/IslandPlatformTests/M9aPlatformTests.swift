import AppKit
import Darwin
import Testing
import IslandCore
@testable import IslandPlatform

@Suite @MainActor struct M9aPlatformTests {
    typealias Monitor = SystemAlertMonitor
    private let editor = AlertApp(bundleID: "test.editor", name: "Editor", pid: 10)
    private let browser = AlertApp(bundleID: "test.browser", name: "Browser", pid: 20, isFrontmost: true)

    @Test func gateAndTreeOwnership() {
        for cores in [1, 8, 24] {
            let threshold = 0.85 / Double(cores)
            #expect(!Monitor.shouldSample(busyFraction: threshold.nextDown, cores: cores))
            #expect(Monitor.shouldSample(busyFraction: threshold, cores: cores))
        }
        #expect(!Monitor.shouldSample(busyFraction: nil, cores: 8))
        #expect(!Monitor.shouldSample(busyFraction: 0.9, cores: 0))
        let parents: [pid_t: pid_t] = [11: 10, 12: 11, 20: 10, 21: 20, 30: 10, 31: 30, 41: 42, 42: 41]
        func owner(_ pid: pid_t) -> pid_t? {
            Monitor.owner(of: pid, parents: parents, regular: [10, 20, 30], ownPID: 30)
        }
        #expect(owner(10) == 10 && owner(12) == 10)
        #expect(owner(20) == 20 && owner(21) == 20)
        #expect(owner(30) == nil && owner(31) == nil)
        #expect(owner(1) == nil && owner(41) == nil && owner(99) == nil)
    }

    @Test func perProcessDeltasRespectOwnershipAndPidReuse() {
        typealias Reading = Monitor.ProcessReading
        let old: [pid_t: Reading] = [
            10: .init(owner: 10, started: 1, ticks: 10), 11: .init(owner: 10, started: 2, ticks: 20),
            20: .init(owner: 20, started: 1, ticks: 100), 21: .init(owner: 20, started: 2, ticks: 100),
            22: .init(owner: 20, started: 3, ticks: 200), 23: .init(owner: 10, started: 1, ticks: 1)
        ]
        let current: [pid_t: Reading] = [
            10: .init(owner: 10, started: 1, ticks: 210), 11: .init(owner: 10, started: 2, ticks: 320),
            20: .init(owner: 20, started: 1, ticks: 150), 21: .init(owner: 20, started: 8, ticks: 500),
            22: .init(owner: 20, started: 3, ticks: 199), 23: .init(owner: 20, started: 1, ticks: 100),
            24: .init(owner: 20, started: 9, ticks: 600)
        ]
        let result = Monitor.cpuSamples(apps: [editor, browser], previous: old, current: current, interval: 10,
                                        nanosPerTick: 32_000_000)
        #expect(result == [.init(app: editor, cpuPercent: 160, isFrontmost: false),
                           .init(app: browser, cpuPercent: 16, isFrontmost: true)])
        #expect(Monitor.cpuSamples(apps: [editor], previous: [:], current: current, interval: 10, nanosPerTick: 1).isEmpty)
        #expect(Monitor.cpuSamples(apps: [editor], previous: old, current: current, interval: 0, nanosPerTick: 1).isEmpty)
    }

    @Test func memoryContextAndCoalescedPressure() {
        var read: [pid_t] = []
        let top = Monitor.topMemoryApp(in: [editor, browser], ownPID: editor.pid) { read.append($0); return 20 }
        #expect(read == [browser.pid])
        #expect(top == browser && top?.isFrontmost == true)
        #expect(Monitor.topMemoryApp(in: [editor, browser], ownPID: 30) { $0 == editor.pid ? 200 : 20 } == editor)
        #expect(Monitor.topMemoryApp(in: [editor], ownPID: 30) { _ in nil } == nil)
        #expect(Monitor.pressureLevel([.warning, .critical]) == .critical)
        #expect(Monitor.pressureLevel(.warning) == .warning)
        #expect(Monitor.pressureLevel(.normal) == .normal)
    }

    @Test func thermalAndMemoryEventsFollowTheObservedState() async throws {
        var time: TimeInterval = 0
        var heat = ThermalLevel.serious
        var pressure = MemoryPressure.warning
        var monitor: Monitor? = Monitor(uptime: { time }, readThermal: { heat }, readPressure: { pressure })
        let events = try #require(monitor?.events)
        monitor?.start()
        monitor?.start()
        // A normal reading on the five-second tick cancels this warning.
        time = 5
        pressure = .normal
        try #require(monitor?.memoryTimer).fire()
        #expect(monitor?.memoryTimer == nil)
        time = 10
        pressure = .warning
        monitor?.memoryPressureChanged(pressure)
        time = 29
        try #require(monitor?.memoryTimer).fire()
        time = 30
        try #require(monitor?.memoryTimer).fire()
        NotificationCenter.default.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        time = 31
        heat = .critical
        NotificationCenter.default.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        pressure = .critical
        monitor?.memoryPressureChanged(pressure)
        #expect(monitor?.memoryTimer == nil)
        monitor?.stop()
        monitor?.start()
        monitor?.stop()
        monitor = nil

        var received: [SystemAlert] = []
        for await event in events {
            guard case let .systemAlert(alert) = event else { Issue.record("Expected a system alert"); continue }
            // The top memory process depends on the machine running the test.
            if case let .memory(level, app) = alert {
                #expect(app?.pid != getpid())
                received.append(.memory(level, topApp: nil))
            } else { received.append(alert) }
        }
        #expect(received == [.memory(.warning, topApp: nil), .thermal(.serious, topApp: nil),
                             .thermal(.critical, topApp: nil), .memory(.critical, topApp: nil)])
    }

    @Test func overlappingSleepLockAndSessionChanges() throws {
        let monitor = Monitor()
        defer { monitor.stop() }
        monitor.start()
        // Establish a known active session independent of the test runner's real display state.
        for reason: Monitor.PauseReason in [.displaySleep, .inactiveSession, .screenLock] { monitor.pause(reason, false) }
        let timer = try #require(monitor.cpuTimer)
        #expect(timer.timeInterval == 10 && timer.tolerance == 2)
        monitor.start()
        #expect(monitor.cpuTimer === timer)
        monitor.pause(.displaySleep, true)
        monitor.pause(.screenLock, true)
        monitor.pause(.inactiveSession, true)
        #expect(!timer.isValid && monitor.cpuTimer == nil)
        monitor.pause(.displaySleep, false)
        monitor.pause(.screenLock, false)
        #expect(monitor.cpuTimer == nil)
        monitor.pause(.inactiveSession, false)
        #expect(monitor.cpuTimer?.isValid == true)
        var policy = SystemAlertPolicy()
        policy.thermalEnabled = false
        policy.stuckAppEnabled = false
        monitor.apply(policy: policy)
        #expect(monitor.cpuTimer == nil)
        monitor.stop()
        monitor.pause(.inactiveSession, false)
        #expect(monitor.cpuTimer == nil)
    }

    @Test func capsLockOnlyOnEdges() {
        var state: Bool?
        #expect(CapsLockWatcher.transition(to: true, from: &state) == nil)
        #expect(CapsLockWatcher.transition(to: true, from: &state) == nil)
        #expect(CapsLockWatcher.transition(to: false, from: &state) == .capsLock(on: false))
        #expect(CapsLockWatcher.transition(to: false, from: &state) == nil)
        #expect(CapsLockWatcher.transition(to: true, from: &state) == .capsLock(on: true))
        let watcher = CapsLockWatcher()
        #expect(watcher.isAvailable == AXIsProcessTrusted())
        watcher.start()
        watcher.stop()
        watcher.start()
        watcher.stop()
    }

    @Test func spacesTrackEachDisplayAndSkipFullScreen() {
        var ids: [String: UInt64] = [:]
        var spaces: [[String: Any]] = (1...12).map { ["ManagedSpaceID": $0, "type": 0] }
        spaces.insert(["id64": UInt64(101), "type": 4], at: 2)
        func change(_ display: String, _ index: Int) -> TransientEvent? {
            SpaceSwitchWatcher.change(display: ["Current Space": spaces[index], "Spaces": spaces], uuid: display,
                                      previous: &ids, labels: ["A:11": "Coding"])
        }
        #expect(change("A", 0) == nil && change("B", 0) == nil)
        #expect(change("A", 11) == .spaceSwitch(index: 11, count: 12, label: "Coding"))
        #expect(change("B", 0) == nil)
        #expect(change("B", 1) == .spaceSwitch(index: 2, count: 12, label: nil))
        #expect(change("B", 2) == nil)
        #expect(change("B", 1) == .spaceSwitch(index: 2, count: 12, label: nil))
        #expect(change("A", 11) == nil)
        #expect(SpaceSwitchWatcher.change(display: [:], uuid: "A", previous: &ids, labels: [:]) == nil)
        let main = [["Display Identifier": "Main"]]
        #expect(FullScreenDisplays.managedDisplay(in: main, uuid: "A", isMain: false, separateSpaces: true) == nil)
        #expect(FullScreenDisplays.managedDisplay(in: main, uuid: "A", isMain: false, separateSpaces: false) != nil)
        #expect(SpaceSwitchWatcher().isAvailable == (FullScreenDisplays.spaces != nil))
    }

    @Test func focusRefreshWithoutAQuickControlOrShortcut() {
        var focused = true
        let service = QuickControlsService(privacy: PrivacyMonitor(), activityAPI: ActivityAPIService(),
                                          now: Date.init, acquire: { nil }, release: { _ in 0 },
                                          readFocus: { focused })
        var settings = AppSettings()
        settings.quickControls = []
        service.applySettings(settings)
        #expect(service.states.isEmpty && service.isFocusActive)
        focused = false
        service.refreshFocusStatus()
        #expect(!service.isFocusActive)
    }

    @Test func realChildProcessAttribution() throws { try verifyHelper(listen: false) }

    @Test(.enabled(if: try permitsLoopback(), "Sandbox denied a loopback listener"))
    func realChildServerAttribution() throws { try verifyHelper(listen: true) }

    /// The fixture registers the runner as a regular app and starts its own child process. The server
    /// variant exercises the same libproc path with a real listener at a kernel-assigned port.
    private func verifyHelper(listen: Bool) throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        let script = """
        use IO::Socket::INET;
        $| = 1;
        my $server;
        if ($ARGV[0]) {
            $server = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1) or die $!;
        }
        print "R";
        scalar <STDIN>;
        """
        child.arguments = ["-e", script, listen ? "1" : "0"]
        let input = Pipe(), output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        try child.run()
        defer { try? input.fileHandleForWriting.close(); child.waitUntilExit() }
        #expect(try output.fileHandleForReading.read(upToCount: 1) == Data("R".utf8))
        let host = AlertApp(bundleID: nil, name: "Test host", pid: getpid())
        let tree = Monitor.processReadings(apps: [host], ownPID: getppid())
        #expect(tree[child.processIdentifier]?.owner == host.pid)
        #expect(tree[host.pid]?.owner == host.pid)
        #expect(Monitor.processReadings(apps: [host], ownPID: host.pid).isEmpty)
    }
}

private func permitsLoopback() throws -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let size = socklen_t(address.sin_len)
    let status = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, size) }
    }
    if status == 0 { return true }
    if errno == EPERM || errno == EACCES { return false }
    throw POSIXError(.init(rawValue: errno) ?? .EIO)
}

@Suite @MainActor struct CopyWatcherTests {
    /// ⌘C then the clipboard changes: one confirmation. ⌘C with nothing copied: none.
    /// Its own clock: on a busy machine the real 1 s window could pass before the first check, and the test then waited
    /// forever for an event (a stuck CI run, December 2026).
    @Test(.timeLimit(.minutes(1))) func confirmsOnlyARealCopy() async throws {
        let watcher = CopyWatcher()
        var count = 3
        watcher.changeCount = { count }
        var now = Date(timeIntervalSince1970: 1_000)
        watcher.clock = { now }
        var events = watcher.events.makeAsyncIterator()
        watcher.copyPressed()
        count = 4
        let first = await events.next()
        #expect(first == .copied(sequence: 1))

        watcher.copyPressed()   // clipboard unchanged this time
        try await Task.sleep(for: .milliseconds(120))
        now += 1.2   // the window runs out
        watcher.copyPressed()
        count = 5
        let second = await events.next()
        #expect(second == .copied(sequence: 2))   // the unchanged press produced nothing in between
        watcher.stop()
    }
}
