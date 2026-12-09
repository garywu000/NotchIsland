import CoreGraphics
import Foundation

// Milestone 2 shared data types (written by Claude; the contract for Codex's logic and Gemini's views).
// Pure values: no AppKit/SwiftUI. Images travel as encoded bytes (PNG/JPEG) and are decoded in the app.

/// What's playing system-wide (browsers, QQMusic, Spotify, Music, QuickTime…).
public struct NowPlayingInfo: Sendable, Equatable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval?          // nil = live stream / unknown
    public var elapsed: TimeInterval            // at `elapsedTimestamp`
    public var elapsedTimestamp: Date
    public var isPlaying: Bool
    public var bundleID: String?                // the app playing (e.g. com.google.Chrome)
    public var artwork: Data?                   // encoded image, if the app provides one
    /// Average colour of the artwork (0…1 RGB), computed once per artwork; drives glow and waveform tint.
    public var artworkTint: RGB?

    public init(title: String, artist: String, album: String = "", duration: TimeInterval? = nil,
                elapsed: TimeInterval = 0, elapsedTimestamp: Date = .now, isPlaying: Bool,
                bundleID: String? = nil, artwork: Data? = nil, artworkTint: RGB? = nil) {
        self.title = title; self.artist = artist; self.album = album; self.duration = duration
        self.elapsed = elapsed; self.elapsedTimestamp = elapsedTimestamp; self.isPlaying = isPlaying
        self.bundleID = bundleID; self.artwork = artwork; self.artworkTint = artworkTint
    }

    /// Elapsed time now, extrapolated while playing.
    public func elapsed(at date: Date) -> TimeInterval {
        let e = isPlaying ? elapsed + date.timeIntervalSince(elapsedTimestamp) : elapsed
        return duration.map { min(max(0, e), $0) } ?? max(0, e)
    }
}

public struct RGB: Sendable, Hashable, Codable { public var r, g, b: Double; public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b } }

public enum MediaCommand: Sendable, Equatable { case play, pause, togglePlayPause, next, previous, seek(TimeInterval) }

public struct TimerInfo: Sendable, Equatable {
    public var id: UUID
    public var label: String                    // e.g. "Focus", or "" for a plain timer
    public var endDate: Date
    public var totalDuration: TimeInterval
    /// M3: non-nil while paused (the frozen remaining time); `endDate` is meaningless while paused.
    public var pausedRemaining: TimeInterval?
    /// When it was paused (for the "paused < 30 s stays in compact" rule).
    public var pausedAt: Date?
    public init(id: UUID = UUID(), label: String = "", endDate: Date, totalDuration: TimeInterval,
                pausedRemaining: TimeInterval? = nil, pausedAt: Date? = nil) {
        self.id = id; self.label = label; self.endDate = endDate; self.totalDuration = totalDuration
        self.pausedRemaining = pausedRemaining; self.pausedAt = pausedAt
    }
    public var isPaused: Bool { pausedRemaining != nil }
    public func remaining(at date: Date) -> TimeInterval {
        pausedRemaining.map { max(0, $0) } ?? max(0, endDate.timeIntervalSince(date))
    }
}

public struct CalendarEventInfo: Sendable, Hashable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var calendarColor: RGB
    public var notes: String? = nil
    public var joinURL: URL?                    // Zoom / Meet / Teams / Webex link if found
    public init(id: String, title: String, start: Date, end: Date, calendarColor: RGB, joinURL: URL? = nil, notes: String? = nil) {
        self.id = id; self.title = title; self.start = start; self.end = end
        self.calendarColor = calendarColor; self.joinURL = joinURL; self.notes = notes
    }
}

/// Something ongoing that lives in the compact island and the expanded "Now" tab.
public enum LiveActivity: Sendable, Equatable {
    case nowPlaying(NowPlayingInfo)
    case timer(TimerInfo)
    case upcomingEvent(CalendarEventInfo)
    case agent(AgentSession)
    case external(ExternalActivity)

    public var kind: LiveActivityKind {
        switch self { case .nowPlaying: .nowPlaying; case .timer: .timer; case .upcomingEvent: .upcomingEvent; case .external: .external; case .agent: .agent }
    }
}

public enum LiveActivityKind: String, Sendable, CaseIterable { case nowPlaying, timer, upcomingEvent, external, agent }

