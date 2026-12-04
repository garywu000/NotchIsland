import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M9a ActivityCenter Focus & AppSettings")
struct M9aActivityAndSettingsAcceptanceTests {
    private static let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func makeNowPlaying(
        title: String = "Lo-Fi Beats",
        timestamp: Date = t0,
        isPlaying: Bool
    ) -> NowPlayingInfo {
        NowPlayingInfo(
            title: title,
            artist: "Artist",
            elapsedTimestamp: timestamp,
            isPlaying: isPlaying,
            bundleID: "com.spotify.client"
        )
    }

    private func makeTimer(
        label: String = "Focus",
        endDate: Date,
        totalDuration: TimeInterval = 300,
        pausedRemaining: TimeInterval? = nil,
        pausedAt: Date? = nil
    ) -> TimerInfo {
        TimerInfo(
            label: label,
            endDate: endDate,
            totalDuration: totalDuration,
            pausedRemaining: pausedRemaining,
            pausedAt: pausedAt
        )
    }

    private func makeEvent(
        id: String = "evt-1",
        title: String = "Design Review",
        start: Date
    ) -> CalendarEventInfo {
        CalendarEventInfo(
            id: id,
            title: title,
            start: start,
            end: start.addingTimeInterval(1800),
            calendarColor: RGB(r: 0.2, g: 0.6, b: 1.0)
        )
    }

    private func makeExternal(
        id: String = "build",
        title: String = "Building",
        state: ExternalActivity.State = .running,
        updated: Date = t0
    ) -> ExternalActivity {
        ExternalActivity(id: id, title: title, state: state, updated: updated)
    }

    private func makeAgent(
        state: AgentState,
        startedAt: Date = t0,
        finishedAt: Date? = nil
    ) -> AgentSession {
        AgentSession(
            id: "claude:s1",
            kind: .claude,
            project: "notch-island",
            state: state,
            startedAt: startedAt,
            updatedAt: finishedAt ?? startedAt,
            finishedAt: finishedAt
        )
    }

    // MARK: - ActivityCenter.primary(now:suppressNowPlaying:)

