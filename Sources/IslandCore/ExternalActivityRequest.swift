import Foundation

public struct ExternalActivityRequest: Sendable, Equatable {
    public enum Action: String, Sendable { case update, end }
    public enum Error: Swift.Error, Equatable { case invalidURL, invalidID, missingTitle, invalidAction, invalidProgress, invalidState, invalidOpenURL }
    public var id: String
    public var action: Action
    public var title: String?
    public var subtitle: String?
    public var symbol: String
    public var progress: Double?
    public var state: ExternalActivity.State
    public var openURL: URL?

    public static func isAllowedOpenURL(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https": return url.host?.isEmpty == false
        case "file": return url.isFileURL && (url.host == nil || url.host == "" || url.host == "localhost") && url.path.hasPrefix("/")
        default: return false
        }
    }

    public static func parse(_ url: URL) -> Result<Self, Error> {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "notchisland", parts.host == "activity",
              parts.path.isEmpty || parts.path == "/" else { return .failure(.invalidURL) }
        func value(_ key: String) -> String? {
            parts.queryItems?.first { $0.name == key }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let id = value("id"), id.range(of: "^[A-Za-z0-9._-]{1,64}$", options: .regularExpression) != nil else { return .failure(.invalidID) }
        guard let action = Action(rawValue: value("action") ?? "update") else { return .failure(.invalidAction) }
        let title = value("title")
        if action == .update && (title ?? "").isEmpty { return .failure(.missingTitle) }
        var progress: Double?
        if let raw = value("progress") {
            guard let number = Double(raw), (0...1).contains(number) else { return .failure(.invalidProgress) }
            progress = number
        }
        guard let state = ExternalActivity.State(rawValue: value("state") ?? "running") else { return .failure(.invalidState) }
        var openURL: URL?
        if let raw = value("open") {
            guard let target = URL(string: raw), isAllowedOpenURL(target) else { return .failure(.invalidOpenURL) }
            openURL = target
        }
        return .success(Self(id: id, action: action, title: title.map { String($0.prefix(60)) },
                             subtitle: value("subtitle").map { String($0.prefix(80)) }, symbol: value("symbol") ?? "bolt.fill",
                             progress: progress, state: state, openURL: openURL))
    }
}
