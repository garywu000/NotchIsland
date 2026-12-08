import Foundation

public enum SiriWakeAppearance: String, Codable, CaseIterable, Sendable {
    case siriAI, appleIntelligence, classic

    public var title: String {
        switch self {
        case .siriAI: "Siri AI"
        case .appleIntelligence: "Apple Intelligence"
        case .classic: "Classic Siri"
        }
    }
}

public enum VoiceAssistant {
    public static let bundleIDs: Set<String> = [
        "com.apple.corespeech", "com.apple.corespeechd", "com.apple.siri",
        "com.apple.assistantd", "com.apple.siri.siriuiservice"
    ]
    public static let displayName = "Siri"

    public static func isAssistant(_ app: CaptureApp) -> Bool {
        guard let bundleID = app.bundleID else { return false }
        return bundleIDs.contains(bundleID.lowercased())
    }

    public static func isListening(_ usage: PrivacyUsage) -> Bool {
        usage.microphoneApps.contains(where: isAssistant)
    }

    /// A verified camera, microphone or screen recording keeps its indicator during the glow.
    public static func showsCompactActivity(privacy: PrivacyUsage, hasActivity: Bool, glow: Bool) -> Bool {
        !privacy.isEmpty || (hasActivity && !glow)
    }

    public static func withoutAssistant(_ usage: PrivacyUsage) -> PrivacyUsage {
        var filtered = usage
        filtered.microphoneApps.removeAll(where: isAssistant)
        return filtered
    }
}

/// Everything Siri says for the island timer (en-US). Durations use "and" between units; a named timer
/// keeps its name in every reply ("Tea timer paused with …").
public enum TimerSpeech {
    public static let minimumDuration: TimeInterval = 1
    public static let maximumDuration: TimeInterval = 86_400

    public static let noTimer = "You don't have a Notch Island timer set."
    public static let alreadyPaused = "Your timer is already paused."
    public static let alreadyRunning = "Your timer is already running."
    public static let invalidDuration = "Timers must be between 1 second and 24 hours. Try another length."
    public static let notReady = "Notch Island is still starting. Try again in a moment."

    public static func isValid(_ seconds: TimeInterval) -> Bool {
        seconds.isFinite && (minimumDuration...maximumDuration).contains(seconds)
    }

    private static func quantity(_ count: Int, _ unit: String) -> String {
        "\(count) \(unit)\(count == 1 ? "" : "s")"
    }

    /// Remaining time rounds up to whole seconds. Under an hour: minutes and seconds (what the countdown shows);
    /// from an hour: hours and whole minutes (seconds dropped, like the compact "1h05").
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(min(ceil(max(0, seconds.isFinite ? seconds : 0)), 1_000_000_000))
        func pair(_ a: String, _ b: Int, _ unit: String) -> String { b == 0 ? a : a + " and " + quantity(b, unit) }
        if total < 60 { return quantity(total, "second") }
        if total < 3600 { return pair(quantity(total / 60, "minute"), total % 60, "second") }
        return pair(quantity(total / 3600, "hour"), (total % 3600) / 60, "minute")
    }

    /// "Timer" or the user's name for it ("Tea timer"; "Pasta Timer" stays as typed).
    public static func subject(_ label: String) -> String {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.lowercased() == "timer" { return "Timer" }
        return name.lowercased().hasSuffix("timer") ? name : name + " timer"
    }

    /// The subject inside a sentence: "your timer", "your Tea timer".
    private static func inner(_ label: String) -> String {
        let s = subject(label)
        return s == "Timer" ? "timer" : s
    }

    public static func started(duration: TimeInterval, label: String) -> String {
        "\(subject(label)) set for \(self.duration(duration))."
    }

    public static func status(_ info: TimerInfo?, at now: Date) -> String {
        guard let info else { return noTimer }
        let left = duration(info.remaining(at: now))
        return info.isPaused ? "Your \(inner(info.label)) is paused with \(left) left."
                             : "\(left) left on your \(inner(info.label))."
    }

    public static func paused(remaining: TimeInterval, label: String = "") -> String {
        "\(subject(label)) paused with \(duration(remaining)) left."
    }

    public static func resumed(remaining: TimeInterval, label: String = "") -> String {
        "\(subject(label)) resumed with \(duration(remaining)) left."
    }

    public static func cancelled(label: String = "") -> String { "\(subject(label)) canceled." }

    /// Asked before a new timer replaces the current one (running or paused).
    public static func replacePrompt(current: TimerInfo, at now: Date, newDuration: TimeInterval) -> String {
        let left = duration(current.remaining(at: now))
        let what = current.isPaused ? "Your \(inner(current.label)) is paused with \(left) left."
                                    : "You already have a \(inner(current.label)) with \(left) left."
        return what + " Replace it with a timer for \(duration(newDuration))?"
    }

    public static func kept(label: String = "") -> String {
        "Okay, keeping your \(subject(label) == "Timer" ? "current timer" : subject(label))."
    }
}

/// Smooths Siri's microphone signal for the glow. The capture report flickers (Siri releases the microphone
/// while it speaks, and system speech services blip on and off), which made the glow blink. The glow appears
/// once Siri has held the microphone briefly and stays through short gaps.
public struct ListeningHold: Sendable, Equatable {
    public static let showAfter: TimeInterval = 0.12
    public static let hideAfter: TimeInterval = 0.8

    public private(set) var visible = false
    private var onSince: TimeInterval?
    private var offSince: TimeInterval?

    public init() {}

