import Foundation
import Testing
@testable import IslandCore

@Test func m6PrivacyDotsAndDefaults() throws {
    let app = CaptureApp(pid: 42, bundleID: "com.example.call", name: "Sample Call")
    #expect(PrivacyPresentation(usage: .none).dots.isEmpty)
    #expect(PrivacyPresentation(usage: .init(microphoneApps: [app])).dots == [.orange])
    #expect(PrivacyPresentation(usage: .init(cameraOn: true)).dots == [.green])
    #expect(PrivacyPresentation(usage: .init(microphoneInUseUnattributed: true, cameraOn: true)).dots == [.green, .orange])
    #expect(PrivacyPresentation(usage: .init(screenRecording: true)).dots.isEmpty)
    var settings = try AppSettings.decode(Data("{\"version\":1}".utf8))
    #expect(settings.privacyIndicatorEnabled)
    #expect(settings.quickControls == [.focus, .keepAwake, .muteMicrophone, .darkMode])
    #expect(settings.focusShortcutName == nil)
    #expect(settings.keepAwakeDefaultMinutes == 60)
    settings.setPopup(.privacy, enabled: false)
    settings.focusShortcutName = "Focus Toggle"
    settings.keepAwakeDefaultMinutes = 0
    settings.quickControls = [.wifi, .darkMode]
    #expect(try AppSettings.decode(JSONEncoder().encode(settings)) == settings)
    #expect(!settings.shows(.privacy))
}

@Test func m6PrivacyStartThrottle() {
    var throttle = PrivacyStartThrottle()
    let mic = PrivacyUsage(microphoneInUseUnattributed: true)
    let both = PrivacyUsage(microphoneInUseUnattributed: true, cameraOn: true)
    #expect(throttle.update(.none, at: 0) == nil)
    #expect(throttle.update(mic, at: 1) == PrivacyStart(usage: mic, newlyStarted: [.microphone]))
    #expect(throttle.update(mic, at: 2) == nil)
    #expect(throttle.update(both, at: 3) == PrivacyStart(usage: both, newlyStarted: [.camera]))
    #expect(throttle.update(.none, at: 4) == nil)
    #expect(throttle.update(both, at: 5) == nil)
    #expect(throttle.update(.none, at: 10) == nil)
    #expect(throttle.update(mic, at: 11) == PrivacyStart(usage: mic, newlyStarted: [.microphone]))
    #expect(throttle.update(both, at: 12) == nil)
    #expect(throttle.update(mic, at: 13) == nil)
    #expect(throttle.update(both, at: 13) == PrivacyStart(usage: both, newlyStarted: [.camera]))
    #expect(throttle.update(both, at: 100) == nil)
    var simultaneous = PrivacyStartThrottle()
    #expect(simultaneous.update(both, at: 1) == PrivacyStart(usage: both, newlyStarted: [.microphone, .camera]))
}

@Test func m6PrivacyTransient() throws {
    let event = TransientEvent.captureStarted(.init(cameraOn: true))
    #expect(event.kind == .privacy)
    #expect(event.kind.islandWidth == 340)
    #expect(event.kind.acceptsClicks)
    #expect(TransientKind.duration(for: .privacy) == 3)
    var machine = IslandStateMachine(geometry: try milestoneGeometry())
    #expect(machine.send(.transient(event)).contains(.schedule(.transientExpire, after: 3)))
}

@Test func m6InternalActivityDoesNotAgeOut() {
    let now = Date(timeIntervalSince1970: 10_000)
    let awake = ExternalActivity(id: "keep-awake", title: "Keep Awake", updated: now, isInternal: true)
    var center = ActivityCenter()
    center.setExternalActivities([awake])
    let later = now.addingTimeInterval(86_400)
    #expect(center.primary(now: later) == .external(awake))
    #expect(center.ordered(now: later) == [.external(awake)])
}

