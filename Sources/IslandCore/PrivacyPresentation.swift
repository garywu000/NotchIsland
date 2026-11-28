import Foundation

public struct PrivacyPresentation: Equatable, Sendable {
    public enum Dot: Equatable, Sendable { case green, orange }
    public enum Device: Hashable, Sendable { case microphone, camera }
    public let dots: [Dot]

    public static func microphoneText(_ usage: PrivacyUsage) -> String {
        let names = usage.microphoneApps.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let first = names.first else { return "Microphone on" }
        let attribution = names.count == 1 ? first : "\(first) +\(names.count - 1)"
        return "\(attribution) · Microphone"
    }

    public static func cameraText(_ usage: PrivacyUsage) -> String {
        let name = usage.cameraLikelyApp?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var qualifiers: [String] = []
        if !name.isEmpty { qualifiers.append("likely \(name)") }
        if usage.cameraSharedWithMirror { qualifiers.append("possibly shared with mirror") }
        return qualifiers.isEmpty ? "Camera on" : "Camera on (\(qualifiers.joined(separator: "; ")))"
    }

    public static func activeDevices(_ usage: PrivacyUsage) -> Set<Device> {
        var devices: Set<Device> = []
        if usage.microphoneOn { devices.insert(.microphone) }
        if usage.cameraOn { devices.insert(.camera) }
        return devices
    }

    public init(usage: PrivacyUsage) {
        dots = (usage.cameraOn ? [.green] : []) + (usage.microphoneOn ? [.orange] : [])
    }
}

public struct PrivacyStart: Equatable, Sendable {
    public let usage: PrivacyUsage
    public let newlyStarted: Set<PrivacyPresentation.Device>

    public init(usage: PrivacyUsage, newlyStarted: Set<PrivacyPresentation.Device>) {
        self.usage = usage
        self.newlyStarted = newlyStarted
    }

    public var presentationUsage: PrivacyUsage {
        var result = usage
        if !newlyStarted.contains(.microphone) {
            result.microphoneApps = []
            result.microphoneInUseUnattributed = false
        }
        if !newlyStarted.contains(.camera) {
            result.cameraOn = false
            result.cameraLikelyApp = nil
            result.cameraSharedWithMirror = false
        }
        result.screenRecording = false
        return result
    }
}

/// Each device has an independent cooldown, including when both start together.
public struct PrivacyStartThrottle: Sendable {
    private var previous = PrivacyUsage.none
    private var lastMicrophone: TimeInterval?
    private var lastCamera: TimeInterval?

    public init() {}

    public mutating func update(_ usage: PrivacyUsage, at time: TimeInterval) -> PrivacyStart? {
        let mic = usage.microphoneOn && !previous.microphoneOn && (lastMicrophone.map { time - $0 >= 10 } ?? true)
        let camera = usage.cameraOn && !previous.cameraOn && (lastCamera.map { time - $0 >= 10 } ?? true)
        previous = usage
        if mic { lastMicrophone = time }
        if camera { lastCamera = time }
        var newlyStarted: Set<PrivacyPresentation.Device> = []
        if mic { newlyStarted.insert(.microphone) }
        if camera { newlyStarted.insert(.camera) }
        return newlyStarted.isEmpty ? nil : PrivacyStart(usage: usage, newlyStarted: newlyStarted)
    }
}
