import AppKit
import EventKit
import CoreBluetooth
import ApplicationServices
import IslandCore
import IslandPlatform

/// Owns the system services (Now Playing, keys, power, Bluetooth, input source, calendar), keeps the
/// ActivityCenter up to date, and tells the island when the compact slot or a pop-up changes.
@MainActor @Observable
final class ActivityHub {
    enum CalendarAccess { case notAsked, granted, denied }

    let shelf = ShelfService(resolveInBackground: true)
    let updates = UpdateService()
    let clipboard = ClipboardHistoryService()
    let agents = AgentService()
    let systemStats = SystemStatsService()
    let deviceBatteries = DeviceBatteryService()
    let wallpaper = WallpaperTintService()
    let activityAPI = ActivityAPIService()
    let camera = CameraMirrorService()
    let cameraNotes = CameraNotesStore()
    @ObservationIgnored lazy var dropActions = DropActionsController(shelf: shelf, activities: activityAPI,
                                                                    cameraNotes: cameraNotes, hub: self)
    @ObservationIgnored lazy var downloads = DownloadsController(shelf: shelf, activities: activityAPI)
    let appVolume = AppVolumeService()
    var audioRoutes = AudioRouteService()
    let noteEditor = NoteEditorWindow()
    @ObservationIgnored weak var settingsStore: SettingsStore?
    private var meetingDetector = MeetingDetector()
    private(set) var meetingContext = MeetingContext.none
    var meetingSample: Bool? { didSet { changed() } }
    private let sampleCall = CaptureApp(pid: 4242, bundleID: "com.example.call", name: "Sample Call")
    private var sampleMeeting: CalendarEventInfo {
        .init(id: "m7-sample", title: "Sample Meeting", start: .now.addingTimeInterval(-60),
              end: .now.addingTimeInterval(1800), calendarColor: RGB(r: 0.4, g: 0.7, b: 1),
              joinURL: nil, notes: "Review the agenda.\n- Discuss next steps\n- Questions")
    }
    var notesPromoted: Bool { settings.cameraNotesAutoPromoteInMeetings && meetingContext.isActive }
    func updateNotesConfig(_ change: (inout TeleprompterConfig) -> Void) {
        guard let settingsStore else { return }
        var config = settingsStore.value.cameraNotesConfig
        change(&config)
        settingsStore.value.cameraNotesConfig = config
    }
    /// Today's remaining events, for the Simple layout (no event content leaves the Mac).
    var todayEvents: [CalendarEventInfo] = []
    let privacy = PrivacyMonitor()
    var privacyMonitor: PrivacyMonitor { privacy }
    @ObservationIgnored lazy var quickControls = QuickControlsService(privacy: privacy, activityAPI: activityAPI)
    var privacyUsage: PrivacyUsage {
        guard settings.privacyIndicatorEnabled else { return .none }
        if meetingSample == true { return .init(microphoneApps: [sampleCall], cameraOn: true, cameraLikelyApp: sampleCall) }
        return privacy.usage
    }
    /// What the closed island shows dots for: Siri's listening is left out, so asking Siri something doesn't
    /// push the island out of the notch (the glow shows it instead; the Now tab still lists Siri).
    var compactPrivacyUsage: PrivacyUsage {
        var usage = VoiceAssistant.withoutAssistant(privacyUsage)
        // Siri's speech service often holds the mic before macOS names it: while Siri is heard, that's Siri too.
        if siriHeard { usage.microphoneInUseUnattributed = false }
        return usage
    }
    /// The hardware notch's own curves, for the glow on the bare notch: bottom corner radius and the small
    /// concave flare where it meets the top bezel. Calibrated by eye on this Mac (debug `siri-notch`).
    var hardwareNotchRadius: CGFloat = UserDefaults.standard.object(forKey: "SiriNotchBottomRadius") as? CGFloat ?? 12
    var hardwareNotchFlare: CGFloat = UserDefaults.standard.object(forKey: "SiriNotchTopFlare") as? CGFloat ?? 0
    /// How far the glass edge sits outside the notch rectangle macOS reports (it reports the safe area, which is a
    /// little smaller than the physical cut-out).
    var hardwareNotchOutset: CGFloat = UserDefaults.standard.object(forKey: "SiriNotchOutset") as? CGFloat ?? 2
    /// Continuous ("squircle") bottom corners instead of circular arcs with top flares.
    var hardwareNotchContinuous: Bool = UserDefaults.standard.object(forKey: "SiriNotchContinuous") as? Bool ?? true
    /// Siri holds the microphone (smoothed), whatever the glow setting.
    var siriHeard: Bool { siriSample ?? siriHold.visible }
    /// Siri holds the microphone and the user wants the island to glow for it.
    /// Smoothed: short blips are ignored and short gaps bridged (`ListeningHold`), so the glow doesn't flicker.
    var siriListening: Bool { siriSample ?? (settings.siriGlowEnabled && siriHold.visible) }
    /// Debug bridge override for the glow (nil = live).
    var siriSample: Bool? { didSet { changed() } }
    private var siriHold = ListeningHold()
    @ObservationIgnored private var siriRecheck: DispatchWorkItem?

