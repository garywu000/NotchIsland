import AppKit
import Darwin
import CoreAudio
import AudioTapIO
import IslandCore

public struct AudioProcessOutput: Hashable, Sendable {
    public var device: AudioObjectID
    public var sampleRate: Double
    public init(device: AudioObjectID, sampleRate: Double) {
        self.device = device
        self.sampleRate = sampleRate
    }
}

public struct AudioProcessEntry: Sendable {
    public var app: AudioAppIdentity
    public var objectIDs: [AudioObjectID]
    public var bundleIDs: [String]
    public var output: AudioProcessOutput
    public var playing: Bool
    public init(app: AudioAppIdentity, objectIDs: [AudioObjectID], bundleIDs: [String], output: AudioProcessOutput, playing: Bool) {
        self.app = app
        self.objectIDs = objectIDs
        self.bundleIDs = bundleIDs
        self.output = output
        self.playing = playing
    }
}

public enum AudioProcessError: Error, LocalizedError {
    case hal(String, OSStatus)
    case unsupportedFormat
    case formatMismatch(String)
    case permission
    case liveGateFailed
    public var errorDescription: String? {
        switch self {
        case let .hal(operation, status): return "\(operation): OSStatus \(status)"
        case .unsupportedFormat: return "Unsupported audio format or device"
        case let .formatMismatch(reason): return "Unsupported audio format: \(reason)"
        case .permission: return "System Audio Recording Only permission is required"
        case .liveGateFailed: return "App volume is unavailable until the live audio safety gate passes."
        }
    }
}

@MainActor public protocol AudioProcessTap: AnyObject {
    var heartbeat: UInt64 { get }
    var healthy: Bool { get }
    func set(gain: Float, muted: Bool)
    func stop()
}

@MainActor public protocol AudioProcessBackend: AnyObject {
    var availabilityError: String? { get }
    func startMonitoring(onRestart: @escaping @MainActor @Sendable () -> Void)
    func stopMonitoring()
    func processes() -> [AudioProcessEntry]
    func makeTap(for entry: AudioProcessEntry, gain: Float, muted: Bool) throws -> any AudioProcessTap
}

public extension AudioProcessBackend {
    var availabilityError: String? { nil }
    func startMonitoring(onRestart: @escaping @MainActor @Sendable () -> Void) {}
    func stopMonitoring() {}
}

private func address(_ selector: UInt32, scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
private func value<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: UInt32, _ initial: T, scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> T? {
    var a = address(selector, scope: scope), result = initial
    var size = UInt32(MemoryLayout<T>.size)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &result) == noErr else { return nil }
    return result
}
private func list(_ id: AudioObjectID, _ selector: UInt32, scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var a = address(selector, scope: scope), size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
    var result = [AudioObjectID](repeating: 0, count: Int(size) / 4)
    guard result.withUnsafeMutableBytes({ AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0.baseAddress!) }) == noErr else { return [] }
    return Array(result.prefix(Int(size) / 4))
}
private func string(_ id: AudioObjectID, _ selector: UInt32) -> String? {
    var a = address(selector), result: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout.size(ofValue: result))
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &result) == noErr else { return nil }
    return result?.takeRetainedValue() as String?
}
private func check(_ operation: String, _ status: OSStatus) throws {
    if status == kAudioDevicePermissionsError { throw AudioProcessError.permission }
    guard status == noErr else { throw AudioProcessError.hal(operation, status) }
}
private func format(_ id: AudioObjectID, _ selector: UInt32) -> AudioStreamBasicDescription? {
    value(id, selector, AudioStreamBasicDescription())
}
private func float32(_ f: AudioStreamBasicDescription) -> Bool {
    f.mFormatID == kAudioFormatLinearPCM && f.mBitsPerChannel == 32 && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mFormatFlags & kAudioFormatFlagIsBigEndian == 0
}

