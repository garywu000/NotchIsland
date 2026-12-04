import Foundation

public enum ThermalLevel: Int, Sendable, Comparable, Codable {
    case nominal, fair, serious, critical

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct AlertApp: Sendable, Equatable, Hashable {
    public var bundleID: String?
    public var name: String
    public var pid: Int32
    public var isFrontmost: Bool = false
    /// When that process started: a PID can be reused by a later process, even of the same app, so Quit and Show
    /// must match this too (Codex review r2 #1).
    public var launchDate: Date?

    public init(bundleID: String?, name: String, pid: Int32, isFrontmost: Bool = false, launchDate: Date? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.pid = pid
        self.isFrontmost = isFrontmost
        self.launchDate = launchDate
    }
}

public enum SystemAlert: Sendable, Equatable {
    case thermal(ThermalLevel, topApp: AlertApp?)
    case memory(MemoryPressure, topApp: AlertApp?)
    case stuckApp(AlertApp, cpuPercent: Int)
}

public struct CPUSample: Sendable, Equatable {
    public var app: AlertApp
    public var cpuPercent: Double
    public var isFrontmost: Bool

    public init(app: AlertApp, cpuPercent: Double, isFrontmost: Bool) {
        self.app = app
        self.cpuPercent = cpuPercent
        self.isFrontmost = isFrontmost
    }
}

public struct SystemAlertPolicy: Sendable, Equatable {
    public var thermalEnabled = true, memoryEnabled = true, stuckAppEnabled = true
    public var ignoredBundleIDs: Set<String> = []
    public var cpuThreshold: Double = 95
    public var sustainedSamples = 12
    public var thermalSeriousDelay: TimeInterval = 30
    public var untouchedExpiriesToAcknowledge = 2
    public var repeatInterval: TimeInterval = 1800
    public var rearmAfterCalm: TimeInterval = 120
    public var memoryWarningDelay: TimeInterval = 20
    /// Samples further apart than this are not consecutive (sleep, a paused or gated sampler): streaks restart.
    public var sampleGapReset: TimeInterval = 30
    public init() {}
}

/// Thermal and memory each have an independent instance of the same persistence and cooldown rules.
private struct PressureEpisode: Sendable {
    enum Level { case calm, elevated, critical }
    private var level: Level = .calm
    private var began: TimeInterval?
    private var lastAlert: (level: Level, time: TimeInterval)?

    mutating func observe(_ next: Level, at t: TimeInterval, policy: SystemAlertPolicy) -> Bool {
        if level == .calm, let began, t - began >= policy.rearmAfterCalm { lastAlert = nil }
        if next != level || began == nil {
            level = next
            began = t
        }
        return next == .critical && raise(at: t, repeatInterval: policy.repeatInterval)
    }

    mutating func tick(at t: TimeInterval, delay: TimeInterval, repeatInterval: TimeInterval) -> Bool {
        guard level == .elevated, let began, t - began >= delay else { return false }
        return raise(at: t, repeatInterval: repeatInterval)
    }

    mutating func resetObservation() { level = .calm; began = nil }

    func nextTick(delay: TimeInterval, repeatInterval: TimeInterval) -> TimeInterval? {
        guard level == .elevated, let began else { return nil }
        return max(began + delay, lastAlert.map { $0.time + repeatInterval } ?? began)
    }

    private mutating func raise(at t: TimeInterval, repeatInterval: TimeInterval) -> Bool {
        if let lastAlert, t - lastAlert.time < repeatInterval,
           !(level == .critical && lastAlert.level == .elevated) { return false }
        lastAlert = (level, t)
        return true
    }
}

public struct SystemAlertEvaluator: Sendable {
    public var policy: SystemAlertPolicy {
        didSet {
            if !policy.thermalEnabled { thermalEpisode.resetObservation() }
            if !policy.memoryEnabled { memoryEpisode.resetObservation() }
            if !policy.stuckAppEnabled || policy.cpuThreshold != oldValue.cpuThreshold {
                streaks.removeAll()
            }
        }
    }

    private var thermalEpisode = PressureEpisode()
    private var memoryEpisode = PressureEpisode()
    private var topApp: AlertApp?
    private enum AppKey: Hashable {
        case bundle(String), pid(Int32)

        init(_ app: AlertApp) {
            self = app.bundleID.map(Self.bundle) ?? .pid(app.pid)
        }
    }
    private var streaks: [AppKey: Int] = [:]
    private var lastRaised: [AppKey: TimeInterval] = [:]
    private var acknowledged: Set<Int32> = []
    private var expiries: [Int32: Int] = [:]
    // Retain the identity of a PID even when a gated interval supplies no readings.
    private var trackedPIDs: [Int32: AppKey] = [:]
    private var lastCPUCall: TimeInterval?

