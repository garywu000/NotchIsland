import AppKit
import ApplicationServices
import Security
import CoreAudio
import CoreMediaIO
import CoreMedia
import IslandCore

struct CaptureProcess {
    let pid: Int32
    let bundleID: String?
    let runningInput: Bool
    let inputTransports: [UInt32]
}

enum CaptureMapping {
    static func isPhysicalInput(_ transport: UInt32) -> Bool {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB,
             kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
             kAudioDeviceTransportTypePCI, kAudioDeviceTransportTypeFireWire,
             kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort,
             kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypeAVB,
             kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless:
            return true
        default: return false
        }
    }

    static func inputTransports(device: AudioObjectID, transport: (AudioObjectID) -> UInt32?,
                                hasInput: (AudioObjectID) -> Bool?,
                                constituents: (AudioObjectID) -> [AudioObjectID]?,
                                visited: Set<AudioObjectID> = []) -> [UInt32] {
        guard !visited.contains(device), let kind = transport(device) else {
            return [kAudioDeviceTransportTypeUnknown]
        }
        if kind != kAudioDeviceTransportTypeAggregate { return [kind] }
        guard let members = constituents(device), !members.isEmpty else {
            return [kAudioDeviceTransportTypeUnknown]
        }
        let nextVisited = visited.union([device])
        let result = members.flatMap { member -> [UInt32] in
            switch hasInput(member) {
            case true?: return inputTransports(device: member, transport: transport, hasInput: hasInput,
                                              constituents: constituents, visited: nextVisited)
            case false?: return []
            case nil: return [kAudioDeviceTransportTypeUnknown]
            }
        }
        return result.isEmpty ? [kAudioDeviceTransportTypeUnknown] : result
    }

    /// `physicalInputRunning` is whether any physical input device is actually capturing (nil = unknown).
    /// System services such as corespeechd and historicalaudiod briefly report running input with no
    /// device whenever any sound plays; without a running physical microphone that is not mic use.
    static func hasUnattributedInput(_ processes: [CaptureProcess], ownPID: Int32,
                                     physicalInputRunning: @autoclosure () -> Bool? = nil) -> Bool {
        var ambiguous = false
        for process in processes where process.runningInput && process.pid != ownPID {
            if process.inputTransports.contains(where: isPhysicalInput) {
                if process.pid <= 0 { return true }
            } else if process.inputTransports.isEmpty || process.inputTransports.contains(where: { $0 != kAudioDeviceTransportTypeVirtual }) {
                ambiguous = true
            }
        }
        return ambiguous && physicalInputRunning() != false
    }

    /// `appleSigned` vouches for a process that claims to be Siri (Codex review r1 #2): a bundle identifier alone
    /// must not earn the Siri exemption from microphone reporting.
    static func microphoneApps(_ processes: [CaptureProcess], ownPID: Int32,
                               appleSigned: (Int32) -> Bool,
                               resolve: (Int32) -> CaptureApp?) -> [CaptureApp] {
        var apps: [Int32: CaptureApp] = [:]
        for process in processes where process.runningInput && process.inputTransports.contains(where: isPhysicalInput) && process.pid != ownPID && process.pid > 0 {
            let resolved = resolve(process.pid)
            let bundle = resolved?.bundleID ?? process.bundleID
            let name = resolved?.name
            var app = CaptureApp(pid: process.pid, bundleID: bundle,
                name: name.flatMap { $0 == "Unknown app" || $0.isEmpty ? nil : $0 } ?? bundle ?? "Unknown app")
            if VoiceAssistant.isAssistant(app) {
                if appleSigned(process.pid) {
                    app.name = VoiceAssistant.displayName
                } else {
                    // Claims an Apple speech identity without Apple's signature: report it like any app.
                    app.bundleID = bundle.map { "unverified." + $0 }
                }
            }
            apps[process.pid] = app
        }
        return apps.values.sorted { $0.pid < $1.pid }
    }

    /// Whether the running process is Apple's code. Checked each time (no per-pid cache: a pid can be reused), and only
    /// for processes claiming a Siri bundle ID, which are few and only while capturing.
    static func isAppleSigned(pid: Int32) -> Bool {
        var code: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
              let code, let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    static func likelyCameraApp(cameraOn: Bool, microphoneApps: [CaptureApp], frontmost: CaptureApp?) -> CaptureApp? {
        guard cameraOn else { return nil }
        let microphoneApps = microphoneApps.filter { !VoiceAssistant.isAssistant($0) }   // Siri never holds the camera
        if microphoneApps.count == 1 { return microphoneApps[0] }
        let known = MeetingDetector.knownCallBundleIDs.union(["com.apple.photobooth", "com.apple.quicktimeplayerx", "com.obsproject.obs-studio"])
        guard let frontmost, let id = frontmost.bundleID?.lowercased(), known.contains(id) else { return nil }
        return frontmost
    }
}

