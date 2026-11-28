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
    let apps = CaptureMapping.microphoneApps(processes, ownPID: 11) { $0 == 10 ? zoom : nil }
    #expect(apps == [zoom, CaptureApp(pid: 12, bundleID: other.bundleID, name: "com.example.other")])
    #expect(CaptureMapping.microphoneApps([processes[0]], ownPID: 11) { pid in
        CaptureApp(pid: pid, bundleID: nil, name: "Unknown app")
    } == [CaptureApp(pid: 10, bundleID: "us.zoom.xos", name: "us.zoom.xos")])
    #expect(CaptureMapping.likelyCameraApp(cameraOn: false, microphoneApps: [zoom], frontmost: zoom) == nil)
    #expect(CaptureMapping.likelyCameraApp(cameraOn: true, microphoneApps: [other], frontmost: zoom) == other)
    #expect(CaptureMapping.likelyCameraApp(cameraOn: true, microphoneApps: apps, frontmost: zoom) == zoom)
    #expect(CaptureMapping.likelyCameraApp(cameraOn: true, microphoneApps: apps, frontmost: other) == nil)
}

@Test func m6MuteFallback() throws {
    let name = "M6VolumeTest-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let recovery = MicrophoneVolumeRecovery(defaults: defaults)
    var volume: Float = 0.7
    let muted = recovery.mute(uid: "usb", volume: volume) {
        #expect(recovery.saved["usb"] == 0.7)
        volume = $0
        return true
    }
    #expect(muted)
    #expect(volume == 0 && recovery.saved["usb"] == 0.7)
    let reopened = MicrophoneVolumeRecovery(defaults: try #require(UserDefaults(suiteName: name)))
    #expect(!reopened.restore(uid: "usb") { _ in false })
    #expect(reopened.saved["usb"] == 0.7)
    #expect(reopened.restore(uid: "usb") { volume = $0; return true })
    #expect(volume == 0.7 && reopened.saved.isEmpty)
    #expect(!reopened.mute(uid: "usb", volume: volume) { _ in false })
    #expect(reopened.saved["usb"] == 0.7)
    #expect(InputMuteState.read(mute: 1, volume: nil) == .muted)
    #expect(InputMuteState.read(mute: nil, volume: nil) == .unknown)
    #expect(InputMuteState.read(mute: 0, volume: 0) == .muted)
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
    let activityAPI = ActivityAPIService(now: { now })
    let service = QuickControlsService(privacy: PrivacyMonitor(), activityAPI: activityAPI, now: { now },
        acquire: { 12 }, release: { _ in shouldFail ? kIOReturnError : kIOReturnSuccess })
    service.refresh()
    service.startKeepAwake(minutes: 60)
    now.addTimeInterval(3600)
    service.refresh()
    #expect(service.states.first { $0.control == .keepAwake }?.isOn == true)
    #expect(service.states.first { $0.control == .keepAwake }?.availability == .available)
    #expect(service.lastError[.keepAwake] != nil)
    #expect(activityAPI.activities.first?.id == "keep-awake")
    shouldFail = false
    await service.toggle(.keepAwake)
    #expect(service.states.first { $0.control == .keepAwake }?.isOn == false)
    #expect(activityAPI.activities.isEmpty)
}
