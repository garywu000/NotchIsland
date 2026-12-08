import Foundation
import Testing
@testable import IslandCore

struct SiriBackendTests {
    let siri = CaptureApp(pid: 1, bundleID: "com.apple.CoreSpeech", name: "corespeechd")
    let zoom = CaptureApp(pid: 2, bundleID: "us.zoom.xos", name: "Zoom")

    @Test func realCaptureRemainsCompactDuringSiriGlow() {
        for usage in [PrivacyUsage(microphoneApps: [zoom]), PrivacyUsage(cameraOn: true), PrivacyUsage(screenRecording: true)] {
            #expect(VoiceAssistant.showsCompactActivity(privacy: usage, hasActivity: false, glow: true))
        }
        #expect(!VoiceAssistant.showsCompactActivity(privacy: .none, hasActivity: true, glow: true))
        #expect(VoiceAssistant.showsCompactActivity(privacy: .none, hasActivity: true, glow: false))
    }

    @Test(arguments: [
        ("com.apple.CoreSpeech", true), ("com.apple.CoreSpeechD", true), ("COM.APPLE.SIRI", true),
        ("com.apple.assistantd", true), ("com.apple.Siri.SiriUIService", true),
        ("com.apple.Music", false), ("com.apple.siri.helper", false), (nil, false)
    ])
    func assistantBundleID(_ bundleID: String?, _ expected: Bool) {
        let app = CaptureApp(pid: 1, bundleID: bundleID, name: "Siri")
        #expect(VoiceAssistant.isAssistant(app) == expected)
    }

