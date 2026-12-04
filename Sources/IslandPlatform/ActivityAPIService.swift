import AppKit
import IslandCore

@MainActor @Observable
public final class ActivityAPIService: NSObject {
    public private(set) var activities: [ExternalActivity] = []
    @ObservationIgnored public var agentHandler: ((URL) -> Void)?
    @ObservationIgnored public var dropActionHandler: ((Result<DropActionRequest, DropActionRequest.ParseError>) -> Void)?
    public var enabled = true {
        didSet {
            if !enabled && oldValue {
                activities.removeAll { $0.isInternal != true }
                recent = []
                changes.continuation.yield(activities)
                scheduleBoundary()
            }
        }
    }
    @ObservationIgnored private let changes = AsyncStream<[ExternalActivity]>.makeStream(bufferingPolicy: .bufferingNewest(1))
    public var updates: AsyncStream<[ExternalActivity]> { changes.stream }
    @ObservationIgnored private let finished = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { finished.stream }
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var recent: [TimeInterval] = []
    @ObservationIgnored private var boundaryTimer: Timer?
    @ObservationIgnored private var listening = false

    @ObservationIgnored private let uptime: () -> TimeInterval
    @ObservationIgnored private let dropActionInbox: DropActionInbox

    public convenience init(uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                            now: @escaping () -> Date = Date.init) {
        self.init(requestDirectory: DropActionInbox.directory, uptime: uptime, now: now)
    }

    init(requestDirectory: URL, uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         now: @escaping () -> Date = Date.init) {
        self.uptime = uptime
        self.now = now
        dropActionInbox = DropActionInbox(directory: requestDirectory)
    }
    public func start() {
        listening = true
        scheduleBoundary()
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(receive(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }
    public func stop() {
        listening = false
        boundaryTimer?.invalidate()
        boundaryTimer = nil
        NSAppleEventManager.shared().removeEventHandler(forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }
    @objc private func receive(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let raw = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: raw) else { return }
        handle(url)
    }
    public func expire() {
        let cutoff = now().addingTimeInterval(-1800)
        let remaining = activities.filter { $0.isInternal == true || $0.updated > cutoff }
        if remaining != activities { activities = remaining; changes.continuation.yield(activities) }
    }
    public func handle(_ url: URL) {
        if url.scheme?.lowercased() == "notchisland", url.host?.lowercased() == "cli" {
            if let dropActionHandler, let request = dropActionInbox.take(url) { dropActionHandler(request) }
            return
        }
        // The "Allow scripts and agents to post activities" opt-out covers agent URLs too.
        if url.scheme?.lowercased() == "notchisland", url.host?.lowercased() == "agent" {
            if enabled { agentHandler?(url) }
            return
        }
        guard enabled, case let .success(request) = ExternalActivityRequest.parse(url),
              request.id != "keep-awake", !activities.contains(where: { $0.id == request.id && $0.isInternal == true }) else { return }
        let time = now()
        let elapsed = uptime()
        recent.removeAll { elapsed - $0 >= 1 }
        guard recent.count < 20 else { return }
        recent.append(elapsed)
        expire()
        let previous = activities.first { $0.id == request.id }
        activities.removeAll { $0.id == request.id }
        if request.action == .update {
            let symbol = NSImage(systemSymbolName: request.symbol, accessibilityDescription: nil) == nil ? "bolt.fill" : request.symbol
            let activity = ExternalActivity(id: request.id, title: request.title ?? "", subtitle: request.subtitle,
                                            symbol: symbol, progress: request.progress, state: request.state,
                                            openURL: request.openURL, updated: time)
            activities.insert(activity, at: 0)
            if activities.filter({ $0.isInternal != true }).count > 8,
               let index = activities.lastIndex(where: { $0.isInternal != true }) { activities.remove(at: index) }
            if activity.state != .running && previous?.state != activity.state { finished.continuation.yield(.activityFinished(activity)) }
        }
        changes.continuation.yield(activities)
        scheduleBoundary()
    }
    /// In-process producers own their lifetime and bypass the external URL API setting and rate limit.
    public func postInternal(_ value: ExternalActivity) {
        var activity = value
        activity.isInternal = true
        activity.updated = now()
        activities.removeAll { $0.id == activity.id }
        activities.insert(activity, at: 0)
        changes.continuation.yield(activities)
        scheduleBoundary()
    }

    public func removeInternal(id: String) {
        activities.removeAll { $0.id == id && $0.isInternal == true }
        changes.continuation.yield(activities)
        scheduleBoundary()
    }

    private func scheduleBoundary() {
        boundaryTimer?.invalidate()
        guard listening else { return }
        let time = now()
        let deadlines = activities.filter { $0.isInternal != true }.flatMap { activity in
            [activity.updated.addingTimeInterval(activity.state == .running ? 600 : 8),
             activity.updated.addingTimeInterval(1800)]
        }
        guard let next = deadlines.filter({ $0 > time }).min() else { return }
        let timer = Timer(timeInterval: max(0.01, next.timeIntervalSince(time)), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.expire()
                self.changes.continuation.yield(self.activities)
                self.scheduleBoundary()
            }
        }
        timer.tolerance = 0.05
        boundaryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    public func installCommandLineTool(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
                                       source: URL? = Bundle.main.resourceURL?.appendingPathComponent("notchisland")) throws -> URL {
        guard let source else { throw CocoaError(.fileNoSuchFile) }
        let directory = homeDirectory.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("notchisland")
        try Data(contentsOf: source).write(to: destination, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        return destination
    }
}
