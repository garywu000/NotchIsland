import Foundation
import Testing
@testable import NotchIslandApp

@Test @MainActor func islandTimerAndShortcutActionsShareTheCountdown() async throws {
    let hub = ActivityHub()
    IslandIntents.hub = hub
    defer {
        IslandIntents.hub = nil
        hub.cancelTimer()
    }
    hub.startTimer(60, label: "Sample")
    #expect(hub.currentTimer?.totalDuration == 60)
    _ = try await PauseIslandTimer().perform()
    #expect(hub.currentTimer?.isPaused == true)
    _ = try await ResumeIslandTimer().perform()
    #expect(hub.currentTimer?.isPaused == false)
    _ = try await CancelIslandTimer().perform()
    #expect(hub.currentTimer == nil)

    var start = StartIslandTimer()
    start.preset = .five
    _ = try await start.perform()
    #expect(hub.currentTimer?.totalDuration == 300)
}

@Test @MainActor func invalidTimerLengthsLeaveTheExistingCountdownAlone() throws {
    let hub = ActivityHub()
    hub.startTimer(60, label: "Sample")
    defer { hub.cancelTimer() }
    let before = try #require(hub.currentTimer)
    for duration in [0, -1, .nan, .infinity, 86_401] {
        hub.startTimer(duration)
        #expect(hub.currentTimer == before)
    }
}
