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
}

enum CaptureMapping {
    static func microphoneApps(_ processes: [CaptureProcess], ownPID: Int32,
                               resolve: (Int32) -> CaptureApp?) -> [CaptureApp] {
        var apps: [Int32: CaptureApp] = [:]
        for process in processes where process.runningInput && process.pid != ownPID && process.pid > 0 {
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

struct MicrophoneVolumeFallback {
    private(set) var saved: Float?
    mutating func setMuted(_ muted: Bool, volume: Float, write: (Float) -> Bool) -> Bool {
        if muted {
            guard volume > 0 else { return true }
            guard write(0) else { return false }
            saved = volume
            return true
        }
        guard let saved else { return volume > 0 }
        if volume != 0 { self.saved = nil; return true }
        guard write(saved) else { return false }
        self.saved = nil
        return true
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
private func audioList(_ id: AudioObjectID, _ selector: UInt32) -> [AudioObjectID]? {
    var address = audioAddress(selector), size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return nil }
    guard size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    let status = ids.withUnsafeMutableBytes { AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0.baseAddress!) }
    return status == noErr ? Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size)) : nil
}
private func audioBundle(_ id: AudioObjectID) -> String? {
    var address = audioAddress(kAudioProcessPropertyBundleID)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout.size(ofValue: value))
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
}
private func cmioAddress(_ selector: Int, scope: Int = kCMIOObjectPropertyScopeGlobal) -> CMIOObjectPropertyAddress {
    .init(mSelector: UInt32(selector), mScope: UInt32(scope), mElement: UInt32(kCMIOObjectPropertyElementMain))
}
private func cmioList(_ id: CMIOObjectID, _ property: CMIOObjectPropertyAddress) -> [CMIOObjectID] {
    var property = property, size: UInt32 = 0
    guard CMIOObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
    var used: UInt32 = 0
    let status = ids.withUnsafeMutableBytes { CMIOObjectGetPropertyData(id, &property, 0, nil, size, &used, $0.baseAddress!) }
    return status == noErr ? Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size)) : []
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
    @ObservationIgnored public var onChange: (() -> Void)?
    @ObservationIgnored private let starts = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { starts.stream }
    @ObservationIgnored private var throttle = PrivacyStartThrottle()
    @ObservationIgnored private var liveUsage = PrivacyUsage.none
    @ObservationIgnored private var sample: PrivacyUsage?
    @ObservationIgnored private var audioSystem: [AudioPropertyListener] = []
    @ObservationIgnored private var processListeners: [AudioObjectID: [AudioPropertyListener]] = [:]
    @ObservationIgnored private var inputListeners: [AudioPropertyListener] = []
    @ObservationIgnored private var cameraSystem: CameraPropertyListener?
    @ObservationIgnored private var cameras: [CMIOObjectID: CameraPropertyListener] = [:]
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var screenTimer: Timer?
    @ObservationIgnored private var input: AudioObjectID = 0
    @ObservationIgnored private var processesAvailable = false
    @ObservationIgnored private var fallbacks: [AudioObjectID: MicrophoneVolumeFallback] = [:]
    @ObservationIgnored private var mirrorDeviceUID: String?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var initializing = false
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let mute = audioAddress(kAudioDevicePropertyMute, input: true)
    private static let volume = audioAddress(kAudioDevicePropertyVolumeScalar, input: true)

    public init() {}

    public func start() {
        guard !started else { return }
        started = true
        initializing = true
        if let listener = AudioPropertyListener(Self.system, audioAddress(kAudioHardwarePropertyProcessObjectList), changed: { [weak self] in self?.rebuildProcesses() }) {
            audioSystem.append(listener)
        }
        if let listener = AudioPropertyListener(Self.system, audioAddress(kAudioHardwarePropertyDefaultInputDevice), changed: { [weak self] in self?.rebuildInput() }) {
            audioSystem.append(listener)
        }
        cameraSystem = CameraPropertyListener(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices) { [weak self] in self?.rebuildCameras() }
        rebuildInput()
        rebuildProcesses()
        rebuildCameras()
        initializing = false
        refresh()
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh(); self?.checkScreenRecording() }
            })
        }
        checkScreenRecording()
    }

    public func stop() {
        started = false
        for id in Array(fallbacks.keys) { restoreVolume(id) }
        audioSystem = []; processListeners = [:]; inputListeners = []
        cameraSystem = nil; cameras = [:]
        screenTimer?.invalidate(); screenTimer = nil
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers = []
    }

    public func setMirrorRunning(_ running: Bool, deviceUID: String? = nil) {
        let next = running ? deviceUID : nil
        guard mirrorDeviceUID != next else { return }
        mirrorDeviceUID = next
        refresh()
    }

    public func injectSample(_ value: PrivacyUsage?) {
        sample = value
        publish(value ?? liveUsage)
    }

    private func rebuildProcesses() {
        guard started else { return }
        let ids = audioList(Self.system, kAudioHardwarePropertyProcessObjectList)
        processesAvailable = ids != nil
        let active = Set(ids ?? [])
        processListeners = processListeners.filter { active.contains($0.key) }
        for id in active where processListeners[id] == nil {
            processListeners[id] = [kAudioProcessPropertyPID, kAudioProcessPropertyBundleID, kAudioProcessPropertyIsRunningInput].compactMap {
                AudioPropertyListener(id, audioAddress($0)) { [weak self] in self?.refresh() }
            }
        }
        refresh()
    }

    private func rebuildInput() {
        guard started else { return }
        let next = audioRead(Self.system, audioAddress(kAudioHardwarePropertyDefaultInputDevice), AudioObjectID(0)) ?? 0
        if next != input { restoreVolume(input) }
        input = next
        inputListeners = []
        if input != 0 {
            inputListeners = [audioAddress(kAudioDevicePropertyDeviceIsRunningSomewhere), Self.mute, Self.volume].compactMap {
                AudioPropertyListener(input, $0) { [weak self] in self?.refresh() }
            }
        }
        refresh()
    }

    private func rebuildCameras() {
        guard started else { return }
        let ids = cmioList(CMIOObjectID(kCMIOObjectSystemObject), cmioAddress(kCMIOHardwarePropertyDevices))
        let active = Set(ids.filter { id in
            cmioList(id, cmioAddress(kCMIODevicePropertyStreams, scope: kCMIODevicePropertyScopeInput)).contains(where: isVideoStream)
        })
        cameras = cameras.filter { active.contains($0.key) }
        for id in active where cameras[id] == nil {
            cameras[id] = CameraPropertyListener(id, kCMIODevicePropertyDeviceIsRunningSomewhere) { [weak self] in self?.refresh() }
        }
        refresh()
    }

    private static func captureApp(_ app: NSRunningApplication) -> CaptureApp {
        CaptureApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? "Unknown app")
    }

    private func refresh() {
        guard started, !initializing else { return }
        let processes = processListeners.keys.compactMap { id -> CaptureProcess? in
            guard let pid = audioRead(id, audioAddress(kAudioProcessPropertyPID), Int32(0)) else { return nil }
            return CaptureProcess(pid: pid, bundleID: audioBundle(id),
                runningInput: audioRead(id, audioAddress(kAudioProcessPropertyIsRunningInput), UInt32(0)) == 1)
        }
        let apps = CaptureMapping.microphoneApps(processes, ownPID: ProcessInfo.processInfo.processIdentifier) {
            NSRunningApplication(processIdentifier: $0).map(Self.captureApp)
        }
        let cameraOn = cameras.keys.contains { id in
            if let mirrorDeviceUID, cmioUID(id) == mirrorDeviceUID { return false }
            var address = cmioAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
            var running: UInt32 = 0, used: UInt32 = 0
            return CMIOObjectGetPropertyData(id, &address, 0, nil, 4, &used, &running) == noErr && running != 0
        }
        let mic = !processesAvailable && audioRead(input, audioAddress(kAudioDevicePropertyDeviceIsRunningSomewhere), UInt32(0)) == 1
        let mute = audioRead(input, Self.mute, UInt32(0))
        let volume = audioRead(input, Self.volume, Float(0))
        let hardwareMute = isSettable(input, Self.mute)
        let available = hardwareMute || isSettable(input, Self.volume)
        let changedAvailability = canMuteMicrophone != available
        canMuteMicrophone = available
        liveUsage = PrivacyUsage(microphoneApps: apps, microphoneInUseUnattributed: mic, cameraOn: cameraOn,
            cameraLikelyApp: CaptureMapping.likelyCameraApp(cameraOn: cameraOn, microphoneApps: apps,
                frontmost: NSWorkspace.shared.frontmostApplication.map(Self.captureApp)),
            screenRecording: liveUsage.screenRecording, microphoneMuted: fallbacks[input]?.saved != nil ? volume == 0 : (hardwareMute ? mute == 1 : volume == 0))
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
    private func restoreVolume(_ id: AudioObjectID) {
        guard var fallback = fallbacks[id], let volume = audioRead(id, Self.volume, Float(0)) else { return }
        _ = fallback.setMuted(false, volume: volume) { write(id, Self.volume, $0) }
        fallbacks[id] = fallback.saved == nil ? nil : fallback
    }
    @discardableResult public func setMicrophoneMuted(_ muted: Bool) -> Bool {
        guard sample == nil else { return false }
        let id = input
        guard id != 0 else { return false }
        let success: Bool
        if fallbacks[id]?.saved != nil && !muted {
            restoreVolume(id)
            success = fallbacks[id] == nil
        } else if isSettable(id, Self.mute) {
            success = write(id, Self.mute, UInt32(muted ? 1 : 0))
        } else if isSettable(id, Self.volume), let volume = audioRead(id, Self.volume, Float(0)) {
            var fallback = fallbacks[id] ?? MicrophoneVolumeFallback()
            success = fallback.setMuted(muted, volume: volume) { write(id, Self.volume, $0) }
            fallbacks[id] = fallback.saved == nil ? nil : fallback
        } else { success = false }
        refresh()
        return success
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
