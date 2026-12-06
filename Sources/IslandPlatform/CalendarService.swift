import AppKit
import EventKit
import IslandCore

@MainActor
public final class CalendarService {
    private let store = EKEventStore()
    private let stream = AsyncStream<CalendarEventInfo?>.makeStream(bufferingPolicy: .bufferingNewest(1))
    public var updates: AsyncStream<CalendarEventInfo?> { stream.stream }
    public private(set) var inProgressMeeting: CalendarEventInfo?
    public private(set) var upcomingMeeting: CalendarEventInfo?
    /// Today's timed events that haven't ended yet, soonest first (the Simple layout's Calendar widget).
    public private(set) var todaysEvents: [CalendarEventInfo] = []
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    public var watchedCalendarIDs: Set<String>? { didSet { refresh() } }
    public var meetingAlertMinutes = 2 { didSet { refresh() } }
    /// Meetings the user dismissed from the closed island (persisted by the hub).
    public var dismissals = MeetingDismissals() { didSet { if dismissals != oldValue { refresh() } } }
    /// The meeting that would be showing now if it hadn't been dismissed (for "Show Again").
    public private(set) var dismissedMeeting: CalendarEventInfo?
    private var alerts = MeetingAlertScheduler()
    private let eventStream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { eventStream.stream }

