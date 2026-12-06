import Testing
@testable import IslandCore

@Suite("Quiet automatic install")
struct QuietInstallRuleTests {
    private let rule = QuietInstallRule()
    private func moment(idle: Double = 300, open: Bool = false, playing: Bool = false, capture: Bool = false, drag: Bool = false) -> QuietInstallRule.Moment {
        .init(idleSeconds: idle, islandOpen: open, mediaPlaying: playing, captureActive: capture, dragging: drag)
    }

    @Test func installsOnceAway() { #expect(rule.allows(moment())) }
    @Test func waitsWhileThePersonIsActive() { #expect(!rule.allows(moment(idle: 30))) }
    @Test func thresholdIsTwoMinutes() { #expect(!rule.allows(moment(idle: 119.9))); #expect(rule.allows(moment(idle: 120))) }
    @Test func anOpenIslandDoesNotBlock() { #expect(rule.allows(moment(open: true))) }
    @Test func musicWaitsTenMinutes() {
        #expect(!rule.allows(moment(idle: 300, playing: true)))
        #expect(rule.allows(moment(idle: 600, playing: true)))
    }
    @Test func neverDuringCallsOrDrags() {
        #expect(!rule.allows(moment(idle: 3600, capture: true)))
        #expect(!rule.allows(moment(idle: 3600, drag: true)))
    }
    @Test func rejectsNonsenseIdleReadings() { #expect(!rule.allows(moment(idle: .nan))); #expect(!rule.allows(moment(idle: .infinity))) }
}