    private func updateSiriListening() {
        let heard = VoiceAssistant.isListening(privacy.usage)
        siriRecheck?.cancel()
        siriRecheck = nil
        let wasVisible = siriHold.visible
        let delay = siriHold.update(listening: heard, at: ProcessInfo.processInfo.systemUptime)
        // The closed island changes shape with Siri (bare notch while it listens).
        if siriHold.visible != wasVisible { changed() }
        guard let delay else { return }
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.updateSiriListening() } }
        siriRecheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, delay), execute: item)
    }
    @ObservationIgnored private var controlObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var appActivationObserver: NSObjectProtocol?
    @ObservationIgnored lazy var screenshots = ScreenshotService(shelf: shelf)
    private(set) var settings = AppSettings()
    var center = ActivityCenter()   // settable from the hub's extensions (meetings)
    private(set) var calendarAccess: CalendarAccess
    private(set) var calendarPromptDismissed: Bool

    var islands: [IslandController] = [] {
        didSet {
            guard started else { return }
            if islands.isEmpty { keys.stop() }
            else if oldValue.isEmpty { keys.start() }
            updateCameraVisibility()
            updateAppVolumeVisibility()
            deliverPendingCapture()
            wallpaper.refresh()   // the notched display may have just appeared (Codex review 0.8.0 r1 #7)
        }
    }
    /// Capture starts no display could show yet (full screen, another pop-up). Only recent ones whose device is
    /// still in use are shown later, and only a few: a stale "camera started" after an hour helps nobody.
    @ObservationIgnored private var pendingCaptures: [(start: PrivacyStart, at: TimeInterval)] = []
    static let pendingCaptureLifetime: TimeInterval = 30
    static let pendingCaptureLimit = 3

    func deliverPendingCapture() {
        guard !pendingCaptures.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let live = privacy.usage
        pendingCaptures.removeAll { item in
            now - item.at > Self.pendingCaptureLifetime
                || (!item.start.newlyStarted.contains(.camera) || !live.cameraOn)
                && (!item.start.newlyStarted.contains(.microphone) || !live.microphoneOn)
        }
        guard !pendingCaptures.isEmpty else { return }
        let ready = islands.filter { $0.panel.isVisible && !$0.isMeasuringAnimation && $0.machine.canPresentCaptureStart }
        guard let target = ready.first(where: { $0.geometry.screenFrame.contains(NSEvent.mouseLocation) })
            ?? ready.first(where: { !$0.geometry.isFloating }) ?? ready.first else { return }
        let next = pendingCaptures.removeFirst()
        target.showTransient(.captureStarted(next.start))
    }

    @ObservationIgnored var checkDisplayVisibility: (() -> Void)?
    var shortcutAvailable = false
    var notchedIsland: IslandController? { islands.first { !$0.geometry.isFloating } }
    /// Highlights and progress in the island (0.8.0); nil keeps the original white look.
    /// Reads only the chosen accent's source, so a wallpaper read or a song change doesn't redraw the island
    /// while, say, Blue is chosen (Codex review 0.8.0 r1 #8).
    var accentRGB: RGB? {
        switch settings.accent {
        case .wallpaper: settings.accent.resolved(AccentSources(wallpaper: wallpaper.average))
        case .music: settings.accent.resolved(AccentSources(music: musicTint))
        case .system: settings.accent.resolved(AccentSources(system: systemAccent))
        case .custom: settings.accent.resolved(AccentSources(custom: settings.customAccent))
        default: settings.accent.rgb
        }
    }
    /// Opening the island used to read Focus, Wi-Fi, appearance and permissions twice, inside the opening spring.
    /// Now it's one read once the spring has settled; the row shows the last states until then (they rarely
    /// change while it's closed, and the services' own observers cover most changes).
    /// Each opening restarts the wait, and the read is skipped if Now was closed meanwhile (Codex 0.8.0 r2 #8).
    func refreshQuickControlsSoon() {
        quickControlsRefresh?.cancel()
        quickControlsRefresh = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
            guard let self else { return }
            self.quickControlsRefresh = nil
            if self.quickControlsVisible { self.quickControls.refresh() }
        }
    }
    @ObservationIgnored private var quickControlsRefresh: Task<Void, Never>?

    /// Every source, for the Settings swatches.
    func accentSources() -> AccentSources {
        AccentSources(wallpaper: wallpaper.average, music: musicTint, system: systemAccent, custom: settings.customAccent)
    }
    /// Artwork colour of the song that's loaded (playing or paused); only changes when the colour does.
    private(set) var musicTint: RGB?
    /// macOS's accent colour (System Settings → Appearance), kept current for the macOS Accent choice.
    private(set) var systemAccent: RGB? = ActivityHub.readSystemAccent()
    @ObservationIgnored private var accentObservers: [NSObjectProtocol] = []
    static func readSystemAccent() -> RGB? {
        guard let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return nil }
        return RGB(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
    }
    /// Address the display under the pointer. If it has no island, use the built-in one.
    var island: IslandController? {
        islands.first { $0.geometry.screenFrame.contains(NSEvent.mouseLocation) } ?? notchedIsland ?? islands.first
    }
    var shortcutIsland: IslandController? {
        let visible = islands.filter { !$0.machine.isFullScreen }
        return visible.first { $0.geometry.screenFrame.contains(NSEvent.mouseLocation) }
            ?? visible.first { !$0.geometry.isFloating } ?? visible.first
    }
    @ObservationIgnored private var started = false
    @ObservationIgnored private var nowPlaying: NowPlayingService?
    @ObservationIgnored private let keys = HUDKeyService()
    @ObservationIgnored private let power = PowerWatcher()
    @ObservationIgnored private let bluetooth = BluetoothWatcher()
    @ObservationIgnored private let inputSource = InputSourceWatcher()
    // M9a: health alerts, Caps Lock, desktop switch.
    @ObservationIgnored let systemAlerts = SystemAlertMonitor()
    @ObservationIgnored let capsLock = CapsLockWatcher()
    @ObservationIgnored let copies = CopyWatcher()
    @ObservationIgnored let notificationMirror = NotificationMirrorWatcher()
    @ObservationIgnored let spaces = SpaceSwitchWatcher()
    @ObservationIgnored var lastAlertPolicy: SystemAlertPolicy?
    /// Debug: forces the Focus state (`focus-sample:on|off`); nil follows the real Focus.
    var focusSample: Bool? { didSet { changed() } }
    /// Debug: a sample meeting (`event-sample`), standing in for the calendar's.
    @ObservationIgnored var sampleEvent: CalendarEventInfo?
    @ObservationIgnored let calendar = CalendarService()
    /// Calendars the user can choose to watch (Settings).
    func availableCalendars() -> [(id: String, title: String, sourceTitle: String, color: RGB)] { calendar.availableCalendars() }
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var timerFinish: DispatchWorkItem?
    private let clockObserver = WallClockObserver()
    @ObservationIgnored private var tick: Timer?
    /// True while our event tap owns the volume/brightness keys (system HUD suppressed).
    var keysActive: Bool { keys.isActive }
    var keyDiagnostics: String { keys.diagnosticSummary }

    init() {
        let d = UserDefaults.standard
        calendarAccess = switch d.string(forKey: "CalendarAccess") { case "granted": .granted; case "denied": .denied; default: .notAsked }
        calendarPromptDismissed = d.bool(forKey: "CalendarPromptDismissed")
    }

    // MARK: Lifecycle

    /// Starts the services once for the app's lifetime (timers survive display changes — Codex review M2 #8).
    /// The island attaches itself via `island` and may come and go with the notched display.
    func start() {
        guard !started else { return }
        let refreshAccent: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.systemAccent = ActivityHub.readSystemAccent() }
        }
        accentObservers = [
            NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main, using: refreshAccent),
            DistributedNotificationCenter.default().addObserver(forName: .init("AppleColorPreferencesChangedNotification"), object: nil, queue: .main, using: refreshAccent),
        ]
        wallpaper.screen = { [weak self] in
            let id = self?.notchedIsland?.displayID
            return NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
                ?? NSScreen.main
        }
        if let helper = Bundle.main.resourceURL?.appendingPathComponent("libMediaRemoteHelper.dylib") {
            let service = NowPlayingService(helperURL: helper)
            nowPlaying = service
            if settings.nowPlayingEnabled { service.start() }
            listen(service.updates) { hub, info in hub.nowPlayingChanged(info) }
        }
        // Volume/brightness keys: only taken over with Accessibility. Until then macOS shows its own HUD,
        // so ours stays quiet — never both at once (user: "eliminate the doubling up").
        keys.shouldPassThrough = { [weak self] in
            guard let island = self?.island else { return true }
            return island.machine.isFullScreen || island.presentation == .dropTarget || island.isMeasuringAnimation
        }
        started = true
        wallpaper.refresh()   // now with the notched screen, not the launch-time main one
        // Default to lazy discovery. Opted-in remembered levels can reattach on new playback.
        appVolume.setMixerVisible(false)
        appVolume.rememberLevels = settings.rememberAppLevels
        if settings.perAppVolumeEnabled && settings.rememberAppLevels {
            appVolume.start(reattachOnNewPlayback: true)
        }
        audioRoutes.start()
        clipboard.collapse = { [weak self] in self?.islands.forEach { $0.close() } }
        clipboard.isIslandCollapsed = { [weak self] in
            guard let self else { return false }
            return self.islands.allSatisfy {
                if case .expanded = $0.presentation { return false }
                if case .dropTarget = $0.presentation { return false }
                return true
            }
        }
        clipboard.start(settings: settings)
        activityAPI.enabled = settings.activityAPIEnabled
        agents.enabled = settings.agentsEnabled
        agents.onHeadlineChange = { [weak self] session in
            guard let self else { return }
            self.center.setAgentHeadline(session)
            self.changed()
        }
        activityAPI.agentHandler = { [weak agents] url in agents?.handle(url) }
        activityAPI.dropActionHandler = { [weak self] request in self?.dropActions.receive(request) }
        dropActions.configureWatches(settings.folderWatches)
        if let folder = settings.downloadsFolder { downloads.configure(folder: folder) }
        agents.expire()
        activityAPI.start()
        privacy.onChange = { [weak self] in
            guard let self else { return }
            self.quickControls.refreshMicrophone()
            self.updateSiriListening()
            self.changed()
        }
        camera.onCaptureStateChanged = { [weak self] running, uid in self?.privacy.setMirrorRunning(running, deviceUID: uid) }
        listen(privacy.events) { hub, event in
            guard hub.settings.privacyIndicatorEnabled, hub.settings.shows(.privacy),
                  case let .captureStarted(start) = event else { return }
            hub.pendingCaptures.append((start, ProcessInfo.processInfo.systemUptime))
            if hub.pendingCaptures.count > Self.pendingCaptureLimit { hub.pendingCaptures.removeFirst() }
            hub.deliverPendingCapture()
        }
        privacy.start()
        quickControls.startObservingAppearance()
        quickControls.refresh()
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification] {
            controlObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if name == NSWorkspace.didWakeNotification || self.quickControlsVisible {
                        self.quickControls.refresh()
                    } else if self.focusAffectsPlayback {
                        self.quickControls.refreshFocusStatus()
                    }
                }
            })
        }
        appActivationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.quickControls.refresh() }
        }
        screenshots.start(settings: settings)
        listen(activityAPI.updates) { hub, activities in
            hub.center.setExternalActivities(activities)
            hub.changed()
        }
        for events in [activityAPI.events, agents.events, screenshots.events, calendar.events] {
            listen(events) { hub, event in hub.island?.showTransient(event) }
        }
        if island != nil { keys.start() }
        listen(keys.interceptedEvents) { hub, e in
            // Only key presses we actually intercepted, and only while the tap really owns the keys
            // (Accessibility can be revoked at any time — Codex review M2 #4).
            guard hub.keys.isActive else { return }
            hub.island?.showTransient(e)
        }
        // A desktop switch belongs to the notched display it was measured on, not the one under the pointer
        // (Codex review r1 #2); no notched display (clamshell) means no desktop pop-ups.
        listen(spaces.events) { hub, e in hub.notchedIsland?.showTransient(e) }
        for watcher in [power.events, bluetooth.events, inputSource.events, systemAlerts.events, capsLock.events] {
            listen(watcher) { hub, e in hub.island?.showTransient(e) }
        }
        listen(notificationMirror.events) { hub, e in
            // The macOS banner is closed only once the island has really shown this notification (Codex review r1 #2).
            guard let island = hub.island else { return }
            let shown = island.showNotification(e)
            hub.notificationMirror.noteIslandAnswer(shown)
            guard shown, case let .appNotification(note) = e else { return }
            hub.notificationMirror.closeBannerWhenSafe(note) { [weak island] in island?.isShowingNotification(note) == true }
        }
        listen(copies.events) { hub, e in
            hub.clipboard.captureNow()   // record this copy now, before another one can replace it
            hub.island?.showTransient(e)
        }
        listen(bluetooth.batteryUpdates) { hub, event in
            if case let .bluetoothConnected(name, symbol, percent?) = event {
                for island in hub.islands { island.send(.bluetoothBatteryUpdated(name: name, symbol: symbol, percent: percent)) }
            }
        }
        power.onPercent = { [weak self] percent in
            guard let self, self.batteryPercent != percent else { return }
            self.batteryPercent = percent
            if self.settings.idleWings.hasItems { self.changed() }
        }
        power.start(); bluetooth.start(); inputSource.start()
        applyAlertSettings(settings)
        listen(calendar.updates) { hub, event in
            // The service already applies the one-hour window and dismissals. A debug sample stands in while set.
            hub.todayEvents = hub.calendar.todaysEvents
            if hub.sampleEvent != nil { return }
            if let event { hub.center.update(.upcomingEvent(event), now: .now) } else { hub.center.remove(.upcomingEvent) }
            hub.changed()
        }
        if calendarAccess == .granted { startCalendar() }
        clockObserver.start { [weak self] in
            self?.reconcileTimer()
            self?.agents.expire()
        }
        reconcileCalendarAccess()
        // Priority windows depend on the clock (paused > 30 s, meetings approaching): re-evaluate gently.
        let tick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Accessibility granted while running → take over the keys without a relaunch.
                if self.island != nil, !self.keys.isActive, AXIsProcessTrusted() { self.keys.start() }
                self.checkDisplayVisibility?()
                self.reconcileTimer()
                self.activityAPI.expire()
                self.screenshots.reconcileFolder()
                self.reconcileScreenshotAccess()
                self.reconcileCalendarAccess()
                if self.focusAffectsPlayback || self.quickControlsVisible { self.quickControls.refreshFocusStatus() }
                self.pruneMeetingDismissals()
                // Accessibility granted while running → Caps Lock starts working without a relaunch.
                if !self.settings.disabledPopups.contains(TransientKind.capsLock.rawValue) { self.capsLock.start() }
                if !self.settings.disabledPopups.contains(TransientKind.copied.rawValue) { self.copies.start() }
                if self.settings.shows(.notification) { self.notificationMirror.start() }
                self.bluetooth.start()
                // With no timed activity or meeting, unchanged service state leaves the island alone.
                if !self.center.activities.isEmpty || self.calendar.inProgressMeeting != nil
                    || self.calendar.upcomingMeeting != nil || self.meetingContext.isActive {
                    self.changed()
                }
            }
        }
        tick.tolerance = 1   // housekeeping: let macOS batch this wakeup with others
        self.tick = tick
    }

    func stop() {
        started = false
        clockObserver.stop()
        siriRecheck?.cancel()
        siriRecheck = nil
        pendingCaptures.removeAll()
        agents.stop()
        systemStats.stop()
        appVolume.stop()
        audioRoutes.stop()
        dropActions.stop()
        if settings.downloadsFolder != nil { downloads.configure(folder: nil) }
        shelf.flush()
        quickControls.stop(); privacy.stop()
        for token in accentObservers {
            NotificationCenter.default.removeObserver(token)
            DistributedNotificationCenter.default().removeObserver(token)
        }
        accentObservers.removeAll()
        wallpaper.active = false
        quickControlsRefresh?.cancel()
        quickControlsRefresh = nil
        for observer in controlObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        controlObservers = []
        if let appActivationObserver { NotificationCenter.default.removeObserver(appActivationObserver) }
        appActivationObserver = nil
        clipboard.stop(); activityAPI.stop(); camera.setMirrorVisible(false); screenshots.stop()
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        nowPlaying?.stop()
        keys.stop(); power.stop(); bluetooth.stop(); inputSource.stop(); calendar.stop()
        systemAlerts.stop(); capsLock.stop(); copies.stop(); spaces.stop(); notificationMirror.stop()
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

    var primary: LiveActivity? { center.primary(now: .now, suppressNowPlaying: hidesNowPlayingForFocus) }
    /// 0.10.0: turns a profile on (nil = Default) from the menus, Shortcuts or a Focus filter, and says so in the
    /// island. Returns false for a profile that no longer exists.
    @discardableResult
    func switchProfile(to id: UUID?, announce: Bool = true) -> Bool {
        guard let store = settingsStore else { return false }
        if store.value.activeProfileID == id { return true }
        var value = store.value
        value.switchProfile(to: id)
        guard value.activeProfileID == id else { return false }
        store.value = value
        if announce { island?.showTransient(.notice(title: "\(value.activeProfileName) profile", symbol: "person.crop.square.fill")) }
        return true
    }

    /// The internal battery's charge (nil on a Mac without one), for the idle wings.
    private(set) var batteryPercent: Int?
    /// 0.10.0: what the closed island's wings show when no live activity is on (nil = nothing).
    var idleWingContent: IdleWingContent? {
        primary == nil ? IdleWingContent.resolve(settings.idleWings, batteryPercent: batteryPercent) : nil
    }
    private var quickControlsVisible: Bool {
        islands.contains {
            if case .expanded(_, .now) = $0.presentation { return !$0.machine.isFullScreen }
            return false
        }
    }

    private var focusAffectsPlayback: Bool {
        settings.hideNowPlayingDuringFocus && focusSample == nil && center.activities[.nowPlaying] != nil
    }

    /// Design §2: during any Focus the closed island leaves Now Playing out (the open island keeps the player).
    var hidesNowPlayingForFocus: Bool {
        settings.hideNowPlayingDuringFocus && (focusSample ?? quickControls.isFocusActive)
    }

    /// Expanded Now tab order: a meeting within 5 min rises above Now Playing (design review #11).
    var ordered: [LiveActivity] {
        var list = center.ordered(now: .now)
        if meetingSample == true {
            list.removeAll { $0.kind == .upcomingEvent }
            list.insert(.upcomingEvent(sampleMeeting), at: 0)
        }
        if let i = list.firstIndex(where: { $0.kind == .upcomingEvent }),
           case let .upcomingEvent(e) = list[i], abs(e.start.timeIntervalSinceNow) < 300 {
            list.insert(list.remove(at: i), at: 0)
        }
        return list
    }

    var showCalendarConnect: Bool { calendarAccess == .notAsked && !calendarPromptDismissed }

    @ObservationIgnored private(set) var liveNowPlaying: NowPlayingInfo?
    /// Debug/QA can show a sample or an empty island. Keep receiving real updates underneath.
    @ObservationIgnored var sampleNowPlaying: NowPlayingInfo? { didSet { refreshNowPlaying() } }
    @ObservationIgnored var hidesNowPlayingForIdleCheck = false { didSet { refreshNowPlaying() } }

    var mediaDiagnostics: String {
        "enabled=\(settings.nowPlayingEnabled), systemMedia=\(liveNowPlaying != nil), playing=\(liveNowPlaying?.isPlaying == true), sample=\(sampleNowPlaying != nil), idleCheck=\(hidesNowPlayingForIdleCheck)"
    }

    private func nowPlayingChanged(_ info: NowPlayingInfo?) {
        liveNowPlaying = settings.nowPlayingEnabled ? info : nil
        refreshNowPlaying()
    }

    private func refreshNowPlaying() {
        let live = settings.nowPlayingEnabled && !hidesNowPlayingForIdleCheck ? liveNowPlaying : nil
        let displayed = sampleNowPlaying ?? live
        let activity = displayed.map(LiveActivity.nowPlaying)
        // Samples have no real audio behind them: the bars keep their built-in animation.
        LiveWaveform.shared.setSource(bundleID: sampleNowPlaying == nil ? live?.bundleID : nil, playing: live?.isPlaying == true)
        let tint = displayed?.artworkTint
        if musicTint != tint { musicTint = tint }
        let previous = center.activities[.nowPlaying]
        guard previous != activity else { return }
        if let activity {
            if previous == nil, settings.hideNowPlayingDuringFocus { quickControls.refreshFocusStatus() }
            center.update(activity, now: .now)
        } else {
            center.remove(.nowPlaying)
        }
        changed()
    }

    func updateAppVolumeVisibility() {
        let visible = settings.perAppVolumeEnabled && islands.contains { controller in
            if case .expanded(_, .audio) = controller.presentation { return true }
            return false
        }
        appVolume.setMixerVisible(visible)
    }

    func applySettings(_ value: AppSettings) {
        let previous = settings
        settings = value
        LiveWaveform.shared.enabled = value.liveWaveform
        if !value.privacyIndicatorEnabled || !value.shows(.privacy) { pendingCaptures.removeAll() }
        if previous.siriGlowEnabled != value.siriGlowEnabled || previous.idleWings != value.idleWings { changed() }
        agents.enabled = value.agentsEnabled
        updates.automaticInterval = value.autoInstallUpdates ? 6 * 60 * 60 : 24 * 60 * 60
        if value.updateChecksEnabled { updates.startAutomaticChecks() } else { updates.stopAutomaticChecks() }
        if !value.autoInstallUpdates || !value.updateChecksEnabled { cancelQuietInstall() }
        if !value.systemStatsEnabled { systemStats.stop() }
        wallpaper.active = value.accent == .wallpaper
        noteEditor.updateSharing(hideFromScreenShare: value.cameraNotesConfig.hideFromScreenShare)
        if previous.rememberAppLevels != value.rememberAppLevels { appVolume.rememberLevels = value.rememberAppLevels }
        if !value.perAppVolumeEnabled { appVolume.stop() }
        else if started && value.rememberAppLevels && (!previous.rememberAppLevels || !previous.perAppVolumeEnabled) {
            appVolume.start(reattachOnNewPlayback: true)
        }
        updateAppVolumeVisibility()
        quickControls.applySettings(value)
        if started {
            clipboard.applySettings(value)
            activityAPI.enabled = value.activityAPIEnabled
            screenshots.applySettings(value)
            if previous.folderWatches != value.folderWatches { dropActions.configureWatches(value.folderWatches) }
            if previous.downloadsFolder != value.downloadsFolder { downloads.configure(folder: value.downloadsFolder) }
        }
        calendar.watchedCalendarIDs = value.watchedCalendarIDs
        calendar.meetingAlertMinutes = value.meetingAlertMinutes
        if started { applyAlertSettings(value) }
        if previous.hideNowPlayingDuringFocus != value.hideNowPlayingDuringFocus {
            if value.hideNowPlayingDuringFocus { quickControls.refreshFocusStatus() }   // Codex 0.8.0 r2 #3
            changed()
        }
        keys.takesVolumeKeys = value.shows(.volume)
        keys.takesBrightnessKeys = value.shows(.brightness)
        if previous.nowPlayingEnabled != value.nowPlayingEnabled {
            if value.nowPlayingEnabled { nowPlaying?.start() }
            else {
                nowPlaying?.stop()
                liveNowPlaying = nil
            }
            refreshNowPlaying()
        }
        for island in islands { island.applySettings(value) }
        changed()
    }

    func changed() {
        let event: CalendarEventInfo? = calendar.inProgressMeeting ?? calendar.upcomingMeeting ?? {
            if case let .upcomingEvent(event)? = center.activities[.upcomingEvent] { return event }
            return nil
        }()
        let context = meetingDetector.evaluate(event: event, privacy: privacy.usage, now: .now, uptime: ProcessInfo.processInfo.systemUptime)
        meetingContext = meetingSample.map { $0 ? .init(source: .calendarAndCall(event: sampleMeeting, app: sampleCall)) : .none } ?? context
        for island in islands { island.activitiesChanged() }
    }

    // MARK: Actions (from the views)

    func send(_ command: MediaCommand) { nowPlaying?.send(command) }

    /// The island's timer, running or paused (Siri reads it).
    var currentTimer: TimerInfo? {
        if case let .timer(info)? = center.activities[.timer] { return info }
        return nil
    }

    func startTimer(_ duration: TimeInterval, label: String = "") {
        guard TimerSpeech.isValid(duration) else { return }
        reconcileTimer()   // an expired timer gets its sound and pop-up first (Codex review r2 #7)
        let info = TimerInfo(label: label, endDate: Date().addingTimeInterval(duration), totalDuration: duration)
        center.update(.timer(info), now: .now)
        timerFinish?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.timerFinished(info) }
        }
        timerFinish = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
        changed()
    }

    /// M3: pause freezes the remaining time; resume sets a new end date from it.
    func pauseResumeTimer() {
        guard case var .timer(info)? = center.activities[.timer] else { return }
        let now = Date()   // one timestamp for the whole operation (Codex review M3 r2 #6)
        if !info.isPaused, info.remaining(at: now) <= 0 { timerFinished(info); return }   // expired: finish, don't pause
        if let left = info.pausedRemaining {
            info.endDate = now.addingTimeInterval(left)
            info.pausedRemaining = nil
            info.pausedAt = nil
            center.update(.timer(info), now: .now)
            timerFinish?.cancel()
            let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.timerFinished(info) } }
            timerFinish = item
            DispatchQueue.main.asyncAfter(deadline: .now() + left, execute: item)
        } else {
            info.pausedRemaining = info.remaining(at: now)
            info.pausedAt = now
            timerFinish?.cancel()
            center.update(.timer(info), now: .now)
        }
        changed()
    }

    func cancelTimer() {
        timerFinish?.cancel()
        center.remove(.timer)
        changed()
    }

    /// A dispatch deadline doesn't advance during sleep; the timer's wall-clock end date does. Fire on the
    /// first tick (or wake) after the end date if the dispatch item hasn't yet (Codex review M2 r2 #2).
    func reconcileTimer() {
        if case let .timer(info)? = center.activities[.timer], info.remaining(at: .now) <= 0 {
            timerFinished(info)
        }
    }

    private func timerFinished(_ info: TimerInfo) {
        // Exactly once, and only when the *current* state says so: same timer, running, and its wall-clock
        // deadline has really passed (a dispatch deadline can drift from the clock — Codex review M3 #6).
        guard case let .timer(current)? = center.activities[.timer], current.id == info.id, !current.isPaused else { return }
        let left = current.remaining(at: Date())
        if left > 0 {   // not actually due yet (early dispatch, clock change): re-arm for the real remainder   // fired early (clock moved, resumed timer): re-arm for the real remainder
            timerFinish?.cancel()
            let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.timerFinished(current) } }
            timerFinish = item
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, left), execute: item)
            return
        }
        timerFinish?.cancel()
        center.remove(.timer)
        changed()
        NSSound(named: "Glass")?.play()
        let label = info.label.isEmpty ? Self.durationLabel(info.totalDuration) : info.label
        island?.showTransient(.timerFinished(label: label))
    }

    /// "10 min", "1 hr 5 min"; seconds appear only when a timer isn't whole minutes ("30 sec", "1 min 30 sec").
    static func durationLabel(_ t: TimeInterval) -> String {
        let seconds = Int(t.rounded())
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds % 60 == 0 || seconds >= 3600
            ? [.hours, .minutes] : [.minutes, .seconds]
        return Duration.seconds(seconds).formatted(.units(allowed: units, width: .abbreviated))
    }

    func join(_ url: URL) {
        SafeURLOpener.openMeeting(url, calendar: calendar)
        island?.close()
    }

    func updateCameraVisibility() {
        camera.setMirrorVisible(islands.contains(where: {
            if case .expanded(_, .mirror) = $0.presentation { return !$0.machine.isFullScreen }
            return false
        }))
    }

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

    func requestBluetoothAccess() {
        if CBManager.authorization == .denied || CBManager.authorization == .restricted {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") { NSWorkspace.shared.open(url) }
        } else { bluetooth.start(requestPermission: true) }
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

    /// The source of truth is EventKit, not what we stored: access can be revoked in System Settings
    /// (Codex review M2 r2 #3).
    private func reconcileCalendarAccess() {
        let actual: CalendarAccess = switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        guard actual != calendarAccess else { return }
        let wasGranted = calendarAccess == .granted
        calendarAccess = actual
        UserDefaults.standard.set(actual == .granted ? "granted" : actual == .denied ? "denied" : nil, forKey: "CalendarAccess")
        if actual == .granted, !wasGranted { startCalendar() }
        if actual != .granted, wasGranted {
            calendar.stop()
            todayEvents = []
            center.remove(.upcomingEvent)
        }
        changed()
    }

    private func startCalendar() { loadMeetingDismissals(); calendar.start() }
}
