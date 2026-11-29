import Foundation
import CoreAudio
import IOKit.pwr_mgt
import Intents
import IslandCore
import Testing
@testable import IslandPlatform

@Test func m6CaptureMappingAndLikelyApp() {
    let zoom = CaptureApp(pid: 10, bundleID: "us.zoom.xos", name: "Zoom")
    let other = CaptureApp(pid: 12, bundleID: "com.example.other", name: "Other")
    let processes = [
        CaptureProcess(pid: 10, bundleID: "us.zoom.xos", runningInput: true, inputTransports: [kAudioDeviceTransportTypeBuiltIn]),
        CaptureProcess(pid: 10, bundleID: "us.zoom.xos", runningInput: true, inputTransports: [kAudioDeviceTransportTypeBuiltIn]),
        CaptureProcess(pid: 11, bundleID: "com.example.self", runningInput: true, inputTransports: [kAudioDeviceTransportTypeBuiltIn]),
        CaptureProcess(pid: 12, bundleID: "com.example.other", runningInput: true, inputTransports: [kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeUSB]),
        CaptureProcess(pid: 13, bundleID: nil, runningInput: false, inputTransports: [kAudioDeviceTransportTypeBuiltIn]),
        CaptureProcess(pid: 14, bundleID: nil, runningInput: true, inputTransports: [kAudioDeviceTransportTypeVirtual]),
        CaptureProcess(pid: 15, bundleID: nil, runningInput: true, inputTransports: [kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeUnknown])
    ]
    let apps = CaptureMapping.microphoneApps(processes, ownPID: 11, appleSigned: { _ in true }) { $0 == 10 ? zoom : nil }
    #expect(apps == [zoom, CaptureApp(pid: 12, bundleID: other.bundleID, name: "com.example.other")])
    #expect(CaptureMapping.hasUnattributedInput(processes, ownPID: 11))
    #expect(!CaptureMapping.hasUnattributedInput(Array(processes.dropLast()), ownPID: 11))
    #expect(CaptureMapping.microphoneApps([processes[0]], ownPID: 11, appleSigned: { _ in true }) { pid in
        CaptureApp(pid: pid, bundleID: nil, name: "Unknown app")
    } == [CaptureApp(pid: 10, bundleID: "us.zoom.xos", name: "us.zoom.xos")])
    #expect(CaptureMapping.likelyCameraApp(cameraOn: false, microphoneApps: [zoom], frontmost: zoom) == nil)
    #expect(CaptureMapping.likelyCameraApp(cameraOn: true, microphoneApps: [other], frontmost: zoom) == other)
    #expect(CaptureMapping.likelyCameraApp(cameraOn: true, microphoneApps: apps, frontmost: zoom) == zoom)
    #expect(CaptureMapping.likelyCameraApp(cameraOn: true, microphoneApps: apps, frontmost: other) == nil)
}

@Test func siriMicrophoneDisplayName() {
    let process = CaptureProcess(pid: 10, bundleID: "com.apple.CoreSpeech", runningInput: true,
                                 inputTransports: [kAudioDeviceTransportTypeBuiltIn])
    let expected = CaptureApp(pid: 10, bundleID: "com.apple.CoreSpeech", name: "Siri")
    #expect(CaptureMapping.microphoneApps([process], ownPID: 11, appleSigned: { _ in true }) { _ in nil } == [expected])
    let resolved = CaptureApp(pid: 10, bundleID: process.bundleID, name: "corespeechd")
    #expect(CaptureMapping.microphoneApps([process], ownPID: 11, appleSigned: { _ in true }) { _ in resolved } == [expected])
}

