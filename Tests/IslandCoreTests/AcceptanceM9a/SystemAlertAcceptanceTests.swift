import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M9a SystemAlertEvaluator")
struct SystemAlertAcceptanceTests {
    private static let safari = AlertApp(bundleID: "com.apple.Safari", name: "Safari", pid: 1001)
    private static let chrome = AlertApp(bundleID: "com.google.Chrome", name: "Google Chrome", pid: 2002)
    private static let xcode = AlertApp(bundleID: "com.apple.dt.Xcode", name: "Xcode", pid: 3003)
    private static let helperA = AlertApp(bundleID: nil, name: "python3", pid: 4001)
    private static let helperB = AlertApp(bundleID: nil, name: "python3", pid: 4002)

    private func sample(
        _ app: AlertApp,
        cpu: Double,
        isFrontmost: Bool = false
    ) -> CPUSample {
        var resolved = app
        resolved.isFrontmost = isFrontmost
        return CPUSample(app: resolved, cpuPercent: cpu, isFrontmost: isFrontmost)
    }

    /// Feeds `count` consecutive identical CPU samples spaced 10 s apart starting at `startTime`,
    /// returning the final call's alert and asserting all preceding calls returned `nil`.
    @discardableResult
    private func feedSustained(
        evaluator: inout SystemAlertEvaluator,
        samples: [CPUSample],
        count: Int,
        startTime: TimeInterval,
        step: TimeInterval = 10,
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> SystemAlert? {
        precondition(count >= 1)
        for i in 0..<(count - 1) {
            let alert = evaluator.cpu(samples, at: startTime + Double(i) * step)
            #expect(alert == nil, sourceLocation: sourceLocation)
        }
        return evaluator.cpu(samples, at: startTime + Double(count - 1) * step)
    }

    // MARK: - Types & Policy Defaults

    @Test func typesConformancesAndPolicyDefaultsMatchContract() throws {
        // ThermalLevel ordering & Codable round-trip
        #expect(ThermalLevel.nominal < .fair)
        #expect(ThermalLevel.fair < .serious)
        #expect(ThermalLevel.serious < .critical)
        #expect(ThermalLevel.nominal < .critical)

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for level: ThermalLevel in [.nominal, .fair, .serious, .critical] {
            let encoded = try encoder.encode(level)
            #expect(try decoder.decode(ThermalLevel.self, from: encoded) == level)
        }

        // AlertApp defaults and Hashable identity
        let defaultApp = AlertApp(bundleID: "com.example.app", name: "Example", pid: 42)
        #expect(defaultApp.isFrontmost == false)
        let frontApp = AlertApp(bundleID: "com.example.app", name: "Example", pid: 42, isFrontmost: true)
        #expect(frontApp.isFrontmost == true)
        #expect(defaultApp != frontApp)
        #expect(Set([defaultApp, frontApp, Self.helperA, Self.helperB]).count == 4)

        // SystemAlertPolicy defaults
        let policy = SystemAlertPolicy()
        #expect(policy.thermalEnabled == true)
        #expect(policy.memoryEnabled == true)
        #expect(policy.stuckAppEnabled == true)
        #expect(policy.ignoredBundleIDs.isEmpty)
        #expect(policy.cpuThreshold == 95)
        #expect(policy.sustainedSamples == 12)
        #expect(policy.thermalSeriousDelay == 30)
        #expect(policy.untouchedExpiriesToAcknowledge == 2)
        #expect(policy.repeatInterval == 1800)
        #expect(policy.rearmAfterCalm == 120)
        #expect(policy.memoryWarningDelay == 20)

        let evaluator = SystemAlertEvaluator()
        #expect(evaluator.policy == policy)
    }

    // MARK: - Thermal Rules

    @Test func thermalNominalAndFairNeverRaiseAndCriticalRaisesImmediately() {
        var evaluator = SystemAlertEvaluator()

        // Calm levels and idle ticks never raise
        #expect(evaluator.thermalTick(at: 0) == nil)
        #expect(evaluator.thermal(.nominal, at: 10) == nil)
        #expect(evaluator.thermalTick(at: 50) == nil)
        #expect(evaluator.thermal(.fair, at: 60) == nil)
        #expect(evaluator.thermalTick(at: 120) == nil)

        // Critical raises at once without waiting for thermalSeriousDelay or thermalTick
        #expect(evaluator.thermal(.critical, at: 130) == .thermal(.critical, topApp: nil))

        // Top app context is included when set, and cleared when set to nil
        var withTopApp = SystemAlertEvaluator()
        withTopApp.setTopApp(Self.chrome)
        #expect(withTopApp.thermal(.critical, at: 10) == .thermal(.critical, topApp: Self.chrome))
    }

    @Test func thermalSeriousWaitsDelayUsesLatestTopAppAndCancelsOnDropToFairOrNominal() {
        var evaluator = SystemAlertEvaluator()
        evaluator.setTopApp(Self.safari)

        // Entering serious does not raise immediately
        #expect(evaluator.thermal(.serious, at: 100) == nil)
        #expect(evaluator.thermalTick(at: 100) == nil)
        #expect(evaluator.thermalTick(at: 115) == nil)
        // Re-reporting serious while already pending must not reset the 30 s delay
        #expect(evaluator.thermal(.serious, at: 120) == nil)
        #expect(evaluator.thermalTick(at: 129.999) == nil)

        // Updating topApp while pending supplies the latest context on raise
        evaluator.setTopApp(Self.xcode)
        #expect(evaluator.thermalTick(at: 130) == .thermal(.serious, topApp: Self.xcode))

        // Subsequent ticks while still serious do not repeat within repeatInterval
        #expect(evaluator.thermalTick(at: 135) == nil)
        #expect(evaluator.thermalTick(at: 200) == nil)

        // Dropping to fair before thermalSeriousDelay cancels the pending serious alert
        var cancelFair = SystemAlertEvaluator()
        #expect(cancelFair.thermal(.serious, at: 100) == nil)
        #expect(cancelFair.thermal(.fair, at: 120) == nil)
        #expect(cancelFair.thermalTick(at: 135) == nil)
        #expect(cancelFair.thermalTick(at: 200) == nil)

        // Re-entering serious after dropping starts a fresh 30 s delay from the new timestamp
        #expect(cancelFair.thermal(.serious, at: 210) == nil)
        #expect(cancelFair.thermalTick(at: 239.999) == nil)
        #expect(cancelFair.thermalTick(at: 240) == .thermal(.serious, topApp: nil))

        // Dropping to nominal before delay also cancels
        var cancelNominal = SystemAlertEvaluator()
        #expect(cancelNominal.thermal(.serious, at: 50) == nil)
        #expect(cancelNominal.thermal(.nominal, at: 79.5) == nil)
        #expect(cancelNominal.thermalTick(at: 85) == nil)
    }

    @Test func thermalEscalationFromSeriousToCriticalRaisesImmediately() {
        // 1. Escalating while serious is still pending raises critical immediately and clears pending serious
        var pendingEscalation = SystemAlertEvaluator()
        pendingEscalation.setTopApp(Self.chrome)
        #expect(pendingEscalation.thermal(.serious, at: 100) == nil)
        #expect(pendingEscalation.thermal(.critical, at: 110) == .thermal(.critical, topApp: Self.chrome))
        #expect(pendingEscalation.thermalTick(at: 140) == nil)

        // 2. Escalating after serious already raised raises critical immediately (even inside repeatInterval)
        var raisedEscalation = SystemAlertEvaluator()
        #expect(raisedEscalation.thermal(.serious, at: 100) == nil)
        #expect(raisedEscalation.thermalTick(at: 130) == .thermal(.serious, topApp: nil))
        #expect(raisedEscalation.thermal(.critical, at: 145) == .thermal(.critical, topApp: nil))
    }

    @Test func thermalRepeatSuppressionBlocksSameAndLowerLevelsUntilRepeatInterval() {
        var evaluator = SystemAlertEvaluator()

        // Critical raises at t = 100
        #expect(evaluator.thermal(.critical, at: 100) == .thermal(.critical, topApp: nil))

        // Same level (.critical) suppressed before t = 1900 (100 + 1800)
        #expect(evaluator.thermal(.critical, at: 500) == nil)
        #expect(evaluator.thermal(.critical, at: 1899.999) == nil)

        // Lower level (.serious) also suppressed within repeatInterval
        #expect(evaluator.thermal(.serious, at: 600) == nil)
        #expect(evaluator.thermalTick(at: 650) == nil)

        // At exact repeatInterval boundary (100 + 1800 = 1900), critical raises again
        #expect(evaluator.thermal(.critical, at: 1900) == .thermal(.critical, topApp: nil))
        // Immediately suppressed again for another 1800 s
        #expect(evaluator.thermal(.critical, at: 3699) == nil)
        #expect(evaluator.thermal(.critical, at: 3700) == .thermal(.critical, topApp: nil))

        // Serious repeat suppression: brief drop (< rearmAfterCalm) still respects repeatInterval
        var seriousRepeat = SystemAlertEvaluator()
        #expect(seriousRepeat.thermal(.serious, at: 100) == nil)
        #expect(seriousRepeat.thermalTick(at: 130) == .thermal(.serious, topApp: nil))
        // Brief dip to fair at 1850 (50 s < 120 s calm) then back to serious at 1900
        #expect(seriousRepeat.thermal(.fair, at: 1850) == nil)
        #expect(seriousRepeat.thermal(.serious, at: 1900) == nil)
        // Before 130 + 1800 = 1930: still suppressed even though 1929 is < 30 s anyway;
        // check 1930 (both >= 130 + 1800 and >= 1900 + 30) raises
        #expect(seriousRepeat.thermalTick(at: 1929.9) == nil)
        #expect(seriousRepeat.thermalTick(at: 1930) == .thermal(.serious, topApp: nil))
    }

    @Test func thermalRearmRequiresFullCalmDurationAndPreservesCalmAcrossFairAndNominal() {
        // 1. Calm shorter than rearmAfterCalm (119 s < 120 s) must NOT re-arm
        var tooShort = SystemAlertEvaluator()
        #expect(tooShort.thermal(.serious, at: 100) == nil)
        #expect(tooShort.thermalTick(at: 130) == .thermal(.serious, topApp: nil))
        #expect(tooShort.thermal(.fair, at: 200) == nil)
        #expect(tooShort.thermal(.serious, at: 319) == nil) // 119 s calm -> NOT re-armed
        // Even though t = 360 is > 200 + 120, it did not STAY calm for 120 s
        #expect(tooShort.thermalTick(at: 360) == nil)

        // 2. Staying <= fair for exact rearmAfterCalm (120 s) re-arms serious before repeatInterval
        var exactCalm = SystemAlertEvaluator()
        #expect(exactCalm.thermal(.serious, at: 100) == nil)
        #expect(exactCalm.thermalTick(at: 130) == .thermal(.serious, topApp: nil))
        #expect(exactCalm.thermal(.fair, at: 200) == nil)
        // Alternating fair <-> nominal while calm must NOT reset the calm timer
        #expect(exactCalm.thermal(.nominal, at: 260) == nil)
        #expect(exactCalm.thermal(.fair, at: 300) == nil)
        // At t = 320 (exact 120 s <= fair), serious re-arms and waits thermalSeriousDelay (30 s)
        #expect(exactCalm.thermal(.serious, at: 320) == nil)
        #expect(exactCalm.thermalTick(at: 349.9) == nil)
        #expect(exactCalm.thermalTick(at: 350) == .thermal(.serious, topApp: nil))

        // 3. Re-arm after critical allows a lower level (.serious) to raise before repeatInterval
        var afterCritical = SystemAlertEvaluator()
        #expect(afterCritical.thermal(.critical, at: 100) == .thermal(.critical, topApp: nil))
        #expect(afterCritical.thermal(.nominal, at: 150) == nil)
        #expect(afterCritical.thermal(.serious, at: 270) == nil) // 120 s calm -> re-armed
        #expect(afterCritical.thermalTick(at: 300) == .thermal(.serious, topApp: nil))
    }

    @Test func thermalDisabledAlwaysReturnsNilWithoutAffectingMemoryOrCPU() {
        var policy = SystemAlertPolicy()
        policy.thermalEnabled = false
        var evaluator = SystemAlertEvaluator(policy: policy)

        #expect(evaluator.thermal(.critical, at: 10) == nil)
        #expect(evaluator.thermal(.serious, at: 20) == nil)
        #expect(evaluator.thermalTick(at: 60) == nil)

        // Memory and CPU still function normally
        #expect(evaluator.memory(.critical, at: 70) == .memory(.critical, topApp: nil))

        // Disabling mid-pending cancels serious output on tick
        var toggleMidPending = SystemAlertEvaluator()
        #expect(toggleMidPending.thermal(.serious, at: 100) == nil)
        toggleMidPending.policy.thermalEnabled = false
        #expect(toggleMidPending.thermalTick(at: 140) == nil)
    }

    // MARK: - Memory Rules

    @Test func memoryNormalNeverRaisesCriticalRaisesImmediatelyAndWarningWaitsDelay() {
        var evaluator = SystemAlertEvaluator()
        evaluator.setTopApp(Self.chrome)

        // Normal & idle ticks never raise
        #expect(evaluator.memoryTick(at: 0) == nil)
        #expect(evaluator.memory(.normal, at: 10) == nil)
        #expect(evaluator.memoryTick(at: 50) == nil)

        // Warning waits memoryWarningDelay (20 s)
        #expect(evaluator.memory(.warning, at: 100) == nil)
        #expect(evaluator.memoryTick(at: 100) == nil)
        // Re-reporting warning while pending must not reset start time
        #expect(evaluator.memory(.warning, at: 110) == nil)
        #expect(evaluator.memoryTick(at: 119.999) == nil)
        #expect(evaluator.memoryTick(at: 120) == .memory(.warning, topApp: Self.chrome))
        // Does not repeat on subsequent ticks
        #expect(evaluator.memoryTick(at: 130) == nil)

        // Critical raises immediately without waiting
        var crit = SystemAlertEvaluator()
        crit.setTopApp(Self.safari)
        #expect(crit.memory(.critical, at: 10) == .memory(.critical, topApp: Self.safari))
    }

    @Test func memoryNormalClearsPendingWarningAndEscalationToCriticalRaisesImmediately() {
        // 1. Normal clears pending warning
        var cancelEval = SystemAlertEvaluator()
        #expect(cancelEval.memory(.warning, at: 100) == nil)
        #expect(cancelEval.memory(.normal, at: 115) == nil)
        #expect(cancelEval.memoryTick(at: 125) == nil)
        // Re-entering warning starts a fresh 20 s delay
        #expect(cancelEval.memory(.warning, at: 130) == nil)
        #expect(cancelEval.memoryTick(at: 149.9) == nil)
        #expect(cancelEval.memoryTick(at: 150) == .memory(.warning, topApp: nil))

        // 2. Escalation from pending warning -> critical raises immediately and clears pending warning
        var pendingEsc = SystemAlertEvaluator()
        #expect(pendingEsc.memory(.warning, at: 100) == nil)
        #expect(pendingEsc.memory(.critical, at: 105) == .memory(.critical, topApp: nil))
        #expect(pendingEsc.memoryTick(at: 130) == nil)

        // 3. Escalation from raised warning -> critical within repeatInterval raises immediately
        var raisedEsc = SystemAlertEvaluator()
        #expect(raisedEsc.memory(.warning, at: 100) == nil)
        #expect(raisedEsc.memoryTick(at: 120) == .memory(.warning, topApp: nil))
        #expect(raisedEsc.memory(.critical, at: 125) == .memory(.critical, topApp: nil))
    }

    @Test func memoryRepeatSuppressionRearmAfterCalmAndDisabled() {
        // 1. Repeat suppression for same & lower level
        var repeatEval = SystemAlertEvaluator()
        #expect(repeatEval.memory(.critical, at: 100) == .memory(.critical, topApp: nil))
        #expect(repeatEval.memory(.critical, at: 1899.9) == nil)
        #expect(repeatEval.memory(.warning, at: 500) == nil)
        #expect(repeatEval.memoryTick(at: 530) == nil)
        #expect(repeatEval.memory(.critical, at: 1900) == .memory(.critical, topApp: nil))

        // 2. Calm shorter than rearmAfterCalm (119 s) does NOT re-arm
        var shortCalm = SystemAlertEvaluator()
        #expect(shortCalm.memory(.warning, at: 100) == nil)
        #expect(shortCalm.memoryTick(at: 120) == .memory(.warning, topApp: nil))
        #expect(shortCalm.memory(.normal, at: 200) == nil)
        #expect(shortCalm.memory(.warning, at: 319) == nil)
        #expect(shortCalm.memoryTick(at: 350) == nil)

        // 3. Exact 120 s calm (with repeated .normal calls) DOES re-arm
        var fullCalm = SystemAlertEvaluator()
        #expect(fullCalm.memory(.warning, at: 100) == nil)
        #expect(fullCalm.memoryTick(at: 120) == .memory(.warning, topApp: nil))
        #expect(fullCalm.memory(.normal, at: 200) == nil)
        #expect(fullCalm.memory(.normal, at: 260) == nil) // repeated normal must not reset calm start
        #expect(fullCalm.memory(.warning, at: 320) == nil)
        #expect(fullCalm.memoryTick(at: 339.9) == nil)
        #expect(fullCalm.memoryTick(at: 340) == .memory(.warning, topApp: nil))

        // 4. Disabled memory policy always returns nil, leaving thermal unaffected
        var policy = SystemAlertPolicy()
        policy.memoryEnabled = false
        var disabled = SystemAlertEvaluator(policy: policy)
        #expect(disabled.memory(.critical, at: 10) == nil)
        #expect(disabled.memory(.warning, at: 20) == nil)
        #expect(disabled.memoryTick(at: 60) == nil)
        #expect(disabled.thermal(.critical, at: 70) == .thermal(.critical, topApp: nil))
    }

    // MARK: - CPU (Stuck App) Rules

    @Test func cpuStuckAppThresholdRoundingAndConsecutiveResetRules() {
        // 1. Exact threshold (95.0) across exact sustainedSamples (12) raises on sample 12
        var exact = SystemAlertEvaluator()
        let alert = feedSustained(
            evaluator: &exact,
            samples: [sample(Self.safari, cpu: 95.0)],
            count: 12,
            startTime: 100
        )
        #expect(alert == .stuckApp(Self.safari, cpuPercent: 95))

        // 2. Rounding and >100% CPU values
        var roundingDown = SystemAlertEvaluator()
        let down = feedSustained(
            evaluator: &roundingDown,
            samples: [sample(Self.chrome, cpu: 95.4)],
            count: 12,
            startTime: 100
        )
        #expect(down == .stuckApp(Self.chrome, cpuPercent: 95))

        var roundingUp = SystemAlertEvaluator()
        let up = feedSustained(
            evaluator: &roundingUp,
            samples: [sample(Self.xcode, cpu: 187.6)],
            count: 12,
            startTime: 100
        )
        #expect(up == .stuckApp(Self.xcode, cpuPercent: 188))

        // 3. Single dip just below threshold (94.99) resets streak
        var dipReset = SystemAlertEvaluator()
        for i in 0..<11 {
            #expect(dipReset.cpu([sample(Self.safari, cpu: 120)], at: Double(i * 10)) == nil)
        }
        #expect(dipReset.cpu([sample(Self.safari, cpu: 94.99)], at: 110) == nil)
        // Needs a full fresh 12 consecutive samples now
        let afterDip = feedSustained(
            evaluator: &dipReset,
            samples: [sample(Self.safari, cpu: 120)],
            count: 12,
            startTime: 120
        )
        #expect(afterDip == .stuckApp(Self.safari, cpuPercent: 120))

        // 4. App missing from a call (or empty sample array) resets streak
        var missingReset = SystemAlertEvaluator()
        for i in 0..<11 {
            #expect(missingReset.cpu([sample(Self.safari, cpu: 110)], at: Double(i * 10)) == nil)
        }
        #expect(missingReset.cpu([], at: 110) == nil)
        let afterMissing = feedSustained(
            evaluator: &missingReset,
            samples: [sample(Self.safari, cpu: 110)],
            count: 12,
            startTime: 120
        )
        #expect(afterMissing == .stuckApp(Self.safari, cpuPercent: 110))

        // 5. Invalid/non-positive CPU values (0, negative, NaN) never qualify and reset streaks
        for badCPU: Double in [0.0, -50.0, .nan] {
            var badEval = SystemAlertEvaluator()
            for i in 0..<11 {
                #expect(badEval.cpu([sample(Self.safari, cpu: 100)], at: Double(i * 10)) == nil)
            }
            #expect(badEval.cpu([sample(Self.safari, cpu: badCPU)], at: 110) == nil)
            // Must not fire on next single high sample (streak was reset)
            #expect(badEval.cpu([sample(Self.safari, cpu: 100)], at: 120) == nil)
        }
    }

    @Test func cpuUnbundledProcessesKeyedByPIDAndIndependentOfName() {
        var evaluator = SystemAlertEvaluator()

        // helperA (pid 4001) and helperB (pid 4002) both have bundleID == nil and name == "python3".
        // Feeding helperA for 6 samples and helperB for 6 samples must NOT combine into 12!
        for i in 0..<6 {
            #expect(evaluator.cpu([sample(Self.helperA, cpu: 130)], at: Double(i * 10)) == nil)
        }
        for i in 6..<12 {
            #expect(evaluator.cpu([sample(Self.helperB, cpu: 130)], at: Double(i * 10)) == nil)
        }

        // Continuing helperB for 6 more samples (12 consecutive for pid 4002) raises for helperB
        let alertB = feedSustained(
            evaluator: &evaluator,
            samples: [sample(Self.helperB, cpu: 130)],
            count: 6,
            startTime: 120
        )
        #expect(alertB == .stuckApp(Self.helperB, cpuPercent: 130))

        // Acknowledging pid 4002 must not suppress pid 4001
        evaluator.acknowledge(pid: Self.helperB.pid)
        let alertA = feedSustained(
            evaluator: &evaluator,
            samples: [sample(Self.helperA, cpu: 140), sample(Self.helperB, cpu: 150)],
            count: 12,
            startTime: 200
        )
        #expect(alertA == .stuckApp(Self.helperA, cpuPercent: 140))
    }

    @Test func cpuNeverRaisesForFrontmostOrIgnoredBundleIDs() {
        var policy = SystemAlertPolicy()
        policy.ignoredBundleIDs = [Self.xcode.bundleID!]
        var evaluator = SystemAlertEvaluator(policy: policy)

        // Frontmost app never raises even after 20 consecutive high-CPU samples
        for i in 0..<20 {
            let alert = evaluator.cpu([
                sample(Self.safari, cpu: 250, isFrontmost: true),
                sample(Self.xcode, cpu: 220, isFrontmost: false),
            ], at: Double(i * 10))
            #expect(alert == nil)
        }

        // Frontmost sample on CPUSample suppresses even if AlertApp.isFrontmost is false
        var frontFlagOnly = SystemAlertEvaluator()
        for i in 0..<15 {
            let s = CPUSample(app: Self.safari, cpuPercent: 180, isFrontmost: true)
            #expect(frontFlagOnly.cpu([s], at: Double(i * 10)) == nil)
        }

        // Unbundled process is unaffected by ignoredBundleIDs
        let unbundledAlert = feedSustained(
            evaluator: &evaluator,
            samples: [sample(Self.helperA, cpu: 110)],
            count: 12,
            startTime: 300
        )
        #expect(unbundledAlert == .stuckApp(Self.helperA, cpuPercent: 110))

        // Adding a bundle ID to ignoredBundleIDs mid-streak prevents raising
        var dynamicIgnore = SystemAlertEvaluator()
        for i in 0..<11 {
            #expect(dynamicIgnore.cpu([sample(Self.chrome, cpu: 120)], at: Double(i * 10)) == nil)
        }
        dynamicIgnore.policy.ignoredBundleIDs.insert(Self.chrome.bundleID!)
        #expect(dynamicIgnore.cpu([sample(Self.chrome, cpu: 120)], at: 110) == nil)
    }

    @Test func cpuAcknowledgeSuppressesPIDUntilBundleRestartsWithNewPID() {
        var evaluator = SystemAlertEvaluator()

        // First alert for Safari (pid 1001) at t = 110
        let first = feedSustained(
            evaluator: &evaluator,
            samples: [sample(Self.safari, cpu: 140)],
            count: 12,
            startTime: 0
        )
        #expect(first == .stuckApp(Self.safari, cpuPercent: 140))

        // Acknowledge pid 1001 (idempotent repeat & unknown PID are safe no-ops)
        evaluator.acknowledge(pid: Self.safari.pid)
        evaluator.acknowledge(pid: Self.safari.pid)
        evaluator.acknowledge(pid: 99999)

        // Even well past repeatInterval (t = 3000+), pid 1001 never raises again
        for i in 0..<15 {
            #expect(evaluator.cpu([sample(Self.safari, cpu: 140)], at: 3000 + Double(i * 10)) == nil)
        }

        // Same bundle restarts with a different PID (pid 1999) -> allowed to raise again
        let restartedSafari = AlertApp(bundleID: Self.safari.bundleID, name: "Safari", pid: 1999)
        let restartedAlert = feedSustained(
            evaluator: &evaluator,
            samples: [sample(restartedSafari, cpu: 135)],
            count: 12,
            startTime: 4000
        )
        #expect(restartedAlert == .stuckApp(restartedSafari, cpuPercent: 135))
    }

    @Test func cpuExpiredUntouchedAcknowledgesAfterConfiguredCount() {
        var evaluator = SystemAlertEvaluator() // untouchedExpiriesToAcknowledge == 2

        // 1st alert at t = 110
        let first = feedSustained(
            evaluator: &evaluator,
            samples: [sample(Self.chrome, cpu: 150)],
            count: 12,
            startTime: 0
        )
        #expect(first == .stuckApp(Self.chrome, cpuPercent: 150))

        // 1st untouched expiry (< 2): NOT yet acknowledged
        evaluator.expiredUntouched(pid: Self.chrome.pid)

        // After repeatInterval (t >= 110 + 1800 = 1910), same PID can raise a 2nd time
        let second = feedSustained(
            evaluator: &evaluator,
            samples: [sample(Self.chrome, cpu: 150)],
            count: 12,
            startTime: 2000
        )
        #expect(second == .stuckApp(Self.chrome, cpuPercent: 150))

        // 2nd untouched expiry (== 2): PID now counts as acknowledged
        evaluator.expiredUntouched(pid: Self.chrome.pid)

        // Well past another repeatInterval: same PID stays silenced
        for i in 0..<15 {
            #expect(evaluator.cpu([sample(Self.chrome, cpu: 150)], at: 5000 + Double(i * 10)) == nil)
        }

        // Restarted bundle with new PID raises again
        let newChrome = AlertApp(bundleID: Self.chrome.bundleID, name: "Google Chrome", pid: 2999)
        let afterRestart = feedSustained(
            evaluator: &evaluator,
            samples: [sample(newChrome, cpu: 160)],
            count: 12,
            startTime: 6000
        )
        #expect(afterRestart == .stuckApp(newChrome, cpuPercent: 160))

        // Custom untouchedExpiriesToAcknowledge == 1 acknowledges on first untouched expiry
        var strictPolicy = SystemAlertPolicy()
        strictPolicy.untouchedExpiriesToAcknowledge = 1
        var strictEval = SystemAlertEvaluator(policy: strictPolicy)
        let strictFirst = feedSustained(
            evaluator: &strictEval,
            samples: [sample(Self.safari, cpu: 110)],
            count: 12,
            startTime: 0
        )
        #expect(strictFirst == .stuckApp(Self.safari, cpuPercent: 110))
        strictEval.expiredUntouched(pid: Self.safari.pid)
        for i in 0..<15 {
            #expect(strictEval.cpu([sample(Self.safari, cpu: 110)], at: 3000 + Double(i * 10)) == nil)
        }
    }

    @Test func cpuRepeatIntervalSuppressesSameAppWithoutBlockingOtherApps() {
        var evaluator = SystemAlertEvaluator()

        // Safari raises at t = 110
        let first = feedSustained(
            evaluator: &evaluator,
            samples: [sample(Self.safari, cpu: 130)],
            count: 12,
            startTime: 0
        )
        #expect(first == .stuckApp(Self.safari, cpuPercent: 130))

        // Still suppressed right before t = 110 + 1800 = 1910
        #expect(evaluator.cpu([sample(Self.safari, cpu: 130)], at: 500) == nil)
        #expect(evaluator.cpu([sample(Self.safari, cpu: 130)], at: 1909.9) == nil)

        // Meanwhile, a different app (Chrome) is NOT blocked by Safari's repeatInterval
        let chromeAlert = feedSustained(
            evaluator: &evaluator,
            samples: [sample(Self.safari, cpu: 130), sample(Self.chrome, cpu: 115)],
            count: 12,
            startTime: 200
        )
        #expect(chromeAlert == .stuckApp(Self.chrome, cpuPercent: 115))

        // At exact t = 1910 (after sustained high samples), Safari can raise again
        var cleanRepeat = SystemAlertEvaluator()
        #expect(
            feedSustained(evaluator: &cleanRepeat, samples: [sample(Self.safari, cpu: 130)], count: 12, startTime: 0)
                == .stuckApp(Self.safari, cpuPercent: 130)
        )
        for i in 0..<11 {
            #expect(cleanRepeat.cpu([sample(Self.safari, cpu: 130)], at: 1800 + Double(i * 10)) == nil)
        }
        // Sample 12 at t = 1910 (exact 110 + 1800) raises again
        #expect(cleanRepeat.cpu([sample(Self.safari, cpu: 130)], at: 1910) == .stuckApp(Self.safari, cpuPercent: 130))
    }