/// Recovery records are keyed by device UID because HAL object IDs change on reconnection.
struct MicrophoneVolumeRecovery {
    let defaults: UserDefaults
    private let key = "M6MicrophoneVolumeRecovery"

    var saved: [String: Float] {
        (defaults.dictionary(forKey: key) ?? [:]).compactMapValues { ($0 as? NSNumber)?.floatValue }
    }

    private func persist(_ records: [String: Float]) -> Bool {
        defaults.set(records, forKey: key)
        return defaults.synchronize()
    }

    func mute(uid: String, volume: Float, write: (Float) -> Bool) -> Bool {
        guard volume > 0 else { return volume == 0 }
        var records = saved
        records[uid] = volume
        // A device can disconnect after accepting zero but before readback. Journal first.
        guard persist(records) else { return false }
        return write(0)
    }

    func restore(uid: String, currentVolume: Float?, write: (Float) -> Bool) -> Bool {
        var records = saved
        guard let original = records[uid] else { return true }
        guard let currentVolume else { return false }
        if currentVolume == 0, !write(original) { return false }
        records.removeValue(forKey: uid)
        return persist(records)
    }
}

extension InputMuteState {
    static func read(mute: UInt32?, volume: Float?, muteRequired: Bool = false,
                     volumeRequired: Bool = false) -> Self {
        if mute == 1 || volume == 0 { return .muted }
        if muteRequired && mute != 0 { return .unknown }
        if volumeRequired && volume == nil { return .unknown }
        if mute == 0 || (volume.map { $0 > 0 } == true) { return .unmuted }
        return .unknown
    }

    func confirms(_ muted: Bool) -> Bool {
        self == (muted ? .muted : .unmuted)
    }
}

struct MirrorCameraSnapshot {
    var deviceUID: String
    var wasRunning: Bool
    var likelyApp: CaptureApp?
    var deviceID: CMIOObjectID?

    func remainsConnected(to deviceIDs: Set<CMIOObjectID>, deviceUIDs: Set<String>, completeUIDs: Bool) -> Bool {
        if let deviceID, !deviceIDs.contains(deviceID) { return false }
        return !completeUIDs || deviceUIDs.contains(deviceUID)
    }

    func matches(id: CMIOObjectID, uid: String?) -> Bool {
        if let deviceID { return id == deviceID }
        return uid == deviceUID
    }
}

