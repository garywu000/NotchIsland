import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M9a Transients, Queue & Hover Pause")
struct M9aInteractionAcceptanceTests {
    private static let refGeometry = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
        rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
        safeAreaTop: 32
    )!

    private static let safari = AlertApp(bundleID: "com.apple.Safari", name: "Safari", pid: 101)
    private static let chrome = AlertApp(bundleID: "com.google.Chrome", name: "Chrome", pid: 202)
    private static let xcode = AlertApp(bundleID: "com.apple.dt.Xcode", name: "Xcode", pid: 303)
    private static let docker = AlertApp(bundleID: "com.docker.docker", name: "Docker", pid: 404)
    private static let figma = AlertApp(bundleID: "com.figma.Desktop", name: "Figma", pid: 505)

    private static let alert1 = TransientEvent.systemAlert(.thermal(.serious, topApp: safari))
    private static let alert2 = TransientEvent.systemAlert(.memory(.warning, topApp: chrome))
    private static let alert3 = TransientEvent.systemAlert(.stuckApp(xcode, cpuPercent: 145))
    private static let alert4 = TransientEvent.systemAlert(.thermal(.critical, topApp: docker))
    private static let alert5 = TransientEvent.systemAlert(.stuckApp(figma, cpuPercent: 210))
    private static let alert6 = TransientEvent.systemAlert(.memory(.critical, topApp: safari))

    private func makeMachine() -> IslandStateMachine {
        IslandStateMachine(geometry: Self.refGeometry)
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

    // MARK: - TransientKind Table & Layout Specs

    @Test func newTransientKindsMatchContractTableAndEventMapping() {
        #expect(TransientKind.allCases.contains(.systemAlert))
        #expect(TransientKind.allCases.contains(.capsLock))
        #expect(TransientKind.allCases.contains(.spaceSwitch))

        #expect(TransientKind.systemAlert.rawValue == "systemAlert")
        #expect(TransientKind.capsLock.rawValue == "capsLock")
        #expect(TransientKind.spaceSwitch.rawValue == "spaceSwitch")

        // systemAlert: 420, 46, 8 s, tier 3, acceptsClicks = true, hasInteractiveControls = true
        #expect(TransientKind.systemAlert.islandWidth == 420)
        #expect(TransientKind.systemAlert.extraHeight == 46)
        expectApprox(TransientKind.duration(for: .systemAlert), 8.0)
        #expect(TransientKind.systemAlert.tier == 3)
        #expect(TransientKind.systemAlert.acceptsClicks == true)
        #expect(TransientKind.systemAlert.hasInteractiveControls == true)

        // capsLock: 224, 32, 1.2 s, tier 2, acceptsClicks = false, hasInteractiveControls = false
        #expect(TransientKind.capsLock.islandWidth == 224)
        #expect(TransientKind.capsLock.extraHeight == 32)
        expectApprox(TransientKind.duration(for: .capsLock), 1.2)
        #expect(TransientKind.capsLock.tier == 2)
        #expect(TransientKind.capsLock.acceptsClicks == false)
        #expect(TransientKind.capsLock.hasInteractiveControls == false)

        // spaceSwitch: 224, 32, 1.2 s, tier 2, acceptsClicks = false, hasInteractiveControls = false
        #expect(TransientKind.spaceSwitch.islandWidth == 224)
        #expect(TransientKind.spaceSwitch.extraHeight == 32)
        expectApprox(TransientKind.duration(for: .spaceSwitch), 1.2)
        #expect(TransientKind.spaceSwitch.tier == 2)
        #expect(TransientKind.spaceSwitch.acceptsClicks == false)
        #expect(TransientKind.spaceSwitch.hasInteractiveControls == false)

        // Event -> kind mapping across all new event variants
        #expect(Self.alert1.kind == .systemAlert)
        #expect(Self.alert2.kind == .systemAlert)
        #expect(Self.alert3.kind == .systemAlert)
        #expect(TransientEvent.capsLock(on: true).kind == .capsLock)
        #expect(TransientEvent.capsLock(on: false).kind == .capsLock)
        #expect(TransientEvent.spaceSwitch(index: 1, count: 4, label: nil).kind == .spaceSwitch)
        #expect(TransientEvent.spaceSwitch(index: 12, count: 15, label: "Work").kind == .spaceSwitch)
    }

    @Test func newTransientKindsLayoutSpecsAndNarrowScreenClamping() throws {
        let g = Self.refGeometry
        let styles: [CompactStyle] = [.wings(leading: 67.5, trailing: 67.5), .chin]

        for kind: TransientKind in [.systemAlert, .capsLock, .spaceSwitch] {
            for style in styles {
                let spec = IslandLayout.spec(for: .transient(kind), geometry: g, compactStyle: style)
                expectApprox(Double(spec.frame.width), Double(kind.islandWidth))
                expectApprox(Double(spec.frame.height), Double(g.notchRect.height + kind.extraHeight))
                expectApprox(Double(spec.frame.midX), Double(g.notchRect.midX))
                expectApprox(Double(spec.frame.maxY), Double(g.screenFrame.maxY))
                expectApprox(Double(spec.bottomRadius), 22)
                expectApprox(Double(spec.earRadius), 8)
            }
        }

        // Narrow screen clamps 420 pt systemAlert to screen width
        let narrow = try #require(NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 300, height: 600),
            leftAuxRect: CGRect(x: 0, y: 568, width: 80, height: 32),
            rightAuxRect: CGRect(x: 220, y: 568, width: 80, height: 32),
            safeAreaTop: 32
        ))
        let narrowAlert = IslandLayout.spec(for: .transient(.systemAlert), geometry: narrow, compactStyle: .chin)
        #expect(narrowAlert.frame.width <= narrow.screenFrame.width + 0.001)
        expectApprox(Double(narrowAlert.frame.height), Double(32 + 46))
    }

    // MARK: - Caps Lock & Space Switch Lifecycle and Tiering

    @Test func capsLockAndSpaceSwitchLifecycleTieringAndDisable() throws {
        let events: [(TransientEvent, TransientKind)] = [
            (.capsLock(on: true), .capsLock),
            (.capsLock(on: false), .capsLock),
            (.spaceSwitch(index: 2, count: 5, label: "Code"), .spaceSwitch),
            (.spaceSwitch(index: 11, count: 14, label: nil), .spaceSwitch),
        ]

        for (event, kind) in events {
            // From idle
            var m = makeMachine()
            let e = m.send(.transient(event))
            #expect(m.presentation == .transient(kind))
            #expect(m.currentTransient == event)
            expectApprox(try #require(scheduledTimers(e)[.transientExpire]), 1.2)
            #expect(m.send(.timerFired(.transientExpire)).isEmpty)
            #expect(m.presentation == .idle)
            #expect(m.currentTransient == nil)

            // From compact
            var mCompact = makeMachine()
            _ = mCompact.send(.activityChanged(isLive: true))
            _ = mCompact.send(.transient(event))
            #expect(mCompact.presentation == .transient(kind))
            #expect(mCompact.send(.timerFired(.transientExpire)).isEmpty)
            #expect(mCompact.presentation == .compact)
        }

        // Tier 2 preempts tier 1 (.charging) and replaces other tier 2 (.volume), but not tier 3 (.systemAlert)
        var tierMachine = makeMachine()
        _ = tierMachine.send(.transient(.charging(isCharging: true, percent: 80)))
        let eCaps = tierMachine.send(.transient(.capsLock(on: true)))
        #expect(tierMachine.presentation == .transient(.capsLock))
        expectApprox(try #require(scheduledTimers(eCaps)[.transientExpire]), 1.2)

        let space = TransientEvent.spaceSwitch(index: 3, count: 4, label: nil)
        let eSpace = tierMachine.send(.transient(space))
        #expect(tierMachine.presentation == .transient(.spaceSwitch))
        #expect(tierMachine.currentTransient == space)
        expectApprox(try #require(scheduledTimers(eSpace)[.transientExpire]), 1.2)

        // Disabled popups suppress capsLock and spaceSwitch
        var disabledMachine = makeMachine()
        _ = disabledMachine.send(.preferencesChanged(.init(), disabledPopups: ["capsLock", "spaceSwitch"]))
        #expect(disabledMachine.send(.transient(.capsLock(on: true))).isEmpty)
        #expect(disabledMachine.send(.transient(space)).isEmpty)
        #expect(disabledMachine.presentation == .idle)
        #expect(disabledMachine.currentTransient == nil)
    }

    // MARK: - System Alert FIFO Queue (Max 3, Oldest Dropped)

    @Test func systemAlertQueuesFIFOInsteadOfReplacingAndShowsOnExpiry() throws {
        var m = makeMachine()
        _ = m.send(.activityChanged(isLive: true))

        // Alert 1 shows immediately for 8 s
        let e1 = m.send(.transient(Self.alert1))
        #expect(m.presentation == .transient(.systemAlert))
        #expect(m.currentTransient == Self.alert1)
        expectApprox(try #require(scheduledTimers(e1)[.transientExpire]), 8.0)

        // Alerts 2, 3, 4 arrive while Alert 1 is showing -> queued without replacing or rescheduling
        #expect(m.send(.transient(Self.alert2)).isEmpty)
        #expect(m.currentTransient == Self.alert1)

        #expect(m.send(.transient(Self.alert3)).isEmpty)
        #expect(m.currentTransient == Self.alert1)

        #expect(m.send(.transient(Self.alert4)).isEmpty)
        #expect(m.currentTransient == Self.alert1)

        // Expiry drains queue strictly in FIFO order, scheduling 8 s for each
        let e2 = m.send(.timerFired(.transientExpire))
        #expect(m.presentation == .transient(.systemAlert))
        #expect(m.currentTransient == Self.alert2)
        expectApprox(try #require(scheduledTimers(e2)[.transientExpire]), 8.0)

        let e3 = m.send(.timerFired(.transientExpire))
        #expect(m.presentation == .transient(.systemAlert))
        #expect(m.currentTransient == Self.alert3)
        expectApprox(try #require(scheduledTimers(e3)[.transientExpire]), 8.0)

        let e4 = m.send(.timerFired(.transientExpire))
        #expect(m.presentation == .transient(.systemAlert))
        #expect(m.currentTransient == Self.alert4)
        expectApprox(try #require(scheduledTimers(e4)[.transientExpire]), 8.0)

        // Final expiry returns to rest (.compact)
        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .compact)
        #expect(m.currentTransient == nil)
    }

    @Test func systemAlertQueueCapsAtThreeAndDropsOldestOnOverflow() throws {
        var m = makeMachine()

        // Alert 1 is active; Alerts 2, 3, 4 fill the 3-slot queue
        _ = m.send(.transient(Self.alert1))
        #expect(m.send(.transient(Self.alert2)).isEmpty)
        #expect(m.send(.transient(Self.alert3)).isEmpty)
        #expect(m.send(.transient(Self.alert4)).isEmpty)

        // Alert 5 overflows the 3-slot queue -> oldest queued (Alert 2) dropped -> [3, 4, 5]
        #expect(m.send(.transient(Self.alert5)).isEmpty)
        // Alert 6 overflows again -> oldest queued (Alert 3) dropped -> [4, 5, 6]
        #expect(m.send(.transient(Self.alert6)).isEmpty)
        #expect(m.currentTransient == Self.alert1)

        // Draining must yield Alert 4, then Alert 5, then Alert 6, then idle
        for expected in [Self.alert4, Self.alert5, Self.alert6] {
            let effects = m.send(.timerFired(.transientExpire))
            #expect(m.presentation == .transient(.systemAlert))
            #expect(m.currentTransient == expected)
            expectApprox(try #require(scheduledTimers(effects)[.transientExpire]), 8.0)
        }

        #expect(m.send(.timerFired(.transientExpire)).isEmpty)
        #expect(m.presentation == .idle)
        #expect(m.currentTransient == nil)
    }

    @Test func lowerTierTransientsDoNotInterruptSystemAlertOrDisruptQueue() throws {
        var m = makeMachine()
        _ = m.send(.transient(Self.alert1))
        _ = m.send(.transient(Self.alert2))

        // Tier 1 & Tier 2 events do not preempt Tier 3 systemAlert
        let lowerEvents: [TransientEvent] = [
            .volume(level: 0.5, muted: false),
            .brightness(level: 0.8),
            .charging(isCharging: true, percent: 90),
            .capsLock(on: true),
            .spaceSwitch(index: 2, count: 4, label: nil),
            .inputSource(name: "ABC", shortName: "A"),
        ]
        for lower in lowerEvents {
            #expect(m.send(.transient(lower)).isEmpty)
            #expect(m.presentation == .transient(.systemAlert))
            #expect(m.currentTransient == Self.alert1)
        }

        // Alert 2 still drains next when Alert 1 expires
        let next = m.send(.timerFired(.transientExpire))
        #expect(m.currentTransient == Self.alert2)
        expectApprox(try #require(scheduledTimers(next)[.transientExpire]), 8.0)
    }

    @Test func fullScreenFileDragAndDisableClearActiveAndQueuedSystemAlerts() {
        // 1. Full-screen clears active & queued system alerts
        var mFull = makeMachine()
        _ = mFull.send(.transient(Self.alert1))
        _ = mFull.send(.transient(Self.alert2))
        #expect(cancelledTimers(mFull.send(.fullScreenChanged(true))) == [.transientExpire])
        #expect(mFull.presentation == .idle)
        #expect(mFull.currentTransient == nil)
        #expect(mFull.send(.timerFired(.transientExpire)).isEmpty)
        _ = mFull.send(.fullScreenChanged(false))
        #expect(mFull.presentation == .idle)
        #expect(mFull.currentTransient == nil)

        // 2. File drag clears active & queued system alerts
        var mDrag = makeMachine()
        _ = mDrag.send(.transient(Self.alert1))
        _ = mDrag.send(.transient(Self.alert2))
        #expect(cancelledTimers(mDrag.send(.fileDragApproached)) == [.transientExpire])
        #expect(mDrag.presentation == .dropTarget)
        #expect(mDrag.currentTransient == nil)
        _ = mDrag.send(.fileDragExited)
        #expect(mDrag.presentation == .idle)
        #expect(mDrag.currentTransient == nil)

        // 3. Disabling systemAlert via preferencesChanged dismisses active & prevents queued alerts from showing
        var mPref = makeMachine()
        _ = mPref.send(.transient(Self.alert1))
        _ = mPref.send(.transient(Self.alert2))
        let disableEffects = mPref.send(.preferencesChanged(.init(), disabledPopups: ["systemAlert"]))
        #expect(cancelledTimers(disableEffects) == [.transientExpire])
        #expect(mPref.presentation == .idle)
        #expect(mPref.currentTransient == nil)
        #expect(mPref.send(.transient(Self.alert3)).isEmpty)
        #expect(mPref.currentTransient == nil)
    }

    // MARK: - Hover Pause (transientHover) & Escape Dismissal

    @Test func transientHoverPausesAndReschedulesForTwoSecondsOnInteractiveTransients() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let meeting = CalendarEventInfo(
            id: "m1",
            title: "Sync",
            start: now,
            end: now.addingTimeInterval(1800),
            calendarColor: RGB(r: 0.2, g: 0.5, b: 0.9)
        )
        let activity = ExternalActivity(id: "build", title: "Build", state: .succeeded, updated: now)

        let interactiveEvents: [TransientEvent] = [
            Self.alert1,
            .meetingStarting(meeting),
            .captureStarted(PrivacyUsage(cameraOn: true)),
            .screenshotTaken(url: URL(fileURLWithPath: "/tmp/shot.png")),
            .activityFinished(activity),
        ]

        for event in interactiveEvents {
            #expect(event.kind.hasInteractiveControls == true)

            var m = makeMachine()
            _ = m.send(.transient(event))
            #expect(m.presentation == .transient(event.kind))

            // Hovering cancels transientExpire
            let hoverEffects = m.send(.transientHover(true))
            #expect(cancelledTimers(hoverEffects) == [.transientExpire])
            #expect(m.presentation == .transient(event.kind))
            #expect(m.currentTransient == event)

            // Stale transientExpire while hovered is ignored
            #expect(m.send(.timerFired(.transientExpire)).isEmpty)
            #expect(m.currentTransient == event)

            // Duplicate transientHover(true) is idempotent
            #expect(m.send(.transientHover(true)).isEmpty)

            // Un-hovering reschedules transientExpire for exact 2.0 s
            let unhoverEffects = m.send(.transientHover(false))
            expectApprox(try #require(scheduledTimers(unhoverEffects)[.transientExpire]), 2.0)

            // Re-hovering before the 2 s timer fires pauses again
            let rehoverEffects = m.send(.transientHover(true))
            #expect(cancelledTimers(rehoverEffects) == [.transientExpire])
            #expect(m.send(.timerFired(.transientExpire)).isEmpty)
            #expect(m.currentTransient == event)

            // Un-hover again and let the 2 s timer expire cleanly
            let unhoverAgain = m.send(.transientHover(false))
            expectApprox(try #require(scheduledTimers(unhoverAgain)[.transientExpire]), 2.0)
            #expect(m.send(.timerFired(.transientExpire)).isEmpty)
            #expect(m.presentation == .idle)
            #expect(m.currentTransient == nil)
        }
    }

    @Test func transientHoverDoesNotAffectNonInteractiveTransientsOrIdleState() {
        // Idle / compact with no transient -> no-ops
        var idle = makeMachine()
        #expect(idle.send(.transientHover(true)).isEmpty)
        #expect(idle.send(.transientHover(false)).isEmpty)
        #expect(idle.presentation == .idle)

        let nonInteractiveEvents: [TransientEvent] = [
            .capsLock(on: true),
            .spaceSwitch(index: 1, count: 3, label: nil),
            .volume(level: 0.5, muted: false),
            .brightness(level: 0.5),
            .charging(isCharging: true, percent: 80),
            .lowBattery(percent: 10),
            .bluetoothConnected(name: "AirPods", symbol: "airpods", batteryPercent: 90),
            .inputSource(name: "ABC", shortName: "A"),
        ]

        for event in nonInteractiveEvents {
            #expect(event.kind.hasInteractiveControls == false)

            var m = makeMachine()
            _ = m.send(.transient(event))
            // Hover & un-hover must NOT cancel or reschedule expire
            #expect(m.send(.transientHover(true)).isEmpty)
            #expect(m.send(.transientHover(false)).isEmpty)
            #expect(m.currentTransient == event)

            // Original transientExpire still fires normally
            #expect(m.send(.timerFired(.transientExpire)).isEmpty)
            #expect(m.presentation == .idle)
            #expect(m.currentTransient == nil)
        }
    }

    @Test func hoveringSystemAlertWhileAnotherQueuesPreservesPauseThenAdvancesOnExpiry() throws {
        var m = makeMachine()
        _ = m.send(.transient(Self.alert1))

        // Hover pauses Alert 1
        #expect(cancelledTimers(m.send(.transientHover(true))) == [.transientExpire])

        // Alert 2 arrives while Alert 1 is hovered -> queued, timer remains paused (no schedule)
        #expect(m.send(.transient(Self.alert2)).isEmpty)
        #expect(m.currentTransient == Self.alert1)

        // Un-hover schedules 2 s expiry for Alert 1
        let unhover = m.send(.transientHover(false))
        expectApprox(try #require(scheduledTimers(unhover)[.transientExpire]), 2.0)

        // When Alert 1 expires, Alert 2 is shown with full 8 s duration
        let next = m.send(.timerFired(.transientExpire))
        #expect(m.presentation == .transient(.systemAlert))
        #expect(m.currentTransient == Self.alert2)
        expectApprox(try #require(scheduledTimers(next)[.transientExpire]), 8.0)
    }

    @Test func escapeDismissesSystemAlertBothUnhoveredAndWhileHovered() {
        // 1. Escape while unhovered cancels expire and returns to rest
        var m1 = makeMachine()
        _ = m1.send(.activityChanged(isLive: true))
        _ = m1.send(.transient(Self.alert1))
        let esc1 = m1.send(.escape)
        #expect(cancelledTimers(esc1) == [.transientExpire])
        #expect(m1.presentation == .compact)
        #expect(m1.currentTransient == nil)
        #expect(m1.send(.timerFired(.transientExpire)).isEmpty)

        // 2. Escape while hovered dismisses immediately and subsequent un-hover is a no-op
        var m2 = makeMachine()
        _ = m2.send(.transient(Self.alert1))
        #expect(cancelledTimers(m2.send(.transientHover(true))) == [.transientExpire])
        #expect(m2.send(.escape).isEmpty)
        #expect(m2.presentation == .idle)
        #expect(m2.currentTransient == nil)
        #expect(m2.send(.transientHover(false)).isEmpty)
        #expect(m2.presentation == .idle)
    }

    // MARK: - Concurrency & Value Semantics

    @Test func stateMachineQueueAndHoverConcurrentSendableValueSemantics() async {
        var base = makeMachine()
        _ = base.send(.transient(Self.alert1))
        let snapshot = base

        let outcomes = await withTaskGroup(of: (IslandPresentation, TransientEvent?).self) { group in
            for i in 0..<12 {
                group.addTask {
                    var copy = snapshot
                    if i.isMultiple(of: 2) {
                        _ = copy.send(.transient(Self.alert2))
                        _ = copy.send(.timerFired(.transientExpire))
                    } else {
                        _ = copy.send(.transientHover(true))
                        _ = copy.send(.escape)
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

        #expect(snapshot.currentTransient == Self.alert1)
        #expect(outcomes.filter { $0.0 == .transient(.systemAlert) && $0.1 == Self.alert2 }.count == 6)
        #expect(outcomes.filter { $0.0 == .idle && $0.1 == nil }.count == 6)
    }
}
