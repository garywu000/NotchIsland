import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

private let inside = CGPoint(x: 756, y: 965)
private let outside = CGPoint(x: 300, y: 500)
private let volume = TransientEvent.volume(level: 0.5, muted: false)
private let done = TransientEvent.timerFinished(label: "Focus")

@Test func t1PopupCancelsDwellBeforeAndAfterAnticipation() throws {
    for anticipating in [false, true] {
        var m = IslandStateMachine(geometry: try milestoneGeometry())
        _ = m.send(.activityChanged(isLive: true))
        _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
        if anticipating { _ = m.send(.timerFired(.anticipation)) }
        var expected: [IslandEffect] = anticipating ? [] : [.cancel(.anticipation)]
        expected += [.cancel(.dwellOpen), .schedule(.transientExpire, after: 1.5)]
        #expect(m.send(.transient(volume)) == expected)
        #expect(m.send(.timerFired(.anticipation)).isEmpty)
        #expect(m.send(.timerFired(.dwellOpen)).isEmpty)
        #expect(m.presentation == .transient(.volume))
        #expect(m.currentTransient == volume)
    }
}

@Test func t1PopupInterruptsFastPointerSettle() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    _ = m.send(.pointerMoved(outside, time: 0, buttonsDown: false))
    _ = m.send(.pointerMoved(inside, time: 0.01, buttonsDown: false))
    #expect(m.send(.transient(volume)) == [.cancel(.settle), .schedule(.transientExpire, after: 1.5)])
    #expect(m.send(.timerFired(.settle)).isEmpty)
}

@Test func t2PopupReplacementUsesLatestPayloadAndDuration() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
// (Claude, integration: updated for contract amendment A3 — widths per kind, priority tiers.)
    let sequence: [(TransientEvent, TimeInterval)] = [   // ordered by non-decreasing tier
        (.charging(isCharging: true, percent: 72), 2.5),
        (.bluetoothConnected(name: "Headset", symbol: "headphones", batteryPercent: nil), 3),
        (volume, 1.5), (.volume(level: 0, muted: true), 1.5), (.brightness(level: 1), 1.5),
        (.inputSource(name: "English", shortName: "EN"), 1.2), (.lowBattery(percent: 10), 4), (done, 6)
    ]
    for (event, duration) in sequence {
        #expect(m.send(.transient(event)) == [.schedule(.transientExpire, after: duration)])
        #expect(m.presentation == .transient(event.kind))
        #expect(m.currentTransient == event)
    }
}

@Test func t3ExpandedBannerReplacesAndExpiresWithoutChangingCard() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    _ = m.send(.click(inside))
    _ = m.send(.selectTab(.shelf))
    let expanded = m.currentSpec
// (Claude, integration: updated for contract amendment A3 — widths per kind, priority tiers.)
    #expect(m.send(.transient(volume)) == [.schedule(.transientExpire, after: 1.5)])
    #expect(m.send(.transient(done)) == [.schedule(.transientExpire, after: 6)])
    #expect(m.currentTransient == done)
    #expect(m.currentSpec == expanded)
    #expect(m.send(.timerFired(.transientExpire)).isEmpty)
    #expect(m.currentTransient == nil)
    #expect(m.presentation == .expanded(.pinned, .shelf))
}

// (Claude, integration: amendment A5 — clicking Timer Done dismisses it; other pop-ups are click-through in the app.)
@Test func t5ClickOnTimerDoneDismissesIt() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    m.lastTab = .menuBar
    _ = m.send(.transient(done))
    #expect(m.send(.click(outside)).isEmpty)
    #expect(m.presentation == .transient(.timerFinished))
    #expect(m.send(.click(CGPoint(x: 756, y: 930))) == [.cancel(.transientExpire)])
    #expect(m.currentTransient == nil)
    #expect(m.presentation == .idle)
}

@Test func fullScreenDiscardsNewAndPendingPopups() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    _ = m.send(.activityChanged(isLive: true))
    _ = m.send(.transient(volume))
    #expect(m.send(.fullScreenChanged(true)) == [.cancel(.transientExpire)])
    #expect(m.send(.transient(volume)).isEmpty)
    #expect(m.currentTransient == nil)
    #expect(m.send(.timerFired(.transientExpire)).isEmpty)
    #expect(m.presentation == .idle)
    _ = m.send(.fullScreenChanged(false))
    #expect(m.presentation == .compact)
}

@Test func t6HoverExitGraceSurvivesBannerAndCloseClearsIt() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    _ = m.send(.timerFired(.dwellOpen))
    #expect(m.send(.pointerMoved(outside, time: 1, buttonsDown: true)) == [.schedule(.exitGrace, after: 0.240)])
    #expect(m.send(.transient(done)) == [.schedule(.transientExpire, after: 6)])
    #expect(m.presentation == .expanded(.hover, .now))
    #expect(m.send(.timerFired(.exitGrace)) == [.cancel(.transientExpire)])
    #expect(m.presentation == .idle)
    #expect(m.currentTransient == nil)
    #expect(m.send(.timerFired(.transientExpire)).isEmpty)
}

@Test func t4AndT7ExpiryUsesLatestActivityAndIgnoresStaleFire() throws {
    for live in [false, true] {
        var m = IslandStateMachine(geometry: try milestoneGeometry())
        _ = m.send(.activityChanged(isLive: !live))
        _ = m.send(.transient(volume))
        #expect(m.send(.activityChanged(isLive: live)).isEmpty)
        #expect(m.hasLiveActivity == live)
        #expect(m.presentation == .transient(.volume))
        #expect(m.currentTransient == volume)
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.currentTransient == nil)
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == (live ? .compact : .idle))
    }
}