@MainActor public final class HALAudioProcessBackend: AudioProcessBackend {
    // Live gate passed 2026-11-28 on Mac17,2 / macOS 27.2: -12.04 dB at gain 0.25, no false mic use,
    // kill -9 of the tapping process left the source playing and the default output unchanged.
    public static let liveGateVerified = true
    public var availabilityError: String? {
        Self.liveGateVerified ? nil : AudioProcessError.liveGateFailed.localizedDescription
    }
    private var restartListener: AudioPropertyListener?
    public init() {}
    public func startMonitoring(onRestart: @escaping @MainActor @Sendable () -> Void) {
        restartListener = AudioPropertyListener(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyServiceRestarted), changed: onRestart)
    }
    public func stopMonitoring() { restartListener = nil }
    public static func output(for object: AudioObjectID) -> AudioProcessOutput? {
        let devices = list(object, kAudioProcessPropertyDevices, scope: kAudioDevicePropertyScopeOutput)
        let device = devices.first { $0 != 0 } ?? value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0
        guard device != 0, let rate = value(device, kAudioDevicePropertyNominalSampleRate, Double(0)), rate > 0 else { return nil }
        return .init(device: device, sampleRate: rate)
    }
    public func processes() -> [AudioProcessEntry] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let running = NSWorkspace.shared.runningApplications
        var candidates: [AudioProcessEntry] = []
        for object in list(system, kAudioHardwarePropertyProcessObjectList) {
            guard let pid = value(object, kAudioProcessPropertyPID, Int32(0)), pid > 0, pid != ownPID else { continue }
            let processApp = NSRunningApplication(processIdentifier: pid)
            let bundle = string(object, kAudioProcessPropertyBundleID) ?? processApp?.bundleIdentifier
            let owner = running.filter { candidate in
                guard candidate.activationPolicy != .prohibited, let parent = candidate.bundleIdentifier, let bundle else { return false }
                return Self.belongsToBundle(bundle, parent: parent)
            }.max { ($0.bundleIdentifier?.count ?? 0) < ($1.bundleIdentifier?.count ?? 0) }
                ?? (processApp == nil || processApp?.activationPolicy == .prohibited ? Self.ownerApplication(of: pid, bundle: bundle) : nil)
            let resolved = owner ?? processApp
            guard resolved != nil else { continue }
            if let resolved, resolved.activationPolicy == .prohibited && owner == nil { continue }
            let canonical = owner?.bundleIdentifier ?? processApp?.bundleIdentifier ?? bundle
            if canonical?.hasPrefix("com.apple.audio.") == true || canonical != nil && canonical == Bundle.main.bundleIdentifier { continue }
            let playing = value(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1
            guard let output = Self.output(for: object) else { continue }
            let id = canonical ?? "pid:\(pid)"
            let identity = AudioAppIdentity(id: id, bundleID: canonical, name: resolved?.localizedName ?? canonical ?? "Process \(pid)", pids: [pid])
            candidates.append(AudioProcessEntry(app: identity, objectIDs: [object], bundleIDs: Self.restoreBundles(actual: bundle, canonical: canonical), output: output, playing: playing))
        }
        return Self.group(candidates, ownPID: ownPID, ownBundleID: Bundle.main.bundleIdentifier)
    }

    static func belongsToBundle(_ bundle: String, parent: String) -> Bool {
        let child = bundle.lowercased(), host = parent.lowercased()
        return child == host || child.hasPrefix(host + ".")
    }

    static func restoreBundles(actual: String?, canonical: String?) -> [String] {
        guard let canonical else { return [] }
        // A shared XPC bundle can belong to multiple unrelated hosts. Restore only the host
        // and its own bundle namespace; resolved helpers are tapped by process object ID.
        guard let actual, belongsToBundle(actual, parent: canonical) else { return [canonical] }
        return Array(Set([canonical, actual])).sorted()
    }

    static func ancestorPID(of pid: Int32, parent: (Int32) -> Int32?, isHost: (Int32) -> Bool) -> Int32? {
        var current = pid
        var visited = Set<Int32>()
        while current > 1, visited.insert(current).inserted {
            guard let next = parent(current), next > 1, !visited.contains(next) else { return nil }
            if isHost(next) { return next }
            current = next
        }
        return nil
    }

    // WebKit XPC services are launched by launchd (PPID 1), even when owned by
    // different browsers or WKWebView apps. The private libSystem symbol is
    // optional, like the app's other runtime-resolved macOS integrations.
    private static let responsiblePIDLookup: (@convention(c) (Int32) -> Int32)? = {
        guard let handle = dlopen(nil, RTLD_NOW) else { return nil }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Int32).self)
    }()

    static func ownerPID(of pid: Int32, bundle: String?, parent: (Int32) -> Int32?,
                         responsible: (Int32) -> Int32?, isHost: (Int32) -> Bool) -> Int32? {
        if let bundle, belongsToBundle(bundle, parent: "com.apple.WebKit"),
           let host = responsible(pid), host > 1, host != pid, isHost(host) {
            return host
        }
        return ancestorPID(of: pid, parent: parent, isHost: isHost)
    }

    private static func ownerApplication(of pid: Int32, bundle: String?) -> NSRunningApplication? {
        let owner = ownerPID(of: pid, bundle: bundle, parent: { current in
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            return Int32(info.pbi_ppid)
        }, responsible: { responsiblePIDLookup?($0) }, isHost: { current in
            guard let app = NSRunningApplication(processIdentifier: current) else { return false }
            return app.activationPolicy != .prohibited
        })
        return owner.flatMap { NSRunningApplication(processIdentifier: $0) }
    }

    static func group(_ candidates: [AudioProcessEntry], ownPID: Int32, ownBundleID: String?) -> [AudioProcessEntry] {
        var entries: [String: AudioProcessEntry] = [:]
        for candidate in candidates {
            guard !candidate.app.pids.contains(ownPID),
                  candidate.app.bundleID?.hasPrefix("com.apple.audio.") != true,
                  ownBundleID == nil || candidate.app.bundleID != ownBundleID else { continue }
            let id = candidate.app.id
            var entry = entries[id] ?? candidate
            if candidate.playing && !entry.playing { entry.output = candidate.output }
            entry.playing = entry.playing || candidate.playing
            entry.app.pids = Array(Set(entry.app.pids + candidate.app.pids)).sorted()
            entry.objectIDs = Array(Set(entry.objectIDs + candidate.objectIDs)).sorted()
            entry.bundleIDs = Array(Set(entry.bundleIDs + candidate.bundleIDs)).sorted()
            entries[id] = entry
        }
        return entries.values.sorted { $0.app.id < $1.app.id }
    }

    public func makeTap(for entry: AudioProcessEntry, gain: Float, muted: Bool) throws -> any AudioProcessTap {
        guard Self.liveGateVerified else { throw AudioProcessError.liveGateFailed }
        let description = CATapDescription(stereoMixdownOfProcesses: entry.objectIDs)
        description.bundleIDs = entry.bundleIDs
        description.isProcessRestoreEnabled = !entry.bundleIDs.isEmpty
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        return try HALAudioTap(description: description, output: entry.output, gain: gain, muted: muted)
    }
}

