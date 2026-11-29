import CoreAudio
import Foundation
import IslandCore
import Observation

@MainActor @Observable public final class AudioRouteService {
    public private(set) var routes: [AudioRoute]
    public let isSample: Bool
    @ObservationIgnored private var listeners: [AudioPropertyListener] = []

    public init() {
        isSample = false
        routes = []
    }

    private init(sampleRoutes: [AudioRoute]) {
        isSample = true
        routes = AudioRouteList.sorted(sampleRoutes)
    }

    public static func sample() -> AudioRouteService {
        AudioRouteService(sampleRoutes: [
            AudioRoute(id: "sample.built-in", name: "MacBook Pro Speakers", kind: .builtInSpeaker, isCurrent: true),
            AudioRoute(id: "sample.airpods", name: "AirPods Pro", kind: .bluetooth),
            AudioRoute(id: "sample.airplay", name: "Living Room", kind: .airPlay),
        ])
    }

    public func start() {
        guard !isSample, listeners.isEmpty else { return }
        listeners = [address(kAudioHardwarePropertyDevices), OutputDevice.defaultOutput].compactMap { property in
            AudioPropertyListener(OutputDevice.system, property) { [weak self] in self?.refresh() }
        }
        refresh()
    }

    public func stop() {
        listeners.removeAll()
    }

    public func refresh() {
        guard !isSample else { return }
        let current = OutputDevice.current?.id
        let devices = (try? AudioHardwareSystem.shared.devices) ?? []
        routes = AudioRouteList.sorted(devices.compactMap { route(for: $0, current: current) })
    }

    @discardableResult public func select(_ id: String) -> Bool {
        if isSample {
            guard routes.contains(where: { $0.id == id }) else { return false }
            var updated = routes
            for index in updated.indices { updated[index].isCurrent = updated[index].id == id }
            routes = AudioRouteList.sorted(updated)
            return true
        }

        defer { refresh() }
        let system = AudioHardwareSystem.shared
        do {
            // Resolve the UID again in case a device disconnected while the menu was open.
            guard let device = try system.device(forUID: id), route(for: device, current: nil)?.id == id else {
                return false
            }
            try system.setDefaultOutputDevice(device)
            try? system.setDefaultSoundEffectsDevice(device)
            return true
        } catch {
            return false
        }
    }

    private func route(for device: AudioHardwareDevice, current: AudioObjectID?) -> AudioRoute? {
        let output = OutputDevice(id: device.id)
        guard (try? device.isAlive) == true,
              let transport = try? device.transportType, transport != kAudioDeviceTransportTypeAggregate,
              let uid = output.uid, !uid.isEmpty, !uid.hasPrefix("com.notchisland."),
              !(transport == kAudioDeviceTransportTypeVirtual && uid.contains("CADefaultDeviceAggregate")),
              let name = output.name, !(name == "NotchIsland Audio" && UUID(uuidString: uid) != nil)
        else { return nil }

        let hidden = address(kAudioDevicePropertyIsHidden)
        let privacy = address(kAudioEndPointDevicePropertyIsPrivate)
        guard !device.hasProperty(address: hidden) || (try? device.isHidden) == false,
              !device.hasProperty(address: privacy) || scalar(device, at: privacy) == 0,
              let streamBytes = try? device.propertyDataSize(address: address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)),
              streamBytes >= MemoryLayout<AudioStreamID>.size else { return nil }
        // Some drivers expose output streams but refuse to be the default output.
        let canBeDefault = address(kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: kAudioDevicePropertyScopeOutput)
        if device.hasProperty(address: canBeDefault), scalar(device, at: canBeDefault) == 0 { return nil }

        let source = address(kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput)
        let dataSource = device.hasProperty(address: source) ? scalar(device, at: source) : nil
        let kind = AudioRouteList.kind(transport: transport, dataSource: dataSource, name: name)
        return AudioRoute(id: uid, name: name, kind: kind, isCurrent: device.id == current)
    }
}

private func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

private func scalar(_ device: AudioHardwareDevice, at address: AudioObjectPropertyAddress) -> UInt32? {
    guard let data = try? device.propertyData(address: address), data.count == MemoryLayout<UInt32>.size else { return nil }
    return data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
}