    public func availableCalendars() -> [(id: String, title: String, sourceTitle: String, color: RGB)] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        return store.calendars(for: .event).map { calendar in
            let c = calendar.color?.usingColorSpace(.sRGB)
            return (calendar.calendarIdentifier, calendar.title, calendar.source.title,
                    RGB(r: Double(c?.redComponent ?? 1), g: Double(c?.greenComponent ?? 1), b: Double(c?.blueComponent ?? 1)))
        }
    }

    /// Which accounts' calendars macOS shares with the app: account type and name with a calendar count, never events.
    public func sourceSummary() -> String {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return "calendar access: not granted" }
        func kind(_ type: EKSourceType) -> String {
            switch type {
            case .local: "On My Mac"; case .exchange: "Exchange"; case .calDAV: "CalDAV"; case .mobileMe: "iCloud"
            case .subscribed: "Subscribed"; case .birthdays: "Birthdays"; @unknown default: "Other"
            }
        }
        let groups = Dictionary(grouping: store.calendars(for: .event)) { "\(kind($0.source.sourceType)): \($0.source.title)" }
        return groups.map { "\($0.key) (\($0.value.count))" }.sorted().joined(separator: "; ")
    }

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
        let timer = Timer(fire: Date.now.addingTimeInterval(5), interval: 5, repeats: true) { [weak self] _ in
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
        inProgressMeeting = nil
        upcomingMeeting = nil
        todaysEvents = []
    }

    isolated deinit { stop(); stream.continuation.finish() }

    private func refresh() {
        guard observer != nil else { return }
        inProgressMeeting = nil
        upcomingMeeting = nil
        dismissedMeeting = nil
        todaysEvents = []
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            stream.continuation.yield(nil)
            return
        }
        let now = Date.now
        guard let endOfToday = Calendar.current.dateInterval(of: .day, for: now)?.end else { return }
        let calendars = watchedCalendarIDs.map { ids in store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) } }
        guard calendars?.isEmpty != true else { stream.continuation.yield(nil); return }
        let end = max(endOfToday, now.addingTimeInterval(max(MeetingWindow.leadTime, Double(max(0, meetingAlertMinutes)) * 60) + 1))
        let window = store.predicateForEvents(withStart: Calendar.current.startOfDay(for: now).addingTimeInterval(-86400), end: end, calendars: calendars)
        let eligible = store.events(matching: window).filter {
            Self.isEligible(isAllDay: $0.isAllDay, status: $0.status,
                            attendees: ($0.attendees ?? []).map { ($0.isCurrentUser, $0.participantStatus) }) &&
            ($0.endDate > now && $0.startDate < end)
        }.sorted { $0.startDate < $1.startDate }

        let infos = eligible.map { event in
            let color = event.calendar?.color?.usingColorSpace(.sRGB).map {
                RGB(r: Double($0.redComponent), g: Double($0.greenComponent), b: Double($0.blueComponent))
            } ?? RGB(r: 1, g: 1, b: 1)
            return CalendarEventInfo(id: event.eventIdentifier ?? event.calendarItemIdentifier, title: event.title ?? "",
                                     start: event.startDate, end: event.endDate,
                                     calendarColor: color,
                                     joinURL: Self.joinURL(url: event.url, location: event.location, notes: event.notes), notes: event.notes)
        }
        todaysEvents = infos.filter { $0.end > now && $0.start < endOfToday }
        inProgressMeeting = infos.first { $0.start <= now && $0.end > now && $0.joinURL != nil }
        upcomingMeeting = infos.first { $0.start > now && $0.joinURL != nil }
        // Any timed event, from an hour before until it ends; nothing otherwise (user, 2026-11-30).
        let visible = infos.filter { MeetingWindow.isVisible($0, now: now) }
        dismissedMeeting = visible.first { dismissals.contains($0) }
        stream.continuation.yield(visible.first { !dismissals.contains($0) })
        for info in alerts.due(infos, minutes: meetingAlertMinutes, now: now) where !dismissals.contains(info) {
            eventStream.continuation.yield(.meetingStarting(info))
        }
    }

    nonisolated static func isEligible(isAllDay: Bool, status: EKEventStatus,
                                      attendees: [(isCurrentUser: Bool, status: EKParticipantStatus)]) -> Bool {
        !isAllDay && status != .canceled && !attendees.contains { $0.isCurrentUser && $0.status == .declined }
    }

    nonisolated static func isInWindow(start: Date, end: Date, now: Date, calendar: Calendar = .current) -> Bool {
        guard let endOfToday = calendar.dateInterval(of: .day, for: now)?.end else { return false }
        return end > now && start > now.addingTimeInterval(-300) && start < endOfToday
    }

    private nonisolated static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    public nonisolated static func joinURL(url: URL?, location: String?, notes: String?) -> URL? {
        func isMeeting(_ url: URL) -> Bool {
            if url.scheme?.lowercased() == "zoommtg" { return true }
            guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
            if host == "app.slack.com" { return url.path.hasPrefix("/huddle/") }
            return ["zoom.us", "zoom.com", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "meet.goto.com", "chime.aws"]
                .contains { host == $0 || host.hasSuffix("." + $0) }
        }
        if let url, isMeeting(url) { return url }
        for field in [location, notes].compactMap({ $0 }) {
            let range = NSRange(field.startIndex..., in: field)
            let native = try? NSRegularExpression(pattern: "zoommtg://[^\\s<>]+", options: .caseInsensitive)
            if let match = native?.firstMatch(in: field, range: range), let r = Range(match.range, in: field),
               let url = URL(string: String(field[r])) { return url }
            for match in linkDetector?.matches(in: field, range: range) ?? [] {
                if let url = match.url, isMeeting(url) { return url }
            }
        }
        return nil
    }

    // Normalize calendar-provided native links before generating a trusted native target.
    static nonisolated func webJoinURL(for url: URL) -> URL? {
        if url.scheme?.lowercased() == "zoommtg" {
            guard url.host?.lowercased() == "zoom.us", url.path == "/join",
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  let number = items.first(where: { $0.name == "confno" })?.value,
                  !number.isEmpty, number.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            var components = URLComponents()
            components.scheme = "https"
            components.host = "zoom.us"
            components.path = "/j/" + number
            components.queryItems = items.filter { $0.name == "pwd" }
            return components.url
        }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else { return nil }
        return url
    }

    public func nativeJoinURL(for url: URL) -> URL {
        Self.nativeJoinURL(for: url) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }

    public nonisolated static func nativeJoinURL(for url: URL, installed: (String) -> Bool) -> URL {
        guard let host = url.host?.lowercased() else { return url }
        if url.scheme?.lowercased() == "zoommtg", !installed("us.zoom.xos"),
           let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
           let number = items.first(where: { $0.name == "confno" })?.value, !number.isEmpty {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "zoom.us"
            components.path = "/j/" + number
            components.queryItems = items.filter { $0.name == "pwd" }
            return components.url ?? url
        }
        if (host == "zoom.us" || host.hasSuffix(".zoom.us") || host == "zoom.com" || host.hasSuffix(".zoom.com")),
           url.path.hasPrefix("/j/"), installed("us.zoom.xos") {
            var components = URLComponents()
            components.scheme = "zoommtg"
            components.host = "zoom.us"
            components.path = "/join"
            components.queryItems = [URLQueryItem(name: "confno", value: String(url.path.dropFirst(3)))]
                + (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "pwd" } ?? [])
            return components.url ?? url
        }
        if ["teams.microsoft.com", "teams.live.com"].contains(host),
           installed("com.microsoft.teams2") || installed("com.microsoft.teams") {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.scheme = "msteams"
            components?.host = nil
            return components?.url ?? url
        }
        return url
    }
}
