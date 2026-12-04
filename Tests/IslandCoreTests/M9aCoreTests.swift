import Foundation
import Testing
import IslandCore

@Suite struct M9aCoreTests {
    private let editor = AlertApp(bundleID: "test.editor", name: "Editor", pid: 41)
    private let helper = AlertApp(bundleID: nil, name: "Helper", pid: 42)
    private func sample(_ app: AlertApp, _ percent: Double = 95, front: Bool = false) -> CPUSample {
        CPUSample(app: app, cpuPercent: percent, isFrontmost: front)
    }

    @Test func thermalDelayEscalationCooldownAndCalm() {
        var e = SystemAlertEvaluator()
        #expect(e.thermal(.serious, at: 0) == nil)
        #expect(e.thermal(.serious, at: 29) == nil)
        #expect(e.thermalTick(at: 29.999) == nil)
        e.setTopApp(editor)
        #expect(e.thermalTick(at: 30) == .thermal(.serious, topApp: editor))
        #expect(e.thermalTick(at: 45) == nil)
        e.setTopApp(nil)
        #expect(e.thermal(.critical, at: 46) == .thermal(.critical, topApp: nil))
        #expect(e.thermal(.fair, at: 47) == nil)
        #expect(e.thermal(.serious, at: 166) == nil)
        #expect(e.thermalTick(at: 196) == nil)
        #expect(e.thermal(.critical, at: 1845) == nil)
        #expect(e.thermal(.critical, at: 1846) == .thermal(.critical, topApp: nil))
        #expect(e.thermal(.fair, at: 1847) == nil)
        #expect(e.thermal(.nominal, at: 1900) == nil)
        #expect(e.thermal(.serious, at: 1967) == nil)
        #expect(e.thermalTick(at: 1997) == .thermal(.serious, topApp: nil))
    }

    @Test func interruptedEpisodesAndDisabledAlerts() {
        var e = SystemAlertEvaluator()
        #expect(e.thermal(.serious, at: 1) == nil)
        #expect(e.memory(.warning, at: 1) == nil)
        #expect(e.thermal(.fair, at: 10) == nil)
        #expect(e.memory(.normal, at: 10) == nil)
        #expect(e.thermalTick(at: 50) == nil)
        #expect(e.memoryTick(at: 50) == nil)
        e.policy.thermalEnabled = false
        e.policy.memoryEnabled = false
        e.policy.stuckAppEnabled = false
        e.policy.sustainedSamples = 1
        #expect(e.thermal(.critical, at: 51) == nil)
        #expect(e.memory(.critical, at: 51) == nil)
        #expect(e.thermalTick(at: 90) == nil)
        #expect(e.memoryTick(at: 90) == nil)
        #expect(e.cpu([sample(editor)], at: 90) == nil)
    }

    @Test func memoryDelayEscalationCooldownAndCalm() {
        var e = SystemAlertEvaluator()
        #expect(e.memory(.warning, at: 0) == nil)
        #expect(e.memory(.warning, at: 19) == nil)
        #expect(e.memoryTick(at: 19.999) == nil)
        e.setTopApp(helper)
        #expect(e.memoryTick(at: 20) == .memory(.warning, topApp: helper))
        #expect(e.memoryTick(at: 21) == nil)
        #expect(e.memory(.critical, at: 21) == .memory(.critical, topApp: helper))
        #expect(e.memory(.normal, at: 22) == nil)
        #expect(e.memory(.warning, at: 141) == nil)
        #expect(e.memoryTick(at: 1820) == nil)
        #expect(e.memoryTick(at: 1821) == .memory(.warning, topApp: helper))
        #expect(e.memory(.normal, at: 1822) == nil)
        #expect(e.memory(.normal, at: 1900) == nil)
        #expect(e.memory(.warning, at: 1942) == nil)
        #expect(e.memoryTick(at: 1962) == .memory(.warning, topApp: helper))
    }