@Test func m6AggregateCaptureMapping() {
    let transports: [AudioObjectID: UInt32] = [
        1: kAudioDeviceTransportTypeAggregate, 2: kAudioDeviceTransportTypeUSB,
        3: kAudioDeviceTransportTypeVirtual, 4: kAudioDeviceTransportTypeAggregate
    ]
    func resolve(_ members: [AudioObjectID], inputs: [AudioObjectID: Bool]) -> [UInt32] {
        CaptureMapping.inputTransports(device: 1, transport: { transports[$0] },
            hasInput: { inputs[$0] }, constituents: { $0 == 1 ? members : [1] })
    }
    func process(_ resolved: [UInt32], pid: Int32 = 10) -> CaptureProcess {
        CaptureProcess(pid: pid, bundleID: "com.example.capture", runningInput: true, inputTransports: resolved)
    }
    let physical = process(resolve([2, 3], inputs: [2: true, 3: true]))
    #expect(CaptureMapping.microphoneApps([physical], ownPID: 11, appleSigned: { _ in true }) { _ in nil }.map(\.pid) == [10])
    #expect(!CaptureMapping.hasUnattributedInput([physical], ownPID: 11))

    let virtualOnly = process(resolve([2, 3], inputs: [2: false, 3: true]))
    #expect(CaptureMapping.microphoneApps([virtualOnly], ownPID: 11, appleSigned: { _ in true }) { _ in nil }.isEmpty)
    #expect(!CaptureMapping.hasUnattributedInput([virtualOnly], ownPID: 11))

    for unresolved in [resolve([2], inputs: [:]), resolve([], inputs: [:]),
                       resolve([4], inputs: [1: true, 4: true])] {
        #expect(CaptureMapping.microphoneApps([process(unresolved)], ownPID: 11, appleSigned: { _ in true }) { _ in nil }.isEmpty)
        #expect(CaptureMapping.hasUnattributedInput([process(unresolved)], ownPID: 11))
        #expect(!CaptureMapping.hasUnattributedInput([process(unresolved, pid: 11)], ownPID: 11))
    }
    #expect(CaptureMapping.hasUnattributedInput([process([])], ownPID: 11))
}

@Test func m6SystemSoundIsNotMicrophoneUse() {
    // corespeechd / historicalaudiod report running input with no device whenever a sound plays.
    let speech = CaptureProcess(pid: 1113, bundleID: "com.apple.CoreSpeech", runningInput: true, inputTransports: [])
    let unknown = CaptureProcess(pid: 598, bundleID: nil, runningInput: true, inputTransports: [kAudioDeviceTransportTypeUnknown])
    #expect(!CaptureMapping.hasUnattributedInput([speech, unknown], ownPID: 11, physicalInputRunning: false))
    #expect(CaptureMapping.hasUnattributedInput([speech], ownPID: 11, physicalInputRunning: true))
    #expect(CaptureMapping.hasUnattributedInput([speech], ownPID: 11, physicalInputRunning: nil))
    #expect(CaptureMapping.microphoneApps([speech, unknown], ownPID: 11, appleSigned: { _ in true }) { _ in nil }.isEmpty)
    // A confirmed physical capture by an unresolvable process still counts.
    let anonymous = CaptureProcess(pid: 0, bundleID: nil, runningInput: true, inputTransports: [kAudioDeviceTransportTypeBuiltIn])
    #expect(CaptureMapping.hasUnattributedInput([anonymous], ownPID: 11, physicalInputRunning: false))
}

@Test func m6MuteFallback() throws {
    let name = "M6VolumeTest-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let recovery = MicrophoneVolumeRecovery(defaults: defaults)
    var volume: Float = 0.7
    let muted = recovery.mute(uid: "usb", volume: volume) {
        #expect(recovery.saved["usb"] == volume)
        volume = $0
        return true
    }
    #expect(muted)
    #expect(volume == 0 && recovery.saved["usb"] == 0.7)
    let reopened = MicrophoneVolumeRecovery(defaults: try #require(UserDefaults(suiteName: name)))
    #expect(!reopened.restore(uid: "usb", currentVolume: nil) { _ in
        Issue.record("Must not write when the current volume is unknown")
        return false
    })
    #expect(!reopened.restore(uid: "usb", currentVolume: volume) { _ in false })
    #expect(reopened.saved["usb"] == 0.7)
    #expect(reopened.restore(uid: "usb", currentVolume: volume) { volume = $0; return true })
    #expect(volume == 0.7 && reopened.saved.isEmpty)
    // HAL accepts the write, then readback fails (for example, USB disconnects).
    #expect(!reopened.mute(uid: "usb", volume: volume) { volume = $0; return false })
    #expect(reopened.saved["usb"] == 0.7)
    #expect(reopened.restore(uid: "usb", currentVolume: volume) { volume = $0; return true })
    #expect(volume == 0.7)
    #expect(reopened.saved.isEmpty)

    #expect(reopened.mute(uid: "usb", volume: volume) { volume = $0; return true })
    volume = 0.4 // The user changed gain after the original mute.
    #expect(reopened.restore(uid: "usb", currentVolume: volume) { _ in
        Issue.record("Must not overwrite a subsequent user volume change")
        return false
    })
    #expect(volume == 0.4 && reopened.saved.isEmpty)

    #expect(reopened.mute(uid: "usb", volume: volume) { volume = $0; return true })
    volume = 0.6
    #expect(reopened.mute(uid: "usb", volume: volume) { volume = $0; return true })
    #expect(reopened.saved["usb"] == 0.6)
    #expect(reopened.restore(uid: "usb", currentVolume: volume) { volume = $0; return true })
    #expect(volume == 0.6)
}