@Test func m6SeparateCaptureAttribution() {
    let zoom = CaptureApp(pid: 1, bundleID: "us.zoom.xos", name: "Zoom")
    let booth = CaptureApp(pid: 2, bundleID: "com.apple.photobooth", name: "Photo Booth")
    let both = PrivacyUsage(microphoneApps: [zoom], cameraOn: true, cameraLikelyApp: booth)
    #expect(PrivacyPresentation.microphoneText(both) == "Zoom · Microphone")
    #expect(PrivacyPresentation.cameraText(both) == "Camera on (likely Photo Booth)")
    let unattributed = PrivacyUsage(microphoneInUseUnattributed: true, cameraOn: true, cameraLikelyApp: booth)
    #expect(PrivacyPresentation.microphoneText(unattributed) == "Microphone on")
    #expect(PrivacyPresentation.cameraText(unattributed) == "Camera on (likely Photo Booth)")
    let event = PrivacyStart(usage: both, newlyStarted: [.camera])
    #expect(event.usage == both)
    #expect(!event.presentationUsage.microphoneOn)
    #expect(event.presentationUsage.cameraOn)
}

@Test func privacyPopupNeverAttributesBothDevicesToACameraGuess() {
    let zoom = CaptureApp(pid: 1, bundleID: "us.zoom.xos", name: "Zoom")
    let booth = CaptureApp(pid: 2, bundleID: "com.apple.PhotoBooth", name: "Photo Booth")
    // Unattributed microphone + guessed camera app: the guess stays on the camera line.
    let a = PrivacyPresentation.popupCopy(PrivacyUsage(microphoneInUseUnattributed: true, cameraOn: true, cameraLikelyApp: booth))
    #expect(a == .init(title: "Microphone and camera in use", microphone: nil, camera: "Camera likely Photo Booth"))
    // Zoom on the microphone, Photo Booth likely on the camera: separate attributions.
    let b = PrivacyPresentation.popupCopy(PrivacyUsage(microphoneApps: [zoom], cameraOn: true, cameraLikelyApp: booth))
    #expect(b == .init(title: "Zoom", microphone: "Microphone", camera: "Camera (likely Photo Booth)"))
    // Same app likely on both.
    let c = PrivacyPresentation.popupCopy(PrivacyUsage(microphoneApps: [zoom], cameraOn: true, cameraLikelyApp: zoom))
    #expect(c == .init(title: "Zoom", microphone: "Microphone", camera: "Camera (likely)"))
    // Camera only, no guess.
    let d = PrivacyPresentation.popupCopy(PrivacyUsage(cameraOn: true))
    #expect(d == .init(title: "Camera in use", microphone: nil, camera: nil))
    // Unattributed microphone only: no repeated "Microphone" line (M6 QA).
    let e = PrivacyPresentation.popupCopy(PrivacyUsage(microphoneInUseUnattributed: true))
    #expect(e == .init(title: "Microphone in use", microphone: "App not identified", camera: nil))
    #expect(PrivacyPresentation.popupCopy(PrivacyUsage(cameraOn: true, cameraLikelyApp: booth))
        == .init(title: "Camera in use", microphone: nil, camera: "Likely Photo Booth"))
}

@Test func quickControlStateCarriesTimingAndLiveness() {
    let start = Date(timeIntervalSince1970: 0), end = start.addingTimeInterval(3600)
    let state = QuickControlState(control: .keepAwake, isOn: true, startedAt: start, endsAt: end)
    #expect(state.startedAt == start && state.endsAt == end && !state.isLive)
    let mic = QuickControlState(control: .muteMicrophone, isOn: false, isLive: true)
    #expect(mic.isLive)
}

@Test func tightCompactWingsSoftenTheEars() throws {
    let g = try milestoneGeometry()
    let tight = IslandLayout.spec(for: .compact, geometry: g, compactStyle: .wings(leading: 21, trailing: 21))
    #expect(tight.earRadius == 5)
    #expect(tight.frame.width == g.notchRect.width + 42)
    let normal = IslandLayout.spec(for: .compact, geometry: g, compactStyle: .wings(leading: 44, trailing: 44))
    #expect(normal.earRadius == 8)
}

@Test func compactRemainingMirrorsKeepAwakeTime() {
    let now = Date(timeIntervalSince1970: 0)
    #expect(ExternalActivity.compactRemaining(until: nil, now: now) == nil)
    #expect(ExternalActivity.compactRemaining(until: now.addingTimeInterval(42 * 60 - 10), now: now) == "42m")
    #expect(ExternalActivity.compactRemaining(until: now.addingTimeInterval(65 * 60), now: now) == "1:05")
    #expect(ExternalActivity.compactRemaining(until: now.addingTimeInterval(120 * 60), now: now) == "2h")
    #expect(ExternalActivity.compactRemaining(until: now.addingTimeInterval(-5), now: now) == "0m")
}