private func audioAddress(_ selector: UInt32, input: Bool = false) -> AudioObjectPropertyAddress {
    .init(mSelector: selector, mScope: input ? kAudioDevicePropertyScopeInput : kAudioObjectPropertyScopeGlobal,
          mElement: kAudioObjectPropertyElementMain)
}
private func audioRead<T: BitwiseCopyable>(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress, _ initial: T) -> T? {
    var property = property, value = initial
    var size = UInt32(MemoryLayout<T>.size)
    guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr,
          size == MemoryLayout<T>.size else { return nil }
    return value
}
private func audioList(_ id: AudioObjectID, _ selector: UInt32, input: Bool = false, output: Bool = false) -> [AudioObjectID]? {
    var address = audioAddress(selector, input: input), size: UInt32 = 0
    if output { address.mScope = kAudioDevicePropertyScopeOutput }
    guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return nil }
    guard size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    let status = ids.withUnsafeMutableBytes { AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0.baseAddress!) }
    return status == noErr ? Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size)) : nil
}
private func audioString(_ id: AudioObjectID, _ selector: UInt32) -> String? {
    var address = audioAddress(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout.size(ofValue: value))
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
}
private func aggregateConstituents(_ id: AudioObjectID) -> [AudioObjectID]? {
    if let active = audioList(id, kAudioAggregateDevicePropertyActiveSubDeviceList), !active.isEmpty {
        return active
    }
    var address = audioAddress(kAudioAggregateDevicePropertyFullSubDeviceList)
    var value: Unmanaged<CFArray>?
    var size = UInt32(MemoryLayout.size(ofValue: value))
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
          let uids = value?.takeRetainedValue() as? [String],
          let devices = audioList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices) else { return nil }
    let members = uids.compactMap { uid in devices.first { audioString($0, kAudioDevicePropertyDeviceUID) == uid } }
    // Preserve uncertainty if an inactive member cannot be resolved.
    return members + Array(repeating: AudioObjectID(kAudioObjectUnknown), count: uids.count - members.count)
}

private func captureInputTransports(_ id: AudioObjectID) -> [UInt32] {
    CaptureMapping.inputTransports(device: id, transport: {
        audioRead($0, audioAddress(kAudioDevicePropertyTransportType), UInt32(0))
    }, hasInput: {
        audioList($0, kAudioDevicePropertyStreams, input: true).map { !$0.isEmpty }
    }, constituents: aggregateConstituents)
}

private func cmioAddress(_ selector: Int, scope: Int = kCMIOObjectPropertyScopeGlobal) -> CMIOObjectPropertyAddress {
    .init(mSelector: UInt32(selector), mScope: UInt32(scope), mElement: UInt32(kCMIOObjectPropertyElementMain))
}
private func cmioList(_ id: CMIOObjectID, _ property: CMIOObjectPropertyAddress) -> [CMIOObjectID]? {
    var property = property, size: UInt32 = 0
    guard CMIOObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr else { return nil }
    guard size > 0 else { return [] }
    var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
    var used: UInt32 = 0
    let status = ids.withUnsafeMutableBytes { CMIOObjectGetPropertyData(id, &property, 0, nil, size, &used, $0.baseAddress!) }
    return status == noErr ? Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size)) : nil
}

private func cmioUID(_ id: CMIOObjectID) -> String? {
    var property = cmioAddress(kCMIODevicePropertyDeviceUID)
    var value: Unmanaged<CFString>?
    var used: UInt32 = 0
    guard CMIOObjectGetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &used, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
}

struct CameraDiscovery {
    let formats: [Bool?]?
    var isVideo: Bool { formats?.contains(true) == true }
    var incomplete: Bool { formats == nil || formats?.contains(nil) == true }
}

private func isVideoStream(_ id: CMIOObjectID) -> Bool? {
    var property = cmioAddress(kCMIOStreamPropertyFormatDescription)
    var value: Unmanaged<CMFormatDescription>?
    var used: UInt32 = 0
    guard CMIOObjectGetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &used, &value) == noErr,
          let format = value?.takeRetainedValue() else { return nil }
    let type = CMFormatDescriptionGetMediaType(format)
    return type == kCMMediaType_Video || type == kCMMediaType_Muxed
}

