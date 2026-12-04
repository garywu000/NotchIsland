import Foundation

/// File requests serialized by the local CLI in its private inbox.
public enum DropActionRequest: Sendable, Equatable {
    case shelfAdd([URL])
    case run(id: String, paths: [URL])

    public enum ParseError: LocalizedError {
        case invalidRoute, invalidAction, invalidPath

        public var errorDescription: String? {
            switch self {
            case .invalidRoute: "Unrecognized file action request."
            case .invalidAction: "An action ID or title is required."
            case .invalidPath: "Provide one or more local file paths."
            }
        }
    }

    public static func parse(_ url: URL) -> Result<Self, ParseError> {
        guard let route = URLComponents(url: url, resolvingAgainstBaseURL: false),
              route.scheme?.lowercased() == "notchisland", route.user == nil, route.password == nil,
              route.port == nil, route.fragment == nil else { return .failure(.invalidRoute) }
        let shelf = route.host?.lowercased() == "shelf" && route.path == "/add"
        let action = route.host?.lowercased() == "action" && route.path == "/run"
        guard shelf || action else { return .failure(.invalidRoute) }
        let query = route.queryItems ?? []
        let ids = query.filter { $0.name == "id" }
        guard query.allSatisfy({ $0.name == "path" || (action && $0.name == "id") }) else {
            return .failure(.invalidRoute)
        }
        let values = query.filter { $0.name == "path" }
        let paths = values.compactMap { $0.value.flatMap(fileURL) }
        guard !paths.isEmpty, paths.count == values.count else { return .failure(.invalidPath) }
        if shelf { return .success(.shelfAdd(paths)) }
        guard ids.count == 1, let id = ids.first?.value, !id.isEmpty else { return .failure(.invalidAction) }
        return .success(.run(id: id, paths: paths))
    }

    public static func enabledAction(matching id: String, in actions: [DropAction]) -> DropAction? {
        let enabled = actions.filter(\.enabled)
        let titles = enabled.filter { $0.title.caseInsensitiveCompare(id) == .orderedSame }
        return enabled.first { $0.id == id }
            ?? titles.first { $0.unattendedIssue == nil }
            ?? titles.first
    }

    private static func fileURL(_ value: String) -> URL? {
        if value.hasPrefix("/"), !value.hasPrefix("//"), !value.utf8.contains(0) {
            return URL(fileURLWithPath: value).standardizedFileURL
        }
        guard let components = URLComponents(string: value), components.scheme?.lowercased() == "file",
              components.host.map({ $0.isEmpty || $0.lowercased() == "localhost" }) ?? true,
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil,
              components.path.hasPrefix("/"), !components.path.hasPrefix("//"),
              !components.path.utf8.contains(0) else { return nil }
        return URL(fileURLWithPath: components.path).standardizedFileURL
    }
}