    @Test func cpuMultipleQualifyingAppsPicksHighestCPUAndSkipsDisqualifiedApps() {
        var policy = SystemAlertPolicy()
        policy.ignoredBundleIDs = [Self.xcode.bundleID!]
        var evaluator = SystemAlertEvaluator(policy: policy)

        // All four run hot together for 12 samples:
        // - helperB: 300% (frontmost -> disqualified)
        // - xcode: 260% (ignored -> disqualified)
        // - chrome: 190% (qualifies, highest eligible!)
        // - safari: 140% (qualifies, runner-up)
        let batch = [
            sample(Self.safari, cpu: 140),
            sample(Self.chrome, cpu: 190),
            sample(Self.xcode, cpu: 260),
            sample(Self.helperB, cpu: 300, isFrontmost: true),
        ]
        let winner = feedSustained(evaluator: &evaluator, samples: batch, count: 12, startTime: 0)
        #expect(winner == .stuckApp(Self.chrome, cpuPercent: 190))

        // On the next call, Chrome is now in its repeatInterval, so Safari (still sustained) wins
        let runnerUp = evaluator.cpu(batch, at: 120)
        #expect(runnerUp == .stuckApp(Self.safari, cpuPercent: 140))

        // Subsequent call: all eligible apps are now in repeatInterval -> nil
        #expect(evaluator.cpu(batch, at: 130) == nil)
    }