@Test @MainActor func m6UnknownMuteState() {
    #expect(InputMuteState.read(mute: 1, volume: nil) == .muted)
    #expect(InputMuteState.read(mute: nil, volume: nil) == .unknown)
    #expect(InputMuteState.read(mute: 0, volume: 0) == .muted)
    #expect(InputMuteState.read(mute: nil, volume: 0.5, muteRequired: true) == .unknown)
    #expect(InputMuteState.read(mute: 0, volume: nil, volumeRequired: true) == .unknown)
    #expect(InputMuteState.read(mute: nil, volume: 0.5) == .unmuted)
    #expect(!InputMuteState.unknown.confirms(false))
    #expect(!InputMuteState.unknown.confirms(true))
    #expect(InputMuteState.unmuted.confirms(false))
    #expect(InputMuteState.muted.confirms(true))

    let privacy = PrivacyMonitor()
    #expect(privacy.microphoneMuteState == .unknown)
    #expect(!privacy.canMuteMicrophone)
    #expect(!privacy.setMicrophoneMuted(false))
    let service = QuickControlsService(privacy: privacy, activityAPI: ActivityAPIService(),
        now: Date.init, acquire: { nil }, release: { _ in kIOReturnSuccess })
    service.refresh()
    #expect(service.states.first { $0.control == .muteMicrophone }?.availability == .unavailable("Mute state unavailable"))
    let usage = PrivacyUsage(microphoneInUseUnattributed: true, microphoneMuteState: .unknown)
    #expect(usage.microphoneMuteState == .unknown)
    #expect(usage != PrivacyUsage(microphoneInUseUnattributed: true))
}

@Test func m6CameraDiscoveryAndMirrorDisconnect() {
    #expect(CameraDiscovery(formats: [false]).isVideo == false)
    #expect(CameraDiscovery(formats: [false]).incomplete == false)
    #expect(CameraDiscovery(formats: [nil, false]).incomplete)
    #expect(CameraDiscovery(formats: [true, nil]).isVideo)
    #expect(CameraDiscovery(formats: [true, nil]).incomplete)
    #expect(CameraDiscovery(formats: nil).incomplete)
    let snapshot = MirrorCameraSnapshot(deviceUID: "camera", wasRunning: true, likelyApp: nil, deviceID: 12)
    #expect(snapshot.remainsConnected(to: [12], deviceUIDs: ["camera"], completeUIDs: true))
    #expect(snapshot.remainsConnected(to: [12], deviceUIDs: [], completeUIDs: false))
    #expect(!snapshot.remainsConnected(to: [13], deviceUIDs: [], completeUIDs: false))
    #expect(!snapshot.remainsConnected(to: [13], deviceUIDs: ["camera"], completeUIDs: true))
    #expect(snapshot.matches(id: 12, uid: nil))
    #expect(!snapshot.matches(id: 13, uid: "camera"))
}

