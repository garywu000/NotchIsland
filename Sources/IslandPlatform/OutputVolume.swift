import AudioToolbox
import CoreAudio
import IslandCore
import Foundation

private func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

private func read<T: BitwiseCopyable>(_ initial: T, from object: AudioObjectID, at address: AudioObjectPropertyAddress) -> T? {
    var value = initial, property = address
    var size = UInt32(MemoryLayout<T>.size)
    guard AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr,
          size == MemoryLayout<T>.size else { return nil }
    return value
}

/// HAL retains the block. Removal requires the same block, address and dispatch queue.
@MainActor
final class AudioPropertyListener {
    private let object: AudioObjectID
    private var property: AudioObjectPropertyAddress
    private let block: AudioObjectPropertyListenerBlock

    init?(_ object: AudioObjectID, _ property: AudioObjectPropertyAddress, changed: @escaping @MainActor @Sendable () -> Void) {
        self.object = object
        self.property = property
        block = { _, _ in MainActor.assumeIsolated { changed() } }
        guard AudioObjectAddPropertyListenerBlock(object, &self.property, .main, block) == noErr else { return nil }
    }

    isolated deinit { AudioObjectRemovePropertyListenerBlock(object, &property, .main, block) }
}

struct OutputDevice: Equatable {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let defaultOutput = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
    static let volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
    static let mute = address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
    let id: AudioObjectID

    static var current: Self? {
        guard let id = read(AudioObjectID(0), from: system, at: defaultOutput), id != kAudioObjectUnknown else { return nil }
        return Self(id: id)
    }

    var isBluetooth: Bool {
        let transport = read(UInt32(0), from: id,
                             at: address(kAudioDevicePropertyTransportType, scope: kAudioObjectPropertyScopeGlobal))
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private func stringProperty(_ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector, scope: kAudioObjectPropertyScopeGlobal)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    var name: String? { stringProperty(kAudioObjectPropertyName) }
    var uid: String? { stringProperty(kAudioDevicePropertyDeviceUID) }

    private var level: Float? {
        guard let value = read(Float(0), from: id, at: Self.volume), value.isFinite else { return nil }
        return min(1, max(0, value))
    }

    private var muted: Bool? { read(UInt32(0), from: id, at: Self.mute).map { $0 != 0 } }

    var state: TransientEvent? {
        level.map { .volume(level: Double($0), muted: muted ?? false) }
    }

    private func isSettable(_ address: AudioObjectPropertyAddress) -> Bool {
        var property = address, settable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(id, &property, &settable) == noErr && settable.boolValue
    }

    private func write<T: BitwiseCopyable>(_ value: T, at address: AudioObjectPropertyAddress) -> Bool {
        var property = address, value = value
        return AudioObjectSetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    func adjust(by step: Float) -> TransientEvent? {
        guard isSettable(Self.volume), let level else { return nil }
        var muteProperty = Self.mute
        let muted = self.muted
        if AudioObjectHasProperty(id, &muteProperty), muted == nil { return nil }
        return Self.adjustedVolume(level: level, muted: muted, step: step,
                                   setVolume: { write($0, at: Self.volume) },
                                   unmute: { isSettable(Self.mute) && write(UInt32(0), at: Self.mute) })
    }

    static func adjustedVolume(level: Float, muted: Bool?, step: Float,
                               setVolume: (Float) -> Bool, unmute: () -> Bool) -> TransientEvent? {
        let next = min(1, max(0, level + step))
        // Unmute first so native fallback cannot apply the volume step twice.
        if muted == true, !unmute() { return nil }
        guard setVolume(next) else { return nil }
        return .volume(level: Double(next), muted: false)
    }

    func toggleMute() -> TransientEvent? {
        guard isSettable(Self.volume), isSettable(Self.mute), let level, let muted,
              write(UInt32(muted ? 0 : 1), at: Self.mute) else { return nil }
        return .volume(level: Double(level), muted: !muted)
    }
}
