import Foundation

// MARK: Clipboard history (M5 #1)

public struct ClipboardEntry: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable { case text, link, image, files }
    public let id: UUID
    public var kind: Kind
    /// One-line preview: the first 120 characters of the text, the URL, "Image 1280×720", or "3 files" / a file name.
    public var preview: String
    public var date: Date
    public var isPinned: Bool
    /// Bundle id of the app that was frontmost when it was copied (for the source app icon), if known.
    public var sourceBundleID: String?
    public init(id: UUID = UUID(), kind: Kind, preview: String, date: Date = Date(), isPinned: Bool = false, sourceBundleID: String? = nil) {
        self.id = id; self.kind = kind; self.preview = preview; self.date = date; self.isPinned = isPinned; self.sourceBundleID = sourceBundleID
    }
}

// MARK: Activity API (M5 #2)

/// A live activity posted by a script through `notchisland notify` / `notchisland://activity`.
public struct ExternalActivity: Identifiable, Hashable, Sendable, Codable {
    public enum State: String, Hashable, Sendable, Codable { case running, succeeded, failed }
    /// Caller-chosen id (e.g. "claude-code", "build"); posting the same id updates in place.
    public let id: String
    public var title: String               // ≤ 60 characters
    public var subtitle: String?           // ≤ 80 characters
    public var symbol: String              // SF Symbol name; default "bolt.fill"
    public var progress: Double?           // 0…1, nil = indeterminate
    public var state: State
    /// Opened on click: http(s) URLs, file URLs, or app URL schemes other than notchisland.
    public var openURL: URL?
    public var updated: Date
    /// Local activities remain visible until their owning service removes them.
    public var isInternal: Bool?
    /// Timed local activities (Keep Awake): the compact island shows the time left instead of a spinner.
    public var endsAt: Date?
    public init(id: String, title: String, subtitle: String? = nil, symbol: String = "bolt.fill", progress: Double? = nil,
                state: State = .running, openURL: URL? = nil, updated: Date = Date(), isInternal: Bool? = nil,
                endsAt: Date? = nil) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.symbol = symbol; self.progress = progress
        self.state = state; self.openURL = openURL; self.updated = updated; self.isInternal = isInternal
        self.endsAt = endsAt
    }

    /// Compact time left: "42m", "1:05", "2h"; nil when not timed. Rounds up so "1m" shows until the end.
    public static func compactRemaining(until end: Date?, now: Date) -> String? {
        guard let end else { return nil }
        let minutes = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h):" + (m < 10 ? "0\(m)" : "\(m)")
    }
}

// MARK: Screenshot Inbox

public struct ScreenshotItem: Identifiable, Hashable, Sendable, Codable {
    public var id: URL { url }
    public var url: URL
    public var date: Date
    /// Kept screenshots are never moved to the Trash by the tidy-up.
    public var isKept: Bool
    public init(url: URL, date: Date, isKept: Bool = false) { self.url = url; self.date = date; self.isKept = isKept }
}
