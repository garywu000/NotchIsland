import AppKit
import IslandCore

public enum AudioCapturePermissionState: Hashable, Sendable {
    case notDetermined, consented, authorized, denied
}

@MainActor @Observable public final class AppVolumeService {
    public private(set) var apps: [AppVolumeState] = []
    public private(set) var permissionState: AudioCapturePermissionState = .notDetermined
    public private(set) var lastError: String?
    public var activeTapCount: Int { taps.count }
    public var liveAvailabilityError: String? { sample ? nil : backend.availabilityError }
    public var rememberLevels = false {
        didSet {
            if rememberLevels {
                if let data = defaults.data(forKey: Self.levelsKey), let saved = try? JSONDecoder().decode([String: Level].self, from: data) {
                    levels.merge(saved) { current, _ in current }
                }
                saveLevels()
            } else { defaults.removeObject(forKey: Self.levelsKey); suspendIfIdle() }
        }
    }
    private struct Level: Codable { var volume: Double = 1; var muted = false }
    private struct RunningTap {
        var tap: any AudioProcessTap
        var output: AudioProcessOutput
        var objectIDs: Set<UInt32>
        var heartbeat: UInt64
        var lastBeat: TimeInterval
    }
    @ObservationIgnored private let backend: any AudioProcessBackend
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let uptime: () -> TimeInterval
    private static let levelsKey = "M7RememberedAppLevels"
    private var levels: [String: Level] = [:]
    private var taps: [String: RunningTap] = [:]
    private struct Failure {
        var message: String
        var output: AudioProcessOutput
        var retryAt: TimeInterval?
        var gateBlocked = false
    }
    private var failures: [String: Failure] = [:]
    private var mixerVisible = true
    var isPolling: Bool { timer != nil }
    public var hasAdjustedLevels: Bool { sample ? apps.contains(where: { $0.needsTap }) : !levels.isEmpty }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    private var suppressedUntilPlaybackStops: Set<String> = []
    private var sleeping = false
    private var sample = false

    public init(backend: any AudioProcessBackend = HALAudioProcessBackend(), defaults: UserDefaults = .standard, uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.backend = backend; self.defaults = defaults; self.uptime = uptime
        if defaults.bool(forKey: "M7AudioCaptureConsent") { permissionState = .consented }
    }