    @Test func listeningUsesMicrophoneAttribution() {
        #expect(VoiceAssistant.isListening(PrivacyUsage(microphoneApps: [siri])))
        #expect(VoiceAssistant.isListening(PrivacyUsage(microphoneApps: [zoom, siri])))
        #expect(!VoiceAssistant.isListening(PrivacyUsage(microphoneApps: [zoom], microphoneInUseUnattributed: true,
                                                        cameraOn: true, cameraLikelyApp: siri)))
    }

    @Test func filteringChangesOnlyAssistantMicrophoneApps() {
        let music = CaptureApp(pid: 3, bundleID: "com.apple.Music", name: "Music")
        let usage = PrivacyUsage(microphoneApps: [music, siri, zoom], microphoneInUseUnattributed: true,
                                 cameraOn: true, cameraLikelyApp: siri, screenRecording: true,
                                 cameraSharedWithMirror: true, microphoneMuteState: .unknown)
        var expected = usage
        expected.microphoneApps = [music, zoom]
        #expect(VoiceAssistant.withoutAssistant(usage) == expected)
    }

    /// Review fix: Siri never starts a capture pop-up, and doesn't hide another app's start while listening.
    @Test func throttleIgnoresSiri() {
        var throttle = PrivacyStartThrottle()
        #expect(throttle.update(PrivacyUsage(microphoneApps: [siri]), at: 0) == nil)
        let start = throttle.update(PrivacyUsage(microphoneApps: [siri, zoom]), at: 2)
        #expect(start?.newlyStarted == [.microphone])
        #expect(start?.usage.microphoneApps == [zoom])
        // Camera while Siri listens: only the camera is new.
        var other = PrivacyStartThrottle()
        _ = other.update(PrivacyUsage(microphoneApps: [siri]), at: 0)
        #expect(other.update(PrivacyUsage(microphoneApps: [siri], cameraOn: true), at: 1)?.newlyStarted == [.camera])
    }

    /// Review fix: asking Siri something with the camera on is not a call.
    @Test func siriIsNotAMeeting() {
        var detector = MeetingDetector()
        let context = detector.evaluate(event: nil, privacy: PrivacyUsage(microphoneApps: [siri], cameraOn: true),
                                        now: Date(timeIntervalSince1970: 0), uptime: 0)
        #expect(context == .none)
    }

    /// Codex review r1 #8: camera on, mic unattributed, camera guess = Siri: the call isn't Siri's.
    @Test func meetingNeverRemembersSiri() {
        var detector = MeetingDetector()
        let usage = PrivacyUsage(microphoneInUseUnattributed: true, cameraOn: true, cameraLikelyApp: siri)
        let context = detector.evaluate(event: nil, privacy: usage, now: Date(timeIntervalSince1970: 0), uptime: 0)
        #expect(!String(describing: context).contains("Siri"))
        #expect(!String(describing: context).contains("CoreSpeech"))
    }

    @Test(arguments: [
        (-1.0, "0 seconds"), (0, "0 seconds"), (1, "1 second"), (59.2, "1 minute"),
        (61, "1 minute and 1 second"), (252, "4 minutes and 12 seconds"), (599, "9 minutes and 59 seconds"),
        (600, "10 minutes"), (640, "10 minutes and 40 seconds"), (3599, "59 minutes and 59 seconds"),
        (3600, "1 hour"), (3900, "1 hour and 5 minutes"), (3945, "1 hour and 5 minutes"),
        (7260, "2 hours and 1 minute"), (86400, "24 hours"), (Double.nan, "0 seconds")
    ])
    func spokenDuration(_ seconds: TimeInterval, _ expected: String) {
        #expect(TimerSpeech.duration(seconds) == expected)
    }

    @Test(arguments: [
        (0.5, false), (1.0, true), (1.5, true), (86_400.0, true), (86_401.0, false),
        (Double.infinity, false), (-Double.infinity, false), (Double.nan, false)
    ])
    func validDuration(_ seconds: TimeInterval, _ expected: Bool) {
        #expect(TimerSpeech.isValid(seconds) == expected)
    }

    @Test(arguments: [
        ("", "Timer"), (" \n", "Timer"), ("timer", "Timer"), ("Tea", "Tea timer"),
        (" Pasta Timer ", "Pasta Timer"), ("EGG TIMER\n", "EGG TIMER")
    ])
    func startedSpeech(_ label: String, _ name: String) {
        #expect(TimerSpeech.started(duration: 600, label: label) == "\(name) set for 10 minutes.")
    }

    @Test func statusUsesRemainingTimeAndName() {
        let now = Date(timeIntervalSince1970: 1000)
        let running = TimerInfo(endDate: now.addingTimeInterval(252), totalDuration: 600)
        let paused = TimerInfo(label: "Tea", endDate: now, totalDuration: 600, pausedRemaining: 252)
        #expect(TimerSpeech.status(nil, at: now) == "You don't have a Notch Island timer set.")
        #expect(TimerSpeech.status(paused, at: now) == "Your Tea timer is paused with 4 minutes and 12 seconds left.")
        #expect(TimerSpeech.status(running, at: now) == "4 minutes and 12 seconds left on your timer.")
    }

    @Test func timerReplies() {
        let now = Date(timeIntervalSince1970: 1000)
        #expect(TimerSpeech.paused(remaining: 61) == "Timer paused with 1 minute and 1 second left.")
        #expect(TimerSpeech.paused(remaining: 61, label: "Tea") == "Tea timer paused with 1 minute and 1 second left.")
        #expect(TimerSpeech.resumed(remaining: 61) == "Timer resumed with 1 minute and 1 second left.")
        #expect(TimerSpeech.cancelled() == "Timer canceled.")
        #expect(TimerSpeech.cancelled(label: "Pasta") == "Pasta timer canceled.")
        let running = TimerInfo(endDate: now.addingTimeInterval(180), totalDuration: 300)
        let paused = TimerInfo(label: "Pasta", endDate: now, totalDuration: 300, pausedRemaining: 180)
        #expect(TimerSpeech.replacePrompt(current: running, at: now, newDuration: 600)
                == "You already have a timer with 3 minutes left. Replace it with a timer for 10 minutes?")
        #expect(TimerSpeech.replacePrompt(current: paused, at: now, newDuration: 600)
                == "Your Pasta timer is paused with 3 minutes left. Replace it with a timer for 10 minutes?")
        #expect(TimerSpeech.kept() == "Okay, keeping your current timer.")
        #expect(TimerSpeech.kept(label: "Pasta") == "Okay, keeping your Pasta timer.")
        #expect(TimerSpeech.alreadyPaused == "Your timer is already paused.")
        #expect(TimerSpeech.alreadyRunning == "Your timer is already running.")
        #expect(TimerSpeech.invalidDuration == "Timers must be between 1 second and 24 hours. Try another length.")
        #expect(TimerSpeech.notReady == "Notch Island is still starting. Try again in a moment.")
    }

    @Test func glowSettingDefaultsAndRoundTrips() throws {
        #expect(AppSettings().siriGlowEnabled)
        var settings = try AppSettings.decode(Data(#"{"version":1}"#.utf8))
        #expect(settings.siriGlowEnabled)
        settings.siriGlowEnabled = false
        let restored = try AppSettings.decode(JSONEncoder().encode(settings))
        #expect(!restored.siriGlowEnabled)
    }
}

@Suite struct ListeningHoldTests {
    @Test func blipsUnderTheThresholdNeverShow() {
        var hold = ListeningHold()
        #expect(hold.update(listening: true, at: 0) == ListeningHold.showAfter)
        #expect(hold.update(listening: false, at: 0.05) == nil)
        #expect(!hold.visible)
    }

    @Test func showsAfterHoldingAndBridgesShortGaps() {
        var hold = ListeningHold()
        _ = hold.update(listening: true, at: 0)
        #expect(hold.update(listening: true, at: 0.12) == nil)
        #expect(hold.visible)
        // Siri speaks its answer (mic released for 0.5 s), then listens again: no blink.
        #expect(hold.update(listening: false, at: 1.0) == ListeningHold.hideAfter)
        _ = hold.update(listening: false, at: 1.5)
        #expect(hold.visible)
        #expect(hold.update(listening: true, at: 1.5) == nil)
        #expect(hold.visible)
    }

    @Test func hidesAfterTheGapRunsOut() {
        var hold = ListeningHold()
        _ = hold.update(listening: true, at: 0)
        _ = hold.update(listening: true, at: 0.2)
        _ = hold.update(listening: false, at: 1)
        #expect(hold.update(listening: false, at: 1.8) == nil)
        #expect(!hold.visible)
    }
}

/// The capture pop-up gate: Siri never gets a pop-up and never hides another app's (Codex review r2 #1, #2, #5, #6).
@Suite struct CaptureStartGateTests {
    let siri = CaptureApp(pid: 1, bundleID: "com.apple.CoreSpeech", name: "Siri")
    let zoom = CaptureApp(pid: 2, bundleID: "us.zoom.xos", name: "Zoom")
    let anon = PrivacyUsage(microphoneInUseUnattributed: true)

    @Test func unattributedThenSiriShowsNothing() {
        var gate = CaptureStartGate()
        #expect(gate.observe(anon, at: 0) == nil)
        #expect(gate.deadline == CaptureStartGate.settle)
        #expect(gate.observe(PrivacyUsage(microphoneApps: [siri]), at: 0.2) == nil)
        #expect(gate.deadline == nil)
        #expect(gate.tick(at: 1) == nil)
    }

    @Test func siriDoesNotSpendTheCooldownSoZoomStillAlerts() {
        var gate = CaptureStartGate()
        _ = gate.observe(anon, at: 0)
        _ = gate.observe(PrivacyUsage(microphoneApps: [siri]), at: 0.2)
        let alert = gate.observe(PrivacyUsage(microphoneApps: [siri, zoom]), at: 2)
        #expect(alert?.newlyStarted == [.microphone])
        #expect(alert?.usage.microphoneApps == [zoom])
    }

    @Test func nameLearnedDuringTheWaitIsAnnouncedOnce() {
        var gate = CaptureStartGate()
        _ = gate.observe(PrivacyUsage(microphoneApps: [siri], microphoneInUseUnattributed: true), at: 0)
        let named = PrivacyUsage(microphoneApps: [siri, zoom], microphoneInUseUnattributed: true)
        #expect(gate.observe(named, at: 0.3)?.presentationUsage.microphoneApps == [zoom])
        #expect(gate.observe(named, at: 0.4) == nil)
        var gate2 = CaptureStartGate()
        _ = gate2.observe(anon, at: 0)
        let alert = gate2.observe(PrivacyUsage(microphoneApps: [zoom]), at: 0.3)
        #expect(alert?.usage.microphoneApps == [zoom])
        #expect(gate2.tick(at: 1) == nil)
    }

    @Test func zoomStoppingBeforeDeliveryIsStillAnnounced() {
        var gate = CaptureStartGate()
        _ = gate.observe(anon, at: 0)
        let alert = gate.observe(PrivacyUsage(microphoneApps: [zoom]), at: 0.1)
        #expect(alert?.usage.microphoneApps == [zoom])
        #expect(gate.observe(.none, at: 0.2) == nil)
    }

    @Test func endedDevicesSurviveUntilThePopupIsDelivered() {
        var gate = CaptureStartGate()
        _ = gate.observe(PrivacyUsage(microphoneInUseUnattributed: true), at: 0)
        _ = gate.observe(PrivacyUsage(cameraOn: true, cameraLikelyApp: zoom), at: 0.1)
        _ = gate.observe(.none, at: 0.2)
        let usage = gate.tick(at: 0.5)?.presentationUsage
        #expect(usage?.microphoneOn == true)
        #expect(usage?.cameraOn == true)
        #expect(usage?.cameraLikelyApp == zoom)
        #expect(gate.tick(at: 1) == nil)
    }

    @Test func cameraDuringTheWaitJoinsOnePopUp() {
        var gate = CaptureStartGate()
        _ = gate.observe(anon, at: 0)
        #expect(gate.observe(PrivacyUsage(microphoneInUseUnattributed: true, cameraOn: true), at: 0.44) == nil)
        let alert = gate.tick(at: 0.45)
        #expect(alert?.newlyStarted == [.microphone, .camera])
        #expect(gate.tick(at: 0.5) == nil)
    }

    @Test func siriExplainsTheMicButNotTheCamera() {
        var gate = CaptureStartGate()
        _ = gate.observe(anon, at: 0)
        _ = gate.observe(PrivacyUsage(microphoneInUseUnattributed: true, cameraOn: true), at: 0.1)
        let alert = gate.observe(PrivacyUsage(microphoneApps: [siri], cameraOn: true), at: 0.2)
        #expect(alert?.newlyStarted == [.camera])
        #expect(alert?.usage.microphoneInUseUnattributed == false)
    }

    @Test func longSiriSessionThenBlipIsSiri() {
        var gate = CaptureStartGate()
        _ = gate.observe(PrivacyUsage(microphoneApps: [siri]), at: 0)
        _ = gate.observe(.none, at: 5)                        // Siri stops after 5 s of listening
        #expect(gate.observe(anon, at: 7.9) == nil)           // blip 2.9 s later: still Siri
        #expect(gate.tick(at: 8.4) == nil)
        _ = gate.observe(.none, at: 9)
        _ = gate.observe(anon, at: 20)                        // much later: a real unknown start
        #expect(gate.tick(at: 20.5)?.newlyStarted == [.microphone])
    }

    @Test func unexplainedStartIsAnnouncedAfterTheWait() {
        var gate = CaptureStartGate()
        _ = gate.observe(anon, at: 0)
        #expect(gate.tick(at: 0.3) == nil)
        #expect(gate.tick(at: 0.45)?.newlyStarted == [.microphone])
    }

    @Test func namedAppIsImmediateAndCooldownStillApplies() {
        var gate = CaptureStartGate()
        #expect(gate.observe(PrivacyUsage(microphoneApps: [zoom]), at: 0)?.newlyStarted == [.microphone])
        _ = gate.observe(.none, at: 1)
        #expect(gate.observe(PrivacyUsage(microphoneApps: [zoom]), at: 2) == nil)   // within 10 s
    }
}

@Test func wakeAppearancePreferencesSurviveUpgradeAndRoundTrip() throws {
    let previous = try AppSettings.decode(Data(#"{"version":1,"siriGlowEnabled":false}"#.utf8))
    #expect(!previous.siriGlowEnabled)
    #expect(previous.siriWakeAppearance == .siriAI)
    var settings = previous
    settings.siriWakeAppearance = .appleIntelligence
    #expect(try AppSettings.decode(JSONEncoder().encode(settings)) == settings)
}

@Test func privacyIndicatorFitsEvenlyAndKeepsTheKnownRecorderName() {
    let recording = PrivacyUsage(screenRecording: true,
                                 screenRecordingApp: CaptureApp(pid: 42, bundleID: "com.apple.screencaptureui", name: "Screenshot"))
    #expect(PrivacyPresentation.screenRecordingText(recording) == "Screenshot · Screen recording")
    #expect(PrivacyPresentation.screenRecordingText(.init(screenRecording: true)) == "Screen recording active")
    #expect(IslandLayout.privacyCompactStyle(leftRoom: 37, rightRoom: 63, dotCount: 3) == .wings(leading: 34, trailing: 34))
    #expect(IslandLayout.privacyCompactStyle(leftRoom: 12, rightRoom: 63, dotCount: 2) == .chin)
}
