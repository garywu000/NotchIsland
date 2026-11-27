import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance Interaction State Machine")
struct AcceptanceInteractionTests {
    private static let refGeometry = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
        rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
        safeAreaTop: 32
    )!

    // Reference coordinates on 14" MacBook Pro:
    // - Idle frame: (663.5, 950, 185, 32) -> center (756, 966)
    // - Compact default wings (67.5, 67.5): (596, 950, 320, 32)
    // - Compact chin: (663.5, 928, 185, 54)
    // - Anticipation over idle: (655.5, 943, 201, 39)
    // - Expanded: (516, 812, 480, 170)
    // - Expanded + 22pt exitMargin: (494, 790, 524, 214)
    private static let insideNotch = CGPoint(x: 756, y: 966)
    private static let insideLeadingWing = CGPoint(x: 610, y: 966)     // inside compact wings, outside idle
    private static let insideChinOnly = CGPoint(x: 756, y: 935)        // inside chin, outside idle & wings
    private static let insideAnticipationOnly = CGPoint(x: 756, y: 945) // outside idle (950), inside anticipation (943)
    private static let outsideAll = CGPoint(x: 200, y: 500)
    private static let insideExpanded = CGPoint(x: 756, y: 880)
    private static let inExitMarginBand = CGPoint(x: 500, y: 850)      // outside expanded (516), inside margin (494)
    private static let inExitMarginBelow = CGPoint(x: 756, y: 795)     // outside expanded (812), inside margin (790)
    private static let outsideExitMarginLeft = CGPoint(x: 490, y: 850) // outside margin (494)
    private static let outsideExitMarginBelow = CGPoint(x: 756, y: 785) // outside margin (790)

    private func makeMachine(config: InteractionConfig = .init()) -> IslandStateMachine {
        IslandStateMachine(geometry: Self.refGeometry, config: config)
    }

    private func scheduledTimers(_ effects: [IslandEffect]) -> [TimerID: TimeInterval] {
        var map: [TimerID: TimeInterval] = [:]
        for e in effects {
            if case .schedule(let id, let after) = e {
                map[id] = after
            }
        }
        return map
    }

    private func cancelledTimers(_ effects: [IslandEffect]) -> Set<TimerID> {
        var set: Set<TimerID> = []
        for e in effects {
            if case .cancel(let id) = e {
                set.insert(id)
            }
        }
        return set
    }

    private func haptics(_ effects: [IslandEffect]) -> [HapticKind] {
        effects.compactMap {
            if case .haptic(let kind) = $0 { return kind }
            return nil
        }
    }

    private func expectApprox(
        _ actual: Double,
        _ expected: Double,
        tolerance: Double = 0.001,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(abs(actual - expected) <= tolerance, sourceLocation: sourceLocation)
    }

    private func expectApproxCGFloat(
        _ actual: CGFloat,
        _ expected: CGFloat,
        tolerance: CGFloat = 0.001,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(abs(actual - expected) <= tolerance, sourceLocation: sourceLocation)
    }

    private func expectedRubberBand(_ x: CGFloat, maxStretch: CGFloat = 24) -> CGFloat {
        maxStretch * (1 - 1 / (x * 0.55 / maxStretch + 1))
    }

    /// Drives the machine into `.expanded(.hover, tab)` via normal dwell flow.
    private func hoverOpen(_ m: inout IslandStateMachine) {
        _ = m.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = m.send(.timerFired(.anticipation))
        _ = m.send(.timerFired(.dwellOpen))
    }

    // MARK: - Section 1 & Initial State

    @Test func acceptanceConfigDefaultsAndInitialState() {
        let cfg = InteractionConfig()
        expectApprox(cfg.hoverOpenDwell, 0.300)
        expectApprox(cfg.anticipationDelay, 0.100)
        expectApprox(cfg.settleSpeed, 180)
        expectApprox(cfg.settleCheckDelay, 0.050)
        expectApproxCGFloat(cfg.exitMargin, 22)
        expectApprox(cfg.exitGrace, 0.240)
        expectApproxCGFloat(cfg.swipeCommitDistance, 40)
        expectApproxCGFloat(cfg.swipeMaxStretch, 24)
        expectApproxCGFloat(cfg.tabSwipeDistance, 40)
        expectApproxCGFloat(cfg.axisLockDistance, 8)
        expectApproxCGFloat(cfg.axisLockRatio, 1.5)

        let m = makeMachine()
        #expect(m.presentation == .idle)
        expectApproxCGFloat(m.stretch, 0)
        #expect(m.hasLiveActivity == false)
        #expect(m.isFullScreen == false)
        #expect(m.compactStyle == .wings(leading: 67.5, trailing: 67.5))
        #expect(m.lastTab == .now)
        #expect(m.currentSpec == IslandLayout.spec(
            for: .idle,
            geometry: Self.refGeometry,
            compactStyle: .wings(leading: 67.5, trailing: 67.5),
            stretch: 0
        ))
    }

    // MARK: - R1: Dwell start

    @Test func acceptanceR1FirstSampleInsideStartsDwellAndFurtherMovesEmitNothing() throws {
        var m = makeMachine()

        // First sample ever counts as speed 0 <= settleSpeed
        let e1 = m.send(.pointerMoved(Self.insideNotch, time: 10.0, buttonsDown: false))
        #expect(m.presentation == .idle)
        let sched = scheduledTimers(e1)
        #expect(sched.count == 2)
        #expect(e1.count == 2)
        expectApprox(try #require(sched[.anticipation]), 0.100)
        expectApprox(try #require(sched[.dwellOpen]), 0.300)

        // Further slow move inside emits nothing
        let e2 = m.send(.pointerMoved(CGPoint(x: 760, y: 966), time: 10.05, buttonsDown: false))
        #expect(e2.isEmpty)
        #expect(m.presentation == .idle)

        // Further fast move inside while dwell is pending also emits nothing
        let e3 = m.send(.pointerMoved(CGPoint(x: 820, y: 966), time: 10.06, buttonsDown: false))
        #expect(e3.isEmpty)
        #expect(m.presentation == .idle)
    }

    @Test func acceptanceR1ExactSettleSpeedBoundaryStartsDwell() throws {
        var m = makeMachine()
        // Outside just below idle notch (y = 948)
        let e0 = m.send(.pointerMoved(CGPoint(x: 756, y: 948), time: 1.0, buttonsDown: false))
        #expect(e0.isEmpty)

        // Move 18 pt in 0.1 s = exactly 180 pt/s == settleSpeed -> starts dwell, NOT settle
        let e1 = m.send(.pointerMoved(CGPoint(x: 756, y: 966), time: 1.1, buttonsDown: false))
        let sched = scheduledTimers(e1)
        #expect(sched[.settle] == nil)
        expectApprox(try #require(sched[.anticipation]), 0.100)
        expectApprox(try #require(sched[.dwellOpen]), 0.300)
    }

    @Test func acceptanceR1CompactWingsHitAreaAndCustomConfigDelays() throws {
        var cfg = InteractionConfig()
        cfg.anticipationDelay = 0.050
        cfg.hoverOpenDwell = 0.250
        var m = makeMachine(config: cfg)

        // In idle, wing point is outside -> nothing
        #expect(m.send(.pointerMoved(Self.insideLeadingWing, time: 1.0, buttonsDown: false)).isEmpty)

        // Turn on live activity -> .compact with wings; same point is now inside
        _ = m.send(.activityChanged(isLive: true))
        #expect(m.presentation == .compact)

        let e = m.send(.pointerMoved(Self.insideLeadingWing, time: 1.5, buttonsDown: false))
        let sched = scheduledTimers(e)
        expectApprox(try #require(sched[.anticipation]), 0.050)
        expectApprox(try #require(sched[.dwellOpen]), 0.250)
        #expect(m.presentation == .compact)
    }

    // MARK: - R2: Fast entry, then stop

    @Test func acceptanceR2FastEntrySchedulesAndReschedulesSettleThenTimerStartsDwell() throws {
        var m = makeMachine()
        #expect(m.send(.pointerMoved(CGPoint(x: 500, y: 966), time: 1.0, buttonsDown: false)).isEmpty)

        // 256 pt in 0.1 s = 2560 pt/s > 180 -> schedule .settle
        let e1 = m.send(.pointerMoved(Self.insideNotch, time: 1.1, buttonsDown: false))
        #expect(e1.count == 1)
        expectApprox(try #require(scheduledTimers(e1)[.settle]), 0.050)
        #expect(m.presentation == .idle)

        // Another fast move inside (20 pt in 0.02 s = 1000 pt/s) -> reschedules .settle
        let e2 = m.send(.pointerMoved(CGPoint(x: 776, y: 966), time: 1.12, buttonsDown: false))
        #expect(e2.count == 1)
        expectApprox(try #require(scheduledTimers(e2)[.settle]), 0.050)

        // .settle fires -> starts dwell (R1)
        let e3 = m.send(.timerFired(.settle))
        let sched = scheduledTimers(e3)
        #expect(sched.count == 2)
        expectApprox(try #require(sched[.anticipation]), 0.100)
        expectApprox(try #require(sched[.dwellOpen]), 0.300)
        #expect(m.presentation == .idle)
    }

    @Test func acceptanceR2SlowSampleAfterFastEntryCancelsSettleAndStartsDwell() throws {
        var m = makeMachine()
        _ = m.send(.pointerMoved(CGPoint(x: 756, y: 947), time: 1.0, buttonsDown: false))

        // 19 pt in 0.1 s = 190 pt/s > 180 -> fast
        let eFast = m.send(.pointerMoved(CGPoint(x: 756, y: 966), time: 1.1, buttonsDown: false))
        expectApprox(try #require(scheduledTimers(eFast)[.settle]), 0.050)

        // 2 pt in 0.03 s = 66.7 pt/s <= 180 -> cancels .settle and schedules dwell
        let eSlow = m.send(.pointerMoved(CGPoint(x: 758, y: 966), time: 1.13, buttonsDown: false))
        #expect(cancelledTimers(eSlow) == [.settle])
        let sched = scheduledTimers(eSlow)
        expectApprox(try #require(sched[.anticipation]), 0.100)
        expectApprox(try #require(sched[.dwellOpen]), 0.300)
    }

    // MARK: - R3: Anticipation

    @Test func acceptanceR3AnticipationFlagAndGrownHitArea() {
        var m = makeMachine()

        // From idle
        _ = m.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        let eAnt = m.send(.timerFired(.anticipation))
        #expect(eAnt.isEmpty)
        #expect(m.presentation == .anticipation(compactUnderneath: false))

        // Pointer moves into grown anticipation skirt (y = 945, outside idle 950, inside anticipation 943) -> stays!
        let eSkirt = m.send(.pointerMoved(Self.insideAnticipationOnly, time: 1.2, buttonsDown: false))
        #expect(eSkirt.isEmpty)
        #expect(m.presentation == .anticipation(compactUnderneath: false))

        // Pointer moves just outside anticipation skirt (y = 940 < 943) -> cancels dwellOpen, returns to idle
        let eOut = m.send(.pointerMoved(CGPoint(x: 756, y: 940), time: 1.25, buttonsDown: false))
        #expect(cancelledTimers(eOut) == [.dwellOpen])
        #expect(m.presentation == .idle)

        // From compact
        _ = m.send(.activityChanged(isLive: true))
        _ = m.send(.pointerMoved(Self.insideNotch, time: 2.0, buttonsDown: false))
        _ = m.send(.timerFired(.anticipation))
        #expect(m.presentation == .anticipation(compactUnderneath: true))
    }

    // MARK: - R4: Hover open

    @Test func acceptanceR4DwellOpenOpensHoverOnLastTab() {
        var m = makeMachine()
        m.lastTab = .shelf

        _ = m.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = m.send(.timerFired(.anticipation))
        let eOpen = m.send(.timerFired(.dwellOpen))
        #expect(eOpen.isEmpty)
        #expect(m.presentation == .expanded(.hover, .shelf))
    }

    // MARK: - R5: Early leave / drag

    @Test func acceptanceR5EarlyLeaveCancelsActiveTimersAndReturnsToRest() {
        // Leave before anticipation fires -> cancels both anticipation & dwellOpen
        var m1 = makeMachine()
        _ = m1.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        let e1 = m1.send(.pointerMoved(Self.outsideAll, time: 1.05, buttonsDown: false))
        #expect(cancelledTimers(e1) == [.anticipation, .dwellOpen])
        #expect(e1.count == 2)
        #expect(m1.presentation == .idle)

        // Leave during settle -> cancels only settle
        var m2 = makeMachine()
        _ = m2.send(.pointerMoved(Self.outsideAll, time: 1.0, buttonsDown: false))
        _ = m2.send(.pointerMoved(Self.insideNotch, time: 1.05, buttonsDown: false))
        let e2 = m2.send(.pointerMoved(Self.outsideAll, time: 1.06, buttonsDown: false))
        #expect(cancelledTimers(e2) == [.settle])
        #expect(e2.count == 1)
        #expect(m2.presentation == .idle)

        // Leave during anticipation with live activity -> cancels dwellOpen, returns to .compact
        var m3 = makeMachine()
        _ = m3.send(.activityChanged(isLive: true))
        _ = m3.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = m3.send(.timerFired(.anticipation))
        let e3 = m3.send(.pointerMoved(Self.outsideAll, time: 1.15, buttonsDown: false))
        #expect(cancelledTimers(e3) == [.dwellOpen])
        #expect(e3.count == 1)
        #expect(m3.presentation == .compact)
    }

    @Test func acceptanceR5ButtonsDownNeverSchedulesAndCancelsPendingDwellOrSettle() throws {
        var m = makeMachine()

        // Dragging into notch schedules nothing
        let eDragIn = m.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: true))
        #expect(eDragIn.isEmpty)
        #expect(m.presentation == .idle)

        // Release button slowly inside -> dwell starts
        let eStart = m.send(.pointerMoved(CGPoint(x: 757, y: 966), time: 1.1, buttonsDown: false))
        #expect(scheduledTimers(eStart).count == 2)

        // Press mouse button while anticipating -> cancels dwellOpen, back to rest
        _ = m.send(.timerFired(.anticipation))
        #expect(m.presentation == .anticipation(compactUnderneath: false))
        let eDown = m.send(.pointerMoved(CGPoint(x: 758, y: 966), time: 1.25, buttonsDown: true))
        #expect(cancelledTimers(eDown) == [.dwellOpen])
        #expect(m.presentation == .idle)

        // Press mouse button while settle pending -> cancels settle
        _ = m.send(.pointerMoved(Self.outsideAll, time: 2.0, buttonsDown: false))
        let eFast = m.send(.pointerMoved(Self.insideNotch, time: 2.05, buttonsDown: false))
        expectApprox(try #require(scheduledTimers(eFast)[.settle]), 0.050)
        let eDownSettle = m.send(.pointerMoved(Self.insideNotch, time: 2.06, buttonsDown: true))
        #expect(cancelledTimers(eDownSettle) == [.settle])
    }

    // MARK: - R6: Hover close

    @Test func acceptanceR6HoverCloseHysteresisMarginReentryAndGraceExpiry() throws {
        var m = makeMachine()
        _ = m.send(.activityChanged(isLive: true))
        hoverOpen(&m)
        #expect(m.presentation == .expanded(.hover, .now))

        // Inside exitMargin band (outside expanded frame, inside +22pt margin) -> no exitGrace
        #expect(m.send(.pointerMoved(Self.inExitMarginBand, time: 2.0, buttonsDown: false)).isEmpty)
        #expect(m.send(.pointerMoved(Self.inExitMarginBelow, time: 2.1, buttonsDown: false)).isEmpty)
        #expect(m.presentation == .expanded(.hover, .now))

        // Move outside exitMargin -> schedules exitGrace once
        let eOut1 = m.send(.pointerMoved(Self.outsideExitMarginLeft, time: 2.2, buttonsDown: false))
        #expect(eOut1.count == 1)
        expectApprox(try #require(scheduledTimers(eOut1)[.exitGrace]), 0.240)

        // Another move outside exitMargin -> does NOT reschedule
        let eOut2 = m.send(.pointerMoved(Self.outsideExitMarginBelow, time: 2.3, buttonsDown: false))
        #expect(eOut2.isEmpty)

        // Move back into margin band -> cancels exitGrace
        let eBack = m.send(.pointerMoved(Self.inExitMarginBand, time: 2.35, buttonsDown: false))
        #expect(eBack == [.cancel(.exitGrace)])
        #expect(m.presentation == .expanded(.hover, .now))

        // Stale exitGrace after cancellation is ignored
        #expect(m.send(.timerFired(.exitGrace)).isEmpty)
        #expect(m.presentation == .expanded(.hover, .now))

        // Move outside again and let exitGrace fire -> closes to rest (.compact since activity is live)
        let eOut3 = m.send(.pointerMoved(Self.outsideExitMarginBelow, time: 2.5, buttonsDown: false))
        expectApprox(try #require(scheduledTimers(eOut3)[.exitGrace]), 0.240)
        let eClose = m.send(.timerFired(.exitGrace))
        #expect(eClose.isEmpty)
        #expect(m.presentation == .compact)
    }

    // MARK: - R7: Click open

    @Test func acceptanceR7ClickInsideOpensPinnedWithHapticAndCancelsTimers() {
        // From idle (no pending timers)
        var m1 = makeMachine()
        m1.lastTab = .menuBar
        let e1 = m1.send(.click(Self.insideNotch))
        #expect(m1.presentation == .expanded(.pinned, .menuBar))
        #expect(e1 == [.haptic(.levelChange)])

        // From compact wing
        var m2 = makeMachine()
        _ = m2.send(.activityChanged(isLive: true))
        let e2 = m2.send(.click(Self.insideLeadingWing))
        #expect(m2.presentation == .expanded(.pinned, .now))
        #expect(e2 == [.haptic(.levelChange)])

        // During pending dwell (both anticipation and dwellOpen active)
        var m3 = makeMachine()
        _ = m3.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        let e3 = m3.send(.click(Self.insideNotch))
        #expect(m3.presentation == .expanded(.pinned, .now))
        #expect(haptics(e3) == [.levelChange])
        #expect(cancelledTimers(e3) == [.anticipation, .dwellOpen])

        // During anticipation, clicking in the grown skirt area
        var m4 = makeMachine()
        _ = m4.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = m4.send(.timerFired(.anticipation))
        let e4 = m4.send(.click(Self.insideAnticipationOnly))
        #expect(m4.presentation == .expanded(.pinned, .now))
        #expect(haptics(e4) == [.levelChange])
        #expect(cancelledTimers(e4) == [.dwellOpen])

        // During pending settle
        var m5 = makeMachine()
        _ = m5.send(.pointerMoved(Self.outsideAll, time: 1.0, buttonsDown: false))
        _ = m5.send(.pointerMoved(Self.insideNotch, time: 1.05, buttonsDown: false))
        let e5 = m5.send(.click(Self.insideNotch))
        #expect(m5.presentation == .expanded(.pinned, .now))
        #expect(haptics(e5) == [.levelChange])
        #expect(cancelledTimers(e5) == [.settle])
    }

    // MARK: - R8: Upgrade

    @Test func acceptanceR8BackgroundTappedUpgradesHoverToPinnedCancellingExitGraceWithoutHaptic() {
        var m = makeMachine()
        hoverOpen(&m)

        // selectTab in hover keeps hover mode
        let eTab = m.send(.selectTab(.menuBar))
        #expect(eTab.isEmpty)
        #expect(m.presentation == .expanded(.hover, .menuBar))
        #expect(m.lastTab == .menuBar)

        // Start exitGrace, then backgroundTapped -> upgrades to pinned, cancels exitGrace, NO haptic
        _ = m.send(.pointerMoved(Self.outsideExitMarginBelow, time: 2.0, buttonsDown: false))
        let eUp = m.send(.backgroundTapped)
        #expect(m.presentation == .expanded(.pinned, .menuBar))
        #expect(eUp == [.cancel(.exitGrace)])
        #expect(haptics(eUp).isEmpty)

        // backgroundTapped while already pinned -> nothing
        let ePin = m.send(.backgroundTapped)
        #expect(ePin.isEmpty)
        #expect(m.presentation == .expanded(.pinned, .menuBar))
    }

    @Test func acceptanceR8BackgroundTappedWhenNoExitGraceAndInRestStates() {
        var m = makeMachine()

        // No-op in idle and compact
        #expect(m.send(.backgroundTapped).isEmpty)
        #expect(m.presentation == .idle)

        _ = m.send(.activityChanged(isLive: true))
        #expect(m.send(.backgroundTapped).isEmpty)
        #expect(m.presentation == .compact)

        // In hover with no exitGrace pending -> upgrades without haptic or spurious cancel
        hoverOpen(&m)
        let eUp = m.send(.backgroundTapped)
        #expect(m.presentation == .expanded(.pinned, .now))
        #expect(eUp.isEmpty)
    }

    // MARK: - R9: Pinned stays

    @Test func acceptanceR9PinnedIgnoresAllPointerMoves() {
        var m = makeMachine()
        _ = m.send(.click(Self.insideNotch))
        #expect(m.presentation == .expanded(.pinned, .now))

        let points = [Self.insideExpanded, Self.inExitMarginBand, Self.outsideExitMarginLeft, Self.outsideAll, .zero]
        var t: TimeInterval = 1.0
        for pt in points {
            #expect(m.send(.pointerMoved(pt, time: t, buttonsDown: false)).isEmpty)
            t += 0.01
            #expect(m.send(.pointerMoved(pt, time: t, buttonsDown: true)).isEmpty)
            t += 0.05
            #expect(m.presentation == .expanded(.pinned, .now))
        }
    }

    // MARK: - R10: Close

    @Test func acceptanceR10CloseTriggersAndRestClickOutsideNoOp() {
        // Click outside in idle and compact -> no-op
        var m = makeMachine()
        #expect(m.send(.click(Self.outsideAll)).isEmpty)
        #expect(m.send(.click(Self.insideLeadingWing)).isEmpty) // outside idle!
        #expect(m.send(.collapseTapped).isEmpty)
        #expect(m.send(.escape).isEmpty)
        #expect(m.presentation == .idle)

        _ = m.send(.activityChanged(isLive: true))
        #expect(m.send(.click(Self.outsideAll)).isEmpty)
        #expect(m.send(.collapseTapped).isEmpty)
        #expect(m.send(.escape).isEmpty)
        #expect(m.presentation == .compact)

        // Click closes pinned
        _ = m.send(.click(Self.insideNotch))
        #expect(m.presentation == .expanded(.pinned, .now))
        #expect(m.send(.click(Self.outsideAll)).isEmpty)
        #expect(m.presentation == .compact)

        // collapseTapped closes pinned
        _ = m.send(.click(Self.insideNotch))
        #expect(m.send(.collapseTapped).isEmpty)
        #expect(m.presentation == .compact)

        // escape closes pinned
        _ = m.send(.click(Self.insideNotch))
        #expect(m.send(.escape).isEmpty)
        #expect(m.presentation == .compact)

        // Click, collapseTapped, escape close hover and cancel running exitGrace
        // (Claude, integration: each pass uses later timestamps; the contract requires monotonic time.)
        for (i, closeInput) in [IslandInput.click(Self.outsideAll), .collapseTapped, .escape].enumerated() {
            let t0 = 10.0 * Double(i + 1)
            _ = m.send(.pointerMoved(Self.insideNotch, time: t0, buttonsDown: false))
            _ = m.send(.timerFired(.anticipation))
            _ = m.send(.timerFired(.dwellOpen))
            _ = m.send(.pointerMoved(Self.outsideExitMarginLeft, time: t0 + 5.0, buttonsDown: false))
            let e = m.send(closeInput)
            #expect(e == [.cancel(.exitGrace)])
            #expect(m.presentation == .compact)
        }
    }

    // MARK: - R11: Swipe open / close & axis lock & rubber band

    @Test func acceptanceR11AxisLockThresholdAndRatio() {
        var m = makeMachine()

        // Below axisLockDistance (8): nothing happens
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        _ = m.send(.scroll(dx: 0, dy: 7.5, phase: .changed))
        expectApproxCGFloat(m.stretch, 0)
        #expect(m.presentation == .idle)

        // End and test diagonal below axisLockRatio (1.5): dx=10, dy=14 -> 14 < 15 -> not locked
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        _ = m.send(.scroll(dx: 10, dy: 14, phase: .changed))
        expectApproxCGFloat(m.stretch, 0)

        // Push dy to 15 -> 15 == 1.5 * 10 -> locks vertical!
        _ = m.send(.scroll(dx: 0, dy: 1, phase: .changed))
        expectApproxCGFloat(m.stretch, expectedRubberBand(15))
        #expect(m.presentation == .idle)

        // Cancel resets stretch to 0
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .cancelled))
        expectApproxCGFloat(m.stretch, 0)
    }

    @Test func acceptanceR11HorizontalLockBlocksVerticalOpenForRestOfGesture() {
        var m = makeMachine()
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        _ = m.send(.scroll(dx: 10, dy: 0, phase: .changed)) // locks horizontal
        let e = m.send(.scroll(dx: 0, dy: 80, phase: .changed)) // huge vertical ignored
        #expect(e.isEmpty)
        expectApproxCGFloat(m.stretch, 0)
        #expect(m.presentation == .idle)
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    }

    @Test func acceptanceR11RubberBandFormulaCurrentSpecAndSwipeOpenCommit() {
        var m = makeMachine()
        m.lastTab = .shelf

        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        let e1 = m.send(.scroll(dx: 0, dy: 20, phase: .changed))
        #expect(e1.isEmpty)
        let s20 = expectedRubberBand(20)
        expectApproxCGFloat(m.stretch, s20)
        expectApproxCGFloat(m.currentSpec.frame.height, 32 + s20)
        #expect(m.presentation == .idle)

        // Dragging back negative resets stretch to 0 (never negative)
        _ = m.send(.scroll(dx: 0, dy: -25, phase: .changed))
        expectApproxCGFloat(m.stretch, 0)

        // Drag back down past commit distance (net travelY = 20 - 25 + 45 = 40)
        let eCommit = m.send(.scroll(dx: 0, dy: 45, phase: .changed))
        #expect(m.presentation == .expanded(.pinned, .shelf))
        expectApproxCGFloat(m.stretch, 0)
        #expect(eCommit == [.haptic(.alignment)])

        // At most one commit per gesture: continuing down or reversing sharply up in SAME gesture does nothing
        let eMoreDown = m.send(.scroll(dx: 0, dy: 50, phase: .changed))
        #expect(eMoreDown.isEmpty)
        expectApproxCGFloat(m.stretch, 0)

        let eReverseUp = m.send(.scroll(dx: 0, dy: -200, phase: .changed))
        #expect(eReverseUp.isEmpty)
        #expect(m.presentation == .expanded(.pinned, .shelf))

        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    }

    @Test func acceptanceR11SwipeUpClosesExpandedAndAtMostOneCommitPerGesture() {
        var m = makeMachine()
        _ = m.send(.activityChanged(isLive: true))
        hoverOpen(&m)
        _ = m.send(.pointerMoved(Self.outsideExitMarginLeft, time: 2.0, buttonsDown: false)) // exitGrace running

        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        // Vertical lock blocks tab switching in same gesture
        _ = m.send(.scroll(dx: 0, dy: -12, phase: .changed))
        #expect(m.send(.scroll(dx: -80, dy: 0, phase: .changed)).isEmpty)
        #expect(m.presentation == .expanded(.hover, .now))

        // Reach -40 -> closes to .compact, haptic .alignment, cancels exitGrace
        let eClose = m.send(.scroll(dx: 0, dy: -28, phase: .changed))
        #expect(m.presentation == .compact)
        #expect(haptics(eClose) == [.alignment])
        #expect(cancelledTimers(eClose) == [.exitGrace])
        expectApproxCGFloat(m.stretch, 0)

        // Reversing down within the same gesture must NOT reopen or stretch
        let eReopen = m.send(.scroll(dx: 0, dy: 120, phase: .changed))
        #expect(eReopen.isEmpty)
        #expect(m.presentation == .compact)
        expectApproxCGFloat(m.stretch, 0)

        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    }

    @Test func acceptanceR11SwipeOpenDuringAnticipationAndEndedResetsStretch() {
        var m = makeMachine()
        _ = m.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = m.send(.timerFired(.anticipation))
        #expect(m.presentation == .anticipation(compactUnderneath: false))

        // Partial swipe then ended -> stretch returns to 0
        _ = m.send(.scroll(dx: 0, dy: 15, phase: .began))
        #expect(m.stretch > 0)
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
        expectApproxCGFloat(m.stretch, 0)

        // Full swipe from anticipation -> opens pinned with alignment haptic
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        let eCommit = m.send(.scroll(dx: 0, dy: 40, phase: .changed))
        #expect(m.presentation == .expanded(.pinned, .now))
        #expect(haptics(eCommit) == [.alignment])
        expectApproxCGFloat(m.stretch, 0)

        // Stale dwellOpen must not downgrade pinned to hover
        #expect(m.send(.timerFired(.dwellOpen)).isEmpty)
        #expect(m.presentation == .expanded(.pinned, .now))
    }

    // MARK: - R12: Tab swipe & selectTab

    @Test func acceptanceR12TabSwipeForwardBackwardClampAndSingleChangePerGesture() {
        var m = makeMachine()
        _ = m.send(.click(Self.insideNotch))
        #expect(m.presentation == .expanded(.pinned, .now))

        // Swipe right at left end (.now) -> clamped, no haptic
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        let eClampLeft = m.send(.scroll(dx: 50, dy: 0, phase: .changed))
        #expect(eClampLeft.isEmpty)
        #expect(m.presentation == .expanded(.pinned, .now))
        #expect(m.lastTab == .now)
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))

        // Swipe left (dx <= -40) -> .menuBar + alignment haptic
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        let eNext1 = m.send(.scroll(dx: -40, dy: 0, phase: .changed))
        #expect(eNext1 == [.haptic(.alignment)])
        #expect(m.presentation == .expanded(.pinned, .menuBar))
        #expect(m.lastTab == .menuBar)

        // Further left in SAME gesture -> at most one change per gesture!
        let eSameGesture = m.send(.scroll(dx: -60, dy: 0, phase: .changed))
        #expect(eSameGesture.isEmpty)
        #expect(m.presentation == .expanded(.pinned, .menuBar))
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))

        // New gesture left -> .shelf + alignment haptic
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        let eNext2 = m.send(.scroll(dx: -40, dy: 0, phase: .changed))
        #expect(eNext2 == [.haptic(.alignment)])
        #expect(m.presentation == .expanded(.pinned, .shelf))
        #expect(m.lastTab == .shelf)
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))

        // Swipe left at right end (.shelf) -> clamped, no haptic
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        let eClampRight = m.send(.scroll(dx: -50, dy: 0, phase: .changed))
        #expect(eClampRight.isEmpty)
        #expect(m.presentation == .expanded(.pinned, .shelf))
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))

        // Swipe right (dx >= +40) -> previous tab (.menuBar) + alignment haptic
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        let ePrev = m.send(.scroll(dx: 40, dy: 0, phase: .changed))
        #expect(ePrev == [.haptic(.alignment)])
        #expect(m.presentation == .expanded(.pinned, .menuBar))
        #expect(m.lastTab == .menuBar)
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    }

    @Test func acceptanceR12TabSwipePreservesHoverModeAndSelectTabHasNoHaptic() {
        var m = makeMachine()
        hoverOpen(&m)
        #expect(m.presentation == .expanded(.hover, .now))

        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        let eSwipe = m.send(.scroll(dx: -45, dy: 0, phase: .changed))
        #expect(eSwipe == [.haptic(.alignment)])
        #expect(m.presentation == .expanded(.hover, .menuBar))
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))

        let eSelect = m.send(.selectTab(.shelf))
        #expect(eSelect.isEmpty)
        #expect(m.presentation == .expanded(.hover, .shelf))
        #expect(m.lastTab == .shelf)

        // Closing and reopening restores lastTab
        _ = m.send(.collapseTapped)
        #expect(m.presentation == .idle)
        _ = m.send(.click(Self.insideNotch))
        #expect(m.presentation == .expanded(.pinned, .shelf))
    }

    // MARK: - R13: Activity changes

    @Test func acceptanceR13ActivityTransitionsInRestAnticipationAndExpanded() {
        var m = makeMachine()

        // idle -> compact -> idle (plus idempotent duplicates)
        #expect(m.send(.activityChanged(isLive: true)).isEmpty)
        #expect(m.hasLiveActivity == true)
        #expect(m.presentation == .compact)
        #expect(m.send(.activityChanged(isLive: true)).isEmpty)
        #expect(m.presentation == .compact)

        #expect(m.send(.activityChanged(isLive: false)).isEmpty)
        #expect(m.hasLiveActivity == false)
        #expect(m.presentation == .idle)
        #expect(m.send(.activityChanged(isLive: false)).isEmpty)
        #expect(m.presentation == .idle)

        // Activity turns ON while anticipating -> stays anticipating, early leave lands on .compact
        _ = m.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = m.send(.timerFired(.anticipation))
        #expect(m.presentation == .anticipation(compactUnderneath: false))
        #expect(m.send(.activityChanged(isLive: true)).isEmpty)
        #expect(m.hasLiveActivity == true)
        if case .anticipation = m.presentation {
            // stays anticipating
        } else {
            Issue.record("Expected presentation to remain .anticipation, got \(m.presentation)")
        }
        _ = m.send(.pointerMoved(Self.outsideAll, time: 1.2, buttonsDown: false))
        #expect(m.presentation == .compact)

        // Activity turns OFF while expanded -> stays expanded, close lands on .idle
        _ = m.send(.click(Self.insideNotch))
        #expect(m.presentation == .expanded(.pinned, .now))
        #expect(m.send(.activityChanged(isLive: false)).isEmpty)
        #expect(m.presentation == .expanded(.pinned, .now))
        _ = m.send(.collapseTapped)
        #expect(m.presentation == .idle)

        // Activity turns ON while expanded -> close lands on .compact
        _ = m.send(.click(Self.insideNotch))
        #expect(m.send(.activityChanged(isLive: true)).isEmpty)
        _ = m.send(.escape)
        #expect(m.presentation == .compact)
    }

    // MARK: - R14: Full screen

    @Test func acceptanceR14FullScreenCancelsDwellAndSettleSuppressesHoverButAllowsClickAndSwipe() {
        // 1. Entering full screen from compact with pending dwell cancels timers and transitions to .idle
        var m = makeMachine()
        _ = m.send(.activityChanged(isLive: true))
        _ = m.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        let eFS = m.send(.fullScreenChanged(true))
        #expect(m.isFullScreen == true)
        #expect(m.presentation == .idle)
        #expect(cancelledTimers(eFS) == [.anticipation, .dwellOpen])

        // 2. While full screen, R1 (slow) and R2 (fast) never schedule
        #expect(m.send(.pointerMoved(Self.insideNotch, time: 2.0, buttonsDown: false)).isEmpty)
        #expect(m.send(.pointerMoved(Self.outsideAll, time: 2.1, buttonsDown: false)).isEmpty)
        #expect(m.send(.pointerMoved(Self.insideNotch, time: 2.15, buttonsDown: false)).isEmpty)
        #expect(m.presentation == .idle)

        // 3. Click still opens pinned while full screen; close lands on .idle even with live activity
        let eClick = m.send(.click(Self.insideNotch))
        #expect(m.presentation == .expanded(.pinned, .now))
        #expect(eClick == [.haptic(.levelChange)])
        _ = m.send(.collapseTapped)
        #expect(m.presentation == .idle)

        // 4. Swipe still opens while full screen
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .began))
        let eSwipe = m.send(.scroll(dx: 0, dy: 45, phase: .changed))
        #expect(m.presentation == .expanded(.pinned, .now))
        #expect(eSwipe == [.haptic(.alignment)])
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
        _ = m.send(.escape)
        #expect(m.presentation == .idle)

        // 5. Leaving full screen with live activity restores .compact
        #expect(m.send(.fullScreenChanged(false)).isEmpty)
        #expect(m.isFullScreen == false)
        #expect(m.presentation == .compact)

        // 6. Entering full screen cancels pending .settle too
        var m2 = makeMachine()
        _ = m2.send(.pointerMoved(Self.outsideAll, time: 1.0, buttonsDown: false))
        _ = m2.send(.pointerMoved(Self.insideNotch, time: 1.05, buttonsDown: false))
        let eFS2 = m2.send(.fullScreenChanged(true))
        #expect(cancelledTimers(eFS2) == [.settle])
        #expect(m2.presentation == .idle)

        // Leaving full screen without live activity stays .idle
        #expect(m2.send(.fullScreenChanged(false)).isEmpty)
        #expect(m2.presentation == .idle)
    }

    // MARK: - compactStyleChanged, Stale Timers, & Concurrency

    @Test func acceptanceCompactStyleChangedUpdatesSpecAndHitArea() {
        var m = makeMachine()
        _ = m.send(.activityChanged(isLive: true))

        // Default wings: chin point (756, 935) is outside
        #expect(m.send(.click(Self.insideChinOnly)).isEmpty)
        #expect(m.presentation == .compact)

        // Switch to .chin -> spec updates, chin point is now inside, wing point is now outside
        #expect(m.send(.compactStyleChanged(.chin)).isEmpty)
        #expect(m.compactStyle == .chin)
        #expect(m.currentSpec == IslandLayout.spec(for: .compact, geometry: Self.refGeometry, compactStyle: .chin))

        #expect(m.send(.click(Self.insideLeadingWing)).isEmpty)
        #expect(m.presentation == .compact)

        let eClick = m.send(.click(Self.insideChinOnly))
        #expect(m.presentation == .expanded(.pinned, .now))
        #expect(eClick == [.haptic(.levelChange)])
    }

    @Test func acceptanceStaleTimersAreIgnored() {
        var m = makeMachine()

        // Unscheduled timers in idle
        for id in [TimerID.settle, .anticipation, .dwellOpen, .exitGrace] {
            #expect(m.send(.timerFired(id)).isEmpty)
            #expect(m.presentation == .idle)
        }

        // Click interrupts dwell; stale anticipation & dwellOpen must not alter pinned state
        _ = m.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = m.send(.click(Self.insideNotch))
        #expect(m.presentation == .expanded(.pinned, .now))

        for id in [TimerID.settle, .anticipation, .dwellOpen, .exitGrace] {
            #expect(m.send(.timerFired(id)).isEmpty)
            #expect(m.presentation == .expanded(.pinned, .now))
        }
    }

    @Test func acceptanceStateMachineValueSemanticsConcurrentSendable() async {
        let base = makeMachine()

        let outcomes = await withTaskGroup(of: IslandPresentation.self) { group in
            for i in 0..<8 {
                group.addTask {
                    var copy = base
                    if i.isMultiple(of: 2) {
                        _ = copy.send(.click(Self.insideNotch))
                    } else {
                        _ = copy.send(.activityChanged(isLive: true))
                    }
                    return copy.presentation
                }
            }
            var res: [IslandPresentation] = []
            for await p in group {
                res.append(p)
            }
            return res
        }

        #expect(base.presentation == .idle)
        #expect(outcomes.filter { $0 == .expanded(.pinned, .now) }.count == 4)
        #expect(outcomes.filter { $0 == .compact }.count == 4)
    }
}