    public func start(reattachOnNewPlayback: Bool = false) {
        guard timer == nil, !sample else { return }
        guard backend.availabilityError == nil else { lastError = backend.availabilityError; return }
        if reattachOnNewPlayback {
            // Observe remembered levels at launch, but do not mute or tap audio already playing.
            suppressedUntilPlaybackStops = Set(backend.processes().filter(\.playing).map { $0.app.id })
        }
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.willSleep() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.didWake() }
            }
        ]
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.3   // lets macOS coalesce this with other wakeups
        self.timer = timer
        backend.startMonitoring { [weak self] in self?.audioServiceRestarted() }
        RunLoop.main.add(timer, forMode: .common)
        refresh()
    }

    public func setMixerVisible(_ visible: Bool) {
        mixerVisible = visible
        if visible { start() }
        else { suspendIfIdle() }
    }
    private func suspendIfIdle() {
        // Nothing tapped and nothing to restore: stop polling, even with Remember App Levels on (Codex bug scan #9).
        guard timer != nil, !mixerVisible, taps.isEmpty, levels.isEmpty, !sample else { return }
        stop()
    }

    public func stop() {
        timer?.invalidate(); timer = nil
        backend.stopMonitoring()
        sleeping = false
        suppressedUntilPlaybackStops = []
        sample = false
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        teardownAll()
        apps = []
    }
    isolated deinit { stop() }

    public func willSleep() { sleeping = true; teardownAll() }
    public func didWake() { sleeping = false; failures = [:]; lastError = nil; refresh() }
    private func audioServiceRestarted() {
        teardownAll(); failures = [:]; lastError = nil; refresh()
    }
    public func requestPermissionIfNeeded() -> Bool {
        guard !sample, backend.availabilityError == nil else { lastError = backend.availabilityError; return false }
        defaults.set(true, forKey: "M7AudioCaptureConsent")
        permissionState = .consented
        failures = [:]; lastError = nil
        refresh()
        return permissionState != .denied
    }

    public func setVolume(_ volume: Double, for appID: String) {
        guard volume.isFinite else { return }
        if sample {
            updateSample(appID) { $0.volume = min(1, max(0, volume)) }
            return
        }
        guard backend.availabilityError == nil else { return }
        var level = levels[appID] ?? Level()
        level.volume = min(1, max(0, volume))
        apply(level, id: appID)
    }
    public func setMuted(_ muted: Bool, for appID: String) {
        if sample {
            updateSample(appID) { $0.isMuted = muted }
            return
        }
        guard backend.availabilityError == nil else { return }
        var level = levels[appID] ?? Level()
        level.muted = muted
        apply(level, id: appID)
    }
    public func reset(_ appID: String) {
        if sample { updateSample(appID) { $0.volume = 1; $0.isMuted = false }; return }
        apply(Level(), id: appID)
    }
    public func resetAll() {
        if sample { for id in apps.map(\.id) { reset(id) }; return }
        teardownAll(); levels = [:]; failures = [:]; lastError = nil
        saveLevels(); refresh(); suspendIfIdle()
    }
    private func apply(_ level: Level, id: String) {
        suppressedUntilPlaybackStops.remove(id)
        if level.volume >= 0.999 && !level.muted {
            levels[id] = nil; teardown(id)
        } else { levels[id] = level }
        if lastError == failures[id]?.message { lastError = nil }
        failures[id] = nil
        saveLevels(); refresh(); suspendIfIdle()
    }
    private func saveLevels() {
        guard rememberLevels else { return }
        let persistent = levels.filter { !$0.key.hasPrefix("pid:") }
        if let data = try? JSONEncoder().encode(persistent) { defaults.set(data, forKey: Self.levelsKey) }
    }
    private func teardown(_ id: String) { taps.removeValue(forKey: id)?.tap.stop() }
    private func teardownAll() {
        for id in Array(taps.keys) { teardown(id) }
    }

    public func refresh() {
        guard timer != nil, !sleeping, !sample, backend.availabilityError == nil else { return }
        let entries = backend.processes()
        let now = uptime()
        let ids = Set(entries.map(\.app.id))
        suppressedUntilPlaybackStops.formIntersection(Set(entries.filter(\.playing).map { $0.app.id }))
        for id in Array(taps.keys) where !ids.contains(id) { teardown(id) }
        for id in Array(failures.keys) where !ids.contains(id) && failures[id]?.gateBlocked != true {
            if lastError == failures[id]?.message { lastError = nil }
            failures[id] = nil
        }
        var result: [AppVolumeState] = []
        for entry in entries {
            let id = entry.app.id
            let level = levels[id] ?? Level()
            var state = AppVolumeState(app: entry.app, volume: level.volume, isMuted: level.muted, isOutputtingAudio: entry.playing)
            if let failure = failures[id], !failure.gateBlocked, failure.output != entry.output || !entry.playing {
                failures[id] = nil
                if lastError == failure.message { lastError = nil }
            }
            if !entry.playing { teardown(id) }
            if !state.needsTap { teardown(id) }
            else if permissionState == .notDetermined || permissionState == .denied { state.status = .needsPermission }
            else {
                if var running = taps[id] {
                    if running.output != entry.output || running.objectIDs != Set(entry.objectIDs) || !running.tap.healthy {
                        teardown(id)
                    } else if running.tap.heartbeat != running.heartbeat {
                        running.heartbeat = running.tap.heartbeat; running.lastBeat = now; taps[id] = running
                    } else if now - running.lastBeat >= 3 {
                        teardown(id)
                        let message = "Audio tap stalled; original audio restored"
                        failures[id] = Failure(message: message, output: entry.output, retryAt: nil)
                        lastError = message
                    }
                }
                if let failure = failures[id], let retryAt = failure.retryAt, now >= retryAt {
                    failures[id] = nil
                    if lastError == failure.message { lastError = nil }
                }
                if taps[id] == nil, failures[id] == nil, entry.playing, !suppressedUntilPlaybackStops.contains(id) {
                    if taps.count >= 8 { state.status = .failed("Eight adjusted apps maximum") }
                    else {
                        do {
                            let tap = try backend.makeTap(for: entry, gain: PerAppVolumeCurve.linearGain(for: level.volume, muted: false), muted: level.muted)
                            taps[id] = RunningTap(tap: tap, output: entry.output, objectIDs: Set(entry.objectIDs), heartbeat: tap.heartbeat, lastBeat: now)
                            permissionState = .authorized
                        } catch {
                            let retryAt: TimeInterval?
                            var gateBlocked = false
                            switch error {
                            case AudioProcessError.permission: permissionState = .denied; retryAt = nil
                            case AudioProcessError.liveGateFailed: retryAt = nil; gateBlocked = true
                            default: retryAt = now + 3
                            }
                            failures[id] = Failure(message: error.localizedDescription, output: entry.output, retryAt: retryAt, gateBlocked: gateBlocked)
                            lastError = error.localizedDescription
                        }
                    }
                }
                if let tap = taps[id]?.tap {
                    tap.set(gain: PerAppVolumeCurve.linearGain(for: level.volume, muted: false), muted: level.muted)
                    state.status = .active
                } else if permissionState == .denied { state.status = .needsPermission }
                else if let error = failures[id] { state.status = .failed(error.message) }
            }
            result.append(state)
        }
        if apps != result { apps = result }
        suspendIfIdle()
    }

    public func injectSample(_ enabled: Bool = true) {
        sample = enabled
        if enabled {
            teardownAll()
            lastError = nil
            apps = [
                .init(app: .init(id: "sample.music", bundleID: "com.apple.Music", name: "Music", pids: []), volume: 0.5, isOutputtingAudio: true, status: .active),
                .init(app: .init(id: "sample.safari", bundleID: "com.apple.Safari", name: "Safari", pids: []), isOutputtingAudio: true)
            ]
        } else {
            apps = []
            lastError = backend.availabilityError
            if mixerVisible || rememberLevels || !levels.isEmpty { start() }
            refresh(); suspendIfIdle()
        }
    }
    private func updateSample(_ id: String, change: (inout AppVolumeState) -> Void) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        change(&apps[index])
        apps[index].status = apps[index].needsTap ? .active : .direct
    }
    public var isSample: Bool { sample }
    public var diagnosticSummary: String {
        "apps=\(apps.count) taps=\(activeTapCount) permission=\(permissionState) gate=\(backend.availabilityError == nil ? "available" : "blocked") failures=\(failures.count)"
    }
}
