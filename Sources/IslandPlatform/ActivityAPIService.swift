import AppKit
import IslandCore

@MainActor @Observable
public final class ActivityAPIService: NSObject {
    public private(set) var activities: [ExternalActivity] = []
    public var enabled = true {
        didSet {
            if !enabled && oldValue {
                activities = []
                recent = []
                changes.continuation.yield([])
                scheduleBoundary()
            }
        }
    }
    @ObservationIgnored private let changes = AsyncStream<[ExternalActivity]>.makeStream(bufferingPolicy: .bufferingNewest(1))
    public var updates: AsyncStream<[ExternalActivity]> { changes.stream }
    @ObservationIgnored private let finished = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { finished.stream }
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var recent: [Date] = []
    @ObservationIgnored private var boundaryTimer: Timer?
    @ObservationIgnored private var listening = false

    public init(now: @escaping () -> Date = Date.init) { self.now = now; super.init() }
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
        let remaining = activities.filter { $0.updated > cutoff }
        if remaining != activities { activities = remaining; changes.continuation.yield(activities) }
    }
    public func handle(_ url: URL) {
        guard enabled, case let .success(request) = ExternalActivityRequest.parse(url) else { return }
        let time = now()
        recent.removeAll { time.timeIntervalSince($0) >= 1 }
        guard recent.count < 20 else { return }
        recent.append(time)
        expire()
        let previous = activities.first { $0.id == request.id }
        activities.removeAll { $0.id == request.id }
        if request.action == .update {
            let symbol = NSImage(systemSymbolName: request.symbol, accessibilityDescription: nil) == nil ? "bolt.fill" : request.symbol
            let activity = ExternalActivity(id: request.id, title: request.title ?? "", subtitle: request.subtitle,
                                            symbol: symbol, progress: request.progress, state: request.state,
                                            openURL: request.openURL, updated: time)
            activities.insert(activity, at: 0)
            if activities.count > 8 { activities.removeLast() }
            if activity.state != .running && previous?.state != activity.state { finished.continuation.yield(.activityFinished(activity)) }
        }
        changes.continuation.yield(activities)
        scheduleBoundary()
    }
    private func scheduleBoundary() {
        boundaryTimer?.invalidate()
        guard listening else { return }
        let time = now()
        let deadlines = activities.flatMap { activity in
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
    public func installCommandLineTool() throws -> URL {
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("notchisland") else { throw CocoaError(.fileNoSuchFile) }
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("notchisland")
        try Data(contentsOf: source).write(to: destination, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        return destination
    }
}
