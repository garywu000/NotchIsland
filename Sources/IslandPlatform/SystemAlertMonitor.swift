import AppKit
import Darwin
import IslandCore

@MainActor
public final class SystemAlertMonitor {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    private var evaluator = SystemAlertEvaluator()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var pressureSource: DispatchSourceMemoryPressure?
    private var thermalTimer: Timer?
    private(set) var memoryTimer: Timer?
    private(set) var cpuTimer: Timer?
    private var previousHost: [CPUTicks] = []
    private var previousProcesses: [pid_t: ProcessReading] = [:]
    private var previousTime: TimeInterval?
    private var topCPU: AlertApp?
    private var pressure: MemoryPressure = .normal
    enum PauseReason { case displaySleep, inactiveSession, screenLock }
    private var pauses: Set<PauseReason> = []
    private var running = false
    /// The per-process scan runs off the main actor (Codex review r1 #8); results from an older generation are dropped.
    private var scanGeneration = 0
    private var scanInFlight = false
    private let ownPID = getpid()
    private let uptime: () -> TimeInterval
    private let readThermal: () -> ThermalLevel?
    private let readPressure: () -> MemoryPressure?
    private var now: TimeInterval { uptime() }

    public convenience init() {
        self.init(uptime: { ProcessInfo.processInfo.systemUptime }, readThermal: Self.thermalLevel,
                  readPressure: Self.currentPressure)
    }

    init(uptime: @escaping () -> TimeInterval, readThermal: @escaping () -> ThermalLevel?,
         readPressure: @escaping () -> MemoryPressure?) {
        self.uptime = uptime
        self.readThermal = readThermal
        self.readPressure = readPressure
    }