@MainActor
private final class CameraPropertyListener {
    let id: CMIOObjectID
    var address: CMIOObjectPropertyAddress
    let block: CMIOObjectPropertyListenerBlock
    init?(_ id: CMIOObjectID, _ selector: Int, changed: @escaping @MainActor @Sendable () -> Void) {
        self.id = id
        address = cmioAddress(selector)
        block = { _, _ in MainActor.assumeIsolated { changed() } }
        guard CMIOObjectAddPropertyListenerBlock(id, &address, .main, block) == noErr else { return nil }
    }
    isolated deinit { CMIOObjectRemovePropertyListenerBlock(id, &address, .main, block) }
}

@MainActor @Observable
public final class PrivacyMonitor {
    public private(set) var usage = PrivacyUsage.none
    public private(set) var canMuteMicrophone = false
    public private(set) var monitoringDegraded = false
    public private(set) var microphoneMuteState: InputMuteState = .unknown
    public var microphoneMuted: Bool { microphoneMuteState == .muted }
    @ObservationIgnored public var onChange: (() -> Void)?
    @ObservationIgnored private let starts = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { starts.stream }
    /// Which capture starts get a pop-up (Siri never does, and never hides another app's).
    @ObservationIgnored private var gate = CaptureStartGate()
    @ObservationIgnored private var gateTick: DispatchWorkItem?
    @ObservationIgnored private var liveUsage = PrivacyUsage.none
    @ObservationIgnored private var sample: PrivacyUsage?
    @ObservationIgnored private var audioSystem: [UInt32: AudioPropertyListener] = [:]
    @ObservationIgnored private var processListeners: [AudioObjectID: [UInt32: AudioPropertyListener]] = [:]
    @ObservationIgnored private var processIDs: Set<AudioObjectID> = []
    @ObservationIgnored private var inputListeners: [AudioPropertyListener] = []
    @ObservationIgnored private var inputListenerFailed = false
    @ObservationIgnored private var cameraSystem: CameraPropertyListener?
    @ObservationIgnored private var cameras: [CMIOObjectID: CameraPropertyListener] = [:]
    @ObservationIgnored private var cameraIDs: Set<CMIOObjectID> = []
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var screenTimer: Timer?
    /// The screenshot UI stays running long after a screenshot; listing every app each tick only to find it again
    /// was most of this check's cost, so the list is refreshed when apps launch or quit.
    @ObservationIgnored private var recorderApps: [NSRunningApplication] = []
    @ObservationIgnored private var input: AudioObjectID = 0
    @ObservationIgnored private var processesAvailable = false
    @ObservationIgnored private let recovery: MicrophoneVolumeRecovery
    @ObservationIgnored private var activeVolumeMuteUID: String?
    @ObservationIgnored private var mirrorSnapshot: MirrorCameraSnapshot?
    @ObservationIgnored private var cameraEnumerationFailed = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var initializing = false
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let mute = audioAddress(kAudioDevicePropertyMute, input: true)
    private static let volume = audioAddress(kAudioDevicePropertyVolumeScalar, input: true)

    public init(defaults: UserDefaults = .standard) { recovery = MicrophoneVolumeRecovery(defaults: defaults) }

