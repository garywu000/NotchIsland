import AppKit
import IslandCore

@MainActor @Observable
public final class AgentService {
    public private(set) var board = AgentBoard()
    public var enabled = true {
        didSet {
            guard !enabled, oldValue else { return }
            board = AgentBoard()
            recent.removeAll()
            publish()
        }
    }
    @ObservationIgnored public var onHeadlineChange: ((AgentSession?) -> Void)?
    @ObservationIgnored private let notices = AsyncStream<TransientEvent>.makeStream(bufferingPolicy: .bufferingNewest(30))
    public var events: AsyncStream<TransientEvent> { notices.stream }
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var recent: [TimeInterval] = []

    @ObservationIgnored private let uptime: () -> TimeInterval

    public init(uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                now: @escaping () -> Date = Date.init) {
        self.uptime = uptime
        self.now = now
    }

    public func handle(_ url: URL) {
        guard enabled else { return }
        let date = now()
        let elapsed = uptime()
        recent.removeAll { elapsed - $0 >= 1 }
        guard recent.count < 30 else { return }
        recent.append(elapsed)
        guard case let .success(event) = AgentEvent.parse(url) else { return }
        board.expire(now: date)
        if let finished = board.apply(event, now: date) { notices.continuation.yield(.agentFinished(finished)) }
        publish()
    }

    public func dismiss(id: String) {
        board.remove(id: id)
        publish()
    }

    /// Dismisses finished agents as they were shown. A session that started a new run (or finished
    /// again) since the user saw it is left alone, so a quick Clear never removes live work.
    public func dismissFinished(_ shown: [AgentSession]) {
        var changed = false
        for seen in shown {
            guard let current = board.sessions.first(where: { $0.id == seen.id }),
                  current.state == .done || current.state == .failed,
                  current.state == seen.state, current.finishedAt == seen.finishedAt else { continue }
            board.remove(id: seen.id)
            changed = true
        }
        if changed { publish() }
    }

    public func expire() {
        board.expire(now: now())
        publish()
    }

    private func publish() {
        let date = now()
        onHeadlineChange?(board.headline(now: date))
        timer?.invalidate()
        timer = nil
        let deadlines = board.sessions.flatMap { session in
            // Completion is visible through the inclusive eight-second boundary.
            [session.expiresAt, session.finishedAt?.addingTimeInterval(8.001)].compactMap { $0 }
        }
        guard let next = deadlines.filter({ $0 > date }).min() else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.expire() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    isolated deinit { stop(); notices.continuation.finish() }

    public func open(_ session: AgentSession) {
        let workspace = NSWorkspace.shared
        let terminal = workspace.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        guard let host = session.hostBundleID.flatMap(workspace.urlForApplication(withBundleIdentifier:)) ?? terminal else { return }
        workspace.openApplication(at: host, configuration: .init()) { _, error in
            if error != nil, let terminal, host != terminal {
                Task { @MainActor in NSWorkspace.shared.openApplication(at: terminal, configuration: .init()) }
            }
        }
    }

    public func injectSample(_ on: Bool) {
        let date = now()
        for (kind, key, project, state, duration) in [
            (AgentKind.claude, "sample-permission", "notch-island", AgentState.needsInput, 60.0),
            (.codex, "sample-working", "api", .working, 720.0),
            (.claude, "sample-finished", "site", .done, 252.0)
        ] {
            board.remove(id: "\(kind.rawValue):\(key)")
            guard enabled, on else { continue }
            board.apply(.init(kind: kind, sessionID: key, state: .working, project: project), now: date.addingTimeInterval(-duration))
            board.apply(.init(kind: kind, sessionID: key, state: state,
                              detail: state == .needsInput ? "Needs permission" : nil), now: date)
        }
        publish()
    }
}
