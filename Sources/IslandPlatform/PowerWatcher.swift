import Foundation
import IOKit.ps
import IslandCore

struct PowerReading {
    let onAC: Bool
    let percent: Int

    func changes(from previous: Self?) -> [TransientEvent] {
        guard let previous else { return [] }
        var changes: [TransientEvent] = []
        if onAC != previous.onAC {
            changes.append(.charging(isCharging: onAC, percent: percent))
        }
        if !onAC && [20, 10, 5].contains(where: { previous.percent > $0 && percent <= $0 }) {
            changes.append(.lowBattery(percent: percent))
        }
        return changes
    }
}

@MainActor
public final class PowerWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    private var source: CFRunLoopSource?
    private var previous: PowerReading?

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
        previous = nil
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
            let reading = PowerReading(onAC: state == kIOPSACPowerValue, percent: current * 100 / max)
            for change in reading.changes(from: previous) { stream.continuation.yield(change) }
            previous = reading
            return
        }
    }
}
