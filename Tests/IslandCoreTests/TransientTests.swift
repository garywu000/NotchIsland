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

@Test func t5ClickInLowerBandOpensLastTabAndCancelsExpiry() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    m.lastTab = .menuBar
    _ = m.send(.transient(done))
    #expect(m.send(.click(outside)).isEmpty)
    #expect(m.presentation == .transient(.timerFinished))
    #expect(m.send(.click(CGPoint(x: 756, y: 930))) == [.cancel(.transientExpire), .haptic(.levelChange)])
    #expect(m.currentTransient == nil)
    #expect(m.send(.timerFired(.transientExpire)).isEmpty)
    #expect(m.presentation == .expanded(.pinned, .menuBar))
}

@Test func t6FullScreenAllowsPopupsAndPointerMovementCannotStartDwellOrDismiss() throws {
    var m = IslandStateMachine(geometry: try milestoneGeometry())
    _ = m.send(.activityChanged(isLive: true))
    _ = m.send(.fullScreenChanged(true))
    _ = m.send(.transient(volume))
    for fullScreen in [true, false, true] {
        #expect(m.send(.fullScreenChanged(fullScreen)).isEmpty)
        #expect(m.send(.pointerMoved(inside, time: 1, buttonsDown: false)).isEmpty)
        #expect(m.send(.pointerMoved(outside, time: 2, buttonsDown: true)).isEmpty)
        #expect(m.presentation == .transient(.volume))
    }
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
