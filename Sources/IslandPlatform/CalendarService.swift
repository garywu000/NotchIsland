import AppKit
import EventKit
import IslandCore

@MainActor
public final class CalendarService {
    private let store = EKEventStore()
    private let stream = AsyncStream<CalendarEventInfo?>.makeStream(bufferingPolicy: .bufferingNewest(1))
    public var updates: AsyncStream<CalendarEventInfo?> { stream.stream }
    private var observer: NSObjectProtocol?
    private var timer: Timer?

    public init() {}

    public func requestAccess() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return true
        case .notDetermined, .writeOnly:
            guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") as? String != nil else { return false }
            let granted = (try? await store.requestFullAccessToEvents()) == true
            if observer != nil { refresh() }
            return granted
        default: return false
        }
    }

    public func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let timer = Timer(fire: Date.now.addingTimeInterval(60), interval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        refresh()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    isolated deinit { stop(); stream.continuation.finish() }

    private func refresh() {
        guard observer != nil else { return }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            stream.continuation.yield(nil)
            return
        }
        let now = Date.now
        // Fetch past the upper boundary so a meeting starting exactly one hour out is eligible.
        let window = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(3601), calendars: nil)
        let next = store.events(matching: window).filter {
            !$0.isAllDay && $0.status != .canceled && Self.isInWindow(start: $0.startDate, end: $0.endDate, now: now)
        }.min { $0.startDate < $1.startDate }

        stream.continuation.yield(next.map { event in
            let color = event.calendar?.color?.usingColorSpace(.sRGB).map {
                RGB(r: $0.redComponent, g: $0.greenComponent, b: $0.blueComponent)
            } ?? RGB(r: 1, g: 1, b: 1)
            return CalendarEventInfo(id: event.eventIdentifier ?? event.calendarItemIdentifier, title: event.title ?? "",
                                     start: event.startDate, end: event.endDate,
                                     calendarColor: color,
                                     joinURL: Self.joinURL(url: event.url, location: event.location, notes: event.notes))
        })
    }

    nonisolated static func isInWindow(start: Date, end: Date, now: Date) -> Bool {
        let interval = start.timeIntervalSince(now)
        return end > now && interval > -300 && interval <= 3600
    }

    private nonisolated static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    nonisolated static func joinURL(url: URL?, location: String?, notes: String?) -> URL? {
        func isMeeting(_ url: URL) -> Bool {
            guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
            return ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com"].contains(where: host.contains)
        }
        if let url, isMeeting(url) { return url }
        for field in [location, notes].compactMap({ $0 }) {
            let range = NSRange(field.startIndex..., in: field)
            for match in linkDetector?.matches(in: field, range: range) ?? [] {
                if let url = match.url, isMeeting(url) { return url }
            }
        }
        return nil
    }
}
