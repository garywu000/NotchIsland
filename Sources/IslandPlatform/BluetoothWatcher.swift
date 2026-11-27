import CoreBluetooth
import Foundation
import IOBluetooth
import IOKit
import IslandCore

@MainActor
public final class BluetoothWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    private var observer: ConnectObserver?
    private var registration: IOBluetoothUserNotification?

    public init() {}

    public func start() {
        guard registration == nil else { return }
        switch CBManager.authorization {
        case .allowedAlways: break
        case .notDetermined:
            guard Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") as? String != nil else { return }
        default: return
        }
        let observer = ConnectObserver(self)
        self.observer = observer
        registration = IOBluetoothDevice.register(forConnectNotifications: observer, selector: #selector(ConnectObserver.connected(_:device:)))
    }

    public func stop() {
        registration?.unregister()
        registration = nil
        observer = nil
    }

    isolated deinit { stop(); stream.continuation.finish() }

    // IOBluetooth owns the callback target. Copy the device details before crossing to the main actor.
    private final class ConnectObserver: NSObject, Sendable {
        let deliver: @MainActor @Sendable (ConnectObserver, String, String?) -> Void

        init(_ watcher: BluetoothWatcher) {
            deliver = { [weak watcher] observer, name, address in
                guard let watcher, watcher.observer === observer else { return }
                watcher.stream.continuation.yield(.bluetoothConnected(name: name, symbol: BluetoothWatcher.symbol(for: name),
                                                                      batteryPercent: BluetoothWatcher.batteryPercent(address: address)))
            }
        }

        @objc func connected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
            guard device.deviceClassMajor == kBluetoothDeviceClassMajorAudio ||
                  Int(device.serviceClassMajor) & kBluetoothServiceClassMajorAudio != 0 else { return }
            let name = device.name ?? device.addressString ?? "Headphones"
            let address = device.addressString
            Task { @MainActor in deliver(self, name, address) }
        }
    }

    nonisolated static func symbol(for name: String) -> String {
        let name = name.lowercased()
        if name.contains("airpods") {
            if name.contains("max") { return "airpodsmax" }
            if name.contains("pro") { return "airpods.pro" }
            return "airpods"
        }
        return name.contains("beats") ? "beats.headphones" : "headphones"
    }

    private static func batteryPercent(address: String?) -> Int? {
        guard let address else { return nil }
        let target = address.lowercased().filter(\.isHexDigit)
        guard target.count == 12 else { return nil }
        let match = [kIOPropertyExistsMatchKey: "BatteryPercent"] as CFDictionary
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            func property(_ key: String) -> AnyObject? {
                IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
            }
            guard let percent = property("BatteryPercent") as? Int, (0...100).contains(percent) else { continue }
            for key in ["DeviceAddress", "BluetoothDeviceAddress", "SerialNumber", "BD_ADDR"] {
                let value = property(key)
                if let text = value as? String, text.lowercased().filter(\.isHexDigit) == target { return percent }
                if let data = value as? Data, data.map({ String(format: "%02x", $0) }).joined() == target { return percent }
            }
        }
        return nil
    }
}
