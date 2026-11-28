import AppKit
import ApplicationServices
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

    static func microphoneApps(_ processes: [CaptureProcess], ownPID: Int32,
                               resolve: (Int32) -> CaptureApp?) -> [CaptureApp] {
        var apps: [Int32: CaptureApp] = [:]
        for process in processes where process.runningInput && process.inputTransports.contains(where: isPhysicalInput) && process.pid != ownPID && process.pid > 0 {
            let resolved = resolve(process.pid)
            let bundle = resolved?.bundleID ?? process.bundleID
            let name = resolved?.name
            apps[process.pid] = CaptureApp(pid: process.pid, bundleID: bundle,
                name: name.flatMap { $0 == "Unknown app" || $0.isEmpty ? nil : $0 } ?? bundle ?? "Unknown app")
        }
        return apps.values.sorted { $0.pid < $1.pid }
    }

    static func likelyCameraApp(cameraOn: Bool, microphoneApps: [CaptureApp], frontmost: CaptureApp?) -> CaptureApp? {
        guard cameraOn else { return nil }
        if microphoneApps.count == 1 { return microphoneApps[0] }
        let known: Set<String> = ["us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2",
            "com.cisco.webexmeetingsapp", "com.cisco.webex", "com.apple.facetime", "com.tinyspeck.slackmacgap",
            "com.hnc.discord", "com.google.chrome", "com.apple.safari", "com.microsoft.edgemac",
            "company.thebrowser.browser", "com.apple.photobooth", "com.apple.quicktimeplayerx", "com.obsproject.obs-studio"]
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
        guard volume > 0 else { return true }
        var records = saved
        if records[uid] == nil {
            records[uid] = volume
        }
        guard persist(records) else { return false }
        return write(0)
    }

    func restore(uid: String, write: (Float) -> Bool) -> Bool {
        var records = saved
        guard let original = records[uid] else { return true }
        guard write(original) else { return false }
        records.removeValue(forKey: uid)
        return persist(records)
    }
}

enum InputMuteState: Equatable {
    case muted, unmuted, unknown

    static func read(mute: UInt32?, volume: Float?) -> Self {
        if mute == 1 || volume == 0 { return .muted }
        if mute == 0 || volume != nil { return .unmuted }
        return .unknown
    }
}

struct MirrorCameraSnapshot {
    var deviceUID: String
    var wasRunning: Bool
    var likelyApp: CaptureApp?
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

private func isVideoStream(_ id: CMIOObjectID) -> Bool {
    var property = cmioAddress(kCMIOStreamPropertyFormatDescription)
    var value: Unmanaged<CMFormatDescription>?
    var used: UInt32 = 0
    guard CMIOObjectGetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &used, &value) == noErr,
          let format = value?.takeRetainedValue() else { return false }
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
    public private(set) var microphoneMuted = false
    @ObservationIgnored public var onChange: (() -> Void)?
    @ObservationIgnored private let starts = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { starts.stream }
    @ObservationIgnored private var throttle = PrivacyStartThrottle()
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
            // CoreMediaIO reports device-wide activity, not individual clients. Preserve
            // pre-existing activity on the shared device until the mirror stops.
            let wasRunning = cameraIDs.contains { cmioUID($0) == deviceUID && cameraRunning($0) }
            mirrorSnapshot = MirrorCameraSnapshot(deviceUID: deviceUID, wasRunning: wasRunning,
                likelyApp: wasRunning ? liveUsage.cameraLikelyApp : nil)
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
            for id in ids {
                if let streams = cmioList(id, cmioAddress(kCMIODevicePropertyStreams, scope: kCMIODevicePropertyScopeInput)) {
                    if streams.contains(where: isVideoStream) { enumerated.insert(id) }
                } else {
                    cameraEnumerationFailed = true
                    if cameraIDs.contains(id) { enumerated.insert(id) }
                }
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
        guard let transport = audioRead(input, audioAddress(kAudioDevicePropertyTransportType), UInt32(0)),
              CaptureMapping.isPhysicalInput(transport) else { return false }
        if let running = audioRead(input, audioAddress(kAudioDevicePropertyDeviceIsRunningSomewhere, input: true), UInt32(0)) {
            return running == 1
        }
        // Global running state is only useful on an input-only device.
        guard let outputs = audioList(input, kAudioDevicePropertyStreams, output: true), outputs.isEmpty else { return false }
        return audioRead(input, audioAddress(kAudioDevicePropertyDeviceIsRunningSomewhere), UInt32(0)) == 1
    }

