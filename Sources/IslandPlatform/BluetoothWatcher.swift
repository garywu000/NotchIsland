import CoreBluetooth
import Foundation
import IOBluetooth
import IOKit
import ObjectiveC.runtime
import IslandCore

@MainActor
public final class BluetoothWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    private let batteryStream = AsyncStream<TransientEvent>.makeStream()
    public var batteryUpdates: AsyncStream<TransientEvent> { batteryStream.stream }
    private var outputListener: AudioPropertyListener?
    private var lastOutput: OutputDevice?
    private var lastNotification: (name: String, address: String?, time: TimeInterval)?
    private var batteryTask: Task<Void, Never>?
    private var observer: ConnectObserver?
    private var registration: IOBluetoothUserNotification?
    private var permissionRequest: CBCentralManager?

    public init() {}

    public func start(requestPermission: Bool = false) {
        if outputListener == nil {
            lastOutput = OutputDevice.current
            outputListener = AudioPropertyListener(OutputDevice.system, OutputDevice.defaultOutput) { [weak self] in
                self?.outputChanged()
            }
        }
        guard registration == nil else { return }
        switch CBManager.authorization {
        case .allowedAlways: break
        case .notDetermined:
            guard requestPermission, Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") as? String != nil else { return }
            permissionRequest = CBCentralManager(delegate: nil, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            return
        default: return
        }
        permissionRequest = nil
        let observer = ConnectObserver(self)
        self.observer = observer
        registration = IOBluetoothDevice.register(forConnectNotifications: observer, selector: #selector(ConnectObserver.connected(_:device:)))
    }

    public func stop() {
        batteryTask?.cancel()
        batteryTask = nil
        outputListener = nil
        lastOutput = nil
        lastNotification = nil
        registration?.unregister()
        registration = nil
        permissionRequest = nil
        observer = nil
    }

    isolated deinit { stop(); stream.continuation.finish(); batteryStream.continuation.finish() }

    // IOBluetooth owns the callback target. Copy the device details before crossing to the main actor.
    private final class ConnectObserver: NSObject, Sendable {
        let deliver: @MainActor @Sendable (ConnectObserver, String, String?) -> Void

        init(_ watcher: BluetoothWatcher) {
            deliver = { [weak watcher] observer, name, address in
                guard let watcher, watcher.observer === observer else { return }
                watcher.announce(name: name, address: address)
            }
        }

        @objc func connected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
            let name = device.name ?? device.addressString ?? "Headphones"
            guard device.deviceClassMajor == kBluetoothDeviceClassMajorAudio ||
                  Int(device.serviceClassMajor) & kBluetoothServiceClassMajorAudio != 0 ||
                  name.lowercased().contains("airpods") else { return }
            let address = device.addressString
            Task { @MainActor in deliver(self, name, address) }
        }
    }

    private func outputChanged() {
        let output = OutputDevice.current
        guard output != lastOutput else { return }
        lastOutput = output
        guard let output, output.isBluetooth, let name = output.name else { return }
        let device = CBManager.authorization == .allowedAlways ? Self.connectedDevice(name: name, address: nil, uid: output.uid) : nil
        announce(name: device?.name ?? name, address: device?.addressString)
    }

    private func announce(name: String, address: String?) {
        let now = ProcessInfo.processInfo.systemUptime
        // The Bluetooth connection and the audio route change can describe the same event.
        if let last = lastNotification, now - last.time < 3,
           Self.sameDevice(name: name, address: address, otherName: last.name, otherAddress: last.address) { return }
        lastNotification = (name, address, now)
        batteryTask?.cancel()
        let symbol = Self.symbol(for: name)
        let initial = Self.batteryPercent(name: name, address: address)
        stream.continuation.yield(.bluetoothConnected(name: name, symbol: symbol, batteryPercent: initial))
        // AirPods may report their charge after the connection notification. Refresh the visible
        // ring in place without replaying the connection animation or extending its duration.
        batteryTask = Task { [weak self] in
            var previous = initial
            for delay in [350, 500, 700, 900] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                if let percent = Self.batteryPercent(name: name, address: address), percent != previous {
                    previous = percent
                    self.batteryStream.continuation.yield(.bluetoothConnected(name: name, symbol: symbol, batteryPercent: percent))
                }
            }
        }
    }

    nonisolated static func normalizedAddress(_ address: String?) -> String? {
        guard let address else { return nil }
        let normalized = address.lowercased().filter(\.isHexDigit)
        return normalized.count == 12 ? normalized : nil
    }

    nonisolated static func sameDevice(name: String, address: String?, otherName: String, otherAddress: String?) -> Bool {
        if let a = normalizedAddress(address), let b = normalizedAddress(otherAddress) { return a == b }
        return name.caseInsensitiveCompare(otherName) == .orderedSame
    }

    private static func connectedDevice(name: String, address: String?, uid: String? = nil) -> IOBluetoothDevice? {
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter { $0.isConnected() }
        let target = normalizedAddress(address)
        if let target { return devices.first { normalizedAddress($0.addressString) == target } }
        if let uid {
            let normalizedUID = uid.lowercased().filter(\.isHexDigit)
            if let device = devices.first(where: {
                guard let address = normalizedAddress($0.addressString) else { return false }
                return normalizedUID.contains(address)
            }) { return device }
        }
        let matches = devices.filter { $0.name?.caseInsensitiveCompare(name) == .orderedSame }
        return matches.count == 1 ? matches.first : nil
    }

    // IOBluetooth's Apple-audio battery getters are private, and zero is commonly returned
    // when a component is absent or the charge is not yet available. Check the runtime ABI
    // and treat those ambiguous readings as unavailable.
    private static func batteryProperty(_ device: IOBluetoothDevice, _ key: String) -> Int? {
        let selector = NSSelectorFromString(key)
        guard device.responds(to: selector),
              let method = class_getInstanceMethod(type(of: device), selector) else { return nil }
        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        guard String(cString: returnType) == "C" else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> UInt8
        let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let value = Int(getter(device, selector))
        return (1...100).contains(value) ? value : nil
    }

    nonisolated static func representativeBattery(left: Int?, right: Int?, single: Int?, combined: Int?) -> Int? {
        // The lower earbud determines how long the pair can be used together.
        let buds = [left, right].compactMap { $0 }.filter { (1...100).contains($0) }
        return buds.min() ?? [single, combined].compactMap { $0 }.first { (1...100).contains($0) }
    }

    private static func batteryPercent(name: String, address: String?) -> Int? {
        guard CBManager.authorization == .allowedAlways else { return nil }
        let device = connectedDevice(name: name, address: address)
        if let device, let percent = representativeBattery(
            left: batteryProperty(device, "batteryPercentLeft"),
            right: batteryProperty(device, "batteryPercentRight"),
            single: batteryProperty(device, "batteryPercentSingle"),
            combined: batteryProperty(device, "batteryPercentCombined")
        ) { return percent }
        return registryBatteryPercent(address: address ?? device?.addressString)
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

    private static func registryBatteryPercent(address: String?) -> Int? {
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
