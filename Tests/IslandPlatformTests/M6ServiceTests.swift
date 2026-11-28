import Foundation
import Intents
import IslandCore
import Testing
@testable import IslandPlatform

@Test func m6CaptureMappingAndLikelyApp() {
    let zoom = CaptureApp(pid: 10, bundleID: "us.zoom.xos", name: "Zoom")
    let other = CaptureApp(pid: 12, bundleID: "com.example.other", name: "Other")
    let processes = [
        CaptureProcess(pid: 10, bundleID: "us.zoom.xos", runningInput: true),
        CaptureProcess(pid: 10, bundleID: "us.zoom.xos", runningInput: true),
        CaptureProcess(pid: 11, bundleID: "com.example.self", runningInput: true),
        CaptureProcess(pid: 12, bundleID: "com.example.other", runningInput: true),
        CaptureProcess(pid: 13, bundleID: nil, runningInput: false)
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

@Test func m6MuteFallback() {
    var fallback = MicrophoneVolumeFallback()
    var volume: Float = 0.7
    #expect(fallback.setMuted(true, volume: volume) { volume = $0; return true })
    #expect(volume == 0 && fallback.saved == 0.7)
    #expect(fallback.setMuted(true, volume: volume) { _ in false })
    #expect(!fallback.setMuted(false, volume: volume) { _ in false })
    #expect(fallback.saved == 0.7)
    #expect(fallback.setMuted(false, volume: volume) { volume = $0; return true })
    #expect(volume == 0.7 && fallback.saved == nil)
    #expect(!fallback.setMuted(true, volume: volume) { _ in false })
    #expect(fallback.saved == nil)
    #expect(fallback.setMuted(true, volume: volume) { volume = $0; return true })
    volume = 0.4
    #expect(fallback.setMuted(false, volume: volume) { _ in false })
    #expect(volume == 0.4 && fallback.saved == nil)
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
        acquire: { acquired += 1; return 12 }, release: { released.append($0) })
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
