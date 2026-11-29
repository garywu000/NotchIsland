import Foundation

public enum AgentKind: String, Sendable, Codable, CaseIterable { case claude, codex, other }
public enum AgentState: String, Sendable, Codable {
    case working, needsInput, done, failed
    var isFinished: Bool { self == .done || self == .failed }
}

public struct AgentSession: Identifiable, Hashable, Sendable, Codable {
    public let id: String
    public var kind: AgentKind
    public var project: String
    public var state: AgentState
    public var detail: String?
    public var startedAt: Date
    public var updatedAt: Date
    public var finishedAt: Date?
    public var hostBundleID: String?

    public init(id: String, kind: AgentKind, project: String, state: AgentState, detail: String? = nil,
                startedAt: Date, updatedAt: Date, finishedAt: Date? = nil, hostBundleID: String? = nil) {
        self.id = id
        self.kind = kind
        self.project = project
        self.state = state
        self.detail = detail
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.finishedAt = finishedAt
        self.hostBundleID = hostBundleID
    }

    public var displayName: String {
        switch kind { case .claude: "Claude"; case .codex: "Codex"; case .other: "Agent" }
    }

    public var symbol: String {
        switch kind {
        case .claude: "sparkle"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .other: "terminal.fill"
        }
    }

    public var expiresAt: Date {
        switch state {
        case .working: updatedAt.addingTimeInterval(7200)
        case .needsInput: updatedAt.addingTimeInterval(21600)
        case .done, .failed: (finishedAt ?? updatedAt).addingTimeInterval(1800)
        }
    }

    func recentlyFinished(at now: Date) -> Bool {
        guard state.isFinished, let finishedAt else { return false }
        return (0...8).contains(now.timeIntervalSince(finishedAt))
    }
}

public enum AgentEventError: Error, Equatable { case invalidURL, invalidKind, invalidSession, invalidState, invalidHost }

public struct AgentEvent: Sendable, Equatable {
    public var kind: AgentKind
    public var sessionID: String
    public var state: AgentState?
    public var project: String?
    public var detail: String?
    public var hostBundleID: String?
    public var end: Bool

    public init(kind: AgentKind, sessionID: String, state: AgentState? = nil, project: String? = nil,
                detail: String? = nil, hostBundleID: String? = nil, end: Bool = false) {
        self.kind = kind
        self.sessionID = sessionID
        self.state = state
        self.project = project
        self.detail = detail
        self.hostBundleID = hostBundleID
        self.end = end
    }

    fileprivate static func clean(_ text: String) -> String {
        text.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    fileprivate static func folder(_ text: String) -> String {
        let name = clean(text).split(separator: "/").last ?? ""
        return String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }

    fileprivate static func validSession(_ id: String) -> Bool {
        id.wholeMatch(of: /[a-zA-Z0-9._\-]{1,80}/) != nil
    }

    fileprivate static func validHost(_ id: String) -> Bool {
        id.wholeMatch(of: /[a-zA-Z0-9.\-]{1,120}/) != nil
    }

    public static func parse(_ url: URL) -> Result<Self, AgentEventError> {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "notchisland", parts.host?.lowercased() == "agent",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return .failure(.invalidURL) }
        let items = parts.queryItems ?? []
        func value(_ key: String) -> String? {
            items.first { $0.name == key }.map { $0.value ?? "" }
        }
        guard let kind = AgentKind(rawValue: value("kind") ?? "") else { return .failure(.invalidKind) }
        guard let id = value("session"), validSession(id) else { return .failure(.invalidSession) }
        let action = value("action")
        guard action == nil || action == "end" else { return .failure(.invalidURL) }
        let state = value("state").flatMap(AgentState.init(rawValue:))
        if value("state") != nil && state == nil { return .failure(.invalidState) }
        let host = value("host")
        if let host, !validHost(host) { return .failure(.invalidHost) }
        return .success(Self(kind: kind, sessionID: id, state: state, project: value("project").map(folder),
                             detail: value("detail").map { String(clean($0).prefix(60)) },
                             hostBundleID: host, end: action == "end"))
    }
}

public struct AgentBoard: Sendable, Equatable {
    public private(set) var sessions: [AgentSession] = []
    public init() {}

    @discardableResult
    public mutating func apply(_ e: AgentEvent, now: Date) -> AgentSession? {
        guard AgentEvent.validSession(e.sessionID), e.hostBundleID.map(AgentEvent.validHost) != false else { return nil }
        let id = "\(e.kind.rawValue):\(e.sessionID)"
        if e.end { remove(id: id); return nil }
        let previous = sessions.first { $0.id == id }
        var session = previous ?? AgentSession(id: id, kind: e.kind, project: "", state: .working,
                                               startedAt: now, updatedAt: now)
        let state = e.state ?? session.state
        if state == .working && session.state.isFinished { session.startedAt = now }
        session.finishedAt = state.isFinished ? (session.finishedAt ?? now) : nil
        session.state = state
        session.updatedAt = now
        if let project = e.project { session.project = AgentEvent.folder(project) }
        if let detail = e.detail {
            // Only these status labels may enter a retained session or a transient.
            let label = AgentEvent.clean(detail)
            session.detail = ["Needs permission", "Waiting for you", "Working", "Done", "Failed"].contains(label) ? label : nil
        }
        if let host = e.hostBundleID { session.hostBundleID = host }
        remove(id: id)
        let index = sessions.firstIndex { $0.updatedAt <= now } ?? sessions.endIndex
        sessions.insert(session, at: index)
        if sessions.count > 12 { sessions.removeLast() }
        return previous?.state.isFinished == false && state.isFinished ? session : nil
    }

    public mutating func expire(now: Date) { sessions.removeAll { $0.expiresAt <= now } }
    public mutating func remove(id: String) { sessions.removeAll { $0.id == id } }

    public func headline(now: Date) -> AgentSession? {
        sessions.last { $0.state == .needsInput }
            ?? sessions.first { $0.state == .working }
            ?? sessions.filter { $0.recentlyFinished(at: now) }.max { $0.finishedAt! < $1.finishedAt! }
    }

    public var needsInputCount: Int { sessions.count { $0.state == .needsInput } }
    public var workingCount: Int { sessions.count { $0.state == .working } }
}

public enum AgentFormat {
    public static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(exactly: seconds.rounded(.down)) ?? 0)
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m" }
        return String(format: "%ldh %02ldm", total / 3600, total / 60 % 60)
    }

    public static func finished(_ s: AgentSession) -> String {
        let seconds = max(0, (s.finishedAt ?? s.updatedAt).timeIntervalSince(s.startedAt))
        // No run start observed (first event was the finish): don't claim "0s".
        if seconds < 1 { return s.state == .failed ? "Failed" : "Done" }
        let duration = (60..<600).contains(seconds) ? "\(Int(seconds) / 60)m \(Int(seconds) % 60)s" : elapsed(seconds)
        return "\(s.state == .failed ? "Failed" : "Done") · \(duration)"
    }
}
