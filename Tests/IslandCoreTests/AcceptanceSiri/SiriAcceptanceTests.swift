import Foundation
import Testing
@testable import IslandCore

@Suite("Siri Backend Acceptance")
struct SiriAcceptanceTests {
    private static let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)

    private static let siriCoreSpeech = CaptureApp(pid: 101, bundleID: "com.apple.CoreSpeech", name: "Siri")
    private static let siriCoreSpeechD = CaptureApp(pid: 102, bundleID: "com.apple.corespeechd", name: "corespeechd")
    private static let siriAssistantD = CaptureApp(pid: 103, bundleID: "com.apple.ASSISTANTD", name: "assistantd")
    private static let zoom = CaptureApp(pid: 201, bundleID: "us.zoom.xos", name: "Zoom")
    private static let chrome = CaptureApp(pid: 202, bundleID: "com.google.Chrome", name: "Google Chrome")
    private static let music = CaptureApp(pid: 203, bundleID: "com.apple.Music", name: "Music")
    private static let unattributedBundle = CaptureApp(pid: 204, bundleID: nil, name: "Unknown app")

    // MARK: - Criterion 1: VoiceAssistant.isAssistant & Constants

    @Test func voiceAssistantConstantsAndKnownBundleIDsMatchContract() {
        let expectedBundleIDs: Set<String> = [
            "com.apple.corespeech",
            "com.apple.corespeechd",
            "com.apple.siri",
            "com.apple.assistantd",
            "com.apple.siri.siriuiservice",
        ]
        #expect(VoiceAssistant.bundleIDs == expectedBundleIDs)
        #expect(VoiceAssistant.displayName == "Siri")

        // Every documented bundle ID matches in lowercase, uppercase, and mixed case regardless of display name.
        let variants = [
            "com.apple.CoreSpeech",
            "COM.APPLE.CORESPEECH",
            "com.apple.corespeech",
            "Com.Apple.CoreSpeechD",
            "com.apple.siri",
            "COM.APPLE.SIRI",
            "com.apple.AssistantD",
            "com.apple.Siri.SiriUIService",
        ]
        for (offset, bundleID) in variants.enumerated() {
            let app = CaptureApp(pid: Int32(300 + offset), bundleID: bundleID, name: "Some Process")
            #expect(VoiceAssistant.isAssistant(app))
        }
    }

    @Test func voiceAssistantRejectsNonAssistantNilEmptyAndNearMissBundleIDs() {
        let nonAssistants: [CaptureApp] = [
            Self.music,
            Self.zoom,
            Self.unattributedBundle,
            CaptureApp(pid: 401, bundleID: "", name: "Siri"),
            CaptureApp(pid: 402, bundleID: "   ", name: "Siri"),
            CaptureApp(pid: 403, bundleID: "com.apple.Music", name: "Siri"),
            CaptureApp(pid: 404, bundleID: "com.apple.siri.extra", name: "Siri"),
            CaptureApp(pid: 405, bundleID: "com.apple.corespeech.helper", name: "corespeech"),
            CaptureApp(pid: 406, bundleID: " com.apple.siri", name: "Siri"),
            CaptureApp(pid: 407, bundleID: "com.apple.siri ", name: "Siri"),
            CaptureApp(pid: 408, bundleID: "org.apple.siri", name: "Siri"),
        ]
        for app in nonAssistants {
            #expect(!VoiceAssistant.isAssistant(app))
        }
    }

    // MARK: - Criterion 2: VoiceAssistant.isListening & withoutAssistant

    @Test func voiceAssistantIsListeningChecksMicrophoneAppsOnly() {
        #expect(!VoiceAssistant.isListening(.none))
        #expect(!VoiceAssistant.isListening(PrivacyUsage(microphoneApps: [Self.zoom])))
        #expect(!VoiceAssistant.isListening(PrivacyUsage(microphoneApps: [Self.zoom, Self.unattributedBundle])))
        #expect(!VoiceAssistant.isListening(PrivacyUsage(microphoneInUseUnattributed: true)))
        #expect(!VoiceAssistant.isListening(PrivacyUsage(cameraOn: true, cameraLikelyApp: Self.siriCoreSpeech)))
        #expect(!VoiceAssistant.isListening(PrivacyUsage(screenRecording: true)))

        #expect(VoiceAssistant.isListening(PrivacyUsage(microphoneApps: [Self.siriCoreSpeech])))
        #expect(VoiceAssistant.isListening(PrivacyUsage(microphoneApps: [Self.siriCoreSpeech, Self.zoom])))
        #expect(VoiceAssistant.isListening(PrivacyUsage(microphoneApps: [Self.zoom, Self.siriAssistantD])))
        #expect(VoiceAssistant.isListening(PrivacyUsage(microphoneApps: [Self.siriCoreSpeech, Self.siriCoreSpeechD])))
    }

    @Test func voiceAssistantWithoutAssistantFiltersOnlyAssistantMicAppsAndPreservesOtherFields() {
        // Empty stays empty
        #expect(VoiceAssistant.withoutAssistant(.none) == .none)

        // Siri + Zoom keeps Zoom
        let siriAndZoom = PrivacyUsage(microphoneApps: [Self.siriCoreSpeech, Self.zoom])
        let filteredSiriAndZoom = VoiceAssistant.withoutAssistant(siriAndZoom)
        #expect(filteredSiriAndZoom.microphoneApps == [Self.zoom])
        #expect(!VoiceAssistant.isListening(filteredSiriAndZoom))

        // Siri only clears microphoneApps
        let siriOnly = PrivacyUsage(microphoneApps: [Self.siriCoreSpeech, Self.siriCoreSpeechD])
        let filteredSiriOnly = VoiceAssistant.withoutAssistant(siriOnly)
        #expect(filteredSiriOnly.microphoneApps.isEmpty)
        #expect(!filteredSiriOnly.microphoneOn)
        #expect(filteredSiriOnly.isEmpty)

        // Order of multiple non-assistant apps and every non-microphoneApps field remain intact
        let rich = PrivacyUsage(
            microphoneApps: [Self.zoom, Self.siriCoreSpeech, Self.chrome, Self.siriAssistantD, Self.unattributedBundle],
            microphoneInUseUnattributed: true,
            cameraOn: true,
            cameraLikelyApp: Self.siriCoreSpeech,
            screenRecording: true,
            cameraSharedWithMirror: true,
            microphoneMuteState: .muted
        )
        let stripped = VoiceAssistant.withoutAssistant(rich)
        #expect(stripped.microphoneApps == [Self.zoom, Self.chrome, Self.unattributedBundle])
        #expect(stripped.microphoneInUseUnattributed == true)
        #expect(stripped.cameraOn == true)
        #expect(stripped.cameraLikelyApp == Self.siriCoreSpeech)
        #expect(stripped.screenRecording == true)
        #expect(stripped.cameraSharedWithMirror == true)
        #expect(stripped.microphoneMuteState == .muted)

        // Idempotent
        #expect(VoiceAssistant.withoutAssistant(stripped) == stripped)
    }

    // MARK: - Criterion 4: TimerSpeech.duration

    @Test func timerSpeechDurationMatchesAllDocumentedCases() {
        let cases: [(TimeInterval, String)] = [
            (0, "0 seconds"),
            (1, "1 second"),
            (59.2, "1 minute"),
            (61, "1 minute and 1 second"),
            (252, "4 minutes and 12 seconds"),
            (599, "9 minutes and 59 seconds"),
            (600, "10 minutes"),
            (629, "10 minutes and 29 seconds"),
            (630, "10 minutes and 30 seconds"),
            (3600, "1 hour"),
            (3900, "1 hour and 5 minutes"),
            (7260, "2 hours and 1 minute"),
            (86_400, "24 hours"),
        ]

        for (seconds, expected) in cases {
            #expect(TimerSpeech.duration(seconds) == expected)
        }
    }

    @Test func timerSpeechDurationBoundariesRoundingAndNegativeClamping() {
        let edgeCases: [(TimeInterval, String)] = [
            // Negative inputs clamp to 0
            (-100, "0 seconds"),
            (-0.001, "0 seconds"),
            // Ceiling behavior on fractional seconds
            (0.001, "1 second"),
            (0.5, "1 second"),
            (1.01, "2 seconds"),
            (59, "59 seconds"),
            (59.01, "1 minute"),
            // Minute/second singular & plural combinations
            (60, "1 minute"),
            (60.1, "1 minute and 1 second"),
            (62, "1 minute and 2 seconds"),
            (120, "2 minutes"),
            (121, "2 minutes and 1 second"),
            (122, "2 minutes and 2 seconds"),
            // Ceiling to whole seconds first
            (599.1, "10 minutes"),
            // Under an hour: minutes and seconds, as the countdown shows (contract r2)
            (629.1, "10 minutes and 30 seconds"),
            (690, "11 minutes and 30 seconds"),
            // No rollover: seconds stay until the hour
            (3569, "59 minutes and 29 seconds"),
            (3570, "59 minutes and 30 seconds"),
            // From an hour: hours and whole minutes, seconds dropped
            (3629, "1 hour"),
            (3630, "1 hour"),
            (7200, "2 hours"),
            (7320, "2 hours and 2 minutes"),
        ]

        for (seconds, expected) in edgeCases {
            #expect(TimerSpeech.duration(seconds) == expected)
        }
    }

    // MARK: - Criterion 5: TimerSpeech.isValid & Bounds

    @Test func timerSpeechIsValidBoundsAndNonFiniteInputs() {
        #expect(TimerSpeech.minimumDuration == 1)
        #expect(TimerSpeech.maximumDuration == 86_400)

        // Valid values
        #expect(TimerSpeech.isValid(1))
        #expect(TimerSpeech.isValid(1.5))
        #expect(TimerSpeech.isValid(60))
        #expect(TimerSpeech.isValid(86_399.9))
        #expect(TimerSpeech.isValid(86_400))

        // Invalid values: below min, above max, negative, non-finite
        #expect(!TimerSpeech.isValid(0.5))
        #expect(!TimerSpeech.isValid(0.999))
        #expect(!TimerSpeech.isValid(0))
        #expect(!TimerSpeech.isValid(-0.0))
        #expect(!TimerSpeech.isValid(-1))
        #expect(!TimerSpeech.isValid(86_400.001))
        #expect(!TimerSpeech.isValid(86_401))
        #expect(!TimerSpeech.isValid(.infinity))
        #expect(!TimerSpeech.isValid(-.infinity))
        #expect(!TimerSpeech.isValid(.nan))
        #expect(!TimerSpeech.isValid(.signalingNaN))
    }

    // MARK: - Criterion 6: TimerSpeech.started

    @Test func timerSpeechStartedFormattingTrimmingAndTimerSuffixDeduplication() {
        // Documented acceptance cases
        #expect(TimerSpeech.started(duration: 600, label: "") == "Timer set for 10 minutes.")
        #expect(TimerSpeech.started(duration: 600, label: "Tea") == "Tea timer set for 10 minutes.")
        #expect(TimerSpeech.started(duration: 600, label: " Pasta Timer ") == "Pasta Timer set for 10 minutes.")

        // Whitespace-only label treated as empty
        #expect(TimerSpeech.started(duration: 90, label: "   \t\n  ") == "Timer set for 1 minute and 30 seconds.")

        // Trimming around non-empty label without "timer" suffix
        #expect(TimerSpeech.started(duration: 1, label: "  Laundry\n") == "Laundry timer set for 1 second.")

        // Case-insensitive "timer" suffix handling
        #expect(TimerSpeech.started(duration: 300, label: "egg timer") == "egg timer set for 5 minutes.")
        #expect(TimerSpeech.started(duration: 300, label: "WORKOUT TIMER") == "WORKOUT TIMER set for 5 minutes.")
        #expect(TimerSpeech.started(duration: 60, label: "Timer") == "Timer set for 1 minute.")

        // "timer" appearing earlier in the label (not at the end) still gets "timer" appended
        #expect(TimerSpeech.started(duration: 120, label: "Timer 1") == "Timer 1 timer set for 2 minutes.")
    }

    // MARK: - Criterion 7: TimerSpeech.status, Prompts & Static Strings

    @Test func timerSpeechStatusForNilPausedRunningAndExpiredTimers() {
        let now = Self.fixedNow

        // nil -> no timer
        #expect(TimerSpeech.status(nil, at: now) == "You don't have a Notch Island timer set.")
        #expect(TimerSpeech.status(nil, at: now) == TimerSpeech.noTimer)

        // Paused (endDate in past/unrelated must be ignored while paused)
        let paused = TimerInfo(
            label: "Tea",
            endDate: now.addingTimeInterval(-500),
            totalDuration: 600,
            pausedRemaining: 252,
            pausedAt: now.addingTimeInterval(-30)
        )
        #expect(TimerSpeech.status(paused, at: now) == "Your Tea timer is paused with 4 minutes and 12 seconds left.")   // contract r2: names carry through

        // Paused at 0 / negative remaining clamps to 0 seconds
        let pausedZero = TimerInfo(
            endDate: now,
            totalDuration: 60,
            pausedRemaining: 0,
            pausedAt: now
        )
        #expect(TimerSpeech.status(pausedZero, at: now) == "Your timer is paused with 0 seconds left.")

        let pausedNegative = TimerInfo(
            endDate: now,
            totalDuration: 60,
            pausedRemaining: -5,
            pausedAt: now
        )
        #expect(TimerSpeech.status(pausedNegative, at: now) == "Your timer is paused with 0 seconds left.")

        // Running
        let running = TimerInfo(
            endDate: now.addingTimeInterval(252),
            totalDuration: 600,
            pausedRemaining: nil,
            pausedAt: nil
        )
        #expect(TimerSpeech.status(running, at: now) == "4 minutes and 12 seconds left on your timer.")

        // Running past endDate clamps to 0 seconds
        let expired = TimerInfo(
            endDate: now.addingTimeInterval(-10),
            totalDuration: 60,
            pausedRemaining: nil,
            pausedAt: nil
        )
        #expect(TimerSpeech.status(expired, at: now) == "0 seconds left on your timer.")

        // Running with fractional second rounds up via duration(_:)
        let subSecond = TimerInfo(
            endDate: now.addingTimeInterval(0.25),
            totalDuration: 10,
            pausedRemaining: nil,
            pausedAt: nil
        )
        #expect(TimerSpeech.status(subSecond, at: now) == "1 second left on your timer.")
    }

    @Test func timerSpeechAuxiliaryTemplatesAndStaticCopyMatchContract() {
        #expect(TimerSpeech.paused(remaining: 252) == "Timer paused with 4 minutes and 12 seconds left.")
        #expect(TimerSpeech.paused(remaining: 0) == "Timer paused with 0 seconds left.")

        #expect(TimerSpeech.resumed(remaining: 252) == "Timer resumed with 4 minutes and 12 seconds left.")
        #expect(TimerSpeech.resumed(remaining: 60) == "Timer resumed with 1 minute left.")

        #expect(TimerSpeech.replacePrompt(current: TimerInfo(endDate: Self.fixedNow.addingTimeInterval(252), totalDuration: 600), at: Self.fixedNow, newDuration: 600) == "You already have a timer with 4 minutes and 12 seconds left. Replace it with a timer for 10 minutes?")
        #expect(TimerSpeech.replacePrompt(current: TimerInfo(endDate: Self.fixedNow, totalDuration: 900, pausedRemaining: 630), at: Self.fixedNow, newDuration: 60) == "Your timer is paused with 10 minutes and 30 seconds left. Replace it with a timer for 1 minute?")

        #expect(TimerSpeech.kept() == "Okay, keeping your current timer.")
        #expect(TimerSpeech.cancelled() == "Timer canceled.")
        #expect(TimerSpeech.noTimer == "You don't have a Notch Island timer set.")
        #expect(TimerSpeech.alreadyPaused == "Your timer is already paused.")
        #expect(TimerSpeech.alreadyRunning == "Your timer is already running.")
        #expect(TimerSpeech.invalidDuration == "Timers must be between 1 second and 24 hours. Try another length.")
        #expect(TimerSpeech.notReady == "Notch Island is still starting. Try again in a moment.")
    }

    // MARK: - Criterion 8: AppSettings.siriGlowEnabled

    @Test func appSettingsSiriGlowEnabledDefaultLegacyDecodeAndRoundTrip() throws {
        // Default value is true
        let defaults = AppSettings()
        #expect(defaults.siriGlowEnabled == true)

        // Empty JSON object decodes with siriGlowEnabled == true
        let fromEmpty = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(fromEmpty.siriGlowEnabled == true)

        // Legacy settings JSON without siriGlowEnabled decodes to true while preserving other fields
        let legacyJSON = #"{"version":1,"privacyIndicatorEnabled":false,"hoverDelay":0.5}"#
        let fromLegacy = try AppSettings.decode(Data(legacyJSON.utf8))
        #expect(fromLegacy.siriGlowEnabled == true)
        #expect(fromLegacy.privacyIndicatorEnabled == false)
        #expect(fromLegacy.hoverDelay == 0.5)

        // Explicit null falls back to true via decodeIfPresent
        let explicitNullJSON = #"{"version":1,"siriGlowEnabled":null}"#
        let fromNull = try JSONDecoder().decode(AppSettings.self, from: Data(explicitNullJSON.utf8))
        #expect(fromNull.siriGlowEnabled == true)

        // Round-trip preserves false and encodes the siriGlowEnabled key explicitly
        var disabled = AppSettings()
        disabled.siriGlowEnabled = false
        let encodedDisabled = try JSONEncoder().encode(disabled)
        let jsonObject = try #require(JSONSerialization.jsonObject(with: encodedDisabled) as? [String: Any])
        #expect(jsonObject["siriGlowEnabled"] as? Bool == false)

        let decodedDisabled = try JSONDecoder().decode(AppSettings.self, from: encodedDisabled)
        #expect(decodedDisabled == disabled)
        #expect(decodedDisabled.siriGlowEnabled == false)

        // Round-trip preserves true
        let encodedEnabled = try JSONEncoder().encode(defaults)
        let decodedEnabled = try AppSettings.decode(encodedEnabled)
        #expect(decodedEnabled == defaults)
        #expect(decodedEnabled.siriGlowEnabled == true)
    }

    @Test func appSettingsRejectsInvalidSiriGlowEnabledTypes() {
        let invalidPayloads = [
            #"{"version":1,"siriGlowEnabled":"true"}"#,
            #"{"version":1,"siriGlowEnabled":1}"#,
            #"{"version":1,"siriGlowEnabled":[]}"#,
        ]
        for payload in invalidPayloads {
            #expect(throws: (any Error).self) {
                _ = try JSONDecoder().decode(AppSettings.self, from: Data(payload.utf8))
            }
        }
    }

    // MARK: - Concurrency & Sendable Value Semantics

    @Test func siriCoreAPIsArePureAndSafeUnderConcurrentAccess() async {
        let now = Self.fixedNow
        let siriAndZoom = PrivacyUsage(microphoneApps: [Self.siriCoreSpeech, Self.zoom])
        let running = TimerInfo(endDate: now.addingTimeInterval(252), totalDuration: 600)

        let allMatched = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<16 {
                group.addTask {
                    let assistantMatch = VoiceAssistant.isAssistant(Self.siriCoreSpeech) && !VoiceAssistant.isAssistant(Self.music)
                    let listening = VoiceAssistant.isListening(siriAndZoom)
                    let filtered = VoiceAssistant.withoutAssistant(siriAndZoom)
                    let speechOK = TimerSpeech.isValid(600)
                        && TimerSpeech.started(duration: 600, label: " Pasta Timer ") == "Pasta Timer set for 10 minutes."
                        && TimerSpeech.status(running, at: now) == "4 minutes and 12 seconds left on your timer."

                    return assistantMatch
                        && listening
                        && filtered.microphoneApps == [Self.zoom]
                        && speechOK
                }
            }

            var ok = true
            for await result in group {
                ok = ok && result
            }
            return ok
        }

        #expect(allMatched)
    }
}
