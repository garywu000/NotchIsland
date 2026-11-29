import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("M6 Privacy Indicator & Quick Controls Acceptance")
struct M6AcceptanceTests {
    private static let zoom = CaptureApp(pid: 4242, bundleID: "us.zoom.xos", name: "Zoom")
    private static let meet = CaptureApp(pid: 5151, bundleID: "com.google.Chrome", name: "Google Chrome")
    private static let insideNotch = CGPoint(x: 756, y: 966)

    private func makeRefGeometry() throws -> NotchGeometry {
        try #require(NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
            rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
            safeAreaTop: 32
        ))
    }

    private func scheduledTimers(_ effects: [IslandEffect]) -> [TimerID: TimeInterval] {
        var result: [TimerID: TimeInterval] = [:]
        for effect in effects {
            if case let .schedule(id, after) = effect {
                result[id] = after
            }
        }
        return result
    }

    private func cancelledTimers(_ effects: [IslandEffect]) -> Set<TimerID> {
        var result: Set<TimerID> = []
        for effect in effects {
            if case let .cancel(id) = effect {
                result.insert(id)
            }
        }
        return result
    }

    private func expectApprox(
        _ actual: Double,
        _ expected: Double,
        tolerance: Double = 0.001,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(abs(actual - expected) <= tolerance, sourceLocation: sourceLocation)
    }

    // MARK: - PrivacyUsage & CaptureApp

    @Test func privacyUsageNoneAndDefaultInitAreEmpty() {
        let defaultUsage = PrivacyUsage()
        let none = PrivacyUsage.none

        #expect(none == defaultUsage)
        #expect(none.microphoneApps.isEmpty)
        #expect(!none.microphoneOn)
        #expect(!none.cameraOn)
        #expect(none.cameraLikelyApp == nil)
        #expect(!none.screenRecording)
        #expect(!none.microphoneMuted)
        #expect(none.isEmpty)
    }

    @Test func privacyUsageComputedPropertiesAcrossCaptureCombinations() {
        // Microphone only (single app)
        let micSingle = PrivacyUsage(microphoneApps: [Self.zoom])
        #expect(micSingle.microphoneOn)
        #expect(!micSingle.cameraOn)
        #expect(!micSingle.screenRecording)
        #expect(!micSingle.isEmpty)

        // Microphone with multiple concurrent capture apps
        let micMultiple = PrivacyUsage(microphoneApps: [Self.zoom, Self.meet])
        #expect(micMultiple.microphoneOn)
        #expect(!micMultiple.isEmpty)

        // Camera only (no likely app)
        let cameraUnknown = PrivacyUsage(cameraOn: true)
        #expect(!cameraUnknown.microphoneOn)
        #expect(cameraUnknown.cameraOn)
        #expect(cameraUnknown.cameraLikelyApp == nil)
        #expect(!cameraUnknown.isEmpty)

        // Camera only (with likely app)
        let cameraLikely = PrivacyUsage(cameraOn: true, cameraLikelyApp: Self.zoom)
        #expect(!cameraLikely.microphoneOn)
        #expect(cameraLikely.cameraOn)
        #expect(cameraLikely.cameraLikelyApp == Self.zoom)
        #expect(!cameraLikely.isEmpty)

        // Screen recording only
        let screenOnly = PrivacyUsage(screenRecording: true)
        #expect(!screenOnly.microphoneOn)
        #expect(!screenOnly.cameraOn)
        #expect(screenOnly.screenRecording)
        #expect(!screenOnly.isEmpty)

        // Microphone and camera simultaneously
        let micAndCamera = PrivacyUsage(
            microphoneApps: [Self.zoom],
            cameraOn: true,
            cameraLikelyApp: Self.zoom
        )
        #expect(micAndCamera.microphoneOn)
        #expect(micAndCamera.cameraOn)
        #expect(!micAndCamera.isEmpty)

        // All capture channels active simultaneously
        let allActive = PrivacyUsage(
            microphoneApps: [Self.zoom],
            cameraOn: true,
            cameraLikelyApp: Self.zoom,
            screenRecording: true,
            microphoneMuted: false
        )
        #expect(allActive.microphoneOn)
        #expect(!allActive.isEmpty)
    }

    @Test func privacyUsageIsEmptyEdgeCasesWithMutedMicAndOrphanLikelyApp() {
        // Hardware mic muted while nothing is capturing must still report empty and mic off
        let mutedIdle = PrivacyUsage(microphoneMuted: true)
        #expect(!mutedIdle.microphoneOn)
        #expect(mutedIdle.microphoneMuted)
        #expect(mutedIdle.isEmpty)

        // Stale/orphan cameraLikelyApp when cameraOn is false must not mark usage non-empty
        let orphanLikely = PrivacyUsage(cameraOn: false, cameraLikelyApp: Self.zoom)
        #expect(!orphanLikely.microphoneOn)
        #expect(!orphanLikely.cameraOn)
        #expect(orphanLikely.isEmpty)

        // Active mic capture while hardware mic is muted is still non-empty and microphoneOn
        let mutedWhileCapturing = PrivacyUsage(microphoneApps: [Self.zoom], microphoneMuted: true)
        #expect(mutedWhileCapturing.microphoneOn)
        #expect(mutedWhileCapturing.microphoneMuted)
        #expect(!mutedWhileCapturing.isEmpty)
    }

    @Test func captureAppCodableRoundTripHashableAndBoundaryValues() throws {
        let samples = [
            Self.zoom,
            CaptureApp(pid: 0, bundleID: nil, name: "Fallback Process"),
            CaptureApp(pid: -1, bundleID: "", name: ""),
            CaptureApp(pid: Int32.max, bundleID: "com.example.unicode", name: "会议 App 🎙"),
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for sample in samples {
            let encoded = try encoder.encode(sample)
            let decoded = try decoder.decode(CaptureApp.self, from: encoded)
            #expect(decoded == sample)
        }

        // Hashable identity distinguishes pid, bundleID, and name
        let duplicateZoom = CaptureApp(pid: 4242, bundleID: "us.zoom.xos", name: "Zoom")
        let differentPid = CaptureApp(pid: 9999, bundleID: "us.zoom.xos", name: "Zoom")
        let differentBundle = CaptureApp(pid: 4242, bundleID: nil, name: "Zoom")
        let set: Set<CaptureApp> = [Self.zoom, duplicateZoom, differentPid, differentBundle]
        #expect(set.count == 3)
    }

    // MARK: - QuickControl & QuickControlState

    @Test func quickControlCasesCodableAndRejectsInvalidRawValues() throws {
        let expectedCases: [QuickControl] = [
            .focus,
            .keepAwake,
            .muteMicrophone,
            .darkMode,
            .wifi,
            .hideDesktopIcons,
            .lockScreen,
            .cameraNotes,
        ]
        #expect(QuickControl.allCases == expectedCases)

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for control in QuickControl.allCases {
            let data = try encoder.encode(control)
            #expect(try decoder.decode(QuickControl.self, from: data) == control)
        }

        for invalid in ["\"unknownControl\"", "\"\"", "\"Focus\"", "123"] {
            #expect(throws: (any Error).self) {
                _ = try decoder.decode(QuickControl.self, from: Data(invalid.utf8))
            }
        }
    }

    @Test func quickControlStateDefaultsAndPermissionAvailabilityStates() {
        let defaultState = QuickControlState(control: .keepAwake, isOn: true)
        #expect(defaultState.control == .keepAwake)
        #expect(defaultState.isOn)
        #expect(defaultState.availability == .available)
        #expect(defaultState.detail == nil)

        let needsSetup = QuickControlState(
            control: .focus,
            isOn: false,
            availability: .needsSetup("Choose a Focus shortcut in Settings")
        )
        let needsPermission = QuickControlState(
            control: .darkMode,
            isOn: false,
            availability: .needsPermission("Allow NotchIsland to control System Events")
        )
        let unavailable = QuickControlState(
            control: .wifi,
            isOn: false,
            availability: .unavailable("No Wi-Fi interface")
        )
        let activeWithDetail = QuickControlState(
            control: .keepAwake,
            isOn: true,
            availability: .available,
            detail: "Until 3:40 PM"
        )

        #expect(needsSetup.availability == .needsSetup("Choose a Focus shortcut in Settings"))
        #expect(needsPermission.availability == .needsPermission("Allow NotchIsland to control System Events"))
        #expect(unavailable.availability == .unavailable("No Wi-Fi interface"))
        #expect(activeWithDetail.detail == "Until 3:40 PM")
        #expect(needsSetup != needsPermission)
        #expect(Set([defaultState, needsSetup, needsPermission, unavailable, activeWithDetail]).count == 5)
    }

    // MARK: - AppSettings M6 Defaults, Migration & Validation

    @Test func appSettingsM6DefaultsMatchContract() {
        let settings = AppSettings()
        #expect(settings.privacyIndicatorEnabled == true)
        #expect(settings.quickControls == [.focus, .keepAwake, .muteMicrophone, .darkMode])
        #expect(settings.focusShortcutName == nil)
        #expect(settings.keepAwakeDefaultMinutes == 60)
        #expect(settings.shows(.privacy) == true)
    }

    @Test func appSettingsDecodesOldSettingsJSONWithoutM6Keys() throws {
        // 1. Minimal v1 JSON without any M6 fields
        let minimal = try AppSettings.decode(Data("{\"version\":1}".utf8))
        #expect(minimal.privacyIndicatorEnabled == true)
        #expect(minimal.quickControls == [.focus, .keepAwake, .muteMicrophone, .darkMode])
        #expect(minimal.focusShortcutName == nil)
        #expect(minimal.keepAwakeDefaultMinutes == 60)
        #expect(minimal.shows(.privacy) == true)

        // 2. Full M5-era JSON containing pre-M6 preferences and no M6 keys
        let legacyM5JSON = """
        {
            "version": 1,
            "hoverDelay": 0.45,
            "disabledPopups": ["brightness"],
            "nowPlayingEnabled": false,
            "onboardingCompleted": true,
            "externalPillEnabled": true,
            "clipboardEnabled": false,
            "clipboardLimit": 50,
            "clipboardPersistHistory": true,
            "clipboardPasteDirectly": false,
            "clipboardExcludedBundleIDs": ["com.example.vault"],
            "activityAPIEnabled": false,
            "screenshotsEnabled": false,
            "screenshotTidyDays": 14,
            "screenshotsManaged": true,
            "meetingAlertMinutes": 5,
            "watchedCalendarIDs": ["cal-work"]
        }
        """
        let decodedLegacy = try AppSettings.decode(Data(legacyM5JSON.utf8))
        // Pre-M6 values preserved
        #expect(decodedLegacy.hoverDelay == 0.45)
        #expect(!decodedLegacy.shows(.brightness))
        #expect(!decodedLegacy.nowPlayingEnabled)
        #expect(decodedLegacy.onboardingCompleted)
        #expect(decodedLegacy.clipboardLimit == 50)
        #expect(decodedLegacy.meetingAlertMinutes == 5)
        #expect(decodedLegacy.watchedCalendarIDs == ["cal-work"])
        // M6 defaults populated cleanly
        #expect(decodedLegacy.privacyIndicatorEnabled == true)
        #expect(decodedLegacy.quickControls == [.focus, .keepAwake, .muteMicrophone, .darkMode])
        #expect(decodedLegacy.focusShortcutName == nil)
        #expect(decodedLegacy.keepAwakeDefaultMinutes == 60)
        #expect(decodedLegacy.shows(.privacy) == true)

        // 3. Partial M6 JSON (some M6 keys present, others omitted or explicitly null)
        let partialM6JSON = """
        {
            "version": 1,
            "privacyIndicatorEnabled": false,
            "focusShortcutName": null
        }
        """
        let decodedPartial = try AppSettings.decode(Data(partialM6JSON.utf8))
        #expect(decodedPartial.privacyIndicatorEnabled == false)
        #expect(decodedPartial.quickControls == [.focus, .keepAwake, .muteMicrophone, .darkMode])
        #expect(decodedPartial.focusShortcutName == nil)
        #expect(decodedPartial.keepAwakeDefaultMinutes == 60)
    }

    @Test func appSettingsM6RoundTripPreservesOrderBoundariesAndEmptyControls() throws {
        var custom = AppSettings()
        custom.privacyIndicatorEnabled = false
        custom.quickControls = [.lockScreen, .wifi, .hideDesktopIcons, .darkMode, .muteMicrophone, .keepAwake, .focus]
        custom.focusShortcutName = "Toggle Do Not Disturb"
        custom.keepAwakeDefaultMinutes = 0 // boundary: 0 = until turned off
        custom.setPopup(.privacy, enabled: false)

        let roundTripped = try AppSettings.decode(JSONEncoder().encode(custom))
        #expect(roundTripped == custom)
        #expect(roundTripped.privacyIndicatorEnabled == false)
        #expect(roundTripped.quickControls == [.lockScreen, .wifi, .hideDesktopIcons, .darkMode, .muteMicrophone, .keepAwake, .focus])
        #expect(roundTripped.focusShortcutName == "Toggle Do Not Disturb")
        #expect(roundTripped.keepAwakeDefaultMinutes == 0)
        #expect(!roundTripped.shows(.privacy))

        // Empty quickControls array is preserved (must not reset to defaults on decode)
        var emptyControls = AppSettings()
        emptyControls.quickControls = []
        emptyControls.focusShortcutName = ""
        emptyControls.keepAwakeDefaultMinutes = 120
        let decodedEmpty = try AppSettings.decode(JSONEncoder().encode(emptyControls))
        #expect(decodedEmpty.quickControls.isEmpty)
        #expect(decodedEmpty.focusShortcutName == "")
        #expect(decodedEmpty.keepAwakeDefaultMinutes == 120)
    }

    @Test func appSettingsPrivacyPopupToggleIsIdempotentAndIsolated() {
        var settings = AppSettings()
        #expect(settings.shows(.privacy))
        #expect(settings.shows(.volume))

        settings.setPopup(.privacy, enabled: false)
        settings.setPopup(.privacy, enabled: false)
        #expect(!settings.shows(.privacy))
        #expect(settings.disabledPopups.contains(TransientKind.privacy.rawValue))
        #expect(settings.shows(.volume))
        #expect(settings.shows(.meeting))

        settings.setPopup(.privacy, enabled: true)
        settings.setPopup(.privacy, enabled: true)
        #expect(settings.shows(.privacy))
        #expect(!settings.disabledPopups.contains(TransientKind.privacy.rawValue))
    }

    @Test func appSettingsRejectsMalformedM6JSONAndUnsupportedVersion() {
        let invalidPayloads = [
            "",
            // "{}" is valid: missing keys take their defaults (contract: older JSON decodes with defaults).
            "{\"version\":2,\"privacyIndicatorEnabled\":true}",
            "{\"version\":1,\"privacyIndicatorEnabled\":\"yes\"}",
            "{\"version\":1,\"keepAwakeDefaultMinutes\":\"60\"}",
            "{\"version\":1,\"quickControls\":{\"focus\":true}}",
            "{\"version\":1,\"focusShortcutName\":42}",
        ]

        for payload in invalidPayloads {
            #expect(throws: (any Error).self) {
                _ = try AppSettings.decode(Data(payload.utf8))
            }
        }
    }

    // MARK: - TransientEvent.captureStarted & TransientKind.privacy

    @Test func transientKindPrivacyPropertiesAndLayoutSpec() throws {
        #expect(TransientKind.allCases.contains(.privacy))
        #expect(TransientKind.privacy.rawValue == "privacy")
        #expect(TransientKind.privacy.islandWidth == 340)   // widened in M6 QA (Claude)
        #expect(TransientKind.privacy.acceptsClicks == true)
        expectApprox(TransientKind.duration(for: .privacy), 3.0)

        // Event-to-kind mapping across all capture payloads (including empty boundary)
        let payloads: [PrivacyUsage] = [
            .none,
            PrivacyUsage(microphoneApps: [Self.zoom]),
            PrivacyUsage(cameraOn: true, cameraLikelyApp: Self.zoom),
            PrivacyUsage(microphoneApps: [Self.zoom], cameraOn: true, cameraLikelyApp: Self.zoom),
            PrivacyUsage(screenRecording: true),
        ]
        for usage in payloads {
            let event = TransientEvent.captureStarted(usage)
            #expect(event.kind == .privacy)
        }

        // Layout spec: 340 pt wide (widened in M6 QA), centered on notch, pinned to top edge across compact styles
        let geometry = try makeRefGeometry()
        let styles: [CompactStyle] = [
            .wings(leading: 67.5, trailing: 67.5),
            .wings(leading: 48, trailing: 0),
            .chin,
        ]
        for style in styles {
            let spec = IslandLayout.spec(for: .transient(.privacy), geometry: geometry, compactStyle: style)
            expectApprox(Double(spec.frame.width), 340)
            expectApprox(Double(spec.frame.midX), Double(geometry.notchRect.midX))
            expectApprox(Double(spec.frame.maxY), Double(geometry.screenFrame.maxY))
            expectApprox(Double(spec.frame.height), Double(geometry.notchRect.height + TransientKind.privacy.extraHeight))
            expectApprox(Double(spec.earRadius), 8)
        }

        // Narrow screen boundary (< 272 pt) clamps width to screenFrame.width
        let narrow = try #require(NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 220, height: 600),
            leftAuxRect: CGRect(x: 0, y: 568, width: 60, height: 32),
            rightAuxRect: CGRect(x: 160, y: 568, width: 60, height: 32),
            safeAreaTop: 32
        ))
        let narrowSpec = IslandLayout.spec(for: .transient(.privacy), geometry: narrow, compactStyle: .chin)
        #expect(narrowSpec.frame.width <= narrow.screenFrame.width + 0.001)
    }

    @Test func captureStartedLifecycleFromIdleCompactAndExpanded() throws {
        let geometry = try makeRefGeometry()
        let micEvent = TransientEvent.captureStarted(PrivacyUsage(microphoneApps: [Self.zoom]))
        let bothEvent = TransientEvent.captureStarted(
            PrivacyUsage(microphoneApps: [Self.zoom], cameraOn: true, cameraLikelyApp: Self.zoom)
        )

        // 1. From .idle: shows for 3 s, replacement updates payload and reschedules, expires to .idle
        var mIdle = IslandStateMachine(geometry: geometry)
        let e1 = mIdle.send(.transient(micEvent))
        #expect(mIdle.presentation == .transient(.privacy))
        #expect(mIdle.currentTransient == micEvent)
        expectApprox(try #require(scheduledTimers(e1)[.transientExpire]), 3.0)

        let e2 = mIdle.send(.transient(bothEvent))
        #expect(mIdle.presentation == .transient(.privacy))
        #expect(mIdle.currentTransient == bothEvent)
        expectApprox(try #require(scheduledTimers(e2)[.transientExpire]), 3.0)

        #expect(mIdle.send(.timerFired(.transientExpire)).isEmpty)
        #expect(mIdle.presentation == .idle)
        #expect(mIdle.currentTransient == nil)
        // Stale/duplicate expiry is idempotent
        #expect(mIdle.send(.timerFired(.transientExpire)).isEmpty)
        #expect(mIdle.presentation == .idle)

        // 2. From .compact: returns to .compact on expiry
        var mCompact = IslandStateMachine(geometry: geometry)
        _ = mCompact.send(.activityChanged(isLive: true))
        let eCompact = mCompact.send(.transient(micEvent))
        #expect(mCompact.presentation == .transient(.privacy))
        expectApprox(try #require(scheduledTimers(eCompact)[.transientExpire]), 3.0)
        #expect(mCompact.send(.timerFired(.transientExpire)).isEmpty)
        #expect(mCompact.presentation == .compact)
        #expect(mCompact.currentTransient == nil)

        // 3. While .expanded: renders as banner without closing expanded card
        var mExpanded = IslandStateMachine(geometry: geometry)
        _ = mExpanded.send(.click(Self.insideNotch))
        #expect(mExpanded.presentation == .expanded(.pinned, .now))
        let eBanner = mExpanded.send(.transient(micEvent))
        #expect(mExpanded.presentation == .expanded(.pinned, .now))
        #expect(mExpanded.currentTransient == micEvent)
        expectApprox(try #require(scheduledTimers(eBanner)[.transientExpire]), 3.0)
        #expect(mExpanded.send(.timerFired(.transientExpire)).isEmpty)
        #expect(mExpanded.presentation == .expanded(.pinned, .now))
        #expect(mExpanded.currentTransient == nil)
    }

    @Test func captureStartedCanBeDisabledInSettingsAndIsSuppressedInFullScreen() throws {
        let geometry = try makeRefGeometry()
        let micEvent = TransientEvent.captureStarted(PrivacyUsage(microphoneApps: [Self.zoom]))

        // Disabled before event arrives -> ignored
        var settings = AppSettings()
        settings.setPopup(.privacy, enabled: false)

        var machine = IslandStateMachine(geometry: geometry)
        _ = machine.send(.preferencesChanged(settings.interaction, disabledPopups: settings.disabledPopups))
        #expect(machine.send(.transient(micEvent)).isEmpty)
        #expect(machine.presentation == .idle)
        #expect(machine.currentTransient == nil)

        // Re-enabled -> shows normally
        settings.setPopup(.privacy, enabled: true)
        _ = machine.send(.preferencesChanged(settings.interaction, disabledPopups: settings.disabledPopups))
        let eShow = machine.send(.transient(micEvent))
        #expect(machine.presentation == .transient(.privacy))
        #expect(machine.currentTransient == micEvent)
        expectApprox(try #require(scheduledTimers(eShow)[.transientExpire]), 3.0)

        // Disabling while currently showing cancels expiry timer and dismisses back to rest
        settings.setPopup(.privacy, enabled: false)
        let eDisableActive = machine.send(.preferencesChanged(settings.interaction, disabledPopups: settings.disabledPopups))
        #expect(cancelledTimers(eDisableActive) == [.transientExpire])
        #expect(machine.presentation == .idle)
        #expect(machine.currentTransient == nil)

        // Full-screen suppresses and cancels active privacy pop-up
        settings.setPopup(.privacy, enabled: true)
        _ = machine.send(.preferencesChanged(settings.interaction, disabledPopups: settings.disabledPopups))
        _ = machine.send(.transient(micEvent))
        #expect(cancelledTimers(machine.send(.fullScreenChanged(true))) == [.transientExpire])
        #expect(machine.currentTransient == nil)
        #expect(machine.send(.transient(micEvent)).isEmpty)
        #expect(machine.presentation == .idle)
    }

    // MARK: - Concurrency & Sendable Value Semantics

    @Test func m6CoreTypesAndStateMachineConcurrentSendableValueSemantics() async throws {
        let geometry = try makeRefGeometry()
        let baseSettings = AppSettings()
        let baseUsage = PrivacyUsage(microphoneApps: [Self.zoom], cameraOn: true, cameraLikelyApp: Self.zoom)
        let baseMachine = IslandStateMachine(geometry: geometry)

        let outcomes = await withTaskGroup(of: (Bool, Bool, IslandPresentation).self) { group in
            for i in 0..<12 {
                group.addTask {
                    var settingsCopy = baseSettings
                    var usageCopy = baseUsage
                    var machineCopy = baseMachine

                    if i.isMultiple(of: 2) {
                        settingsCopy.setPopup(.privacy, enabled: false)
                        usageCopy.microphoneApps = []
                        usageCopy.cameraOn = false
                        _ = machineCopy.send(.preferencesChanged(settingsCopy.interaction, disabledPopups: settingsCopy.disabledPopups))
                        _ = machineCopy.send(.transient(.captureStarted(usageCopy)))
                    } else {
                        _ = machineCopy.send(.transient(.captureStarted(usageCopy)))
                    }
                    return (settingsCopy.shows(.privacy), usageCopy.isEmpty, machineCopy.presentation)
                }
            }

            var collected: [(Bool, Bool, IslandPresentation)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        // Originals remain untouched
        #expect(baseSettings.shows(.privacy))
        #expect(!baseUsage.isEmpty)
        #expect(baseMachine.presentation == .idle)

        #expect(outcomes.filter { !$0.0 && $0.1 && $0.2 == .idle }.count == 6)
        #expect(outcomes.filter { $0.0 && !$0.1 && $0.2 == .transient(.privacy) }.count == 6)
    }
}
