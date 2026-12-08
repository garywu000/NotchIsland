import AppKit
import EventKit
import IslandCore

@MainActor
public final class CalendarService {
    private let store = EKEventStore()
    private let stream = AsyncStream<CalendarEventInfo?>.makeStream(bufferingPolicy: .bufferingNewest(1))
    public var updates: AsyncStream<CalendarEventInfo?> { stream.stream }
    public var inProgressMeeting: CalendarEventInfo? { snapshot?.inProgress }
    public var upcomingMeeting: CalendarEventInfo? { snapshot?.upcoming }
    /// Today's timed events that haven't ended yet, soonest first (the Simple layout's Calendar widget).
    public var todaysEvents: [CalendarEventInfo] { snapshot?.today ?? [] }
    public var dismissedMeeting: CalendarEventInfo? { snapshot?.dismissed }

    private struct Snapshot: Equatable {
        var inProgress: CalendarEventInfo?
        var upcoming: CalendarEventInfo?
        var today: [CalendarEventInfo] = []
        var visible: CalendarEventInfo?
        var dismissed: CalendarEventInfo?
    }

    private var snapshot: Snapshot?
    private var cachedEvents = EventCache()
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    public var watchedCalendarIDs: Set<String>? { didSet { if watchedCalendarIDs != oldValue { refresh() } } }
    public var meetingAlertMinutes = 2 { didSet { if meetingAlertMinutes != oldValue { refresh() } } }
    /// Meetings the user dismissed from the closed island (persisted by the hub).
    public var dismissals = MeetingDismissals() { didSet { if dismissals != oldValue { refresh(invalidate: false) } } }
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
            MainActor.assumeIsolated { self?.refresh(invalidate: false) }
        }
        timer.tolerance = 0.5
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        refresh()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        cachedEvents = EventCache()
        snapshot = nil
    }

    isolated deinit { stop(); stream.continuation.finish() }

    private func refresh(invalidate: Bool = true) {
        guard observer != nil else { return }
        let now = Date.now
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let day = Calendar.current.dateInterval(of: .day, for: now) else {
            cachedEvents = EventCache()
            publish(Snapshot())
            return
        }

        let leadTime = max(MeetingWindow.leadTime, Double(max(0, meetingAlertMinutes)) * 60)
        let infos = cachedEvents.events(now: now, day: day, leadTime: leadTime, invalidate: invalidate) { start, end in
            loadEvents(from: start, through: end)
        }
        let visible = infos.filter { MeetingWindow.isVisible($0, now: now) }
        publish(Snapshot(
            inProgress: infos.first { $0.start <= now && $0.joinURL != nil },
            upcoming: infos.first { $0.start > now && $0.joinURL != nil },
            today: infos.filter { $0.start < day.end },
            visible: visible.first { !dismissals.contains($0) },
            dismissed: visible.first { dismissals.contains($0) }
        ))
        for info in alerts.due(infos, minutes: meetingAlertMinutes, now: now) where !dismissals.contains(info) {
            eventStream.continuation.yield(.meetingStarting(info))
        }
    }

    private func publish(_ next: Snapshot) {
        guard next != snapshot else { return }
        snapshot = next
        stream.continuation.yield(next.visible)
    }

    private func loadEvents(from start: Date, through end: Date) -> [CalendarEventInfo] {
        let calendars = watchedCalendarIDs.map { ids in store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) } }
        guard calendars?.isEmpty != true else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return store.events(matching: predicate).filter {
            Self.isEligible(isAllDay: $0.isAllDay, status: $0.status,
                            attendees: ($0.attendees ?? []).map { ($0.isCurrentUser, $0.participantStatus) })
        }.sorted { $0.startDate < $1.startDate }.map { event in
            let color = event.calendar?.color?.usingColorSpace(.sRGB).map {
                RGB(r: Double($0.redComponent), g: Double($0.greenComponent), b: Double($0.blueComponent))
            } ?? RGB(r: 1, g: 1, b: 1)
            return CalendarEventInfo(id: event.eventIdentifier ?? event.calendarItemIdentifier, title: event.title ?? "",
                                     start: event.startDate, end: event.endDate, calendarColor: color,
                                     joinURL: Self.joinURL(url: event.url, location: event.location, notes: event.notes), notes: event.notes)
        }
    }

    /// The five-second tick advances meeting windows in memory. EventKit invalidations reload immediately,
    /// with a one-minute fallback for missed notifications and enough lookahead to cross midnight.
    struct EventCache {
        private var loaded: (time: Date, day: DateInterval, end: Date, events: [CalendarEventInfo])?
        private static let lifetime: TimeInterval = 60

        mutating func events(now: Date, day: DateInterval, leadTime: TimeInterval, invalidate: Bool,
                             load: (Date, Date) -> [CalendarEventInfo]) -> [CalendarEventInfo] {
            let end = max(day.end, now.addingTimeInterval(leadTime + 1))
            let canReuse = loaded.map { cached in
                cached.day == day && cached.end >= end && now >= cached.time
                    && now.timeIntervalSince(cached.time) < Self.lifetime
            } ?? false
            if invalidate || !canReuse {
                let through = end.addingTimeInterval(Self.lifetime)
                loaded = (now, day, through, load(day.start.addingTimeInterval(-86_400), through))
            }
            return (loaded?.events ?? []).filter { $0.end > now && $0.start < end }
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

    private nonisolated static let nativeZoomLink = try? NSRegularExpression(pattern: "zoommtg://[^\\s<>()]+",
                                                                              options: .caseInsensitive)
    private nonisolated static let teamsHosts: Set<String> = ["teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft"]

    public nonisolated static func joinURL(url: URL?, location: String?, notes: String?) -> URL? {
        func isMeeting(_ url: URL) -> Bool {
            if url.scheme?.lowercased() == "zoommtg" { return webJoinURL(for: url) != nil }
            guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
                  url.user == nil, url.password == nil else { return false }
            if teamsHosts.contains(host) { return true }
            if host == "app.slack.com" { return url.path.hasPrefix("/huddle/") }
            return ["zoom.us", "zoom.com", "meet.google.com", "webex.com", "meet.goto.com", "chime.aws"]
                .contains { host == $0 || host.hasSuffix("." + $0) }
        }
        if let url, isMeeting(url) { return url }
        for field in [location, notes].compactMap({ $0 }) {
            let range = NSRange(field.startIndex..., in: field)
            for match in nativeZoomLink?.matches(in: field, range: range) ?? [] {
                if let r = Range(match.range, in: field), let url = URL(string: String(field[r])), isMeeting(url) { return url }
            }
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
                  url.user == nil, url.password == nil, url.port == nil,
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
        if host == "teams.microsoft.com", url.path.hasPrefix("/l/meetup-join/"),
           installed("com.microsoft.teams2") || installed("com.microsoft.teams") {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.scheme = "msteams"
            return components?.url ?? url
        }
        return url
    }
}
