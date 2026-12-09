import CoreBluetooth
import Foundation
import IOBluetooth
import IOKit
import IslandCore
import Observation

/// Battery levels of connected accessories, read only while the open island shows them (every 30 s, plus once
/// when it opens). AirPods come from Bluetooth (only if the Bluetooth permission was already given; this never
/// asks); Magic Keyboard, Mouse and Trackpad come from the IO registry, which needs no permission.
@MainActor @Observable
public final class DeviceBatteryService {
    public private(set) var devices: [DeviceBattery] = []
    @ObservationIgnored public private(set) var lastReadMicroseconds = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var fixture = false
    @ObservationIgnored private var firstRead: Task<Void, Never>?
    @ObservationIgnored private var reading = false

    public init() {}

    public func addViewer() { viewers += 1; if viewers == 1 { start() } }
    public func removeViewer() { viewers = max(0, viewers - 1); if viewers == 0 { stop() } }

    private func start() {
        guard timer == nil else { return }
        // A read costs ~4–8 ms on the main thread (measured). Show the last levels at once and read after the
        // island's opening spring, so the read never lands inside the animation (Codex review r1 #3).
        firstRead?.cancel()
        firstRead = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 5
        // Default mode: no hardware reads while the user is scrolling or dragging (Codex review r2 #4).
        RunLoop.main.add(timer, forMode: .default)
        self.timer = timer
    }

    private func stop() {
        firstRead?.cancel()
        firstRead = nil
        timer?.invalidate()
        timer = nil
    }

    isolated deinit { stop() }

    /// Reads the hardware only while something shows the result (Codex review r1 #5); `force` is for debugging.
    /// The IO registry walk runs off the main thread; Bluetooth stays on main, where IOBluetooth expects it
    /// (Codex review r2 #4). `lastReadMicroseconds` is the main-thread part.
    public func refresh(force: Bool = false) {
        guard !fixture, force || viewers > 0, !reading else { return }
        reading = true
        let started = DispatchTime.now().uptimeNanoseconds
        let bluetooth = Self.bluetoothDevices()
        lastReadMicroseconds = Int((DispatchTime.now().uptimeNanoseconds - started) / 1000)
        Task { @MainActor [weak self] in
            let registry = await Task.detached(priority: .utility) { Self.registryDevices() }.value
            guard let self else { return }
            self.reading = false
            guard !self.fixture, force || self.viewers > 0 else { return }
            let next = DeviceBatteryRules.merged(bluetooth, registry)
            if next != self.devices { self.devices = next }
        }
    }

    /// Debug renders: fixed sample devices instead of real ones.
    public func injectSample(_ on: Bool) {
        fixture = on
        devices = on ? [
            DeviceBattery(id: "a", name: "AirPods Pro", symbol: "airpods.pro", left: 86, right: 87, caseLevel: 54),
            DeviceBattery(id: "k", name: "Magic Keyboard", symbol: "keyboard", level: 72),
            DeviceBattery(id: "m", name: "Magic Mouse", symbol: "magicmouse", level: 18),
        ] : []
        if !on { devices = []; refresh() }
    }

    private static func bluetoothDevices() -> [DeviceBattery] {
        guard CBManager.authorization == .allowedAlways else { return [] }
        let connected = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter { $0.isConnected() }
        var out: [DeviceBattery] = []
        for device in connected {
            let name = device.name ?? "Accessory"
            let read = { (key: String) in BluetoothWatcher.batteryProperty(device, key) }
            let entry = DeviceBattery(
                id: BluetoothWatcher.normalizedAddress(device.addressString) ?? name,
                name: name, symbol: DeviceBatteryRules.symbol(name: name),
                level: read("batteryPercentSingle") ?? read("batteryPercentCombined"),
                left: read("batteryPercentLeft"), right: read("batteryPercentRight"), caseLevel: read("batteryPercentCase"))
            if entry.headline != nil { out.append(entry) }
        }
        return out
    }

    nonisolated private static func registryDevices() -> [DeviceBattery] {
        let match = [kIOPropertyExistsMatchKey: "BatteryPercent"] as CFDictionary
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [DeviceBattery] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            func property(_ key: String) -> AnyObject? {
                IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
            }
            guard let name = property("Product") as? String, !name.isEmpty,
                  let percent = property("BatteryPercent") as? Int else { continue }
            var id = name
            for key in ["DeviceAddress", "BluetoothDeviceAddress", "SerialNumber"] {
                if let text = property(key) as? String, let address = BluetoothWatcher.normalizedAddress(text) { id = address; break }
            }
            out.append(DeviceBattery(id: id, name: name, symbol: DeviceBatteryRules.symbol(name: name), level: percent))
        }
        return out
    }
}
