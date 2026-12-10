import AppKit
import ApplicationServices
import IslandCore
import IslandPlatform

/// Agent app with the island panel and a status menu.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var island: IslandController? { hub.island }
    private lazy var shortcut = IslandShortcut(
        action: { [weak self] in self?.hub.shortcutIsland?.togglePinned() },
        mirrorAction: { [weak self] in self?.hub.shortcutIsland?.openTab(.mirror) },
        dropAction: { [weak self] in self?.hub.shortcutIsland?.openShelfActionGrid() })
    private var observers: [NSObjectProtocol] = []
    private var settledRefresh: DispatchWorkItem?
    private var visibilityTask: Task<Void, Never>?
    private var visibilityDirty = false
    /// Activities and services live as long as the app, independent of the notched display.
    private let hub = ActivityHub()
    private let settings = SettingsStore()
    private let settingsWindow = SettingsWindow()
    private let onboarding = OnboardingWindow()
    private let tour = IslandTour()
    private var debug: DebugBridge?

    func applicationDidFinishLaunching(_ notification: Notification) {
        hub.settingsStore = settings
        hub.screenshots.settingsStore = settings
        observeSettingsRequests()
        hub.applySettings(settings.value)
        settings.onChange = { [weak self] value in
            guard let self else { return }
            let displaysChanged = hub.settings.externalPillEnabled != value.externalPillEnabled
            hub.applySettings(value)
            if displaysChanged { syncWithDisplays() }
        }
        hub.checkDisplayVisibility = { [weak self] in self?.refreshVisibility() }
        IslandIntents.hub = hub   // Siri / Shortcuts reach the timer through this
        IslandShortcuts.updateAppShortcutParameters()   // tell Siri the phrases and timer lengths are current
        hub.start()
        hub.updates.handOff = { [weak self] in
            UserDefaults.standard.synchronize()
            self?.shortcut.stop()   // the new copy needs the exclusive hotkeys
        }
        hub.updates.resume = { [weak self] in self?.updateShortcut() }
        hub.updates.onNewRelease = { [weak self] release, userInitiated in
            guard let self else { return }
            // Automatic: no announcement, it installs itself at the next quiet moment.
            if self.settings.value.autoInstallUpdates { self.hub.scheduleQuietInstall(); return }
            // Each release is announced once in the island; Settings → About and the menu keep offering it. A manual
            // check already shows it in Settings.
            guard !userInitiated, self.settings.value.announcedUpdateVersion != release.version else { return }
            self.settings.value.announcedUpdateVersion = release.version
            self.hub.island?.showTransient(.notice(title: "Update \(release.version) available", symbol: "arrow.down.circle.fill"))
        }
        syncWithDisplays()
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hub.notchedIsland?.tray.displayConfigurationChanged()
                self?.syncWithDisplays()
            }
        })
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshPillRoomSoon() }   // icons come and go with apps
            })
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didWakeNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.spaceChanged() }
            })
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = MenuBarIcon.make()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        // macOS can launch the app in the background to run a Siri or Shortcuts action: don't open the welcome
        // window and take focus then; it opens on the next normal launch or from the menu.
        let backgroundLaunch = (notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool) == false
        // A copy opened by a one-click update tells the old one it started (the old one then quits). It skips the
        // move-to-Applications offer, and because the new signature can make macOS forget Device Control and
        // Input Monitoring, reopens those first.
        let updateToken = UpdateService.takeUpdateToken()
        if let updateToken {
            UpdateService.announceReady(token: updateToken)
            // A quiet "it happened" once the island is up, so an update that installed itself isn't a mystery.
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.hub.island?.showTransient(.notice(title: "Updated to \(version)", symbol: "checkmark.circle.fill"))
            }
        }
        if !backgroundLaunch, updateToken == nil {
            AppLocation.offerMoveIfNeeded(handOff: { [weak self] in
                UserDefaults.standard.synchronize()
                self?.shortcut.stop()   // the new copy needs the exclusive hotkeys
            }, resume: { [weak self] in self?.updateShortcut() })
        }
        if updateToken != nil, !AXIsProcessTrusted() {
            onboarding.show(store: settings, hub: hub, page: .permissions, afterUpdate: true)
        } else if !settings.value.onboardingCompleted, !backgroundLaunch {
            openOnboarding()
        }
    }

    /// Finder and Spotlight can reopen the app even when the status item is hidden behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if settings.value.onboardingCompleted { openSettings() }
        else { openOnboarding() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        settledRefresh?.cancel()
        visibilityTask?.cancel()
        pillRoomTask?.cancel()
        pillRoomTimer?.invalidate()
        shortcut.stop()
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        debug?.invalidate()
        hub.islands.forEach { $0.shutdown() }
        hub.islands = []
        hub.stop()
    }

    private func syncWithDisplays() {
        if visibilityTask != nil { visibilityDirty = true }
        let screens = NSScreen.screens
        let full = FullScreenDisplays.current(for: screens)
        let previous = hub.islands
        var next: [IslandController] = []
        for screen in screens {
            let id = screen.displayID
            let geometry: NotchGeometry
            if let notch = NotchGeometry(screen: screen) {
                geometry = notch
            } else if settings.value.externalPillEnabled, CGDisplayIsBuiltin(id) == 0 {
                // The bar's real height on this display; the status bar thickness when it's hidden (auto-hide).
                let bar = screen.frame.maxY - screen.visibleFrame.maxY
                geometry = NotchGeometry(floatingOn: screen.frame, menuBarInset: bar > 0 ? bar : NSStatusBar.system.thickness)
            } else { continue }

            if let old = previous.first(where: { $0.displayID == id && $0.geometry == geometry }) {
                old.setFullScreen(full.contains(id))
                next.append(old)
            } else {
                // Release the old status divider and its pending scan before attaching its replacement.
                previous.first { $0.displayID == id }?.shutdown()
                next.append(IslandController(geometry: geometry, displayID: id, fullScreen: full.contains(id), hub: hub))
            }
        }
        for old in previous where !next.contains(where: { $0.displayID == old.displayID }) { old.shutdown() }
        let primary = next.first { !$0.geometry.isFloating } ?? next.first
        if debugIsland !== primary {
            debug?.invalidate()
            debug = primary.flatMap { DebugBridge(island: $0, settings: settings) }
            debugIsland = primary
        }
        hub.islands = next
        updateShortcut()
        refreshPillRoomSoon()
    }

    // MARK: Room for the external display pill

    /// Displays whose crowded bar was already handled since they connected: tucked once, or told once how to set up
    /// the divider. If the user then shows the tucked icons again, that choice stands until the display reconnects.
    private var pillCrowdHandled: Set<CGDirectDisplayID> = []
    private let pillScanner = MenuBarScanner()
    private var pillRoomTask: Task<Void, Never>?
    private var pillRoomTimer: Timer?

    /// Re-measures shortly (coalesced): after display changes, app switches, launches and quits, and once a minute
    /// while a pill is shown, because icons can appear without any notification.
    private func refreshPillRoomSoon() {
        let pills = hub.islands.filter(\.geometry.isFloating)
        pillCrowdHandled.formIntersection(pills.map(\.displayID))   // a reconnected display starts fresh
        if pills.isEmpty {
            pillRoomTimer?.invalidate(); pillRoomTimer = nil
            pillRoomTask?.cancel(); pillRoomTask = nil
            return
        }
        if pillRoomTimer == nil {
            let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refreshPillRoomSoon() } }
            timer.tolerance = 15
            RunLoop.main.add(timer, forMode: .common)
            pillRoomTimer = timer
        }
        pillRoomTask?.cancel()
        let screens = NSScreen.screens.map(\.frame)
        let targets = pills.map { ($0.displayID, $0.geometry.screenFrame) }
        pillRoomTask = Task { [weak self, pillScanner] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, AXIsProcessTrusted() else { return }
            var fits: [CGDirectDisplayID: Bool] = [:]
            for (id, frame) in targets {
                let g = NotchGeometry(floatingOn: frame, menuBarInset: 24)
                let snapshot = await pillScanner.scan(geometry: g)
                guard !Task.isCancelled else { return }
                let status = snapshot.flatMap { ExternalMenuBar.statusItemsMinX($0.items, target: frame, screens: screens) }
                let menus = ExternalMenuBar.menusMaxX(snapshot?.appMenusMaxX, target: frame, screens: screens)
                fits[id] = ExternalMenuBar.fitsInBar(statusMinX: status, menusMaxX: menus, screen: frame)
            }
            await MainActor.run { self?.applyPillRoom(fits) }
        }
    }

    /// Icons reaching the pill are tucked away with the Menu Bar divider (user's choice), once per connection.
    private func applyPillRoom(_ fits: [CGDirectDisplayID: Bool]) {
        for (id, fit) in fits where !fit && !pillCrowdHandled.contains(id) {
            guard let pill = hub.islands.first(where: { $0.displayID == id && $0.geometry.isFloating }),
                  let tray = hub.notchedIsland?.tray, !tray.tucking else { continue }
            pillCrowdHandled.insert(id)
            if tray.dividerPlaced {
                tray.setTucking(true)
                pill.showTransient(.notice(title: "Tucked extra menu bar icons into the island", symbol: "menubar.arrow.up.rectangle"))
            } else {
                pill.showTransient(.notice(title: "Menu bar is full: place the divider in the Menu Bar tab", symbol: "menubar.rectangle"))
            }
        }
    }

    private weak var debugIsland: IslandController?

    private func spaceChanged() {
        refreshPillRoomSoon()   // the frontmost app's menus may now reach the middle
        refreshVisibility()
        settledRefresh?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refreshVisibility() }
        settledRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
    }

    private func refreshVisibility() {
        guard !hub.islands.isEmpty else { return }
        if visibilityTask != nil {
            // Always re-check once the running query finishes: the settled refresh after a Space switch must not
            // be dropped just because the first query was still out.
            visibilityDirty = true
            return
        }
        visibilityTask = Task { [weak self] in
            guard let self else { return }
            defer { visibilityTask = nil }
            repeat {
                visibilityDirty = false
                let request = FullScreenDisplays.Request(displays: hub.islands.map(\.displayID))
                let full = await Task.detached(priority: .userInitiated) { request.current() }.value
                guard !Task.isCancelled else { return }
                // A Space, display or app switch can arrive while WindowServer is answering.
                // Recheck the current state before applying a result for an older Space.
                if visibilityDirty { continue }
                for island in hub.islands { island.setFullScreen(full.contains(island.displayID)) }
                updateShortcut()
            } while visibilityDirty && !hub.islands.isEmpty
        }
    }

    private func updateShortcut() {
        if hub.islands.contains(where: { !$0.machine.isFullScreen }) { shortcut.start() }
        else { shortcut.stop() }
        if hub.shortcutAvailable != shortcut.registered { hub.shortcutAvailable = shortcut.registered }
    }

    /// Rebuilt each time it opens so titles and checkmarks reflect the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let hasNotch = island != nil
        let info = NotchGeometry.builtIn.map { "Notch: \(Int($0.notchRect.width)) × \(Int($0.notchRect.height)) pt" }
            ?? "No notched display connected"
        menu.addItem(withTitle: info, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        add(menu, "Camera Notes", #selector(openCameraNotes), "", enabled: hasNotch)
        add(menu, "Reset App Volumes", #selector(resetAppVolumes), "", enabled: true)
        add(menu, "Settings…", #selector(openSettings), ",", enabled: true)
        add(menu, "Take the Tour…", #selector(startTour), "", enabled: hub.island != nil)
        add(menu, "Setup Guide…", #selector(openOnboarding), "", enabled: true)
        if DebugBridge.isEnabled {
            // Developer tools only (DebugCommands on), kept out of the main list.
            let tools = NSMenu()
            add(tools, island?.presentation.isExpanded == true ? "Close island" : "Pin open", #selector(togglePinned), "", enabled: hasNotch)
            let chin = add(tools, "Preview chin layout", #selector(toggleChin), "", enabled: hasNotch)
            chin.state = island?.previewChin == true ? .on : .off
            let item = NSMenuItem(title: "Developer", action: nil, keyEquivalent: "")
            item.submenu = tools
            menu.addItem(item)
        }
        if let tray = hub.notchedIsland?.tray, tray.dividerPlaced {
            // Always reachable, even without Accessibility or the island open (Codex review M3 #1).
            add(menu, tray.tucking ? "Show Tucked Icons" : "Tuck Menu Bar Icons", #selector(toggleTuck), "", enabled: true)
        }
        switch hub.calendarAccess {
        case .denied:
            add(menu, "Calendar Access Off — Open Settings…", #selector(reconnectCalendar), "", enabled: true)
        case .notAsked where hub.calendarPromptDismissed:
            add(menu, "Show Upcoming Meetings…", #selector(reconnectCalendar), "", enabled: true)
        default: break
        }
        if !AXIsProcessTrusted() {
            menu.addItem(.separator())
            add(menu, "Grant \(PermissionNames.accessibility())…", #selector(grantAccessibility), "", enabled: true)
        }
        menu.addItem(.separator())
        if let release = hub.updates.availableRelease {
            add(menu, "Update to \(release.version)…", #selector(showUpdate), "", enabled: true)
        } else {
            add(menu, "Check for Updates…", #selector(checkForUpdates), "", enabled: true)
        }
        menu.addItem(withTitle: "Quit Notch Island", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func checkForUpdates() {
        hub.updates.check(userInitiated: true)
        settingsWindow.show(store: settings, hub: hub, section: .about)
    }
    @objc private func showUpdate() { settingsWindow.show(store: settings, hub: hub, section: .about) }
    @objc private func openCameraNotes() { island?.openTab(.notes) }
    @objc private func resetAppVolumes() { hub.appVolume.resetAll() }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, enabled: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    /// Wing clearance (reading menu bar icon positions) and Esc-to-close need Accessibility.
    @objc private func grantAccessibility() { PermissionRequests.accessibility() }

    @objc private func toggleTuck() {
        guard let tray = hub.notchedIsland?.tray else { return }
        if tray.tucking { tray.showTuckedIcons() } else { tray.setTucking(true) }
    }

    @objc private func openOnboarding() { onboarding.show(store: settings, hub: hub) }
    @objc private func startTour() { tour.start(on: hub.notchedIsland ?? hub.island) }

    @objc private func openSettings() { settingsWindow.show(store: settings, hub: hub) }
    private var openSettingsObserver: NSObjectProtocol?
    private var openGuideObserver: NSObjectProtocol?
    private var startTourObserver: NSObjectProtocol?
    /// Views inside the island ask for a Settings section (e.g. Quick Controls setup) through a notification.
    private func observeSettingsRequests() {
        openSettingsObserver = NotificationCenter.default.addObserver(forName: .notchIslandOpenSettings, object: nil, queue: .main) { [weak self] note in
            let section = note.object as? SettingsSection
            MainActor.assumeIsolated { guard let self else { return }; self.settingsWindow.show(store: self.settings, hub: self.hub, section: section) }
        }
        openGuideObserver = NotificationCenter.default.addObserver(forName: .notchIslandOpenGuide, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openOnboarding() }
        }
        startTourObserver = NotificationCenter.default.addObserver(forName: .notchIslandStartTour, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startTour() }
        }
    }

    @objc private func reconnectCalendar() { hub.reconnectCalendar() }

    @objc private func togglePinned() { island?.togglePinned() }
    @objc private func toggleChin() { island.map { $0.previewChin.toggle() } }
}

signal(SIGPIPE, SIG_IGN)   // a dead helper pipe must never kill the app (Codex review M2 #1)
let instanceLock = AppInstanceLock.acquire(for: Bundle.main.executableURL)
if case .alreadyRunning = instanceLock { exit(EXIT_SUCCESS) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
withExtendedLifetime(instanceLock) { app.run() }