    public func start() {
        guard !running else { return }
        running = true
        observe(.default, ProcessInfo.thermalStateDidChangeNotification) { $0.checkThermal() }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let flags = self.pressureSource?.data, !flags.isEmpty else { return }
                // A coalesced event can contain both normal and critical. Recover the current state.
                let latest = flags.rawValue.nonzeroBitCount > 1 ? self.readPressure() : nil
                self.memoryPressureChanged(latest ?? Self.pressureLevel(flags))
            }
        }
        pressureSource = source
        source.resume()
        pressure = readPressure() ?? .normal
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.pause(.displaySleep, true) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.pause(.displaySleep, false) }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.pause(.inactiveSession, true) }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.pause(.inactiveSession, false) }
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.pause(.screenLock, true) }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.pause(.screenLock, false) }

        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true { pauses.insert(.screenLock) }
        if session?[kCGSessionOnConsoleKey as String] as? Bool == false { pauses.insert(.inactiveSession) }
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { pauses.insert(.displaySleep) }
        updateCPUTimer()
        checkThermal()
        checkMemory()
    }

    public func stop() {
        running = false
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        pressureSource?.cancel()
        pressureSource = nil
        thermalTimer?.invalidate()
        thermalTimer = nil
        memoryTimer?.invalidate()
        memoryTimer = nil
        updateCPUTimer()
        pauses.removeAll()
        // A stopped interval cannot establish sustained heat, pressure, CPU use or calm.
        evaluator.resetObservations()
    }

    isolated deinit { stop(); stream.continuation.finish() }

    public func apply(policy: SystemAlertPolicy) {
        guard policy != evaluator.policy else { return }
        evaluator.policy = policy
        guard running else { return }
        updateCPUTimer()
        checkThermal()
        checkMemory()
    }

    public func acknowledge(pid: Int32) { evaluator.acknowledge(pid: pid) }
    public func expiredUntouched(pid: Int32) { evaluator.expiredUntouched(pid: pid) }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ action: @escaping @MainActor @Sendable (SystemAlertMonitor) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, self.running { action(self) }
            }
        }
        observers.append((center, token))
    }

    func pause(_ reason: PauseReason, _ paused: Bool) {
        if paused { pauses.insert(reason) } else { pauses.remove(reason) }
        updateCPUTimer()
    }

    private func updateCPUTimer() {
        guard running, pauses.isEmpty, evaluator.policy.stuckAppEnabled || evaluator.policy.thermalEnabled else {
            cpuTimer?.invalidate()
            cpuTimer = nil
            previousHost = []
            resetProcessBaseline()
            return
        }
        guard cpuTimer == nil else { return }
        previousHost = Self.hostTicks()
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleCPU() }
        }
        timer.tolerance = 2
        cpuTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func resetProcessBaseline() {
        scanGeneration &+= 1   // a scan still in flight describes an interval that no longer counts
        previousTime = nil
        previousProcesses.removeAll()
        topCPU = nil
        _ = evaluator.cpu([], at: now)
    }

    private static func thermalLevel() -> ThermalLevel? {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: nil
        }
    }

    private func checkThermal() {
        thermalTimer?.invalidate()
        thermalTimer = nil
        guard evaluator.policy.thermalEnabled, let state = readThermal() else { return }
        let t = now
        evaluator.setTopApp(currentTopCPU())
        let alert = evaluator.thermal(state, at: t) ?? evaluator.thermalTick(at: t)
        if let alert { stream.continuation.yield(.systemAlert(alert)) }
        if let deadline = evaluator.nextThermalTick {
            thermalTimer = timer(after: max(0.1, deadline - t)) { $0.checkThermal() }
        }
    }

    func memoryPressureChanged(_ level: MemoryPressure) {
        guard running else { return }
        pressure = level
        checkMemory()
    }

    private func checkMemory() {
        memoryTimer?.invalidate()
        memoryTimer = nil
        guard evaluator.policy.memoryEnabled else { return }
        let t = now
        let alert = evaluator.memory(pressure, at: t) ?? evaluator.memoryTick(at: t)
        if case let .memory(level, _) = alert {
            let top = topMemoryApp()
            evaluator.setTopApp(top)
            stream.continuation.yield(.systemAlert(.memory(level, topApp: top)))
        }
        if let deadline = evaluator.nextMemoryTick {
            // Recheck pending pressure every five seconds. After delivery use one cooldown timer.
            let delay = max(0.1, deadline - t)
            memoryTimer = timer(after: delay <= evaluator.policy.memoryWarningDelay ? min(5, delay) : delay) {
                $0.memoryPressureChanged($0.readPressure() ?? $0.pressure)
            }
        }
    }

    private func timer(after delay: TimeInterval,
                       _ action: @escaping @MainActor @Sendable (SystemAlertMonitor) -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.running { action(self) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    static func pressureLevel(_ flags: DispatchSource.MemoryPressureEvent) -> MemoryPressure {
        if flags.contains(.critical) { return .critical }
        if flags.contains(.warning) { return .warning }
        return .normal
    }

    private static func currentPressure() -> MemoryPressure? {
        var level: Int32 = 0
        var size = MemoryLayout.size(ofValue: level)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        return pressureLevel(.init(rawValue: UInt(level)))
    }

    private func regularApps() -> [AlertApp] {
        let workspace = NSWorkspace.shared
        let front = workspace.frontmostApplication?.processIdentifier
        return workspace.runningApplications.compactMap {
            let pid = $0.processIdentifier
            guard $0.activationPolicy == .regular, !$0.isTerminated, pid > 0, pid != ownPID else { return nil }
            let name = $0.localizedName ?? $0.executableURL?.lastPathComponent ?? "Process \(pid)"
            return AlertApp(bundleID: $0.bundleIdentifier, name: name, pid: pid, isFrontmost: pid == front, launchDate: Self.processStart(pid))
        }
    }

    private func currentTopCPU() -> AlertApp? {
        guard let topCPU, let app = NSRunningApplication(processIdentifier: topCPU.pid),
              !app.isTerminated, app.bundleIdentifier == topCPU.bundleID else { return nil }
        var current = topCPU
        current.isFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == current.pid
        return current
    }

    public func topMemoryApp() -> AlertApp? {
        Self.topMemoryApp(in: regularApps(), ownPID: ownPID) { pid in
            var usage = rusage_info_v2()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            return status == 0 ? usage.ri_phys_footprint : nil
        }
    }

    static func topMemoryApp(in apps: [AlertApp], ownPID: pid_t, footprint: (pid_t) -> UInt64?) -> AlertApp? {
        var highest: (app: AlertApp, bytes: UInt64)?
        for app in apps where app.pid != ownPID {
            guard let bytes = footprint(app.pid) else { continue }
            if let highest, highest.bytes >= bytes { continue }
            highest = (app, bytes)
        }
        return highest?.app
    }

    private func sampleCPU() {
        let ticks = Self.hostTicks()
        let busy = SystemStatsMath.cpuUsage(previous: previousHost, current: ticks)
        previousHost = ticks
        guard Self.shouldSample(busyFraction: busy, cores: ticks.count) else { resetProcessBaseline(); return }

        guard !scanInFlight else { return }
        let apps = regularApps()   // AppKit: read on the main actor
        let own = ownPID, generation = scanGeneration
        scanInFlight = true
        Task { [weak self] in
            let readings = await Task.detached(priority: .utility) { Self.processReadings(apps: apps, ownPID: own) }.value
            guard let self else { return }
            self.scanInFlight = false
            guard self.running, generation == self.scanGeneration else { return }
            let t = self.now
            // The user may have switched apps while the scan ran: front status is re-read now (Codex review r2 #6).
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let samples = Self.cpuSamples(apps: apps, previous: self.previousProcesses, current: readings,
                                          interval: t - (self.previousTime ?? t), nanosPerTick: Self.nanosPerTick)
                .map { sample in
                    var sample = sample
                    sample.isFrontmost = sample.app.pid == front
                    sample.app.isFrontmost = sample.isFrontmost
                    return sample
                }
            self.previousTime = t
            self.previousProcesses = readings
            self.topCPU = samples.max { $0.cpuPercent < $1.cpuPercent }?.app
            if let alert = self.evaluator.cpu(samples, at: t) { self.stream.continuation.yield(.systemAlert(alert)) }
        }
    }

    static func shouldSample(busyFraction: Double?, cores: Int) -> Bool {
        guard cores > 0, let busyFraction else { return false }
        return busyFraction >= 0.85 / Double(cores)
    }

    private static let nanosPerTick: Double = {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return Double(scale.numer) / Double(scale.denom)
    }()

    private static func hostTicks() -> [CPUTicks] {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var cores: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count) == KERN_SUCCESS,
              let info else { return [] }
        defer { vm_deallocate(mach_task_self_, UInt(bitPattern: info), UInt(count) * UInt(MemoryLayout<integer_t>.stride)) }
        let stride = Int(CPU_STATE_MAX)
        guard Int(count) >= Int(cores) * stride else { return [] }
        return (0..<Int(cores)).map { index in
            func ticks(_ state: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[index * stride + Int(state)])) }
            return CPUTicks(user: ticks(CPU_STATE_USER), system: ticks(CPU_STATE_SYSTEM),
                            idle: ticks(CPU_STATE_IDLE), nice: ticks(CPU_STATE_NICE))
        }
    }

    struct ProcessReading: Sendable {
        let owner: pid_t
        let started: UInt64
        let ticks: UInt64
    }

    /// When a process started, from the kernel (works for every process, unlike NSRunningApplication.launchDate).
    public nonisolated static func processStart(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
    }

    nonisolated static func owner(of pid: pid_t, parents: [pid_t: pid_t], regular: Set<pid_t>, ownPID: pid_t) -> pid_t? {
        guard pid != ownPID else { return nil }
        if regular.contains(pid) { return pid }
        return HALAudioProcessBackend.ancestorPID(of: pid, parent: { $0 == ownPID ? nil : parents[$0] },
                                                  isHost: { $0 != ownPID && regular.contains($0) })
    }

    nonisolated static func processReadings(apps: [AlertApp], ownPID: pid_t) -> [pid_t: ProcessReading] {
        let regular = Set(apps.map(\.pid)).subtracting([ownPID])
        guard !regular.isEmpty else { return [:] }
        let capacity = Int(proc_listallpids(nil, 0)) + 128
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        guard count > 0 else { return [:] }

        var parents: [pid_t: pid_t] = [:]
        var starts: [pid_t: UInt64] = [:]
        for pid in pids.prefix(Int(count)) where pid > 1 && pid != ownPID {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
            parents[pid] = pid_t(info.pbi_ppid)
            starts[pid] = info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
        }

        var result: [pid_t: ProcessReading] = [:]
        for (pid, start) in starts {
            guard let owner = owner(of: pid, parents: parents, regular: regular, ownPID: ownPID) else { continue }
            var task = proc_taskinfo()
            let size = Int32(MemoryLayout.size(ofValue: task))
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, size) == size else { continue }
            result[pid] = ProcessReading(owner: owner, started: start, ticks: task.pti_total_user + task.pti_total_system)
        }
        return result
    }

    static func cpuSamples(apps: [AlertApp], previous: [pid_t: ProcessReading], current: [pid_t: ProcessReading],
                           interval: TimeInterval, nanosPerTick: Double) -> [CPUSample] {
        guard interval > 0 else { return [] }
        var totals: [pid_t: Double] = [:]
        for (pid, reading) in current {
            guard let before = previous[pid], before.owner == reading.owner, before.started == reading.started,
                  reading.ticks >= before.ticks else { continue }
            totals[reading.owner, default: 0] += Double(reading.ticks - before.ticks)
        }
        return apps.compactMap { app in
            guard let ticks = totals[app.pid] else { return nil }
            let percent = ticks * nanosPerTick / 1e9 / interval * 100
            return CPUSample(app: app, cpuPercent: percent, isFrontmost: app.isFrontmost)
        }
    }
}