    @Test func cpuDisabledAlwaysReturnsNil() {
        var policy = SystemAlertPolicy()
        policy.stuckAppEnabled = false
        var evaluator = SystemAlertEvaluator(policy: policy)

        for i in 0..<20 {
            #expect(evaluator.cpu([sample(Self.chrome, cpu: 200)], at: Double(i * 10)) == nil)
        }
    }

    // MARK: - Determinism (No Clock Reads) & Concurrency

    @Test func identicalInputsAtArbitraryMonotonicTimesProduceIdenticalOutputs() {
        func runTrace(baseTime: TimeInterval) -> [SystemAlert?] {
            var eval = SystemAlertEvaluator()
            eval.setTopApp(Self.chrome)
            var results: [SystemAlert?] = []
            results.append(eval.thermal(.serious, at: baseTime))
            results.append(eval.thermalTick(at: baseTime + 29))
            results.append(eval.thermalTick(at: baseTime + 30))
            results.append(eval.memory(.warning, at: baseTime + 40))
            results.append(eval.memoryTick(at: baseTime + 60))
            for i in 0..<12 {
                results.append(eval.cpu([sample(Self.safari, cpu: 105)], at: baseTime + 100 + Double(i * 10)))
            }
            return results
        }

        let traceZero = runTrace(baseTime: 0)
        let traceHuge = runTrace(baseTime: 9_999_999)
        let traceRepeat = runTrace(baseTime: 0)

        #expect(traceZero == traceHuge)
        #expect(traceZero == traceRepeat)
    }

    @Test func evaluatorSendableValueSemanticsUnderConcurrency() async {
        var base = SystemAlertEvaluator()
        base.setTopApp(Self.safari)
        // Advance Safari to 11 samples (one shy of firing)
        for i in 0..<11 {
            _ = base.cpu([sample(Self.safari, cpu: 120)], at: Double(i * 10))
        }
        let snapshot = base

        let outcomes = await withTaskGroup(of: SystemAlert?.self) { group in
            for i in 0..<16 {
                group.addTask {
                    var copy = snapshot
                    if i.isMultiple(of: 2) {
                        return copy.cpu([CPUSample(app: Self.safari, cpuPercent: 120, isFrontmost: false)], at: 110)
                    } else {
                        return copy.thermal(.critical, at: 110)
                    }
                }
            }
            var collected: [SystemAlert?] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        #expect(outcomes.filter { $0 == .stuckApp(Self.safari, cpuPercent: 120) }.count == 8)
        #expect(outcomes.filter { $0 == .thermal(.critical, topApp: Self.safari) }.count == 8)
    }
}