/// Something brief that blooms out of the notch and goes away by itself.
public enum TransientEvent: Sendable, Equatable {
    case volume(level: Double, muted: Bool)                 // 0…1
    case brightness(level: Double)                          // 0…1
    case charging(isCharging: Bool, percent: Int)           // plugged in / unplugged
    case fullyCharged(percent: Int)                         // M3: on power, battery full
    case notCharging(percent: Int)                          // M3: on power but holding (Optimized Charging)
    case notice(title: String, symbol: String)              // M3: short message, e.g. "Couldn't open Google Drive"
    case lowBattery(percent: Int)
    case bluetoothConnected(name: String, symbol: String, batteryPercent: Int?)   // symbol = SF Symbol name
    case inputSource(name: String, shortName: String)       // e.g. "Pinyin – Simplified", "拼"
    case timerFinished(label: String)
    case screenshotTaken(url: URL)
    case meetingStarting(CalendarEventInfo)
    case agentFinished(AgentSession)
    case activityFinished(ExternalActivity)
    case systemAlert(SystemAlert)
    case capsLock(on: Bool)
    case spaceSwitch(index: Int, count: Int, label: String?)
    case captureStarted(PrivacyStart)
    /// ⌘C copied something; the sequence replays the check when you copy again while it shows.
    case copied(sequence: Int)
    /// A macOS notification banner repeated in the island (prototype, off by default).
    case appNotification(MirroredNotification)

    public static func captureStarted(_ usage: PrivacyUsage) -> Self {
        .captureStarted(PrivacyStart(usage: usage, newlyStarted: PrivacyPresentation.activeDevices(usage)))
    }

    public var kind: TransientKind {
        switch self {
        case .systemAlert: .systemAlert
        case .capsLock: .capsLock
        case .spaceSwitch: .spaceSwitch
        case .copied: .copied
        case .appNotification: .notification
        case .volume: .volume; case .brightness: .brightness; case .charging: .charging
        case .fullyCharged, .notCharging, .notice: .charging   // 272 pt, 2.5 s, passive tier
        case .lowBattery: .lowBattery; case .bluetoothConnected: .bluetooth
        case .inputSource: .inputSource; case .timerFinished: .timerFinished
        case .screenshotTaken: .screenshot; case .meetingStarting: .meeting; case .activityFinished, .agentFinished: .activity; case .captureStarted: .privacy
        }
    }
}

public enum TransientKind: String, Sendable, CaseIterable {
    case volume, brightness, charging, lowBattery, bluetooth, inputSource, timerFinished, screenshot, meeting, activity, privacy
    case systemAlert, capsLock, spaceSwitch, copied, notification
}

// Design review decisions #3/#4 (shared so layout and views agree).
public extension TransientKind {
    /// Width of the pop-up island (height is notch + extraHeight).
    var islandWidth: CGFloat {
        switch self {
        case .volume, .brightness, .inputSource, .capsLock, .spaceSwitch: 224
        case .systemAlert, .notification: 420   // two lines + two pills + close without truncating (visual QA)
        case .meeting: 360
        case .bluetooth: 185 + 2 * IslandLayout.bluetoothWingWidth  // reference notch; live width follows the display
        case .copied: 299                        // a small sideways bloom: check left, "Copied" right
        case .privacy: 340                                 // app + "Microphone · Camera (likely …)" without truncation (M6 QA)
        default: 272
        }
    }
    /// Height below the camera. Bluetooth adds just enough depth to distinguish it from Now Playing.
    /// Two-line pop-ups (privacy) get a 46 pt band so the row sits centred instead of pressed to the bottom.
    var extraHeight: CGFloat {
        switch self { case .screenshot: 88; case .bluetooth: 2; case .copied: 6; case .privacy, .systemAlert, .notification: 46; default: 32 }
    }
    var bottomRadius: CGFloat {
        switch self { case .bluetooth: 12; case .copied: 14; default: 22 }
    }
    /// Interactive pop-ups receive clicks inside the island.
    var acceptsClicks: Bool { [.timerFinished, .screenshot, .meeting, .activity, .privacy, .systemAlert, .notification].contains(self) }
    var hasInteractiveControls: Bool { [.meeting, .privacy, .screenshot, .activity, .systemAlert, .notification].contains(self) }
    /// Higher tiers are never cut short by lower ones while still showing.
    var tier: Int {
        switch self {
        case .timerFinished, .lowBattery, .meeting, .systemAlert: 3
        case .volume, .brightness, .inputSource, .capsLock, .spaceSwitch, .screenshot, .activity, .privacy, .notification: 2
        case .charging, .bluetooth: 1
        case .copied: 0   // a confirmation never cuts anything else short
        }
    }
}