@MainActor public final class HALAudioTap: AudioProcessTap {
    private var tap: AudioObjectID = 0
    private var aggregate: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?
    private var context: OpaquePointer?
    private var started = false
    public var heartbeat: UInt64 { context.map(audio_tap_context_heartbeat) ?? 0 }
    public var rms: Double { context.map(audio_tap_context_rms) ?? 0 }
    public var healthy: Bool {
        started && value(aggregate, kAudioDevicePropertyDeviceIsAlive, UInt32(0)) == 1
    }

    public init(description: CATapDescription, output: AudioProcessOutput?, gain: Float, muted: Bool) throws {
        do {
            if let output {
                guard let uid = string(output.device, kAudioDevicePropertyDeviceUID) else { throw AudioProcessError.formatMismatch("output device UID unavailable") }
                description.deviceUID = uid
            }
            try check("create process tap", AudioHardwareCreateProcessTap(description, &tap))
            guard let tapFormat = format(tap, kAudioTapPropertyFormat), float32(tapFormat) else { throw AudioProcessError.formatMismatch("process tap is not Float32") }
            var composition: [String: Any] = [
                kAudioAggregateDeviceNameKey: "NotchIsland Audio",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]
            ]
            if let output {
                guard let uid = string(output.device, kAudioDevicePropertyDeviceUID) else { throw AudioProcessError.formatMismatch("output device UID unavailable") }
                composition[kAudioAggregateDeviceMainSubDeviceKey] = uid
                composition[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: uid]]
            }
            try check("create private aggregate", AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregate))
            let outStreams = list(aggregate, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
            let inStreams = list(aggregate, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
            guard let inputStream = inStreams.last, let inputFormat = format(inputStream, kAudioStreamPropertyVirtualFormat), float32(inputFormat) else { throw AudioProcessError.formatMismatch("aggregate tap input stream missing or not Float32 (\(inStreams.count) streams)") }
            var index: UInt32 = 0
            for stream in inStreams.dropLast() {
                guard let f = format(stream, kAudioStreamPropertyVirtualFormat) else { throw AudioProcessError.unsupportedFormat }
                index += f.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? f.mChannelsPerFrame : 1
            }
            let outFormat = outStreams.first.flatMap { format($0, kAudioStreamPropertyVirtualFormat) }
            if output != nil {
                guard let f = outFormat else { throw AudioProcessError.formatMismatch("aggregate has no output stream") }
                guard float32(f) else { throw AudioProcessError.formatMismatch("aggregate output is not Float32 (\(f.mBitsPerChannel) bits, flags \(f.mFormatFlags))") }
                // The tap stream reports its native rate (often 48 kHz) even when the output runs at another
                // (44.1 kHz on built-in speakers). The HAL resamples drift-compensated sub-taps to the
                // aggregate's clock, so IO buffers line up; the IOProc still clamps to the shorter buffer.
                // Verified live 2026-11-28: gain 0.25 measured -12.04 dB (-29.03 → -41.08 dBFS) at 48k→44.1k.
            }
            let config = AudioTapFormatConfig(tap_stream_index: index, output_stream_index: 0, tap_channels: inputFormat.mChannelsPerFrame, output_channels: outFormat?.mChannelsPerFrame ?? 0, sample_rate: inputFormat.mSampleRate, tap_non_interleaved: inputFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0, output_non_interleaved: (outFormat?.mFormatFlags ?? 0) & kAudioFormatFlagIsNonInterleaved != 0)
            guard let context = audio_tap_context_create(config, gain, muted) else { throw AudioProcessError.unsupportedFormat }
            self.context = context
            try check("create IOProc", audio_tap_create_io_proc(aggregate, context, &proc))
            if inStreams.count > 1, let proc {
                // Fail closed before starting the muted tap if physical input cannot be disabled.
                try check("disable hardware input streams", audio_tap_disable_hardware_inputs(aggregate, proc, UInt32(inStreams.count)))
            }
            try check("start IOProc", AudioDeviceStart(aggregate, proc))
            started = true
        } catch {
            stop()
            throw error
        }
    }

    public func set(gain: Float, muted: Bool) {
        guard let context else { return }
        audio_tap_context_set_gain(context, gain)
        audio_tap_context_set_muted(context, muted)
    }
    public func stop() {
        if let context { audio_tap_context_set_active(context, false) }
        if started { AudioDeviceStop(aggregate, proc); started = false }
        if let proc { AudioDeviceDestroyIOProcID(aggregate, proc); self.proc = nil }
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
        if let context { audio_tap_context_destroy(context); self.context = nil }
    }
    isolated deinit { stop() }
}
