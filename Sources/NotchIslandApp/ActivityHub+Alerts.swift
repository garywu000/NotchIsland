import AppKit
import IslandCore
import IslandPlatform

// M9a: what the alert pop-ups' buttons do. Nothing here force-quits.
extension ActivityHub {
    /// Settings → policy for the monitor (toggles and the ignore list).
    static func alertPolicy(_ settings: AppSettings) -> SystemAlertPolicy {
        var policy = SystemAlertPolicy()
        policy.thermalEnabled = settings.alertThermal
        policy.memoryEnabled = settings.alertMemory
        policy.stuckAppEnabled = settings.alertStuckApp
        policy.ignoredBundleIDs = Set(settings.alertIgnoredApps)
        return policy
    }

    /// Starts or stops each watcher to match Settings (nothing samples while its alert is off).
    func applyAlertSettings(_ settings: AppSettings) {
        let policy = Self.alertPolicy(settings)
        if policy != lastAlertPolicy { dropQueuedAlerts(); lastAlertPolicy = policy }
        systemAlerts.apply(policy: policy)
        if settings.alertThermal || settings.alertMemory || settings.alertStuckApp { systemAlerts.start() } else { systemAlerts.stop() }
        if settings.disabledPopups.contains(TransientKind.capsLock.rawValue) { capsLock.stop() } else { capsLock.start() }
        if settings.disabledPopups.contains(TransientKind.copied.rawValue) { copies.stop() } else { copies.start() }
        notificationMirror.apps = settings.mirrorNotificationApps
        notificationMirror.hidesBanners = settings.hideSystemBanners
        if settings.shows(.notification) { notificationMirror.start() } else { notificationMirror.stop() }
        spaces.labels = settings.spaceLabels
        if settings.alertSpaceSwitch { spaces.start() } else { spaces.stop() }
    }

    func acknowledgeAlert(_ alert: SystemAlert) {
        guard case let .stuckApp(app, _) = alert else { return }
        systemAlerts.acknowledge(pid: app.pid)
        // A repeat for the same process may already be waiting in a queue (Codex review r2 #3).
        for island in islands { island.send(.discardQueuedStuckAlerts(pid: app.pid)) }
    }

    func ignoreAlerts(for app: AlertApp) {
        guard let id = app.bundleID, let settingsStore, !settingsStore.value.alertIgnoredApps.contains(id) else { return }
        settingsStore.value.alertIgnoredApps.append(id)
        systemAlerts.acknowledge(pid: app.pid)
    }

    func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    /// The running app this alert is about, or nil if that process is gone: a PID can be reused while an alert
    /// waits under the pointer, so the bundle (or name) must still match (Codex review r1 #1).
    static func runningApp(for app: AlertApp,
                           start: (pid_t) -> Date? = { SystemAlertMonitor.processStart($0) }) -> NSRunningApplication? {
        guard let running = NSRunningApplication(processIdentifier: app.pid), !running.isTerminated else { return nil }
        return isSameProcess(app, bundleID: running.bundleIdentifier, name: running.localizedName, started: start(app.pid))
            ? running : nil
    }

    /// Whether a running process is the one the alert was about. Same process, not just the same app: a relaunch
    /// (or a reused PID) has a different start time; then the bundle (or, without one, the name) must match.
    nonisolated static func isSameProcess(_ app: AlertApp, bundleID: String?, name: String?, started: Date?) -> Bool {
        guard let launched = app.launchDate, started == launched else { return false }
        if let id = app.bundleID { return bundleID == id }
        return name == app.name
    }

    func showAlertApp(_ app: AlertApp) {
        Self.runningApp(for: app)?.activate()
    }

    /// A normal quit, re-checked at the moment of quitting: never another process, never the app in front. If the
    /// app is still running 3 s later (a Save sheet, or it's not responding), bring it forward and say so.
    func quitAlertApp(_ app: AlertApp) {
        guard let running = Self.runningApp(for: app),
              running.processIdentifier != NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let quitting = running.terminate()
        Task { @MainActor [weak self] in
            // Wait for the alert to finish leaving, so the notice isn't turned away by it (Codex review r1 #6).
            try? await Task.sleep(for: .seconds(quitting ? 3 : 0.6))
            guard let self, !running.isTerminated else { return }
            running.activate()
            self.notchedIsland?.showTransient(.notice(title: SystemAlertCopy.didNotQuit(app), symbol: "exclamationmark.triangle"))
        }
    }

    /// Settings changed: alerts waiting in the queue are re-checked against them (Codex review r1 #5).
    func dropQueuedAlerts() {
        for island in islands { island.send(.discardQueuedSystemAlerts) }
    }
}