@Test func popupShapeIsCenteredOverTheNotchRegardlessOfCompactStyle() throws {
    let geometry = try milestoneGeometry()
    for style: CompactStyle in [.chin, .wings(leading: 67.5, trailing: 0)] {
// (Claude, integration: updated for contract amendment A3 — widths per kind, priority tiers.)
        let spec = IslandLayout.spec(for: .transient(.volume), geometry: geometry, compactStyle: style)
        #expect(spec.frame == CGRect(x: 644, y: 918, width: 224, height: 64))
        #expect(spec.bottomRadius == 22)
        #expect(spec.earRadius == 8)
    }
}

// Integration (design review #3/#4): widths per kind and priority tiers.
@Test func transientWidthsFollowKind() {
    let g = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                          leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                          rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), safeAreaTop: 32)!
    let v = IslandLayout.spec(for: .transient(.volume), geometry: g, compactStyle: .chin)
    let c = IslandLayout.spec(for: .transient(.charging), geometry: g, compactStyle: .chin)
    #expect(v.frame.width == 224 && v.frame.midX == 756 && v.frame.height == 64)
    #expect(c.frame.width == 272)
}

@Test func lowerTierTransientDoesNotInterruptHigherTier() {
    let g = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                          leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                          rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), safeAreaTop: 32)!
    var m = IslandStateMachine(geometry: g)
    _ = m.send(.transient(.lowBattery(percent: 10)))
    #expect(m.send(.transient(.charging(isCharging: false, percent: 10))).isEmpty)
    #expect(m.currentTransient == .lowBattery(percent: 10))
    _ = m.send(.transient(.timerFinished(label: "")))           // same tier replaces
    #expect(m.presentation == .transient(.timerFinished))
}

@Test func bluetoothConnectionDuringPlaybackReturnsToCompact() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    _ = m.send(.activityChanged(isLive: true))
    let event = TransientEvent.bluetoothConnected(name: "AirPods", symbol: "airpods", batteryPercent: nil)
    #expect(m.send(.transient(event)) == [.schedule(.transientExpire, after: 3)])
    #expect(m.presentation == .transient(.bluetooth))
    #expect(m.send(.bluetoothBatteryUpdated(name: "AirPods", symbol: "airpods", percent: 67)).isEmpty)
    #expect(m.currentTransient == .bluetoothConnected(name: "AirPods", symbol: "airpods", batteryPercent: 67))
    _ = m.send(.activityChanged(isLive: true))
    #expect(m.presentation == .transient(.bluetooth))
    #expect(m.send(.timerFired(.transientExpire)).isEmpty)
    #expect(m.presentation == .compact)
    #expect(m.send(.bluetoothBatteryUpdated(name: "AirPods", symbol: "airpods", percent: 68)).isEmpty)
    #expect(m.currentTransient == nil)
}

@Test func bluetoothConnectionWaitsForVolumeHUDAndKeepsUpdatedBattery() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    _ = m.send(.activityChanged(isLive: true))
    _ = m.send(.transient(volume))
    let event = TransientEvent.bluetoothConnected(name: "AirPods", symbol: "airpods", batteryPercent: nil)
    #expect(m.send(.transient(event)).isEmpty)
    #expect(m.presentation == .transient(.volume))
    _ = m.send(.bluetoothBatteryUpdated(name: "Other", symbol: "headphones", percent: 95))
    _ = m.send(.bluetoothBatteryUpdated(name: "AirPods", symbol: "airpods", percent: 42))
    #expect(m.send(.timerFired(.transientExpire)) == [.schedule(.transientExpire, after: 3)])
    #expect(m.presentation == .transient(.bluetooth))
    #expect(m.currentTransient == .bluetoothConnected(name: "AirPods", symbol: "airpods", batteryPercent: 42))
    _ = m.send(.timerFired(.transientExpire))
    #expect(m.presentation == .compact)
}

@Test func bluetoothConnectionInterruptedByVolumeResumesDuringPlayback() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    _ = m.send(.activityChanged(isLive: true))
    let event = TransientEvent.bluetoothConnected(name: "AirPods", symbol: "airpods", batteryPercent: 57)
    _ = m.send(.transient(event))
    _ = m.send(.transient(volume))
    #expect(m.presentation == .transient(.volume))
    #expect(m.send(.timerFired(.transientExpire)) == [.schedule(.transientExpire, after: 3)])
    #expect(m.currentTransient == event)
    _ = m.send(.timerFired(.transientExpire))
    #expect(m.presentation == .compact)
}

@Test func captureWaitsForAnEligibleSurface() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    _ = m.send(.fullScreenChanged(true))
    #expect(!m.canPresentCaptureStart)
    _ = m.send(.fullScreenChanged(false))
    _ = m.send(.fileDragApproached)
    #expect(!m.canPresentCaptureStart)
    _ = m.send(.fileDragExited)
    _ = m.send(.transient(done))
    #expect(!m.canPresentCaptureStart)
    _ = m.send(.timerFired(.transientExpire))
    #expect(m.canPresentCaptureStart)
    _ = m.send(.transient(.captureStarted(PrivacyUsage(cameraOn: true))))
    #expect(!m.canPresentCaptureStart)
    _ = m.send(.timerFired(.transientExpire))
    #expect(m.canPresentCaptureStart)
    _ = m.send(.preferencesChanged(.init(), disabledPopups: ["privacy"]))
    #expect(!m.canPresentCaptureStart)
}
