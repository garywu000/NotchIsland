import Foundation

public struct AudioAppIdentity: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var bundleID: String?
    public var name: String
    public var pids: [Int32]
    public init(id: String, bundleID: String?, name: String, pids: [Int32]) {
        self.id = id; self.bundleID = bundleID; self.name = name; self.pids = pids
    }
}

public struct CameraNote: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public var title: String
    public var body: String
    public var updatedAt: Date
    public init(id: UUID = UUID(), title: String, body: String, updatedAt: Date = .now) {
        self.id = id; self.title = title; self.body = body; self.updatedAt = updatedAt
    }
}

public struct TeleprompterConfig: Hashable, Sendable, Codable {
    public var fontSize: Double = 17 { didSet { fontSize = min(24, max(13, fontSize)) } }
    public var scrollSpeed: Double = 28 { didSet { scrollSpeed = min(90, max(10, scrollSpeed)) } }
    public var pauseOnHover: Bool = true
    public var hideFromScreenShare: Bool = true
    public init() {}
    public init(fontSize: Double = 17, scrollSpeed: Double = 28, pauseOnHover: Bool = true, hideFromScreenShare: Bool = true) {
        self.fontSize = min(24, max(13, fontSize))
        self.scrollSpeed = min(90, max(10, scrollSpeed))
        self.pauseOnHover = pauseOnHover
        self.hideFromScreenShare = hideFromScreenShare
    }
    public func nextScrollOffset(from target: Double, maximum: Double, elapsed: TimeInterval) -> Double {
        min(maximum, target + scrollSpeed * elapsed)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fontSize = min(24, max(13, try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 17))
        scrollSpeed = min(90, max(10, try c.decodeIfPresent(Double.self, forKey: .scrollSpeed) ?? 28))
        pauseOnHover = try c.decodeIfPresent(Bool.self, forKey: .pauseOnHover) ?? true
        hideFromScreenShare = try c.decodeIfPresent(Bool.self, forKey: .hideFromScreenShare) ?? true
    }
}

public enum MeetingSource: Hashable, Sendable {
    case calendar(CalendarEventInfo)
    case activeCall(app: CaptureApp?)
    case calendarAndCall(event: CalendarEventInfo, app: CaptureApp?)
}

public struct MeetingContext: Hashable, Sendable {
    public var source: MeetingSource?
    public init(source: MeetingSource?) { self.source = source }
    public var isActive: Bool { source != nil }
    public var event: CalendarEventInfo? {
        switch source {
        case let .calendar(event), let .calendarAndCall(event, _): event
        default: nil
        }
    }
    public var agendaText: String? { AgendaCleaner.clean(event?.notes) }
    public static let none = MeetingContext(source: nil)
}

public struct MeetingDetector: Sendable {
    public static let knownCallBundleIDs: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "com.cisco.webexmeetingsapp",
        "com.cisco.webex", "com.apple.facetime", "com.tinyspeck.slackmacgap", "com.hnc.discord",
        "com.google.chrome", "com.apple.safari", "com.microsoft.edgemac", "org.mozilla.firefox", "company.thebrowser.browser"
    ]
    private var lastCall: CaptureApp?
    private var lastCallAt: TimeInterval?
    public init() {}
    public mutating func evaluate(event: CalendarEventInfo?, privacy: PrivacyUsage, now: Date, uptime: TimeInterval,
                                  leadMinutes: Int = 5, cooldownSeconds: TimeInterval = 30) -> MeetingContext {
        let privacy = VoiceAssistant.withoutAssistant(privacy)   // asking Siri something is not a call
        let meeting = event.flatMap { e in
            e.joinURL != nil && e.end > now && e.start <= now.addingTimeInterval(Double(leadMinutes) * 60) ? e : nil
        }
        let known = privacy.microphoneApps.first { app in
            guard let id = app.bundleID?.lowercased() else { return false }
            return Self.knownCallBundleIDs.contains { id == $0 || id.hasPrefix($0 + ".") }
        }
        let activeNow = known != nil || (privacy.cameraOn && privacy.microphoneOn)
        if activeNow {
            lastCall = known ?? privacy.microphoneApps.first
                ?? privacy.cameraLikelyApp.flatMap { VoiceAssistant.isAssistant($0) ? nil : $0 }
            lastCallAt = uptime
        }
        let call = activeNow || (lastCallAt.map { uptime >= $0 && uptime - $0 < cooldownSeconds } ?? false)
        if let meeting {
            return .init(source: call ? .calendarAndCall(event: meeting, app: lastCall) : .calendar(meeting))
        }
        return call ? .init(source: .activeCall(app: lastCall)) : .none
    }
}

public enum AgendaCleaner {
    public static func clean(_ rawNotes: String?) -> String? {
        guard let rawNotes else { return nil }
        let lines = rawNotes.components(separatedBy: .newlines).filter { line in
            let text = line.trimmingCharacters(in: .whitespaces).lowercased()
            let prefixes = ["join zoom meeting", "join microsoft teams meeting", "microsoft teams meeting", "microsoft teams need help?", "please do not edit this section.", "or dial:", "learn more about meet", "join with google meet", "join the meeting now", "join meeting", "meeting id:", "passcode:", "password:", "dial by your location", "one tap mobile", "find your local number", "phone conference id:", "dial in by phone", "for organizers:", "meeting options", "need help?", "learn more about teams", "more phone numbers", "video call link:", "join by phone", "join by sip", "join by h.323", "pin:"]
            if prefixes.contains(where: { text.hasPrefix($0) }) { return false }
            if text.range(of: #"https?://[^\s]*(zoom\.(us|com)|teams\.microsoft\.com|teams\.live\.com|meet\.google\.com)"#, options: .regularExpression) != nil { return false }
            if text.hasSuffix("is inviting you to a scheduled zoom meeting.") || text.hasSuffix("is inviting you to a scheduled zoom meeting") { return false }
            if !text.isEmpty && text.allSatisfy({ "_-=─━═".contains($0) }) { return false }
            if text.hasPrefix("-::~:~::") && text.allSatisfy({ "-:~".contains($0) }) { return false }
            if text.range(of: #"^\d{4}-\d{2}-\d{2}(?:\b|$)"#, options: .regularExpression) == nil,
               text.range(of: #"^\+?[\d ()#,-]{7,}(\s+.*)?$"#, options: .regularExpression) != nil { return false }
            return true
        }
        let result = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }
}

public enum AudioTapStatus: Hashable, Sendable {
    case direct, active, needsPermission, failed(String)
}
public struct AppVolumeState: Identifiable, Hashable, Sendable {
    public var id: String { app.id }
    public var app: AudioAppIdentity
    public var volume: Double
    public var isMuted: Bool
    public var isOutputtingAudio: Bool
    public var status: AudioTapStatus
    public var needsTap: Bool { isMuted || volume < 0.999 }
    public var volumePercent: Int {
        let clamped = volume.isNaN ? 1 : min(1, max(0, volume))
        return Int((clamped * 100).rounded())
    }
    public init(app: AudioAppIdentity, volume: Double = 1, isMuted: Bool = false, isOutputtingAudio: Bool = false, status: AudioTapStatus = .direct) {
        self.app = app; self.volume = volume; self.isMuted = isMuted; self.isOutputtingAudio = isOutputtingAudio; self.status = status
    }
}
public enum PerAppVolumeCurve {
    public static func linearGain(for slider: Double, muted: Bool) -> Float {
        guard !muted else { return 0 }
        let clamped = slider.isNaN ? 1 : min(1, max(0, slider))
        return Float(clamped * clamped)
    }
}
