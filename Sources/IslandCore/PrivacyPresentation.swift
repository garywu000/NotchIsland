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

    public static func screenRecordingText(_ usage: PrivacyUsage) -> String {
        guard let app = usage.screenRecordingApp?.name.trimmingCharacters(in: .whitespacesAndNewlines),
              !app.isEmpty else { return "Screen recording active" }
        return "\(app) · Screen recording"
    }

    public static func activeDevices(_ usage: PrivacyUsage) -> Set<Device> {
        var devices: Set<Device> = []
        if usage.microphoneOn { devices.insert(.microphone) }
        if usage.cameraOn { devices.insert(.camera) }
        return devices
    }

    /// Capture pop-up copy (M6 review r2 #1). The title names an app only when the microphone attribution
    /// is confirmed; a camera app is only ever a "likely" guess on the camera's own line, never the title.
    public struct PopupCopy: Equatable, Sendable {
        public let title: String
        public let microphone: String?   // orange
        public let camera: String?       // green
    }

    public static func popupCopy(_ usage: PrivacyUsage) -> PopupCopy {
        let mic = usage.microphoneApps.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let micName = mic.first.map { mic.count == 1 ? $0 : "\($0) +\(mic.count - 1)" }
        let guess = usage.cameraLikelyApp?.name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if let micName {
            var camLine: String?
            if usage.cameraOn {
                if let guess, guess == mic.first, mic.count == 1 { camLine = "Camera (likely)" }
                else if let guess { camLine = "Camera (likely \(guess))" }
                else { camLine = "Camera" }
            }
            return PopupCopy(title: micName, microphone: "Microphone", camera: camLine)
        }
        // No confirmed app: the title names the device(s), so the second line only adds what's
        // known about the source instead of repeating the device name.
        let title: String
        var micLine: String?
        var camLine: String?
        if usage.microphoneOn && usage.cameraOn {
            title = "Microphone and camera in use"
            if let guess { camLine = "Camera likely \(guess)" } else { micLine = "App not identified" }
        } else if usage.cameraOn {
            title = "Camera in use"
            camLine = guess.map { "Likely \($0)" }
        } else {
            title = "Microphone in use"
            micLine = "App not identified"
        }
        return PopupCopy(title: title, microphone: micLine, camera: camLine)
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
        result.screenRecordingApp = nil
        return result
    }
}

/// Each device has an independent cooldown, including when both start together.
public struct PrivacyStartThrottle: Sendable {
    private var previous = PrivacyUsage.none
    private var lastMicrophone: TimeInterval?
    private var lastCamera: TimeInterval?

    public init() {}

    /// Siri's own listening is left out: the user just invoked it (the island glows instead), and it must not
    /// hide another app that starts using the microphone while Siri is listening.
    public mutating func update(_ observed: PrivacyUsage, at time: TimeInterval) -> PrivacyStart? {
        let usage = VoiceAssistant.withoutAssistant(observed)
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

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
