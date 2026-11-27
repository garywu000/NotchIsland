import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M2 Transients & Layout")
struct AcceptanceTransientTests {
    private static let refGeometry = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
        rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
        safeAreaTop: 32
    )!

    // Reference coordinates on 14" MacBook Pro (screen maxY = 982, notch midX = 756):
    // - Idle notch: (663.5, 950, 185, 32)
    // - Compact default wings (67.5, 67.5): (596, 950, 320, 32)
    // - Transient: width 250 centered on 756 -> x = 631..881; height = 32 + 32 = 64 -> y = 918..982
    // - Expanded: (516, 812, 480, 170), +22pt exitMargin: (494, 790, 524, 214)
    private static let insideNotch = CGPoint(x: 756, y: 966)
    private static let insideTransientLowerBand = CGPoint(x: 756, y: 930)
    private static let insideTransientLeftOverhang = CGPoint(x: 640, y: 960)
    private static let insideTransientRightOverhang = CGPoint(x: 870, y: 960)
    private static let outsideTransientLeftInWing = CGPoint(x: 610, y: 966)
    private static let outsideTransientRightInWing = CGPoint(x: 900, y: 966)
    private static let outsideTransientBelow = CGPoint(x: 756, y: 917)
    private static let outsideAll = CGPoint(x: 200, y: 500)
    private static let inExitMarginBand = CGPoint(x: 500, y: 850)
    private static let outsideExitMarginLeft = CGPoint(x: 490, y: 850)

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

    private func expectRectApprox(
        _ actual: CGRect,
        _ expected: CGRect,
        tolerance: CGFloat = 0.001,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        expectApproxCGFloat(actual.origin.x, expected.origin.x, tolerance: tolerance, sourceLocation: sourceLocation)
        expectApproxCGFloat(actual.origin.y, expected.origin.y, tolerance: tolerance, sourceLocation: sourceLocation)
        expectApproxCGFloat(actual.size.width, expected.size.width, tolerance: tolerance, sourceLocation: sourceLocation)
        expectApproxCGFloat(actual.size.height, expected.size.height, tolerance: tolerance, sourceLocation: sourceLocation)
    }

    private func hoverOpen(_ m: inout IslandStateMachine, at time: TimeInterval = 1.0) throws {
        let eMove = m.send(.pointerMoved(Self.insideNotch, time: time, buttonsDown: false))
        #expect(scheduledTimers(eMove)[.anticipation] != nil)
        #expect(scheduledTimers(eMove)[.dwellOpen] != nil)
        _ = m.send(.timerFired(.anticipation))
        _ = m.send(.timerFired(.dwellOpen))
    }

    // MARK: - Initial State & TransientKind Durations

    @Test func acceptanceM2InitialCurrentTransientIsNilAndAllKindDurationsMatchContract() {
        let m = makeMachine()
        #expect(m.currentTransient == nil)

        #expect(TransientKind.allCases.count == 7)
        expectApprox(TransientKind.duration(for: .volume), 1.5)
        expectApprox(TransientKind.duration(for: .brightness), 1.5)
        expectApprox(TransientKind.duration(for: .charging), 2.5)
        expectApprox(TransientKind.duration(for: .lowBattery), 4.0)
        expectApprox(TransientKind.duration(for: .bluetooth), 3.0)
        expectApprox(TransientKind.duration(for: .inputSource), 1.2)
        expectApprox(TransientKind.duration(for: .timerFinished), 6.0)
    }

    // MARK: - Transient Layout (kind.islandWidth × (notch.height + 32), r=22, ear=8)

    @Test func acceptanceM2TransientLayoutSpecAllKindsAndCompactStyles() {
        let g = Self.refGeometry
        // (Claude, integration: updated for contract amendment A3 — widths per kind, priority tiers.)
        let styles: [CompactStyle] = [
            .wings(leading: 67.5, trailing: 67.5),
            .wings(leading: 50, trailing: 0),
            .wings(leading: 0, trailing: 40),
            .chin,
        ]

        for kind in TransientKind.allCases {
            let w = kind.islandWidth
            let h = g.notchRect.height + kind.extraHeight   // A4: the AirPods bloom grows sideways (32 + 6)
            let expectedFrame = CGRect(x: g.notchRect.midX - w / 2, y: g.screenFrame.maxY - h, width: w, height: h)
            for style in styles {
                let spec = IslandLayout.spec(for: .transient(kind), geometry: g, compactStyle: style)
                expectRectApprox(spec.frame, expectedFrame)
                expectApproxCGFloat(spec.frame.midX, g.notchRect.midX)
                expectApproxCGFloat(spec.frame.maxY, g.screenFrame.maxY)
                expectApproxCGFloat(spec.bottomRadius, kind.bottomRadius)
                expectApproxCGFloat(spec.earRadius, 8)
            }
        }
    }

    @Test func acceptanceM2TransientLayoutAdaptsToNotchHeightOriginStretchAndNarrowScreen() throws {
        // 1. Taller notch (37 pt): height must be notch.height + 32 = 69 (not hardcoded 64)
        let tallNotch = try #require(NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            leftAuxRect: CGRect(x: 0, y: 1080, width: 760, height: 37),
            rightAuxRect: CGRect(x: 968, y: 1080, width: 760, height: 37),
            safeAreaTop: 37
        ))
        let tallSpec = IslandLayout.spec(for: .transient(.volume), geometry: tallNotch, compactStyle: .chin)
        expectRectApprox(tallSpec.frame, CGRect(x: 752, y: 1048, width: 224, height: 69))   // A3: volume is 224 wide
        expectApproxCGFloat(tallSpec.bottomRadius, 22)
        expectApproxCGFloat(tallSpec.earRadius, 8)

        // 2. Non-zero screen origin
        let shifted = try #require(NotchGeometry(
            screenFrame: CGRect(x: 1000, y: 200, width: 1512, height: 982),
            leftAuxRect: CGRect(x: 1000, y: 1150, width: 663.5, height: 32),
            rightAuxRect: CGRect(x: 1848.5, y: 1150, width: 663.5, height: 32),
            safeAreaTop: 32
        ))
        let shiftedSpec = IslandLayout.spec(for: .transient(.charging), geometry: shifted, compactStyle: .chin)
        expectRectApprox(shiftedSpec.frame, CGRect(x: 1620, y: 1118, width: 272, height: 64))   // A3: charging is 272 wide

        // 3. Stretch adds height only, keeping top edge pinned
        let stretched = IslandLayout.spec(for: .transient(.brightness), geometry: Self.refGeometry, compactStyle: .chin, stretch: 12)
        expectRectApprox(stretched.frame, CGRect(x: 644, y: 906, width: 224, height: 76))   // A3: brightness is 224 wide
        expectApproxCGFloat(stretched.frame.maxY, Self.refGeometry.screenFrame.maxY)
        expectApproxCGFloat(stretched.bottomRadius, 22)
        expectApproxCGFloat(stretched.earRadius, 8)

        // 4. Narrow screen (< 250 pt) clamps width to screenFrame.width
        let narrow = try #require(NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 200, height: 600),
            leftAuxRect: CGRect(x: 0, y: 568, width: 50, height: 32),
            rightAuxRect: CGRect(x: 150, y: 568, width: 50, height: 32),
            safeAreaTop: 32
        ))
        let narrowSpec = IslandLayout.spec(for: .transient(.lowBattery), geometry: narrow, compactStyle: .chin)
        #expect(narrowSpec.frame.width <= narrow.screenFrame.width + 0.001)
        expectApproxCGFloat(narrowSpec.frame.height, 64)
        expectApproxCGFloat(narrowSpec.frame.maxY, narrow.screenFrame.maxY)
        expectApproxCGFloat(narrowSpec.bottomRadius, 22)
        expectApproxCGFloat(narrowSpec.earRadius, 8)
    }

    // MARK: - T1: Transient from Rest State or Anticipation

    @Test func acceptanceM2T1TransientFromIdleAndCompactSchedulesMatchingDurationForEveryEventKind() throws {
        let samples: [(TransientEvent, TransientKind, TimeInterval)] = [
            (.volume(level: 0.5, muted: false), .volume, 1.5),
            (.volume(level: 0.0, muted: true), .volume, 1.5),
            (.brightness(level: 0.75), .brightness, 1.5),
            (.charging(isCharging: true, percent: 82), .charging, 2.5),
            (.charging(isCharging: false, percent: 0), .charging, 2.5),
            (.lowBattery(percent: 10), .lowBattery, 4.0),
            (.bluetoothConnected(name: "AirPods Pro", symbol: "airpods.pro", batteryPercent: 85), .bluetooth, 3.0),
            (.bluetoothConnected(name: "", symbol: "headphones", batteryPercent: nil), .bluetooth, 3.0),
            (.inputSource(name: "Pinyin – Simplified", shortName: "拼"), .inputSource, 1.2),
            (.inputSource(name: "", shortName: ""), .inputSource, 1.2),
            (.timerFinished(label: "Focus"), .timerFinished, 6.0),
            (.timerFinished(label: ""), .timerFinished, 6.0),
        ]

        for (event, expectedKind, expectedDuration) in samples {
            // From .idle
            var mIdle = makeMachine()
            let eIdle = mIdle.send(.transient(event))
            #expect(mIdle.presentation == .transient(expectedKind))
            #expect(mIdle.currentTransient == event)
            #expect(cancelledTimers(eIdle).isEmpty)
            expectApprox(try #require(scheduledTimers(eIdle)[.transientExpire]), expectedDuration)
            #expect(mIdle.currentSpec == IslandLayout.spec(
                for: .transient(expectedKind),
                geometry: Self.refGeometry,
                compactStyle: mIdle.compactStyle
            ))

            // From .compact
            var mCompact = makeMachine()
            _ = mCompact.send(.activityChanged(isLive: true))
            #expect(mCompact.presentation == .compact)
            let eCompact = mCompact.send(.transient(event))
            #expect(mCompact.presentation == .transient(expectedKind))
            #expect(mCompact.currentTransient == event)
            #expect(cancelledTimers(eCompact).isEmpty)
            expectApprox(try #require(scheduledTimers(eCompact)[.transientExpire]), expectedDuration)
        }
    }

    @Test func acceptanceM2T1TransientCancelsPendingSettleDwellAndAnticipationTimers() throws {
        let vol = TransientEvent.volume(level: 0.6, muted: false)

        // 1. Pending .settle (fast entry)
        var mSettle = makeMachine()
        _ = mSettle.send(.pointerMoved(Self.outsideAll, time: 1.0, buttonsDown: false))
        let eFast = mSettle.send(.pointerMoved(Self.insideNotch, time: 1.05, buttonsDown: false))
        #expect(scheduledTimers(eFast)[.settle] != nil)

        let eT1 = mSettle.send(.transient(vol))
        #expect(mSettle.presentation == .transient(.volume))
        #expect(mSettle.currentTransient == vol)
        #expect(cancelledTimers(eT1) == [.settle])
        expectApprox(try #require(scheduledTimers(eT1)[.transientExpire]), 1.5)
        // Stale settle fire ignored
        #expect(mSettle.send(.timerFired(.settle)).isEmpty)
        #expect(mSettle.presentation == .transient(.volume))

        // 2. Pending dwell (.anticipation + .dwellOpen both running)
        var mDwell = makeMachine()
        let eSlow = mDwell.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        #expect(scheduledTimers(eSlow)[.anticipation] != nil)
        #expect(scheduledTimers(eSlow)[.dwellOpen] != nil)

        let eT2 = mDwell.send(.transient(vol))
        #expect(mDwell.presentation == .transient(.volume))
        #expect(mDwell.currentTransient == vol)
        #expect(cancelledTimers(eT2) == [.anticipation, .dwellOpen])
        expectApprox(try #require(scheduledTimers(eT2)[.transientExpire]), 1.5)
        // Stale anticipation and dwellOpen fires ignored
        #expect(mDwell.send(.timerFired(.anticipation)).isEmpty)
        #expect(mDwell.send(.timerFired(.dwellOpen)).isEmpty)
        #expect(mDwell.presentation == .transient(.volume))

        // 3. In .anticipation(compactUnderneath: false) -> only .dwellOpen pending
        var mAntIdle = makeMachine()
        _ = mAntIdle.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = mAntIdle.send(.timerFired(.anticipation))
        #expect(mAntIdle.presentation == .anticipation(compactUnderneath: false))

        let eT3 = mAntIdle.send(.transient(vol))
        #expect(mAntIdle.presentation == .transient(.volume))
        #expect(mAntIdle.currentTransient == vol)
        #expect(cancelledTimers(eT3) == [.dwellOpen])
        expectApprox(try #require(scheduledTimers(eT3)[.transientExpire]), 1.5)
        #expect(mAntIdle.send(.timerFired(.dwellOpen)).isEmpty)
        #expect(mAntIdle.presentation == .transient(.volume))

        // 4. In .anticipation(compactUnderneath: true)
        var mAntCompact = makeMachine()
        _ = mAntCompact.send(.activityChanged(isLive: true))
        _ = mAntCompact.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = mAntCompact.send(.timerFired(.anticipation))
        #expect(mAntCompact.presentation == .anticipation(compactUnderneath: true))

        let eT4 = mAntCompact.send(.transient(.charging(isCharging: true, percent: 50)))
        #expect(mAntCompact.presentation == .transient(.charging))
        #expect(cancelledTimers(eT4) == [.dwellOpen])
        expectApprox(try #require(scheduledTimers(eT4)[.transientExpire]), 2.5)
    }

    // MARK: - T2: Transient Replacing Active Transient

    @Test func acceptanceM2T2TransientReplacesSameKindAndDifferentKindAndReschedulesExpire() throws {
        var m = makeMachine()

        let vol1 = TransientEvent.volume(level: 0.5, muted: false)
        let e1 = m.send(.transient(vol1))
        expectApprox(try #require(scheduledTimers(e1)[.transientExpire]), 1.5)
        #expect(m.presentation == .transient(.volume))
        #expect(m.currentTransient == vol1)

        // Same kind replaces payload and re-schedules expire
        let vol2 = TransientEvent.volume(level: 0.5625, muted: false)
        let e2 = m.send(.transient(vol2))
        #expect(m.presentation == .transient(.volume))
        #expect(m.currentTransient == vol2)
        expectApprox(try #require(scheduledTimers(e2)[.transientExpire]), 1.5)
        #expect(e2.last == .schedule(.transientExpire, after: 1.5))

        // Different kind switches presentation kind, payload, and duration
        let timerDone = TransientEvent.timerFinished(label: "Tea")
        let e3 = m.send(.transient(timerDone))
        #expect(m.presentation == .transient(.timerFinished))
        #expect(m.currentTransient == timerDone)
        expectApprox(try #require(scheduledTimers(e3)[.transientExpire]), 6.0)
        #expect(e3.last == .schedule(.transientExpire, after: 6.0))

        // (Claude, integration: updated for contract amendment A3 — widths per kind, priority tiers.)
        // A lower-tier kind (input source, tier 2) must not cut short Timer Done (tier 3).
        let input = TransientEvent.inputSource(name: "ABC", shortName: "A")
        let e4 = m.send(.transient(input))
        #expect(e4.isEmpty)
        #expect(m.presentation == .transient(.timerFinished))
        #expect(m.currentTransient == timerDone)

        // Expiry clears the latest transient and returns to rest
        let eExp = m.send(.timerFired(.transientExpire))
        #expect(eExp.isEmpty)
        #expect(m.presentation == .idle)
        #expect(m.currentTransient == nil)
    }

    // MARK: - T3: Transient While Expanded

    @Test func acceptanceM2T3TransientWhileExpandedPinnedAndHoverKeepsPresentationAndExpiresAsBanner() throws {
        // 1. Expanded pinned
        var mPinned = makeMachine()
        _ = mPinned.send(.selectTab(.menuBar))
        _ = mPinned.send(.click(Self.insideNotch))
        #expect(mPinned.presentation == .expanded(.pinned, .menuBar))

        let charge = TransientEvent.charging(isCharging: true, percent: 90)
        let e1 = mPinned.send(.transient(charge))
        #expect(mPinned.presentation == .expanded(.pinned, .menuBar))
        #expect(mPinned.currentTransient == charge)
        #expect(cancelledTimers(e1).isEmpty)
        expectApprox(try #require(scheduledTimers(e1)[.transientExpire]), 2.5)

        // Second transient while expanded replaces currentTransient and reschedules
        let lowBat = TransientEvent.lowBattery(percent: 10)
        let e2 = mPinned.send(.transient(lowBat))
        #expect(mPinned.presentation == .expanded(.pinned, .menuBar))
        #expect(mPinned.currentTransient == lowBat)
        expectApprox(try #require(scheduledTimers(e2)[.transientExpire]), 4.0)

        // Expire clears currentTransient without closing expanded
        let eExp1 = mPinned.send(.timerFired(.transientExpire))
        #expect(eExp1.isEmpty)
        #expect(mPinned.currentTransient == nil)
        #expect(mPinned.presentation == .expanded(.pinned, .menuBar))

        // 2. Expanded hover (with exitGrace already running)
        var mHover = makeMachine()
        _ = mHover.send(.selectTab(.shelf))
        try hoverOpen(&mHover, at: 1.0)
        #expect(mHover.presentation == .expanded(.hover, .shelf))

        let eOut = mHover.send(.pointerMoved(Self.outsideExitMarginLeft, time: 2.0, buttonsDown: false))
        #expect(scheduledTimers(eOut)[.exitGrace] != nil)

        let bt = TransientEvent.bluetoothConnected(name: "AirPods", symbol: "airpods", batteryPercent: 80)
        let eBanner = mHover.send(.transient(bt))
        #expect(mHover.presentation == .expanded(.hover, .shelf))
        #expect(mHover.currentTransient == bt)
        #expect(!cancelledTimers(eBanner).contains(.exitGrace))
        expectApprox(try #require(scheduledTimers(eBanner)[.transientExpire]), 3.0)

        // Expire clears banner, presentation remains .expanded(.hover, .shelf)
        #expect(mHover.send(.timerFired(.transientExpire)).isEmpty)
        #expect(mHover.currentTransient == nil)
        #expect(mHover.presentation == .expanded(.hover, .shelf))

        // Previously scheduled exitGrace still closes hover as usual
        #expect(mHover.send(.timerFired(.exitGrace)).isEmpty)
        #expect(mHover.presentation == .idle)
    }

    // MARK: - T4: Transient Expiry & Stale Fires

    @Test func acceptanceM2T4TransientExpireReturnsToCorrectRestStateAndIgnoresStaleFires() throws {
        // Stale fire on fresh machine
        var m = makeMachine()
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .idle)
        #expect(m.currentTransient == nil)

        // Rest = .idle
        let e1 = m.send(.transient(.brightness(level: 0.4)))
        #expect(scheduledTimers(e1)[.transientExpire] != nil)
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .idle)
        #expect(m.currentTransient == nil)

        // Duplicate / stale fire right after expiry
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .idle)
        #expect(m.currentTransient == nil)

        // Rest = .compact
        _ = m.send(.activityChanged(isLive: true))
        let e2 = m.send(.transient(.volume(level: 0.8, muted: false)))
        #expect(scheduledTimers(e2)[.transientExpire] != nil)
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .compact)
        #expect(m.currentTransient == nil)

        // Rest = .idle when full screen even with live activity
        _ = m.send(.fullScreenChanged(true))
        let e3 = m.send(.transient(.volume(level: 0.7, muted: false)))
        #expect(scheduledTimers(e3)[.transientExpire] != nil)
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .idle)
        #expect(m.currentTransient == nil)
    }

    // MARK: - T5: Click Inside Transient Shape

    @Test func acceptanceM2T5ClickInsideTransientShapeOpensPinnedCancelsExpireAndClearsTransient() throws {
        // Test all sub-regions of the 250×64 transient shape: notch, lower 32pt band, left overhang, right overhang
        let insidePoints = [
            Self.insideNotch,
            Self.insideTransientLowerBand,
            Self.insideTransientLeftOverhang,
            Self.insideTransientRightOverhang,
        ]

        for pt in insidePoints {
            var m = makeMachine()
            _ = m.send(.selectTab(.shelf))
            // (Claude, integration: A5 makes Timer Done click-to-dismiss, so T5 is checked with Low Battery,
            // 272 pt wide, which contains all four points.)
            let ev = TransientEvent.lowBattery(percent: 10)
            let eShow = m.send(.transient(ev))
            expectApprox(try #require(scheduledTimers(eShow)[.transientExpire]), 4.0)

            let eClick = m.send(.click(pt))
            #expect(m.presentation == .expanded(.pinned, .shelf))
            #expect(m.currentTransient == nil)
            #expect(haptics(eClick) == [.levelChange])
            #expect(cancelledTimers(eClick) == [.transientExpire])

            // Stale transientExpire after click is ignored
            #expect(m.send(.timerFired(.transientExpire)).isEmpty)
            #expect(m.presentation == .expanded(.pinned, .shelf))
            #expect(m.currentTransient == nil)
        }
    }

    @Test func acceptanceM2T5ClickOutsideTransientShapeIsNoOpEvenInsideCompactWings() throws {
        var m = makeMachine()
        _ = m.send(.activityChanged(isLive: true)) // compact wings span x = 596..916
        let ev = TransientEvent.volume(level: 0.5, muted: false)
        let eShow = m.send(.transient(ev))
        #expect(scheduledTimers(eShow)[.transientExpire] != nil)

        // Points outside transient (631..881, 918..982), including wing areas outside transient
        let outsidePoints = [
            Self.outsideTransientLeftInWing,
            Self.outsideTransientRightInWing,
            Self.outsideTransientBelow,
            Self.outsideAll,
        ]

        for pt in outsidePoints {
            let e = m.send(.click(pt))
            #expect(e.isEmpty)
            #expect(m.presentation == .transient(.volume))
            #expect(m.currentTransient == ev)
        }

        // Transient still expires normally after ignored clicks
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .compact)
        #expect(m.currentTransient == nil)
    }

    // MARK: - T6: Full Screen & Pointer Moves During Transient (R5/R6 Unaffected)

    @Test func acceptanceM2T6TransientsShowInFullScreenAndSurviveEnteringFullScreen() throws {
        // 1. Already in full screen (even with live activity) -> transient still shows
        var m1 = makeMachine()
        _ = m1.send(.activityChanged(isLive: true))
        _ = m1.send(.fullScreenChanged(true))
        #expect(m1.presentation == .idle)

        let vol = TransientEvent.volume(level: 0.25, muted: false)
        let eShow = m1.send(.transient(vol))
        #expect(m1.presentation == .transient(.volume))
        #expect(m1.currentTransient == vol)
        expectApprox(try #require(scheduledTimers(eShow)[.transientExpire]), 1.5)

        // Click inside transient while full screen still opens pinned
        let eClick = m1.send(.click(Self.insideTransientLowerBand))
        #expect(m1.presentation == .expanded(.pinned, .now))
        #expect(m1.currentTransient == nil)
        #expect(haptics(eClick) == [.levelChange])
        #expect(cancelledTimers(eClick) == [.transientExpire])

        // 2. Entering full screen while a transient is showing keeps transient showing and lands on .idle on expiry
        var m2 = makeMachine()
        _ = m2.send(.activityChanged(isLive: true))
        let charge = TransientEvent.charging(isCharging: true, percent: 64)
        let eShow2 = m2.send(.transient(charge))
        #expect(scheduledTimers(eShow2)[.transientExpire] != nil)

        let eFSOn = m2.send(.fullScreenChanged(true))
        #expect(m2.isFullScreen == true)
        #expect(m2.presentation == .transient(.charging))
        #expect(m2.currentTransient == charge)
        #expect(!cancelledTimers(eFSOn).contains(.transientExpire))

        #expect(m2.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m2.presentation == .idle)
        #expect(m2.currentTransient == nil)

        // 3. Leaving full screen while a transient is showing (with live activity) lands on .compact on expiry
        var m3 = makeMachine()
        _ = m3.send(.activityChanged(isLive: true))
        _ = m3.send(.fullScreenChanged(true))
        let eShow3 = m3.send(.transient(vol))
        #expect(scheduledTimers(eShow3)[.transientExpire] != nil)

        #expect(m3.send(.fullScreenChanged(false)).isEmpty)
        #expect(m3.presentation == .transient(.volume))
        #expect(m3.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m3.presentation == .compact)
    }

    @Test func acceptanceM2T6PointerMovesDuringTransientNeverStartDwellAndR5R6Unaffected() throws {
        var m = makeMachine()
        let ev = TransientEvent.brightness(level: 0.9)
        let eShow = m.send(.transient(ev))
        #expect(scheduledTimers(eShow)[.transientExpire] != nil)

        // Slow move inside transient -> no dwell/settle
        #expect(m.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false)).isEmpty)
        #expect(m.presentation == .transient(.brightness))
        #expect(m.currentTransient == ev)

        // Slow move into lower transient band -> no dwell/settle
        #expect(m.send(.pointerMoved(Self.insideTransientLowerBand, time: 1.5, buttonsDown: false)).isEmpty)
        #expect(m.presentation == .transient(.brightness))

        // Move outside and fast move back inside -> no settle, does not dismiss transient
        #expect(m.send(.pointerMoved(Self.outsideAll, time: 2.0, buttonsDown: false)).isEmpty)
        #expect(m.send(.pointerMoved(Self.insideNotch, time: 2.02, buttonsDown: false)).isEmpty)
        #expect(m.presentation == .transient(.brightness))
        #expect(m.currentTransient == ev)

        // Dragging with buttonsDown inside/outside during transient -> does not dismiss transient
        #expect(m.send(.pointerMoved(Self.insideNotch, time: 2.1, buttonsDown: true)).isEmpty)
        #expect(m.send(.pointerMoved(Self.outsideAll, time: 2.2, buttonsDown: true)).isEmpty)
        #expect(m.presentation == .transient(.brightness))
        #expect(m.currentTransient == ev)

        // Transient expires cleanly to .idle
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .idle)
        #expect(m.currentTransient == nil)

        // R5 unaffected after transient: dwell starts normally and early leave cancels it
        let eDwell = m.send(.pointerMoved(Self.insideNotch, time: 10.0, buttonsDown: false))
        #expect(scheduledTimers(eDwell)[.anticipation] != nil)
        #expect(scheduledTimers(eDwell)[.dwellOpen] != nil)
        let eLeave = m.send(.pointerMoved(Self.outsideAll, time: 10.05, buttonsDown: false))
        #expect(cancelledTimers(eLeave) == [.anticipation, .dwellOpen])
        #expect(m.presentation == .idle)

        // R6 unaffected while hover-expanded with an active transient banner
        try hoverOpen(&m, at: 20.0)
        let eBanner = m.send(.transient(.volume(level: 0.5, muted: false)))
        #expect(scheduledTimers(eBanner)[.transientExpire] != nil)
        #expect(m.presentation == .expanded(.hover, .now))

        // Inside exitMargin band -> no exitGrace
        #expect(m.send(.pointerMoved(Self.inExitMarginBand, time: 21.0, buttonsDown: false)).isEmpty)

        // Outside exitMargin -> schedules exitGrace
        let eOut = m.send(.pointerMoved(Self.outsideExitMarginLeft, time: 21.1, buttonsDown: false))
        expectApprox(try #require(scheduledTimers(eOut)[.exitGrace]), 0.240)

        // Back inside margin -> cancels exitGrace
        let eBack = m.send(.pointerMoved(Self.inExitMarginBand, time: 21.2, buttonsDown: false))
        #expect(eBack == [.cancel(.exitGrace)])

        // Leave again and expire exitGrace -> closes to .idle
        let eOut2 = m.send(.pointerMoved(Self.outsideExitMarginLeft, time: 21.3, buttonsDown: false))
        #expect(scheduledTimers(eOut2)[.exitGrace] != nil)
        _ = m.send(.timerFired(.exitGrace))
        #expect(m.presentation == .idle)
    }

    // MARK: - T7: Activity Changes During Transient

    @Test func acceptanceM2T7ActivityChangedDuringTransientDefersRestStateUntilExpiry() throws {
        // 1. idle -> transient -> activity turns ON (idempotent duplicates) -> expires to .compact
        var m1 = makeMachine()
        let ev = TransientEvent.inputSource(name: "U.S.", shortName: "A")
        let eShow1 = m1.send(.transient(ev))
        #expect(scheduledTimers(eShow1)[.transientExpire] != nil)

        #expect(m1.send(.activityChanged(isLive: true)).isEmpty)
        #expect(m1.hasLiveActivity == true)
        #expect(m1.presentation == .transient(.inputSource))
        #expect(m1.currentTransient == ev)

        // Duplicate activityChanged(true) is idempotent
        #expect(m1.send(.activityChanged(isLive: true)).isEmpty)
        #expect(m1.presentation == .transient(.inputSource))

        #expect(m1.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m1.presentation == .compact)
        #expect(m1.currentTransient == nil)

        // 2. compact -> transient -> activity turns OFF -> expires to .idle
        var m2 = makeMachine()
        _ = m2.send(.activityChanged(isLive: true))
        let eShow2 = m2.send(.transient(.lowBattery(percent: 20)))
        #expect(scheduledTimers(eShow2)[.transientExpire] != nil)

        #expect(m2.send(.activityChanged(isLive: false)).isEmpty)
        #expect(m2.hasLiveActivity == false)
        #expect(m2.presentation == .transient(.lowBattery))

        #expect(m2.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m2.presentation == .idle)
        #expect(m2.currentTransient == nil)

        // 3. Multiple toggles during transient -> final value wins on expiry
        var m3 = makeMachine()
        let eShow3 = m3.send(.transient(.volume(level: 0.3, muted: false)))
        #expect(scheduledTimers(eShow3)[.transientExpire] != nil)

        #expect(m3.send(.activityChanged(isLive: true)).isEmpty)
        #expect(m3.send(.activityChanged(isLive: false)).isEmpty)
        #expect(m3.send(.activityChanged(isLive: true)).isEmpty)
        #expect(m3.presentation == .transient(.volume))

        #expect(m3.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m3.presentation == .compact)
    }

    // MARK: - Expanded Closes & Auxiliary Inputs During Transient

    @Test func acceptanceM2ClosesFromExpandedBehaveAsBeforeWithAndWithoutTransientBanner() throws {
        // Verify click outside, collapseTapped, escape, and vertical swipe-up all close expanded to rest
        let closeActions: [(inout IslandStateMachine) -> Void] = [
            { _ = $0.send(.click(Self.outsideAll)) },
            { _ = $0.send(.collapseTapped) },
            { _ = $0.send(.escape) },
            {
                _ = $0.send(.scroll(dx: 0, dy: 0, phase: .began))
                let e = $0.send(.scroll(dx: 0, dy: -45, phase: .changed))
                #expect(e.contains(.haptic(.alignment)))
                _ = $0.send(.scroll(dx: 0, dy: 0, phase: .ended))
            },
        ]

        for closeAction in closeActions {
            var m = makeMachine()
            _ = m.send(.activityChanged(isLive: true))
            _ = m.send(.click(Self.insideNotch))
            #expect(m.presentation == .expanded(.pinned, .now))

            // Show a transient banner while expanded, then close via each trigger
            let eT = m.send(.transient(.volume(level: 0.5, muted: false)))
            #expect(scheduledTimers(eT)[.transientExpire] != nil)
            #expect(m.presentation == .expanded(.pinned, .now))

            closeAction(&m)
            #expect(m.presentation == .compact)
        }
    }

    @Test func acceptanceM2AuxiliaryInputsDuringTransientDoNotDismissTransient() throws {
        var m = makeMachine()
        _ = m.send(.activityChanged(isLive: true))
        let ev = TransientEvent.charging(isCharging: false, percent: 55)
        let eShow = m.send(.transient(ev))
        #expect(scheduledTimers(eShow)[.transientExpire] != nil)

        // collapseTapped, escape, backgroundTapped do not dismiss .transient
        #expect(m.send(.collapseTapped).isEmpty)
        #expect(m.send(.escape).isEmpty)
        #expect(m.send(.backgroundTapped).isEmpty)
        #expect(m.presentation == .transient(.charging))
        #expect(m.currentTransient == ev)

        // compactStyleChanged updates stored style without changing transient layout; applies on expiry
        #expect(m.send(.compactStyleChanged(.chin)).isEmpty)
        #expect(m.compactStyle == .chin)
        #expect(m.presentation == .transient(.charging))
        expectRectApprox(m.currentSpec.frame, CGRect(x: 620, y: 918, width: 272, height: 64))   // A3: charging is 272 wide

        // selectTab updates lastTab without dismissing transient
        #expect(m.send(.selectTab(.menuBar)).isEmpty)
        #expect(m.lastTab == .menuBar)
        #expect(m.presentation == .transient(.charging))

        // On expiry, compact uses the updated .chin style
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .compact)
        expectRectApprox(m.currentSpec.frame, CGRect(x: 663.5, y: 928, width: 185, height: 54))
    }

    // MARK: - Concurrency & Value Semantics

    @Test func acceptanceM2TransientStateMachineConcurrentSendableValueSemantics() async {
        let base = makeMachine()

        let outcomes = await withTaskGroup(of: (IslandPresentation, TransientEvent?).self) { group in
            for i in 0..<8 {
                group.addTask {
                    var copy = base
                    if i.isMultiple(of: 2) {
                        _ = copy.send(.transient(.volume(level: 0.5, muted: false)))
                    } else {
                        _ = copy.send(.transient(.lowBattery(percent: 15)))
                        _ = copy.send(.click(Self.insideTransientLowerBand))
                    }
                    return (copy.presentation, copy.currentTransient)
                }
            }
            var collected: [(IslandPresentation, TransientEvent?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        #expect(base.presentation == .idle)
        #expect(base.currentTransient == nil)
        #expect(outcomes.filter { $0.0 == .transient(.volume) && $0.1 == .volume(level: 0.5, muted: false) }.count == 4)
        #expect(outcomes.filter { $0.0 == .expanded(.pinned, .now) && $0.1 == nil }.count == 4)
    }
}
