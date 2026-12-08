import Foundation

// MARK: Privacy indicator (M6 #1)

/// An app known to be using a capture device.
public struct CaptureApp: Hashable, Sendable, Codable {
    public var pid: Int32
    public var bundleID: String?
    public var name: String
    public init(pid: Int32, bundleID: String?, name: String) { self.pid = pid; self.bundleID = bundleID; self.name = name }
}

public enum InputMuteState: Hashable, Sendable {
    case muted, unmuted, unknown
}

/// What is capturing right now. `cameraLikelyApp` is a guess and must be labelled as such in the UI.
public struct PrivacyUsage: Hashable, Sendable {
    public var microphoneApps: [CaptureApp]
    /// Input activity whose physical microphone use or process attribution cannot be confirmed.
    public var microphoneInUseUnattributed: Bool
    public var cameraOn: Bool
    public var cameraLikelyApp: CaptureApp?
    public var cameraSharedWithMirror: Bool
    public var screenRecording: Bool
    public var screenRecordingApp: CaptureApp?
    public var microphoneMuteState: InputMuteState
    public var microphoneMuted: Bool {
        get { microphoneMuteState == .muted }
        set { microphoneMuteState = newValue ? .muted : .unmuted }
    }
    public init(microphoneApps: [CaptureApp] = [], microphoneInUseUnattributed: Bool = false, cameraOn: Bool = false, cameraLikelyApp: CaptureApp? = nil,
                screenRecording: Bool = false, microphoneMuted: Bool = false, cameraSharedWithMirror: Bool = false, microphoneMuteState: InputMuteState? = nil,
                screenRecordingApp: CaptureApp? = nil) {
        self.microphoneApps = microphoneApps; self.microphoneInUseUnattributed = microphoneInUseUnattributed; self.cameraOn = cameraOn; self.cameraLikelyApp = cameraLikelyApp
        self.cameraSharedWithMirror = cameraSharedWithMirror; self.screenRecording = screenRecording
        self.screenRecordingApp = screenRecording ? screenRecordingApp : nil
        self.microphoneMuteState = microphoneMuteState ?? (microphoneMuted ? .muted : .unmuted)
    }
    public var microphoneOn: Bool { !microphoneApps.isEmpty || microphoneInUseUnattributed }
    public var isEmpty: Bool { !microphoneOn && !cameraOn && !screenRecording }
    public static let none = PrivacyUsage()
}

// MARK: Quick controls (M6 #2)

public enum QuickControl: String, Hashable, Sendable, Codable, CaseIterable {
    case focus, keepAwake, muteMicrophone, darkMode, wifi, hideDesktopIcons, lockScreen, cameraNotes
}

public struct QuickControlState: Hashable, Sendable {
    public enum Availability: Hashable, Sendable {
        case available
        case needsSetup(String)        // e.g. "Choose a Focus shortcut in Settings"
        case needsPermission(String)   // e.g. "Allow NotchIsland to control System Events"
        case unavailable(String)       // e.g. "No Wi‑Fi interface"
    }
    public var control: QuickControl
    public var isOn: Bool
    public var availability: Availability
    /// e.g. "Until 3:40 PM" for Keep Awake, the Focus name.
    public var detail: String?
    public var lastError: String?
    /// Timed controls (Keep Awake): when the current session started and when it ends (nil end = until off).
    public var startedAt: Date?
    public var endsAt: Date?
    /// The control's subject is live right now (e.g. the microphone is in use while not muted).
    public var isLive: Bool = false
    public init(control: QuickControl, isOn: Bool, availability: Availability = .available, detail: String? = nil, lastError: String? = nil,
                startedAt: Date? = nil, endsAt: Date? = nil, isLive: Bool = false) {
        self.control = control; self.isOn = isOn; self.availability = availability; self.detail = detail; self.lastError = lastError
        self.startedAt = startedAt; self.endsAt = endsAt; self.isLive = isLive
    }
}
