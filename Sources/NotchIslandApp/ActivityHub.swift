import AppKit
import ApplicationServices
import IslandCore
import IslandPlatform

/// Owns the system services (Now Playing, keys, power, Bluetooth, input source, calendar), keeps the
/// ActivityCenter up to date, and tells the island when the compact slot or a pop-up changes.
@MainActor @Observable
final class ActivityHub {
    enum CalendarAccess { case notAsked, granted, denied }

    private(set) var center = ActivityCenter()
    private(set) var calendarAccess: CalendarAccess
    private(set) var calendarPromptDismissed: Bool

    @ObservationIgnored weak var island: IslandController?
    @ObservationIgnored private var nowPlaying: NowPlayingService?
    @ObservationIgnored private let keys = HUDKeyService()
    @ObservationIgnored private let power = PowerWatcher()
    @ObservationIgnored private let bluetooth = BluetoothWatcher()
    @ObservationIgnored private let inputSource = InputSourceWatcher()
    @ObservationIgnored private let calendar = CalendarService()
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var timerFinish: DispatchWorkItem?
    @ObservationIgnored private var tick: Timer?
    /// True while our event tap owns the volume/brightness keys (system HUD suppressed).
    var keysActive: Bool { keys.isActive }

    init() {
        let d = UserDefaults.standard
        calendarAccess = switch d.string(forKey: "CalendarAccess") { case "granted": .granted; case "denied": .denied; default: .notAsked }
        calendarPromptDismissed = d.bool(forKey: "CalendarPromptDismissed")
    }

    // MARK: Lifecycle

    /// Starts the services once for the app's lifetime (timers survive display changes — Codex review M2 #8).
    /// The island attaches itself via `island` and may come and go with the notched display.
    func start() {
        if let helper = Bundle.main.resourceURL?.appendingPathComponent("libMediaRemoteHelper.dylib") {
            let service = NowPlayingService(helperURL: helper)
            nowPlaying = service
            service.start()
            listen(service.updates) { hub, info in hub.nowPlayingChanged(info) }
        }
        // Volume/brightness keys: only taken over with Accessibility. Until then macOS shows its own HUD,
        // so ours stays quiet — never both at once (user: "eliminate the doubling up").
        keys.start()
        listen(keys.interceptedEvents) { hub, e in
            // Only key presses we actually intercepted, and only while the tap really owns the keys
            // (Accessibility can be revoked at any time — Codex review M2 #4).
            guard hub.keys.isActive else { return }
            hub.island?.showTransient(e)
        }
        for watcher in [power.events, bluetooth.events, inputSource.events] {
            listen(watcher) { hub, e in hub.island?.showTransient(e) }
        }
        power.start(); bluetooth.start(); inputSource.start()
        if calendarAccess == .granted { startCalendar() }
        // Priority windows depend on the clock (paused > 30 s, meetings approaching): re-evaluate gently.
        tick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Accessibility granted while running → take over the keys without a relaunch.
                if !self.keys.isActive, AXIsProcessTrusted() { self.keys.start() }
                self.changed()
            }
        }
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        nowPlaying?.stop()
        keys.stop(); power.stop(); bluetooth.stop(); inputSource.stop(); calendar.stop()
        timerFinish?.cancel()
        tick?.invalidate()
    }

    private func listen<T: Sendable>(_ stream: AsyncStream<T>, _ handle: @escaping @MainActor (ActivityHub, T) -> Void) {
        tasks.append(Task { @MainActor [weak self] in
            for await value in stream {
                guard let self else { return }
                handle(self, value)
            }
        })
    }

    // MARK: Activities

    var primary: LiveActivity? { center.primary(now: .now) }

    /// Expanded Now tab order: a meeting within 5 min rises above Now Playing (design review #11).
    var ordered: [LiveActivity] {
        var list = center.ordered(now: .now)
        if let i = list.firstIndex(where: { $0.kind == .upcomingEvent }),
           case let .upcomingEvent(e) = list[i], abs(e.start.timeIntervalSinceNow) < 300 {
            list.insert(list.remove(at: i), at: 0)
        }
        return list
    }

    var showCalendarConnect: Bool { calendarAccess == .notAsked && !calendarPromptDismissed }

    /// Debug/QA: a sample track replaces the real one, so screenshots never show what the user is playing.
    @ObservationIgnored var sampleNowPlaying: NowPlayingInfo? { didSet { nowPlayingChanged(sampleNowPlaying) } }

    private func nowPlayingChanged(_ real: NowPlayingInfo?) {
        let info = sampleNowPlaying ?? real
        if let info { center.update(.nowPlaying(info), now: .now) } else { center.remove(.nowPlaying) }
        changed()
    }

    private func changed() { island?.activitiesChanged() }

    // MARK: Actions (from the views)

    func send(_ command: MediaCommand) { nowPlaying?.send(command) }

    func startTimer(_ duration: TimeInterval) {
        let info = TimerInfo(endDate: Date().addingTimeInterval(duration), totalDuration: duration)
        center.update(.timer(info), now: .now)
        timerFinish?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.timerFinished(info) }
        }
        timerFinish = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
        changed()
    }

    func cancelTimer() {
        timerFinish?.cancel()
        center.remove(.timer)
        changed()
    }

    private func timerFinished(_ info: TimerInfo) {
        center.remove(.timer)
        changed()
        NSSound(named: "Glass")?.play()
        let label = info.label.isEmpty ? Self.durationLabel(info.totalDuration) : info.label
        island?.showTransient(.timerFinished(label: label))
    }

    static func durationLabel(_ t: TimeInterval) -> String {
        Duration.seconds(t).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    func join(_ url: URL) { NSWorkspace.shared.open(url); island?.close() }

    func openApp(_ bundleID: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        island?.close()
    }

    func openCalendar() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        island?.close()
    }

    func connectCalendar() {
        Task { @MainActor in
            let granted = await calendar.requestAccess()
            calendarAccess = granted ? .granted : .denied
            UserDefaults.standard.set(granted ? "granted" : "denied", forKey: "CalendarAccess")
            if granted { startCalendar() }
            changed()
        }
    }

    /// Status-menu recovery: show the Connect row again, or open System Settings if access was denied.
    func reconnectCalendar() {
        if calendarAccess == .denied {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            calendarAccess = .notAsked   // re-check on the next Connect
            UserDefaults.standard.removeObject(forKey: "CalendarAccess")
        }
        calendarPromptDismissed = false
        UserDefaults.standard.set(false, forKey: "CalendarPromptDismissed")
        changed()
    }

    func dismissCalendarPrompt() {
        calendarPromptDismissed = true
        UserDefaults.standard.set(true, forKey: "CalendarPromptDismissed")
        changed()
    }

    private func startCalendar() {
        calendar.start()
        listen(calendar.updates) { hub, event in
            if let event { hub.center.update(.upcomingEvent(event), now: .now) } else { hub.center.remove(.upcomingEvent) }
            hub.changed()
        }
    }
}