    @Test func primarySuppressNowPlayingHidesPlayingAndPausedMediaWithoutAlteringOrderedOrPauseClock() {
        var center = ActivityCenter()
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: Self.t0, isPlaying: true))
        center.update(playing, now: Self.t0)

        // Default parameter (false) keeps existing behavior
        #expect(center.primary(now: Self.t0) == playing)
        #expect(center.primary(now: Self.t0, suppressNowPlaying: false) == playing)

        // suppressNowPlaying: true hides playing Now Playing, while ordered(now:) stays unchanged
        #expect(center.primary(now: Self.t0, suppressNowPlaying: true) == nil)
        #expect(center.ordered(now: Self.t0) == [playing])

        // Transition to paused: suppressed for entire < 30 s window, still present in ordered(now:)
        let pauseTime = Self.t0.addingTimeInterval(10)
        let paused = LiveActivity.nowPlaying(makeNowPlaying(timestamp: pauseTime, isPlaying: false))
        center.update(paused, now: pauseTime)

        #expect(center.primary(now: pauseTime, suppressNowPlaying: true) == nil)
        #expect(center.primary(now: pauseTime.addingTimeInterval(15), suppressNowPlaying: true) == nil)
        #expect(center.ordered(now: pauseTime.addingTimeInterval(15)) == [paused])

        // Calling with suppressNowPlaying: true did not clear or reset the 30 s pause window
        #expect(center.primary(now: pauseTime.addingTimeInterval(20), suppressNowPlaying: false) == paused)
        #expect(center.primary(now: pauseTime.addingTimeInterval(29.9)) == paused)
        #expect(center.primary(now: pauseTime.addingTimeInterval(30.0)) == nil)
    }

    @Test func primarySuppressNowPlayingFallsThroughToLowerPriorityActivities() {
        let now = Self.t0
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: now, isPlaying: true))

        // 1. Playing Now Playing + upcoming event 10 min away ([start - 15m, start - 5m)):
        //    normally Now Playing wins; with suppressNowPlaying: true, upcoming event is returned.
        var withEvent = ActivityCenter()
        // 20 min away: shown, but below playing music (meeting windows changed 2026-11-30)
        let event10m = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(1_200)))
        withEvent.update(playing, now: now)
        withEvent.update(event10m, now: now)

        #expect(withEvent.primary(now: now) == playing)
        #expect(withEvent.primary(now: now, suppressNowPlaying: false) == playing)
        #expect(withEvent.primary(now: now, suppressNowPlaying: true) == event10m)
        #expect(withEvent.ordered(now: now) == [playing, event10m])

        // 2. Playing Now Playing + paused timer (< 30 s):
        //    normally Now Playing wins; with suppressNowPlaying: true, paused timer is returned.
        var withPausedTimer = ActivityCenter()
        let pausedTimer = LiveActivity.timer(
            makeTimer(endDate: now, pausedRemaining: 90, pausedAt: now)
        )
        withPausedTimer.update(playing, now: now)
        withPausedTimer.update(pausedTimer, now: now)

        #expect(withPausedTimer.primary(now: now.addingTimeInterval(10)) == playing)
        #expect(withPausedTimer.primary(now: now.addingTimeInterval(10), suppressNowPlaying: true) == pausedTimer)
        // After 30 s pause expiry on timer, neither timer nor suppressed Now Playing returns
        #expect(withPausedTimer.primary(now: now.addingTimeInterval(30), suppressNowPlaying: true) == nil)
        #expect(withPausedTimer.ordered(now: now.addingTimeInterval(10)) == [playing, pausedTimer])
    }

    @Test func primarySuppressNowPlayingLeavesHigherPriorityRulesUnchanged() {
        let now = Self.t0
        let playing = LiveActivity.nowPlaying(makeNowPlaying(timestamp: now, isPlaying: true))

        let runningTimer = LiveActivity.timer(makeTimer(endDate: now.addingTimeInterval(120)))
        let runningExternal = LiveActivity.external(makeExternal(state: .running, updated: now))
        let imminentEvent = LiveActivity.upcomingEvent(makeEvent(start: now.addingTimeInterval(60)))
        let needsInputAgent = makeAgent(state: .needsInput, startedAt: now)
        let workingAgent = makeAgent(state: .working, startedAt: now)
        let finishedAgent = makeAgent(state: .done, startedAt: now.addingTimeInterval(-30), finishedAt: now)

        // Needs-input agent
        var c1 = ActivityCenter()
        c1.update(playing, now: now)
        c1.setAgentHeadline(needsInputAgent)
        #expect(c1.primary(now: now, suppressNowPlaying: true) == .agent(needsInputAgent))

        // Running timer
        var c2 = ActivityCenter()
        c2.update(playing, now: now)
        c2.update(runningTimer, now: now)
        #expect(c2.primary(now: now, suppressNowPlaying: true) == runningTimer)

        // External activity
        var c3 = ActivityCenter()
        c3.update(playing, now: now)
        c3.update(runningExternal, now: now)
        #expect(c3.primary(now: now, suppressNowPlaying: true) == runningExternal)

        // Working agent
        var c4 = ActivityCenter()
        c4.update(playing, now: now)
        c4.setAgentHeadline(workingAgent)
        #expect(c4.primary(now: now, suppressNowPlaying: true) == .agent(workingAgent))

        // Just-finished agent (within 8 s)
        var c5 = ActivityCenter()
        c5.update(playing, now: now)
        c5.setAgentHeadline(finishedAgent)
        #expect(c5.primary(now: now.addingTimeInterval(5), suppressNowPlaying: true) == .agent(finishedAgent))
        #expect(c5.primary(now: now.addingTimeInterval(9), suppressNowPlaying: true) == nil)

        // Imminent meeting [start - 5m, start + 5m)
        var c6 = ActivityCenter()
        c6.update(playing, now: now)
        c6.update(imminentEvent, now: now)
        #expect(c6.primary(now: now, suppressNowPlaying: true) == imminentEvent)
    }

    // MARK: - AppSettings M9a Defaults, Caps Lock Popup Key & Backward Compatibility

    @Test func appSettingsM9aDefaultsAndCapsLockDisabledPopupsKey() {
        var settings = AppSettings()
        #expect(settings.alertThermal == true)
        #expect(settings.alertMemory == true)
        #expect(settings.alertStuckApp == true)
        #expect(settings.alertIgnoredApps == [])
        #expect(settings.alertSpaceSwitch == false)
        #expect(settings.spaceLabels == [:])
        #expect(settings.hideNowPlayingDuringFocus == true)
        #expect(settings.shows(.capsLock) == true)
        #expect(settings.shows(.systemAlert) == true)
        // The desktop switch is opt-in (alertSpaceSwitch), so it isn't shown by default (Claude, integration).
        #expect(settings.shows(.spaceSwitch) == false)

        // Caps Lock uses existing disabledPopups with key "capsLock"
        settings.setPopup(.capsLock, enabled: false)
        settings.setPopup(.capsLock, enabled: false) // idempotent
        #expect(settings.disabledPopups.contains("capsLock"))
        #expect(settings.shows(.capsLock) == false)
        #expect(settings.shows(.volume) == true)

        settings.setPopup(.capsLock, enabled: true)
        settings.setPopup(.capsLock, enabled: true) // idempotent
        #expect(!settings.disabledPopups.contains("capsLock"))
        #expect(settings.shows(.capsLock) == true)
    }

    @Test func appSettingsDecodesOldJSONPreservingExistingValuesAndPopulatingM9aDefaults() throws {
        // 1. Minimal v1 JSON
        let minimal = try AppSettings.decode(Data("{\"version\":1}".utf8))
        #expect(minimal.alertThermal == true)
        #expect(minimal.alertMemory == true)
        #expect(minimal.alertStuckApp == true)
        #expect(minimal.alertIgnoredApps == [])
        #expect(minimal.alertSpaceSwitch == false)
        #expect(minimal.spaceLabels == [:])
        #expect(minimal.hideNowPlayingDuringFocus == true)
        #expect(minimal.shows(.capsLock) == true)

        // 2. Full M8-era JSON without any M9a keys
        let legacyM8JSON = """
        {
            "version": 1,
            "hoverDelay": 0.55,
            "disabledPopups": ["brightness", "capsLock"],
            "nowPlayingEnabled": false,
            "onboardingCompleted": true,
            "externalPillEnabled": true,
            "clipboardEnabled": false,
            "clipboardLimit": 45,
            "clipboardPersistHistory": true,
            "clipboardPasteDirectly": false,
            "clipboardExcludedBundleIDs": ["com.example.vault"],
            "agentsEnabled": false,
            "systemStatsEnabled": false,
            "siriGlowEnabled": false,
            "activityAPIEnabled": false,
            "screenshotsEnabled": false,
            "screenshotTidyDays": 14,
            "screenshotsManaged": true,
            "meetingAlertMinutes": 5,
            "watchedCalendarIDs": ["cal-1"],
            "privacyIndicatorEnabled": false,
            "quickControls": ["focus", "darkMode"],
            "focusShortcutName": "Work Focus",
            "keepAwakeDefaultMinutes": 90,
            "cameraNotesAutoPromoteInMeetings": false,
            "cameraNotesStayOpen": false,
            "perAppVolumeEnabled": false,
            "rememberAppLevels": true
        }
        """
        let decoded = try AppSettings.decode(Data(legacyM8JSON.utf8))

        // Every pre-M9a value preserved
        #expect(decoded.hoverDelay == 0.55)
        #expect(!decoded.shows(.brightness))
        #expect(!decoded.shows(.capsLock))
        #expect(decoded.shows(.volume))
        #expect(decoded.nowPlayingEnabled == false)
        #expect(decoded.onboardingCompleted == true)
        #expect(decoded.externalPillEnabled == true)
        #expect(decoded.clipboardEnabled == false)
        #expect(decoded.clipboardLimit == 45)
        #expect(decoded.clipboardPersistHistory == true)
        #expect(decoded.clipboardPasteDirectly == false)
        #expect(decoded.clipboardExcludedBundleIDs == ["com.example.vault"])
        #expect(decoded.agentsEnabled == false)
        #expect(decoded.systemStatsEnabled == false)
        #expect(decoded.siriGlowEnabled == false)
        #expect(decoded.activityAPIEnabled == false)
        #expect(decoded.screenshotsEnabled == false)
        #expect(decoded.screenshotTidyDays == 14)
        #expect(decoded.screenshotsManaged == true)
        #expect(decoded.meetingAlertMinutes == 5)
        #expect(decoded.watchedCalendarIDs == ["cal-1"])
        #expect(decoded.privacyIndicatorEnabled == false)
        #expect(decoded.quickControls == [.focus, .darkMode])
        #expect(decoded.focusShortcutName == "Work Focus")
        #expect(decoded.keepAwakeDefaultMinutes == 90)
        #expect(decoded.cameraNotesAutoPromoteInMeetings == false)
        #expect(decoded.cameraNotesStayOpen == false)
        #expect(decoded.perAppVolumeEnabled == false)
        #expect(decoded.rememberAppLevels == true)

        // M9a defaults populated cleanly
        #expect(decoded.alertThermal == true)
        #expect(decoded.alertMemory == true)
        #expect(decoded.alertStuckApp == true)
        #expect(decoded.alertIgnoredApps == [])
        #expect(decoded.alertSpaceSwitch == false)
        #expect(decoded.spaceLabels == [:])
        #expect(decoded.hideNowPlayingDuringFocus == true)

        // 3. Partial M9a JSON: provided keys decode, omitted keys take defaults
        let partialJSON = """
        {
            "version": 1,
            "alertThermal": false,
            "alertSpaceSwitch": true,
            "spaceLabels": {"DISP-1:2": "Writing"}
        }
        """
        let partial = try AppSettings.decode(Data(partialJSON.utf8))
        #expect(partial.alertThermal == false)
        #expect(partial.alertMemory == true)
        #expect(partial.alertStuckApp == true)
        #expect(partial.alertIgnoredApps == [])
        #expect(partial.alertSpaceSwitch == true)
        #expect(partial.spaceLabels == ["DISP-1:2": "Writing"])
        #expect(partial.hideNowPlayingDuringFocus == true)
    }

    @Test func appSettingsM9aRoundTripAndInvalidPayloadRejection() throws {
        var custom = AppSettings()
        custom.alertThermal = false
        custom.alertMemory = false
        custom.alertStuckApp = false
        custom.alertIgnoredApps = ["com.docker.docker", "com.apple.dt.Xcode"]
        custom.alertSpaceSwitch = true
        custom.spaceLabels = [
            "37D8832A-2D66-02CA-B9F7-8F30A301B230:1": "Code",
            "37D8832A-2D66-02CA-B9F7-8F30A301B230:10": "Notes 📝",
        ]
        custom.hideNowPlayingDuringFocus = false
        custom.setPopup(.capsLock, enabled: false)

        let roundTripped = try AppSettings.decode(JSONEncoder().encode(custom))
        #expect(roundTripped == custom)
        #expect(roundTripped.alertThermal == false)
        #expect(roundTripped.alertMemory == false)
        #expect(roundTripped.alertStuckApp == false)
        #expect(roundTripped.alertIgnoredApps == ["com.docker.docker", "com.apple.dt.Xcode"])
        #expect(roundTripped.alertSpaceSwitch == true)
        #expect(roundTripped.spaceLabels == custom.spaceLabels)
        #expect(roundTripped.hideNowPlayingDuringFocus == false)
        #expect(!roundTripped.shows(.capsLock))

        // Invalid types & unsupported version throw
        let invalidPayloads = [
            "{\"version\":2,\"alertThermal\":true}",
            "{\"version\":1,\"alertThermal\":\"yes\"}",
            "{\"version\":1,\"alertMemory\":1}",
            "{\"version\":1,\"alertStuckApp\":[]}",
            "{\"version\":1,\"alertIgnoredApps\":\"com.example.app\"}",
            "{\"version\":1,\"alertSpaceSwitch\":\"true\"}",
            "{\"version\":1,\"spaceLabels\":[\"Code\"]}",
            "{\"version\":1,\"hideNowPlayingDuringFocus\":0}",
        ]
        for payload in invalidPayloads {
            #expect(throws: (any Error).self) {
                _ = try AppSettings.decode(Data(payload.utf8))
            }
        }
    }
}
