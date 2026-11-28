import Foundation

public struct PrivacyPresentation: Equatable, Sendable {
    public enum Dot: Equatable, Sendable { case green, orange }
    public let dots: [Dot]

    public init(usage: PrivacyUsage) {
        dots = (usage.cameraOn ? [.green] : []) + (usage.microphoneOn ? [.orange] : [])
    }
}

/// Each device has an independent cooldown, including when both start together.
public struct PrivacyStartThrottle: Sendable {
    private var previous = PrivacyUsage.none
    private var lastMicrophone: TimeInterval?
    private var lastCamera: TimeInterval?

    public init() {}

    public mutating func update(_ usage: PrivacyUsage, at time: TimeInterval) -> PrivacyUsage? {
        let mic = usage.microphoneOn && !previous.microphoneOn && (lastMicrophone.map { time - $0 >= 10 } ?? true)
        let camera = usage.cameraOn && !previous.cameraOn && (lastCamera.map { time - $0 >= 10 } ?? true)
        previous = usage
        if mic { lastMicrophone = time }
        if camera { lastCamera = time }
        return mic || camera ? usage : nil
    }
}