    @Test func cpuRequiresTwelveConsecutiveCallsAndPicksOneWinner() {
        var e = SystemAlertEvaluator()
        let hot = [sample(editor), sample(helper, 205.6)]
        for index in 1...11 { #expect(e.cpu(hot, at: Double(index * 10)) == nil) }
        #expect(e.cpu([sample(editor, 94.99)], at: 120) == nil)
        for index in 13...23 { #expect(e.cpu(hot + hot, at: Double(index * 10)) == nil) }
        #expect(e.cpu(hot, at: 240) == .stuckApp(helper, cpuPercent: 206))
        #expect(e.cpu(hot, at: 250) == .stuckApp(editor, cpuPercent: 95))
        // Samples keep arriving every 10 s (a gap over 30 s would restart the streaks); the cooldown holds until 2040.
        for t in stride(from: 260, through: 2030, by: 10) { #expect(e.cpu(hot, at: Double(t)) == nil) }
        #expect(e.cpu(hot, at: 2040) == .stuckApp(helper, cpuPercent: 206))
    }

    @Test func cpuExclusionsRestartAndUntouchedExpiry() {
        var e = SystemAlertEvaluator()
        e.policy.sustainedSamples = 1
        e.policy.repeatInterval = 10
        e.policy.ignoredBundleIDs = ["test.editor"]
        var front = editor
        front.isFrontmost = true
        #expect(e.cpu([sample(editor), sample(helper, front: true)], at: 0) == nil)
        e.policy.ignoredBundleIDs = []
        #expect(e.cpu([sample(front)], at: 1) == nil)
        #expect(e.cpu([sample(editor)], at: 2) == .stuckApp(editor, cpuPercent: 95))
        e.expiredUntouched(pid: editor.pid)
        #expect(e.cpu([sample(editor)], at: 12) == .stuckApp(editor, cpuPercent: 95))
        e.expiredUntouched(pid: editor.pid)
        #expect(e.cpu([], at: 20) == nil)
        #expect(e.cpu([sample(editor)], at: 22) == nil)
        var restarted = editor
        restarted.pid += 100
        #expect(e.cpu([sample(restarted)], at: 23) == .stuckApp(restarted, cpuPercent: 95))
        e.acknowledge(pid: restarted.pid)
        #expect(e.cpu([sample(restarted)], at: 100) == nil)
        #expect(e.cpu([sample(helper)], at: 101) == .stuckApp(helper, cpuPercent: 95))
        e.acknowledge(pid: helper.pid)
        var other = helper
        other.pid += 100
        #expect(e.cpu([sample(helper), sample(other)], at: 111) == .stuckApp(other, cpuPercent: 95))
    }

    @Test func bundleIdentityAndCooldownSurviveRelaunch() {
        var e = SystemAlertEvaluator()
        var restarted = editor
        restarted.pid = 99
        e.policy.sustainedSamples = 2
        e.policy.repeatInterval = 60
        #expect(e.cpu([sample(editor)], at: 0) == nil)
        #expect(e.cpu([sample(restarted)], at: 10) == .stuckApp(restarted, cpuPercent: 95))
        e.acknowledge(pid: restarted.pid)
        #expect(e.cpu([sample(editor)], at: 20) == nil)
        #expect(e.cpu([sample(editor)], at: 69) == nil)
        #expect(e.cpu([sample(editor)], at: 70) == .stuckApp(editor, cpuPercent: 95))
        #expect(e.cpu([sample(restarted)], at: 120) == nil)   // a 50 s gap restarted the streak
        #expect(e.cpu([sample(restarted)], at: 130) == .stuckApp(restarted, cpuPercent: 95))
    }

    @Test func gapBetweenSamplesRestartsStreak() {
        var e = SystemAlertEvaluator()
        e.policy.sustainedSamples = 3
        #expect(e.cpu([sample(editor)], at: 0) == nil)
        #expect(e.cpu([sample(editor)], at: 10) == nil)
        // Asleep for an hour: the next sample starts a new streak instead of completing the old one.
        #expect(e.cpu([sample(editor)], at: 3600) == nil)
        #expect(e.cpu([sample(editor)], at: 3610) == nil)
        #expect(e.cpu([sample(editor)], at: 3620) == .stuckApp(editor, cpuPercent: 95))
    }

    @Test func popupContractAndLegacySettings() throws {
        let events: [TransientEvent] = [.systemAlert(.thermal(.critical, topApp: nil)), .capsLock(on: false),
                                        .spaceSwitch(index: 11, count: 12, label: "Coding")]
        #expect(events.map(\.kind) == [.systemAlert, .capsLock, .spaceSwitch])
        #expect(events.map(\.kind.islandWidth) == [420, 224, 224])
        #expect(events.map(\.kind.extraHeight) == [46, 32, 32])
        #expect(events.map { TransientKind.duration(for: $0.kind) } == [8, 1.2, 1.2])
        #expect(events.map(\.kind.tier) == [3, 2, 2])
        #expect(events.map(\.kind.acceptsClicks) == [true, false, false])
        #expect(events.map(\.kind.hasInteractiveControls) == [true, false, false])
        let old = Data(#"{"clipboardLimit":44,"nowPlayingEnabled":false,"disabledPopups":["brightness"]}"#.utf8)
        var settings = try AppSettings.decode(old)
        #expect(settings.clipboardLimit == 44 && !settings.nowPlayingEnabled && !settings.shows(.brightness))
        #expect(settings.alertThermal && settings.alertMemory && settings.alertStuckApp && settings.hideNowPlayingDuringFocus)
        #expect(!settings.alertSpaceSwitch && settings.spaceLabels.isEmpty && settings.alertIgnoredApps.isEmpty)
        #expect(settings.shows(.capsLock))
        settings.setPopup(.capsLock, enabled: false)
        #expect(settings.disabledPopups == ["brightness", "capsLock"])
        settings.alertThermal = false
        settings.alertMemory = false
        settings.alertStuckApp = false
        settings.hideNowPlayingDuringFocus = false
        #expect(!settings.shows(.spaceSwitch))
        settings.setPopup(.spaceSwitch, enabled: true)
        #expect(settings.shows(.spaceSwitch) && settings.alertSpaceSwitch)
        settings.spaceLabels = ["ABC:11": "Coding"]
        settings.alertIgnoredApps = ["test.editor"]
        #expect(try AppSettings.decode(JSONEncoder().encode(settings)) == settings)
    }

    @Test(arguments: [false, true]) func queueOverflowHoverAndEscape(expanded: Bool) throws {
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        if expanded { _ = machine.send(.togglePinned) }
        let events = (1...5).map { TransientEvent.systemAlert(.stuckApp(editor, cpuPercent: $0 * 100)) }
        #expect(machine.send(.transient(events[0])).contains(.schedule(.transientExpire, after: 8)))
        #expect(machine.send(.transientHover(true)) == [.cancel(.transientExpire)])
        for event in events.dropFirst() { #expect(machine.send(.transient(event)).isEmpty) }
        #expect(machine.send(.timerFired(.transientExpire)).isEmpty)
        #expect(machine.currentTransient == events[0])
        #expect(machine.send(.transientHover(false)) == [.schedule(.transientExpire, after: 2)])
        #expect(machine.send(.transientHover(false)).isEmpty)
        for event in events.dropFirst(2) {
            #expect(machine.send(.timerFired(.transientExpire)) == [.schedule(.transientExpire, after: 8)])
            #expect(machine.currentTransient == event)
        }
        _ = machine.send(.transientHover(true))
        _ = machine.send(.escape)
        #expect(machine.currentTransient == nil)
        #expect(machine.presentation == (expanded ? .expanded(.pinned, .now) : .idle))
    }

    @Test func preemptedAlertReturnsFirstAndFullscreenDropsQueue() throws {
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        let first = TransientEvent.systemAlert(.thermal(.critical, topApp: nil))
        let second = TransientEvent.systemAlert(.memory(.critical, topApp: nil))
        _ = machine.send(.transient(first))
        _ = machine.send(.transient(second))
        _ = machine.send(.transient(.capsLock(on: false)))
        #expect(machine.currentTransient == first)
        _ = machine.send(.transient(.timerFinished(label: "Tea")))
        #expect(machine.currentTransient == .timerFinished(label: "Tea"))
        _ = machine.send(.timerFired(.transientExpire))
        #expect(machine.currentTransient == first)
        _ = machine.send(.escape)
        #expect(machine.currentTransient == second)
        _ = machine.send(.transient(first))
        _ = machine.send(.fullScreenChanged(true))
        _ = machine.send(.fullScreenChanged(false))
        _ = machine.send(.transient(.capsLock(on: true)))
        #expect(machine.send(.transientHover(true)).isEmpty)
        _ = machine.send(.timerFired(.transientExpire))
        #expect(machine.currentTransient == nil)
    }

    /// Codex review r1 #5: a settings change drops queued alerts; the visible one stays.
    @Test func settingsChangeDiscardsQueuedAlerts() throws {
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        let first = TransientEvent.systemAlert(.thermal(.critical, topApp: nil))
        _ = machine.send(.transient(first))
        _ = machine.send(.transient(.systemAlert(.memory(.critical, topApp: nil))))
        _ = machine.send(.discardQueuedSystemAlerts)
        #expect(machine.currentTransient == first)
        _ = machine.send(.escape)
        #expect(machine.currentTransient == nil)
    }

    /// Codex review r2 #3: dismissing a stuck-app alert also drops repeats for that process already queued.
    @Test func dismissingStuckAppDropsItsQueuedRepeat() throws {
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        let app = AlertApp(bundleID: "com.example.app", name: "App", pid: 42)
        let other = AlertApp(bundleID: "com.example.other", name: "Other", pid: 43)
        let visible = TransientEvent.systemAlert(.stuckApp(app, cpuPercent: 100))
        _ = machine.send(.transient(visible))
        _ = machine.send(.transient(.systemAlert(.stuckApp(app, cpuPercent: 120))))
        _ = machine.send(.transient(.systemAlert(.stuckApp(other, cpuPercent: 110))))
        _ = machine.send(.discardQueuedStuckAlerts(pid: 42))
        _ = machine.send(.escape)
        #expect(machine.currentTransient == .systemAlert(.stuckApp(other, cpuPercent: 110)))
    }

    /// Codex review r1 #4: while a same-tier pop-up is hovered, a capture start must wait (not be consumed and lost).
    @Test func hoveredScreenshotHoldsCaptureStart() throws {
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        _ = machine.send(.transient(.screenshotTaken(url: URL(fileURLWithPath: "/tmp/sample.png"))))
        #expect(machine.canPresentCaptureStart)
        _ = machine.send(.transientHover(true))
        #expect(!machine.canPresentCaptureStart)
        _ = machine.send(.transientHover(false))
        #expect(machine.canPresentCaptureStart)
    }

    @Test(arguments: [true, false]) func focusOnlySuppressesMusic(playing: Bool) {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        let track = LiveActivity.nowPlaying(.init(title: "Track", artist: "Band", isPlaying: playing))
        var center = ActivityCenter()
        center.update(track, now: now)
        #expect(center.primary(now: now) == track)
        #expect(center.primary(now: now.addingTimeInterval(29), suppressNowPlaying: true) == nil)
        #expect(center.ordered(now: now) == [track])
        let activities: [LiveActivity] = [
            .timer(.init(label: "Timer", endDate: now.addingTimeInterval(15), totalDuration: 15)),
            .upcomingEvent(.init(id: "meeting", title: "Meeting", start: now.addingTimeInterval(600),
                                 end: now.addingTimeInterval(1200), calendarColor: .init(r: 0, g: 1, b: 0))),
            .agent(.init(id: "agent", kind: .other, project: "p", state: .working, startedAt: now, updatedAt: now)),
            .external(.init(id: "external", title: "External", updated: now))
        ]
        for activity in activities {
            center.update(activity, now: now)
            #expect(center.primary(now: now, suppressNowPlaying: true) == activity)
            center.remove(activity.kind)
        }
    }
}