@Test func m6FinderDesktopRecoveryAcrossLaunches() throws {
    let name = "M6FinderTest-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var preference: Bool?
    let first = FinderDesktopRecovery(defaults: defaults)
    #expect(first.toggle(current: preference) { preference = $0; return true })
    #expect(preference == false)
    let reopened = FinderDesktopRecovery(defaults: try #require(UserDefaults(suiteName: name)))
    #expect(!reopened.toggle(current: preference) { _ in false })
    #expect(reopened.toggle(current: preference) { preference = $0; return true })
    #expect(preference == nil)
    preference = true
    #expect(reopened.toggle(current: preference) { preference = $0; return true })
    #expect(reopened.toggle(current: preference) { preference = $0; return true })
    #expect(preference == true)
}

@Test @MainActor func m6QuickControlAvailabilityAndArguments() {
    #expect(QuickControlsService.focusAvailability(shortcut: nil, authorization: .notDetermined) == .needsSetup("Choose a Focus shortcut in Settings"))
    #expect(QuickControlsService.focusAvailability(shortcut: "Focus", authorization: .denied) == .needsPermission("Allow NotchIsland to read Focus status"))
    #expect(QuickControlsService.focusAvailability(shortcut: "Focus", authorization: .authorized) == .available)
    let name = "Toggle Focus; $(not a command)"
    #expect(QuickControlsService.shortcutArguments(name) == ["run", name])
}

@Test @MainActor func m6KeepAwakeExpiryAndActivity() async {
    var now = Date(timeIntervalSince1970: 10_000)
    var acquired = 0
    var released: [UInt32] = []
    let activityAPI = ActivityAPIService(now: { now })
    let service = QuickControlsService(privacy: PrivacyMonitor(), activityAPI: activityAPI, now: { now },
        acquire: { acquired += 1; return 12 }, release: { released.append($0); return kIOReturnSuccess })
    defer { service.stop() }
    var settings = AppSettings()
    settings.quickControls = [.keepAwake, .focus, .muteMicrophone]
    service.applySettings(settings)
    #expect(service.states.map(\.control) == settings.quickControls)
    service.startKeepAwake(minutes: 60)
    #expect(acquired == 1 && service.states.first?.isOn == true)
    #expect(activityAPI.activities.first?.id == "keep-awake")
    #expect(activityAPI.activities.first?.symbol == "cup.and.saucer.fill")
    activityAPI.enabled = false
    now.addTimeInterval(3599)
    activityAPI.expire()
    service.refresh()
    #expect(activityAPI.activities.count == 1)
    #expect(released.isEmpty)
    now.addTimeInterval(1)
    service.refresh()
    #expect(released == [12])
    #expect(service.states.first?.isOn == false)
    #expect(activityAPI.activities.isEmpty)
    service.startKeepAwake(minutes: 0)
    now.addTimeInterval(86_400)
    service.refresh()
    #expect(service.states.first?.isOn == true)
    service.injectSample()
    service.stopKeepAwake()
    await service.toggle(.keepAwake)
    #expect(released == [12])
    service.injectSample(false)
    service.stopKeepAwake()
    #expect(released == [12, 12])
}

@Test @MainActor func m6KeepAwakeReleaseFailure() async {
    var now = Date(timeIntervalSince1970: 10_000)
    var shouldFail = true
    var releases: [UInt32] = []
    let activityAPI = ActivityAPIService(now: { now })
    let service = QuickControlsService(privacy: PrivacyMonitor(), activityAPI: activityAPI, now: { now },
        acquire: { 12 }, release: { id in
            releases.append(id)
            return shouldFail ? kIOReturnError : kIOReturnSuccess
        })
    service.refresh()
    service.startKeepAwake(minutes: 60)
    now.addTimeInterval(3600)
    service.refresh()
    #expect(releases == [12])
    #expect(service.states.first { $0.control == .keepAwake }?.isOn == true)
    #expect(service.states.first { $0.control == .keepAwake }?.availability == .available)
    #expect(service.lastError[.keepAwake] != nil)
    #expect(activityAPI.activities.first?.id == "keep-awake")
    for (index, delay) in [1.0, 5.0, 30.0, 60.0, 60.0].enumerated() {
        now.addTimeInterval(delay - 0.1)
        service.refresh()
        #expect(releases.count == index + 1)
        now.addTimeInterval(0.1)
        if index == 4 { shouldFail = false }
        service.refresh()
        #expect(releases.count == index + 2)
        if shouldFail {
            #expect(service.states.first { $0.control == .keepAwake }?.isOn == true)
            #expect(service.lastError[.keepAwake] != nil)
        }
    }
    #expect(releases.allSatisfy { $0 == 12 })
    #expect(service.states.first { $0.control == .keepAwake }?.isOn == false)
    #expect(service.lastError[.keepAwake] == nil)
    #expect(activityAPI.activities.isEmpty)
    service.stop()
}

@Test @MainActor func m6DarkModePermissionRetry() async {
    var attempts = 0
    var opened: [QuickControl] = []
    let service = QuickControlsService(privacy: PrivacyMonitor(), activityAPI: ActivityAPIService(),
        now: Date.init, acquire: { nil }, release: { _ in kIOReturnSuccess },
        automationAllowed: { false }, toggleAppearance: {
            attempts += 1
            return attempts < 3 ? -1743 : nil
        }, openPermissionSettings: { opened.append($0) })
    defer { service.stop() }
    service.refresh()
    await service.toggle(.darkMode)
    #expect(attempts == 1 && opened.isEmpty)
    #expect(service.states.first { $0.control == .darkMode }?.availability == .needsPermission("Allow NotchIsland to control System Events"))
    await service.toggle(.darkMode)
    #expect(attempts == 2 && opened == [.darkMode])
    await service.toggle(.darkMode)
    #expect(attempts == 3 && opened == [.darkMode])
    #expect(service.states.first { $0.control == .darkMode }?.availability == .available)
}

@Test @MainActor func m6DarkModePermissionRevalidation() async throws {
    var attempts = 0
    let service = QuickControlsService(privacy: PrivacyMonitor(), activityAPI: ActivityAPIService(),
        now: Date.init, acquire: { nil }, release: { _ in kIOReturnSuccess },
        automationAllowed: { true }, toggleAppearance: {
            attempts += 1
            return -1743
        }, openPermissionSettings: { _ in Issue.record("Refresh must not open Settings") })
    defer { service.stop() }
    service.refresh()
    await service.toggle(.darkMode)
    // The non-prompting permission check runs off the main actor.
    service.refresh()
    for _ in 0..<100 {
        if service.states.first(where: { $0.control == .darkMode })?.availability == .available { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(attempts == 1)
    #expect(service.states.first { $0.control == .darkMode }?.availability == .available)
}

/// Codex review r1 #2: an Apple speech bundle ID without Apple's signature is reported like any other app.
@Test func unsignedSiriImpostorIsNotExempt() {
    let process = CaptureProcess(pid: 10, bundleID: "com.apple.CoreSpeech", runningInput: true,
                                 inputTransports: [kAudioDeviceTransportTypeBuiltIn])
    let apps = CaptureMapping.microphoneApps([process], ownPID: 11, appleSigned: { _ in false }) { _ in nil }
    #expect(apps.count == 1)
    #expect(apps[0].name != "Siri")
    #expect(!VoiceAssistant.isListening(PrivacyUsage(microphoneApps: apps)))
}

/// Siri alone with the camera on is never the camera's likely app; with Zoom, Zoom is.
@Test func siriIsNeverTheCameraApp() {
    let siri = CaptureApp(pid: 1, bundleID: "com.apple.CoreSpeech", name: "Siri")
    let zoom = CaptureApp(pid: 2, bundleID: "us.zoom.xos", name: "Zoom")
    #expect(CaptureMapping.likelyCameraApp(cameraOn: true, microphoneApps: [siri], frontmost: nil) == nil)
    #expect(CaptureMapping.likelyCameraApp(cameraOn: true, microphoneApps: [siri, zoom], frontmost: nil) == zoom)
}

@Test func privacyOnlyScansPhysicalDevicesOnceForAmbiguousInput() {
    var scans = 0
    func scan() -> Bool? { scans += 1; return true }
    let named = CaptureProcess(pid: 12, bundleID: nil, runningInput: true, inputTransports: [kAudioDeviceTransportTypeUSB])
    let unknown = CaptureProcess(pid: 13, bundleID: nil, runningInput: true, inputTransports: [])
    let idle = CaptureMapping.hasUnattributedInput([], ownPID: 1, physicalInputRunning: scan())
    #expect(!idle)
    let attributed = CaptureMapping.hasUnattributedInput([named], ownPID: 1, physicalInputRunning: scan())
    #expect(!attributed)
    #expect(scans == 0)
    let ambiguous = CaptureMapping.hasUnattributedInput([unknown, unknown], ownPID: 1, physicalInputRunning: scan())
    #expect(ambiguous)
    #expect(scans == 1)
}

@Test @MainActor func stoppingPrivacyMonitorDiscardsItsPendingCaptureDeadline() async throws {
    let suite = "CaptureStop-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let monitor = PrivacyMonitor(defaults: defaults)
    var events = monitor.events.makeAsyncIterator()
    monitor.injectSample(.init(microphoneInUseUnattributed: true))
    monitor.stop()
    #expect(monitor.usage.isEmpty)
    try await Task.sleep(for: .seconds(CaptureStartGate.settle + 0.05))
    monitor.injectSample(.init(cameraOn: true))
    let next = await events.next()
    #expect(next == .captureStarted(PrivacyUsage(cameraOn: true)))
}

@Test @MainActor func appearanceChangesStopRefreshingQuickControlsAfterShutdown() {
    let notifications = NotificationCenter()
    var now = Date(timeIntervalSince1970: 100)
    let service = QuickControlsService(privacy: PrivacyMonitor(), activityAPI: ActivityAPIService(),
        now: { now }, acquire: { nil }, release: { _ in kIOReturnSuccess }, themeCenter: notifications)
    service.injectSample()
    var settings = AppSettings()
    settings.quickControls = [.keepAwake]
    service.applySettings(settings)
    service.startObservingAppearance()
    let first = service.states.first?.endsAt
    now.addTimeInterval(10)
    let themeChanged = Notification.Name("AppleInterfaceThemeChangedNotification")
    notifications.post(name: themeChanged, object: nil)
    #expect(service.states.first?.endsAt != first)
    service.stop()
    let stopped = service.states
    now.addTimeInterval(10)
    notifications.post(name: themeChanged, object: nil)
    #expect(service.states == stopped)
}