    public init(policy: SystemAlertPolicy = .init()) { self.policy = policy }

    package mutating func resetObservations() {
        thermalEpisode.resetObservation()
        memoryEpisode.resetObservation()
        streaks.removeAll()
        topApp = nil
    }

    // After delivering a persistent warning, the platform can sleep until its cooldown ends.
    package var nextMemoryTick: TimeInterval? {
        memoryEpisode.nextTick(delay: policy.memoryWarningDelay, repeatInterval: policy.repeatInterval)
    }

    package var nextThermalTick: TimeInterval? {
        thermalEpisode.nextTick(delay: policy.thermalSeriousDelay, repeatInterval: policy.repeatInterval)
    }

    public mutating func setTopApp(_ app: AlertApp?) { topApp = app }

    public mutating func thermal(_ level: ThermalLevel, at t: TimeInterval) -> SystemAlert? {
        guard policy.thermalEnabled else { return nil }
        let state: PressureEpisode.Level = switch level {
        case .nominal, .fair: .calm
        case .serious: .elevated
        case .critical: .critical
        }
        return thermalEpisode.observe(state, at: t, policy: policy) ? .thermal(level, topApp: topApp) : nil
    }

    public mutating func thermalTick(at t: TimeInterval) -> SystemAlert? {
        guard policy.thermalEnabled,
              thermalEpisode.tick(at: t, delay: policy.thermalSeriousDelay, repeatInterval: policy.repeatInterval) else { return nil }
        return .thermal(.serious, topApp: topApp)
    }

    public mutating func memory(_ pressure: MemoryPressure, at t: TimeInterval) -> SystemAlert? {
        guard policy.memoryEnabled else { return nil }
        let state: PressureEpisode.Level = switch pressure {
        case .normal: .calm
        case .warning: .elevated
        case .critical: .critical
        }
        return memoryEpisode.observe(state, at: t, policy: policy) ? .memory(pressure, topApp: topApp) : nil
    }

    public mutating func memoryTick(at t: TimeInterval) -> SystemAlert? {
        guard policy.memoryEnabled,
              memoryEpisode.tick(at: t, delay: policy.memoryWarningDelay, repeatInterval: policy.repeatInterval) else { return nil }
        return .memory(.warning, topApp: topApp)
    }

    public mutating func cpu(_ samples: [CPUSample], at t: TimeInterval) -> SystemAlert? {
        guard policy.stuckAppEnabled else { return nil }
        if let lastCPUCall, t - lastCPUCall > policy.sampleGapReset { streaks.removeAll() }
        lastCPUCall = t
        var nextStreaks: [AppKey: Int] = [:]
        var winner: CPUSample?
        let present = Set(samples.map(\.app.pid))
        let keys = Set(samples.map { AppKey($0.app) })
        for (pid, key) in trackedPIDs where !present.contains(pid) && keys.contains(key) {
            forget(pid: pid)
        }
        for sample in samples {
            let app = sample.app
            let key = AppKey(app)
            if let previous = trackedPIDs[app.pid], previous != key { forget(pid: app.pid) }
            if acknowledged.contains(app.pid) || expiries[app.pid] != nil { trackedPIDs[app.pid] = key }
            guard sample.cpuPercent.isFinite, sample.cpuPercent >= 0, sample.cpuPercent >= policy.cpuThreshold,
                  !sample.isFrontmost, !app.isFrontmost, !acknowledged.contains(app.pid),
                  app.bundleID.map(policy.ignoredBundleIDs.contains) != true else { continue }
            let count = (streaks[key] ?? 0) + 1
            nextStreaks[key] = count
            if count >= policy.sustainedSamples, sample.cpuPercent > (winner?.cpuPercent ?? -.infinity),
               lastRaised[key].map({ t - $0 >= policy.repeatInterval }) ?? true {
                winner = sample
            }
        }
        streaks = nextStreaks
        guard let winner else { return nil }
        let key = AppKey(winner.app)
        trackedPIDs[winner.app.pid] = key
        lastRaised[key] = t
        return .stuckApp(winner.app, cpuPercent: Int(exactly: winner.cpuPercent.rounded()) ?? .max)
    }

    private mutating func forget(pid: Int32) {
        trackedPIDs[pid] = nil
        expiries[pid] = nil
        acknowledged.remove(pid)
    }

    public mutating func acknowledge(pid: Int32) { acknowledged.insert(pid) }

    public mutating func expiredUntouched(pid: Int32) {
        guard !acknowledged.contains(pid) else { return }
        expiries[pid, default: 0] += 1
        if expiries[pid, default: 0] >= policy.untouchedExpiriesToAcknowledge {
            acknowledge(pid: pid)
        }
    }
}