    /// Feed the raw signal; returns when to call again (nil = nothing pending).
    public mutating func update(listening: Bool, at time: TimeInterval) -> TimeInterval? {
        if listening {
            offSince = nil
            let since = onSince ?? time
            onSince = since
            if !visible, time - since >= Self.showAfter { visible = true }
            return visible ? nil : Self.showAfter - (time - since)
        }
        onSince = nil
        guard visible else { return nil }
        let since = offSince ?? time
        offSince = since
        if time - since >= Self.hideAfter {
            visible = false
            offSince = nil
            return nil
        }
        return Self.hideAfter - (time - since)
    }
}

/// Decides which capture pop-ups to show, replacing `PrivacyStartThrottle` in the monitor. Siri never gets one
/// (the user just asked for it), and Siri must never hide another app's:
/// - a microphone start macOS can't attribute yet waits `settle` seconds: if Siri turns out to be listening (now,
///   during the wait, or within `siriWindow` before it) the microphone part is dropped; if a named app appears it is
///   announced at once with that name; otherwise it is announced unattributed;
/// - a camera start during the wait joins the same pop-up (one pop-up, never a stale one replacing a newer one);
/// - the 10 s per-device cooldown is only spent on pop-ups actually shown.
public struct CaptureStartGate: Sendable {
    public static let settle: TimeInterval = 0.45
    public static let siriWindow: TimeInterval = 3
    public static let cooldown: TimeInterval = 10

    private var previous = PrivacyUsage.none          // as last seen, without Siri
    private var lastShown: [PrivacyPresentation.Device: TimeInterval] = [:]
    private var suppressedAnonymousMic = false
    private var siriActive = false
    private var siriEndedAt: TimeInterval?
    private struct Pending: Sendable { var since: TimeInterval; var usage: PrivacyUsage; var devices: Set<PrivacyPresentation.Device> }
    private var pending: Pending?

    public init() {}

    /// When to call `tick` (nil = nothing waiting).
    public var deadline: TimeInterval? { pending.map { $0.since + Self.settle } }

    /// Feed every usage change. Returns a pop-up to show now, if any.
    public mutating func observe(_ observed: PrivacyUsage, at time: TimeInterval) -> PrivacyStart? {
        let heard = VoiceAssistant.isListening(observed)
        if heard { siriActive = true } else if siriActive { siriActive = false; siriEndedAt = time }
        let usage = VoiceAssistant.withoutAssistant(observed)
        let namedAfterExemption = suppressedAnonymousMic && !usage.microphoneApps.isEmpty
        let micEdge = usage.microphoneOn && (!previous.microphoneOn || namedAfterExemption)
        if !usage.microphoneOn || namedAfterExemption { suppressedAnonymousMic = false }
        let cameraEdge = usage.cameraOn && !previous.cameraOn
        previous = usage

        if var waiting = pending {
            // Deliver the devices that started, even if they stop before the settle deadline.
            if usage.cameraOn {
                waiting.usage.cameraOn = true
                waiting.usage.cameraLikelyApp = usage.cameraLikelyApp
                waiting.usage.cameraSharedWithMirror = usage.cameraSharedWithMirror
            }
            if cameraEdge, cooled(.camera, time) { waiting.devices.insert(.camera) }
            if !usage.microphoneApps.isEmpty {
                waiting.usage.microphoneApps = usage.microphoneApps
                waiting.usage.microphoneInUseUnattributed = usage.microphoneInUseUnattributed
                waiting.usage.microphoneMuteState = usage.microphoneMuteState
                pending = nil
                return show(waiting.usage, waiting.devices, at: time)
            }
            if heard || siriExplains(waiting.since) {  // it was Siri
                suppressedAnonymousMic = usage.microphoneInUseUnattributed
                waiting.devices.remove(.microphone)
                waiting.usage.microphoneInUseUnattributed = false
                pending = nil
                return waiting.devices.isEmpty ? nil : show(waiting.usage, waiting.devices, at: time)
            }
            pending = waiting
            return nil
        }

        var devices: Set<PrivacyPresentation.Device> = []
        if micEdge, cooled(.microphone, time) { devices.insert(.microphone) }
        if cameraEdge, cooled(.camera, time) { devices.insert(.camera) }
        guard !devices.isEmpty else { return nil }
        if devices.contains(.microphone), usage.microphoneApps.isEmpty {
            if siriExplains(time) {
                suppressedAnonymousMic = true
                devices.remove(.microphone)
                var shown = usage
                shown.microphoneInUseUnattributed = false
                return devices.isEmpty ? nil : show(shown, devices, at: time)
            }
            pending = Pending(since: time, usage: usage, devices: devices)   // wait for a name, or for Siri
            return nil
        }
        return show(usage, devices, at: time)
    }

    /// Call at `deadline`: announces a start that stayed unexplained.
    public mutating func tick(at time: TimeInterval) -> PrivacyStart? {
        guard var waiting = pending, time >= waiting.since + Self.settle else { return nil }
        pending = nil
        if siriExplains(waiting.since) {
            waiting.devices.remove(.microphone)
            waiting.usage.microphoneInUseUnattributed = false
        }
        return waiting.devices.isEmpty ? nil : show(waiting.usage, waiting.devices, at: time)
    }

    /// Siri is listening, or stopped listening shortly before `start`.
    private func siriExplains(_ start: TimeInterval) -> Bool {
        siriActive || siriEndedAt.map { start >= $0 && start - $0 < Self.siriWindow } == true
    }

    private func cooled(_ device: PrivacyPresentation.Device, _ time: TimeInterval) -> Bool {
        lastShown[device].map { time - $0 >= Self.cooldown } ?? true
    }

    private mutating func show(_ usage: PrivacyUsage, _ devices: Set<PrivacyPresentation.Device>, at time: TimeInterval) -> PrivacyStart {
        for device in devices { lastShown[device] = time }
        return PrivacyStart(usage: usage, newlyStarted: devices)
    }
}
