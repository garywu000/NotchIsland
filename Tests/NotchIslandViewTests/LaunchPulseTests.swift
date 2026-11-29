import Testing
@testable import NotchIslandApp

@Test @MainActor func cancellingLaunchBeforeArrivalCannotAnimateADetachedPanel() async {
    var transitions: [Bool] = []
    let task = IslandController.launchPulseTask { transitions.append($0) }
    task.cancel()
    await task.value
    #expect(transitions.isEmpty)
}