    public func start() {
        guard !started else { return }
        started = true
        initializing = true
        rebuildMonitoring()
        initializing = false
        refresh()
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { if self.monitoringDegraded { self.rebuildMonitoring() } else { self.refresh() }; self.checkScreenRecording() } }
            })
        }
        checkScreenRecording()
    }

    public func stop() {
        started = false
        gateTick?.cancel()
        gateTick = nil
        gate = CaptureStartGate()
        sample = nil
        liveUsage = .none
        usage = .none
        mirrorSnapshot = nil
        microphoneMuteState = .unknown
        canMuteMicrophone = false
        monitoringDegraded = false
        activeVolumeMuteUID = nil
        restoreConnectedVolumes()
        input = 0
        audioSystem = [:]; processListeners = [:]; processIDs = []; inputListeners = []
        cameraSystem = nil; cameras = [:]; cameraIDs = []
        screenTimer?.invalidate(); screenTimer = nil
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers = []
    }

    public func setMirrorRunning(_ running: Bool, deviceUID: String? = nil) {
        if running, let deviceUID {
            guard mirrorSnapshot?.deviceUID != deviceUID else { return }
            // Device-wide activity cannot identify individual clients on a shared camera.
            let deviceID = cameraIDs.first { cmioUID($0) == deviceUID }
            let wasRunning = deviceID.map(cameraRunning) ?? false
            mirrorSnapshot = MirrorCameraSnapshot(deviceUID: deviceUID, wasRunning: wasRunning,
                likelyApp: wasRunning ? liveUsage.cameraLikelyApp : nil, deviceID: deviceID)
        } else {
            guard mirrorSnapshot != nil else { return }
            mirrorSnapshot = nil
        }
        refresh()
    }

    public func injectSample(_ value: PrivacyUsage?) {
        sample = value
        publish(value ?? liveUsage)
    }

    private static let processSelectors = [kAudioProcessPropertyPID, kAudioProcessPropertyBundleID,
        kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyDevices]

    private func rebuildMonitoring() {
        guard started else { return }
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultInputDevice,
                         kAudioHardwarePropertyDevices] where audioSystem[selector] == nil {
            audioSystem[selector] = AudioPropertyListener(Self.system, audioAddress(selector)) { [weak self] in
                self?.rebuildMonitoring()
            }
        }
        if cameraSystem == nil {
            cameraSystem = CameraPropertyListener(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices) { [weak self] in
                self?.rebuildMonitoring()
            }
        }
        rebuildInput()
        rebuildProcesses()
        rebuildCameras()
        refresh()
    }

    private func rebuildProcesses() {
        let ids = audioList(Self.system, kAudioHardwarePropertyProcessObjectList)
        processesAvailable = ids != nil
        processIDs = Set(ids ?? [])
        processListeners = processListeners.filter { processIDs.contains($0.key) }
        for id in processIDs {
            var listeners = processListeners[id] ?? [:]
            for selector in Self.processSelectors where listeners[selector] == nil {
                listeners[selector] = AudioPropertyListener(id, audioAddress(selector, input: selector == kAudioProcessPropertyDevices)) { [weak self] in
                    self?.refresh()
                }
            }
            processListeners[id] = listeners
        }
    }

    private func rebuildInput() {
        let next = audioRead(Self.system, audioAddress(kAudioHardwarePropertyDefaultInputDevice), AudioObjectID(0)) ?? 0
        let nextUID = audioString(next, kAudioDevicePropertyDeviceUID)
        let connected = audioList(Self.system, kAudioHardwarePropertyDevices)
        if next != input || nextUID != activeVolumeMuteUID ||
            connected?.contains(next) == false {
            activeVolumeMuteUID = nil
        }
        // Keep only this session's intentional mute; reconnects restore persisted volumes.
        restoreConnectedVolumes()
        input = next
        inputListeners = []
        inputListenerFailed = false
        guard input != 0 else { return }
        let properties = [audioAddress(kAudioDevicePropertyDeviceIsRunningSomewhere, input: true),
                          audioAddress(kAudioDevicePropertyDeviceIsRunningSomewhere), Self.mute, Self.volume]
        for var property in properties where AudioObjectHasProperty(input, &property) {
            if let listener = AudioPropertyListener(input, property, changed: { [weak self] in self?.refresh() }) {
                inputListeners.append(listener)
            } else { inputListenerFailed = true }
        }
    }

    private func rebuildCameras() {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        cameraEnumerationFailed = false
        if let ids = cmioList(system, cmioAddress(kCMIOHardwarePropertyDevices)) {
            var enumerated: Set<CMIOObjectID> = []
            var deviceUIDs: Set<String> = []
            var completeUIDs = true
            for id in ids {
                if let uid = cmioUID(id) { deviceUIDs.insert(uid) }
                else { completeUIDs = false }
                let formats = cmioList(id, cmioAddress(kCMIODevicePropertyStreams, scope: kCMIODevicePropertyScopeInput))?
                    .map(isVideoStream)
                let discovery = CameraDiscovery(formats: formats)
                if discovery.incomplete { cameraEnumerationFailed = true }
                if discovery.isVideo || (discovery.incomplete && cameraIDs.contains(id)) {
                    enumerated.insert(id)
                }
            }
            if let snapshot = mirrorSnapshot,
               !snapshot.remainsConnected(to: Set(ids), deviceUIDs: deviceUIDs, completeUIDs: completeUIDs) {
                mirrorSnapshot = nil
            }
            cameraIDs = enumerated
        } else { cameraEnumerationFailed = true }
        cameras = cameras.filter { cameraIDs.contains($0.key) }
        for id in cameraIDs where cameras[id] == nil {
            cameras[id] = CameraPropertyListener(id, kCMIODevicePropertyDeviceIsRunningSomewhere) { [weak self] in self?.refresh() }
        }
    }

    private func cameraRunning(_ id: CMIOObjectID) -> Bool {
        var address = cmioAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 0, used: UInt32 = 0
        return CMIOObjectGetPropertyData(id, &address, 0, nil, 4, &used, &running) == noErr && running != 0
    }

    private func fallbackInputRunning() -> Bool {
        guard input != 0, captureInputTransports(input).contains(where: { $0 != kAudioDeviceTransportTypeVirtual }) else { return false }
        if let running = audioRead(input, audioAddress(kAudioDevicePropertyDeviceIsRunningSomewhere, input: true), UInt32(0)) {
            return running == 1
        }
        // Global running state is only useful on an input-only device.
        guard let outputs = audioList(input, kAudioDevicePropertyStreams, output: true), outputs.isEmpty else { return false }
        return audioRead(input, audioAddress(kAudioDevicePropertyDeviceIsRunningSomewhere), UInt32(0)) == 1
    }

    /// True when any physical input device is capturing, false when none is, nil when unreadable.
    private func physicalInputRunning() -> Bool? {
        guard let devices = audioList(Self.system, kAudioHardwarePropertyDevices) else { return nil }
        var unknown = false
        for device in devices {
            guard let streams = audioList(device, kAudioDevicePropertyStreams, input: true) else { unknown = true; continue }
            guard !streams.isEmpty, captureInputTransports(device).contains(where: CaptureMapping.isPhysicalInput) else { continue }
            switch audioRead(device, audioAddress(kAudioDevicePropertyDeviceIsRunningSomewhere, input: true), UInt32(0)) {
            case 1?: return true
            case nil: unknown = true
            default: break
            }
        }
        return unknown ? nil : false
    }

    private static func captureApp(_ app: NSRunningApplication) -> CaptureApp {
        CaptureApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? "Unknown app")
    }

    private func refresh() {
        guard started, !initializing else { return }
        var processReadFailed = false
        var processDiscoveryFailed = false
        let processes = processIDs.compactMap { id -> CaptureProcess? in
            guard let pid = audioRead(id, audioAddress(kAudioProcessPropertyPID), Int32(0)),
                  let runningInput = audioRead(id, audioAddress(kAudioProcessPropertyIsRunningInput), UInt32(0)) else {
                processReadFailed = true
                processDiscoveryFailed = true
                return nil
            }
            let running = runningInput == 1
            var transports: [UInt32] = []
            if running {
                if let devices = audioList(id, kAudioProcessPropertyDevices, input: true) {
                    // kAudioObjectUnknown entries mean "no device", not an unreadable one.
                    for device in devices where device != AudioObjectID(kAudioObjectUnknown) {
                        transports.append(contentsOf: captureInputTransports(device))
                    }
                } else { processReadFailed = true }
                if transports.contains(kAudioDeviceTransportTypeUnknown) { processReadFailed = true }
            }
            return CaptureProcess(pid: pid, bundleID: audioString(id, kAudioProcessPropertyBundleID),
                runningInput: running, inputTransports: transports)
        }
        let apps = CaptureMapping.microphoneApps(processes, ownPID: ProcessInfo.processInfo.processIdentifier,
                                                 appleSigned: CaptureMapping.isAppleSigned(pid:)) {
            NSRunningApplication(processIdentifier: $0).map(Self.captureApp)
        }
        let shared = mirrorSnapshot.map { snapshot in
            snapshot.wasRunning && cameraIDs.contains { snapshot.matches(id: $0, uid: cmioUID($0)) && cameraRunning($0) }
        } ?? false
        let confirmedCamera = cameraIDs.contains { id in
            if let mirrorSnapshot, mirrorSnapshot.matches(id: id, uid: cmioUID(id)) { return false }
            return cameraRunning(id)
        }
        let cameraOn = shared || confirmedCamera
        let mic = CaptureMapping.hasUnattributedInput(processes, ownPID: ProcessInfo.processInfo.processIdentifier,
                                                      physicalInputRunning: physicalInputRunning()) ||
            ((!processesAvailable || processDiscoveryFailed) && fallbackInputRunning())
        let muteState = readMuteState(input)
        let available = muteState != .unknown && (isSettable(input, Self.mute) || isSettable(input, Self.volume))
        let degraded = audioSystem.count != 3 || !processesAvailable || processReadFailed ||
            processIDs.contains { processListeners[$0]?.count != Self.processSelectors.count } ||
            cameraSystem == nil || cameraEnumerationFailed || cameras.count != cameraIDs.count || inputListenerFailed
        let changedAvailability = canMuteMicrophone != available || monitoringDegraded != degraded || microphoneMuteState != muteState
        canMuteMicrophone = available
        microphoneMuteState = muteState
        monitoringDegraded = degraded
        liveUsage = PrivacyUsage(microphoneApps: apps, microphoneInUseUnattributed: mic, cameraOn: cameraOn,
            cameraLikelyApp: shared && !confirmedCamera ? mirrorSnapshot?.likelyApp : CaptureMapping.likelyCameraApp(cameraOn: cameraOn, microphoneApps: apps,
                frontmost: NSWorkspace.shared.frontmostApplication.map(Self.captureApp)),
            screenRecording: liveUsage.screenRecording, cameraSharedWithMirror: shared && !confirmedCamera,
            microphoneMuteState: muteState, screenRecordingApp: liveUsage.screenRecordingApp)
        if sample == nil { publish(liveUsage) }
        if changedAvailability { onChange?() }
    }

    private func scheduleGateTick() {
        gateTick?.cancel()
        gateTick = nil
        guard let deadline = gate.deadline else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let event = self.gate.tick(at: ProcessInfo.processInfo.systemUptime) {
                    self.starts.continuation.yield(.captureStarted(event))
                }
                self.scheduleGateTick()
            }
        }
        gateTick = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, deadline - ProcessInfo.processInfo.systemUptime), execute: item)
    }

    private func publish(_ value: PrivacyUsage) {
        guard usage != value else { return }
        usage = value
        if let event = gate.observe(value, at: ProcessInfo.processInfo.systemUptime) { starts.continuation.yield(.captureStarted(event)) }
        scheduleGateTick()
        onChange?()
    }

    private func readMuteState(_ id: AudioObjectID) -> InputMuteState {
        guard id != 0 else { return .unknown }
        var mute = Self.mute, volume = Self.volume
        return InputMuteState.read(mute: audioRead(id, mute, UInt32(0)), volume: audioRead(id, volume, Float(0)),
            muteRequired: AudioObjectHasProperty(id, &mute), volumeRequired: AudioObjectHasProperty(id, &volume))
    }

    private func isSettable(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress) -> Bool {
        guard id != 0 else { return false }
        var property = property, settable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(id, &property, &settable) == noErr && settable.boolValue
    }
    private func write<T: BitwiseCopyable>(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var property = property, value = value
        return AudioObjectSetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }
    private func writeVolume(_ id: AudioObjectID, _ volume: Float) -> Bool {
        guard let current = audioRead(id, Self.volume, Float(0)) else { return false }
        if current == volume { return true }
        return write(id, Self.volume, volume) &&
            audioRead(id, Self.volume, Float(0)).map { volume == 0 ? $0 == 0 : abs($0 - volume) < 0.0001 } == true
    }

    private func restoreVolume(_ id: AudioObjectID) {
        guard let uid = audioString(id, kAudioDevicePropertyDeviceUID) else { return }
        _ = recovery.restore(uid: uid, currentVolume: audioRead(id, Self.volume, Float(0))) { writeVolume(id, $0) }
    }

    private func restoreConnectedVolumes() {
        guard !recovery.saved.isEmpty else { return }
        for id in audioList(Self.system, kAudioHardwarePropertyDevices) ?? [] {
            if let uid = audioString(id, kAudioDevicePropertyDeviceUID), uid != activeVolumeMuteUID {
                restoreVolume(id)
            }
        }
    }

    @discardableResult public func setMicrophoneMuted(_ muted: Bool) -> Bool {
        guard sample == nil, input != 0 else { return false }
        guard canMuteMicrophone, readMuteState(input) != .unknown else {
            refresh()
            return false
        }
        let id = input
        let uid = audioString(id, kAudioDevicePropertyDeviceUID)
        var success = false
        if !muted, let uid, recovery.saved[uid] != nil {
            success = recovery.restore(uid: uid, currentVolume: audioRead(id, Self.volume, Float(0))) { writeVolume(id, $0) }
            if success { activeVolumeMuteUID = nil }
            if success, isSettable(id, Self.mute) {
                success = write(id, Self.mute, UInt32(0))
            }
        } else if isSettable(id, Self.mute) {
            success = write(id, Self.mute, UInt32(muted ? 1 : 0))
        } else if let uid, isSettable(id, Self.volume), let volume = audioRead(id, Self.volume, Float(0)) {
            if muted {
                success = recovery.mute(uid: uid, volume: volume) { writeVolume(id, $0) }
                if success { activeVolumeMuteUID = uid } else {
                    activeVolumeMuteUID = nil
                    restoreVolume(id)
                }
            } else { success = volume > 0 }
        }
        refresh()
        return success && microphoneMuteState.confirms(muted)
    }

    private func checkScreenRecording(relist: Bool = true) {
        guard started else { return }
        if relist {
            recorderApps = NSWorkspace.shared.runningApplications.filter {
                $0.bundleIdentifier == "com.apple.screencaptureui" || $0.executableURL?.lastPathComponent == "screencaptureui"
            }
        }
        let apps = recorderApps.filter { !$0.isTerminated }
        let recorder = AXIsProcessTrusted() ? apps.first { app in
            let element = AXUIElementCreateApplication(app.processIdentifier)
            var bar: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXExtrasMenuBarAttribute as CFString, &bar) == .success,
                  let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return false }
            return Self.hasStopItem(unsafeDowncast(bar, to: AXUIElement.self))
        } : nil
        liveUsage.screenRecording = recorder != nil
        liveUsage.screenRecordingApp = recorder.flatMap { app in
            guard app.bundleIdentifier == "com.apple.screencaptureui" else { return nil }
            return CaptureApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier, name: "Screenshot")
        }
        if sample == nil { publish(liveUsage) }
        if apps.isEmpty { screenTimer?.invalidate(); screenTimer = nil }
        else if screenTimer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkScreenRecording(relist: false) } }
            timer.tolerance = 0.5
            screenTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
    private static func hasStopItem(_ element: AXUIElement) -> Bool {
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return false }
        return items.contains { item in
            var title: CFTypeRef?
            return AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &title) == .success &&
                (title as? String) == "Stop Recording"
        }
    }
}
