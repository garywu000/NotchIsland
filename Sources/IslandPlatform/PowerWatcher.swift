import Foundation
import IOKit.ps
import IslandCore

struct PowerReading {
    let onAC: Bool
    let percent: Int
    var isCharging: Bool? = nil
    var isCharged: Bool? = nil

    fileprivate var chargerState: ChargerState? {
        guard onAC else { return nil }
        if percent == 100 || isCharged == true { return .full }
        if let isCharging { return isCharging ? .charging : .holding }
        return nil
    }

    fileprivate enum ChargerState { case full, holding, charging }

    func changes(from previous: Self?) -> [TransientEvent] {
        changes(from: previous, confirmedChargerState: previous?.chargerState)
    }

    fileprivate func changes(from previous: Self?, confirmedChargerState: ChargerState?) -> [TransientEvent] {
        guard let previous else { return [] }
        var changes: [TransientEvent] = []
        if onAC != previous.onAC {
            changes.append(.charging(isCharging: onAC, percent: percent))
        }
        if chargerState != confirmedChargerState {
            switch chargerState {
            case .full: changes.append(.fullyCharged(percent: percent))
            case .holding: changes.append(.notCharging(percent: percent))
            case .charging, nil: break
            }
        }
        if !onAC && [20, 10, 5].contains(where: { previous.percent > $0 && percent <= $0 }) {
            changes.append(.lowBattery(percent: percent))
        }
        return changes
    }
}

/// Keep source/percentage readings current while retaining confirmed charger telemetry
/// throughout an AC session. Unplugging resets the charger-state baseline.
struct PowerTransitions {
    private var previous: PowerReading?
    private var confirmedChargerState: PowerReading.ChargerState?
    /// When the charger was plugged in during this run (nil if we started on AC).
    private var pluggedInAt: Date?
    /// Right after plug-in macOS briefly reports "not charging" while the charger negotiates. Holding
    /// (Optimized Charging) is only believed after this grace period (user report: "Not Charging" on plug-in).
    static let plugInGrace: TimeInterval = 30

    mutating func update(_ reading: PowerReading, now: Date = Date()) -> [TransientEvent] {
        if reading.onAC, previous?.onAC == false { pluggedInAt = now }
        if !reading.onAC { pluggedInAt = nil }
        let settling = pluggedInAt.map { now.timeIntervalSince($0) < Self.plugInGrace } ?? false
        // During the grace period a "holding" reading is neither announced nor confirmed.
        let holdingTooEarly = settling && reading.chargerState == .holding
        // Some batteries omit IsCharged between two full readings below 100%.
        let uncertainFull = confirmedChargerState == .full && reading.isCharged == nil && reading.chargerState == .holding
        var changes = reading.changes(from: previous, confirmedChargerState: confirmedChargerState)
        if holdingTooEarly || uncertainFull { changes.removeAll { if case .notCharging = $0 { true } else { false } } }
        if !reading.onAC { confirmedChargerState = nil }
        else if let state = reading.chargerState, !holdingTooEarly, !uncertainFull { confirmedChargerState = state }
        previous = reading
        return changes
    }
}

@MainActor
public final class PowerWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    private var source: CFRunLoopSource?
    private var transitions = PowerTransitions()
    /// The internal battery's charge after each power change (nil on a Mac without one). For the idle wings.
    public var onPercent: ((Int?) -> Void)?

    public init() {}

    public func start() {
        guard source == nil else { return }
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let watcher = Unmanaged<PowerWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.refresh() }
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        else { return }
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        refresh()
    }

    public func stop() {
        if let source { CFRunLoopSourceInvalidate(source) }
        source = nil
        transitions = PowerTransitions()
    }

    isolated deinit { stop(); stream.continuation.finish() }

    private func refresh() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in sources {
            guard let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType, data[kIOPSIsPresentKey] as? Bool != false,
                  let state = data[kIOPSPowerSourceStateKey] as? String, [kIOPSACPowerValue, kIOPSBatteryPowerValue].contains(state),
                  let current = data[kIOPSCurrentCapacityKey] as? Int, let max = data[kIOPSMaxCapacityKey] as? Int,
                  max > 0, (0...max).contains(current) else { continue }
            let reading = PowerReading(onAC: state == kIOPSACPowerValue, percent: current * 100 / max,
                                       isCharging: data[kIOPSIsChargingKey] as? Bool,
                                       isCharged: data[kIOPSIsChargedKey] as? Bool)
            for change in transitions.update(reading) { stream.continuation.yield(change) }
            onPercent?(reading.percent)
            return
        }
        onPercent?(nil)
    }
}
