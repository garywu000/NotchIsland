import Foundation

/// A macOS notification banner shown again in the island (prototype: Settings → Notifications in the island).
/// Read from the banner's Accessibility description, never from the notification database.
public struct MirroredNotification: Sendable, Equatable, Hashable {
    /// The banner's Accessibility identifier (a UUID per notification), used to avoid showing one twice.
    public var id: String
    public var app: String
    public var bundleID: String?
    public var title: String
    public var body: String
    /// Buttons the banner offers that the island repeats (calls: Accept / Decline). Names as macOS gives them.
    public var actions: [String]
    public private(set) var additionalCount = 0

    public init(id: String, app: String, bundleID: String? = nil, title: String, body: String, actions: [String] = []) {
        self.id = id
        self.app = app
        self.bundleID = bundleID
        self.title = title
        self.body = body
        self.actions = actions
    }

    /// An incoming call (FaceTime and other calling apps): it gets Accept / Decline and stays longer.
    public var isCall: Bool { actions.contains { MirroredNotificationParser.isAccept($0) } }

    public func matchesSource(name: String?, bundleIdentifier: String?) -> Bool {
        if let bundleID { return bundleID == bundleIdentifier }
        return !app.isEmpty && app == name
    }

    /// Keep only the displayed preview and a count. Hovering keeps the current preview's click target.
    public func grouping(_ incoming: MirroredNotification, keepCurrent: Bool) -> MirroredNotification? {
        guard !isCall, !incoming.isCall, bundleID == incoming.bundleID,
              matchesSource(name: incoming.app, bundleIdentifier: incoming.bundleID) else { return nil }
        var displayed = keepCurrent ? self : incoming
        displayed.additionalCount = min(additionalCount + 1, 100)
        return displayed
    }
}

public enum MirroredNotificationParser {
    /// Subroles macOS 26 gives a notification item (banners and alerts; the history list uses the same ones).
    public static func isNotificationSubrole(_ subrole: String?) -> Bool {
        guard let subrole else { return false }
        return subrole.hasPrefix("AXNotificationCenterBanner") || subrole.hasPrefix("AXNotificationCenterAlert")
    }

    /// The open Notification Center panel's list of earlier notifications, which the watcher doesn't walk into.
    public static func isHistoryList(subrole: String?, identifier: String?) -> Bool {
        subrole == "AXNotificationListItems" || identifier == "AXNotificationListItems" || subrole == "AXShowHistoryButton"
    }

    /// Custom Accessibility actions arrive as "Name:Close\nTarget:0x0\nSelector:(null)"; plain names pass through.
    public static func actionName(_ raw: String) -> String {
        guard raw.hasPrefix("Name:") else { return raw }
        let rest = raw.dropFirst(5)
        return String(rest.split(separator: "\n", maxSplits: 1).first ?? rest)
    }

    static let acceptWords = ["accept", "answer", "接听", "接受"]
    static let declineWords = ["decline", "reject", "拒绝", "挂断"]

    public static func isAccept(_ action: String) -> Bool {
        let a = actionName(action).lowercased()
        return acceptWords.contains { a.contains($0) }
    }
    public static func isDecline(_ action: String) -> Bool {
        let a = actionName(action).lowercased()
        return declineWords.contains { a.contains($0) }
    }

    /// Builds a notification from what the banner exposes: its description ("App, Title, [Subtitle,] Body") and the
    /// title/subtitle/body texts inside it. The texts win when present; the description fills in the app name.
    public static func parse(id: String, description: String?, texts: [String: String], actions: [String]) -> MirroredNotification? {
        let title = texts["title"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let subtitle = texts["subtitle"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var body = texts["body"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var app = ""
        if let description, !description.isEmpty {
            // The app comes first; everything after it repeats the title and body, which may contain commas too,
            // so only the first part is taken from here unless the texts are missing.
            let parts = description.components(separatedBy: ", ")
            app = parts.first ?? ""
            if title.isEmpty, body.isEmpty, parts.count > 1 {
                let rest = Array(parts.dropFirst())
                return MirroredNotification(id: id, app: app, title: rest[0],
                                            body: rest.dropFirst().joined(separator: ", "), actions: callActions(actions))
            }
        }
        if !subtitle.isEmpty { body = body.isEmpty ? subtitle : "\(subtitle) · \(body)" }
        guard !app.isEmpty || !title.isEmpty || !body.isEmpty else { return nil }
        return MirroredNotification(id: id, app: app.isEmpty ? title : app, title: title, body: body,
                                    actions: callActions(actions))
    }

    /// Only call buttons are repeated in the island; Reply, Show and the rest stay on the macOS banner.
    static func callActions(_ actions: [String]) -> [String] {
        let accept = actions.first { isAccept($0) }
        let decline = actions.first { isDecline($0) }
        return [decline, accept].compactMap { $0 }
    }

    /// Settings' app list: empty means every app; otherwise a case-insensitive match on the app's name or bundle ID.
    public static func allows(_ note: MirroredNotification, apps: [String]) -> Bool {
        let wanted = apps.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        guard !wanted.isEmpty else { return true }
        if note.isCall { return true }   // a call always comes through
        // WeChat is named Weixin in the Chinese edition; either name matches both.
        func aliases(_ n: String) -> Set<String> { ["wechat", "weixin", "微信"].contains(n) ? ["wechat", "weixin", "微信"] : [n] }
        let names = aliases(note.app.lowercased()), bundle = note.bundleID?.lowercased()
        return wanted.contains { names.contains($0) || $0 == bundle }
    }
}