    private static func captureApp(_ app: NSRunningApplication) -> CaptureApp {
        CaptureApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? "Unknown app")
    }

    private func refresh() {
        guard started, !initializing else { return }
        var processReadFailed = false
        let processes = processIDs.compactMap { id -> CaptureProcess? in
            guard let pid = audioRead(id, audioAddress(kAudioProcessPropertyPID), Int32(0)),
                  let runningInput = audioRead(id, audioAddress(kAudioProcessPropertyIsRunningInput), UInt32(0)) else {
                processReadFailed = true
                return nil
            }
            let running = runningInput == 1
            var transports: [UInt32] = []
            if running {
                if let devices = audioList(id, kAudioProcessPropertyDevices, input: true) {
                    for device in devices {
                        if let transport = audioRead(device, audioAddress(kAudioDevicePropertyTransportType), UInt32(0)) {
                            transports.append(transport)
                        } else { processReadFailed = true }
                    }
                } else { processReadFailed = true }
            }
            return CaptureProcess(pid: pid, bundleID: audioString(id, kAudioProcessPropertyBundleID),
                runningInput: running, inputTransports: transports)
        }
        let apps = CaptureMapping.microphoneApps(processes, ownPID: ProcessInfo.processInfo.processIdentifier) {
            NSRunningApplication(processIdentifier: $0).map(Self.captureApp)
        }
        let shared = mirrorSnapshot?.wasRunning == true
        let cameraOn = shared || cameraIDs.contains { id in
            if let mirrorSnapshot, cmioUID(id) == mirrorSnapshot.deviceUID { return false }
            return cameraRunning(id)
        }
        let mic = !processesAvailable && fallbackInputRunning()
        let muteState = InputMuteState.read(mute: audioRead(input, Self.mute, UInt32(0)),
            volume: audioRead(input, Self.volume, Float(0)))
        let available = isSettable(input, Self.mute) || isSettable(input, Self.volume)
        let degraded = audioSystem.count != 3 || !processesAvailable || processReadFailed ||
            processIDs.contains { processListeners[$0]?.count != Self.processSelectors.count } ||
            cameraSystem == nil || cameraEnumerationFailed || cameras.count != cameraIDs.count || inputListenerFailed
        let changedAvailability = canMuteMicrophone != available || monitoringDegraded != degraded
        canMuteMicrophone = available
        microphoneMuted = muteState == .muted
        monitoringDegraded = degraded
        liveUsage = PrivacyUsage(microphoneApps: apps, microphoneInUseUnattributed: mic, cameraOn: cameraOn,
            cameraLikelyApp: shared ? mirrorSnapshot?.likelyApp : CaptureMapping.likelyCameraApp(cameraOn: cameraOn, microphoneApps: apps,
                frontmost: NSWorkspace.shared.frontmostApplication.map(Self.captureApp)),
            screenRecording: liveUsage.screenRecording, microphoneMuted: muteState == .muted, cameraSharedWithMirror: shared)
        if sample == nil { publish(liveUsage) }
        if changedAvailability { onChange?() }
    }

    private func publish(_ value: PrivacyUsage) {
        guard usage != value else { return }
        usage = value
        if let event = throttle.update(value, at: ProcessInfo.processInfo.systemUptime) { starts.continuation.yield(.captureStarted(event)) }
        onChange?()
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
        if abs(current - volume) < 0.0001 { return true }
        return write(id, Self.volume, volume) &&
            audioRead(id, Self.volume, Float(0)).map { abs($0 - volume) < 0.0001 } == true
    }

    private func restoreVolume(_ id: AudioObjectID) {
        guard let uid = audioString(id, kAudioDevicePropertyDeviceUID) else { return }
        _ = recovery.restore(uid: uid) { writeVolume(id, $0) }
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
        guard sample == nil, input != 0, canMuteMicrophone else { return false }
        let id = input
        let uid = audioString(id, kAudioDevicePropertyDeviceUID)
        var success = false
        if !muted, let uid, recovery.saved[uid] != nil {
            success = recovery.restore(uid: uid) { writeVolume(id, $0) }
            if success { activeVolumeMuteUID = nil }
            if success, isSettable(id, Self.mute) {
                success = write(id, Self.mute, UInt32(0))
            }
        } else if isSettable(id, Self.mute) {
            success = write(id, Self.mute, UInt32(muted ? 1 : 0))
        } else if let uid, isSettable(id, Self.volume), let volume = audioRead(id, Self.volume, Float(0)) {
            if muted {
                success = recovery.mute(uid: uid, volume: volume) { writeVolume(id, $0) }
                if success, recovery.saved[uid] != nil { activeVolumeMuteUID = uid }
            } else { success = volume > 0 }
        }
        refresh()
        return success && microphoneMuted == muted
    }

    private func checkScreenRecording() {
        guard started else { return }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == "com.apple.screencaptureui" || $0.executableURL?.lastPathComponent == "screencaptureui"
        }
        liveUsage.screenRecording = AXIsProcessTrusted() && apps.contains { app in
            let element = AXUIElementCreateApplication(app.processIdentifier)
            var bar: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXExtrasMenuBarAttribute as CFString, &bar) == .success,
                  let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return false }
            return Self.hasStopItem(unsafeDowncast(bar, to: AXUIElement.self))
        }
        if sample == nil { publish(liveUsage) }
        if apps.isEmpty { screenTimer?.invalidate(); screenTimer = nil }
        else if screenTimer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkScreenRecording() } }
            timer.tolerance = 0.2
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
