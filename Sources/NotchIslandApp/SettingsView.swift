import AppKit
import ApplicationServices
import AVFoundation
import IslandCore
import IslandPlatform
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, Hashable, Sendable {
    case interaction
    case popups
    case privacy
    case quickControls
    case clipboard
    case screenshots
    case meetings
    case activityAPI
    case cameraMirror
    case menuBar
}

extension Notification.Name {
    static let notchIslandOpenSettings = Notification.Name("dev.notchisland.openSettings")
}

@MainActor @Observable
final class SettingsRouter {
    var targetSection: SettingsSection?
    var navigationToken = 0

    func navigate(to section: SettingsSection?) {
        guard let section else { return }
        targetSection = section
        navigationToken += 1
    }
}

@MainActor
final class SettingsWindow {
    private var window: NSWindow?
    private let router = SettingsRouter()

    func show(store: SettingsStore, hub: ActivityHub, section: SettingsSection? = nil) {
        router.navigate(to: section)
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 640),
                         styleMask: [.titled, .closable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "NotchIsland Settings"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SettingsView(store: store, hub: hub, router: router))
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct SettingsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: SettingsStore
    let hub: ActivityHub
    let router: SettingsRouter?

    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var axTrusted = AXIsProcessTrusted()
    @State private var cameraAuth = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var showManagedScreenshotsSheet = false
    @State private var managedScreenshots = ManagedScreenshotConfirmation()
    @State private var cliStatusMessage: String?
    @State private var cliShowPathHint = false
    @State private var cliError: String?
    @State private var claudeHookStatus: HookStatus = .notInstalled
    @State private var codexHookStatus: HookStatus = .notInstalled
    private let hooks = AgentHookInstaller()
    @State private var availableShortcuts: [String] = []
    @State private var showShortcutGuide = false

    init(store: SettingsStore, hub: ActivityHub, router: SettingsRouter? = nil) {
        self.store = store
        self.hub = hub
        self.router = router
    }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                Section("Interaction") {
                    LabeledContent("Hover to open") {
                        Slider(value: $store.value.hoverDelay, in: 0.15...1, step: 0.05)
                        Text("\(Int(store.value.hoverDelay * 1000)) ms").monospacedDigit()
                            .frame(width: 62, alignment: .trailing)
                    }
                    LabeledContent("Toggle island", value: hub.shortcutAvailable ? "⌥⌘N" : "Shortcut unavailable")
                    LabeledContent("Camera mirror", value: "⌥⌘M")
                    Toggle("Show floating pill on external displays", isOn: $store.value.externalPillEnabled)
                    Toggle("Show Now Playing", isOn: $store.value.nowPlayingEnabled)
                    Toggle("Launch at login", isOn: Binding(
                        get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                        set: { changeLogin($0) }))
                    if loginStatus == .requiresApproval {
                        Button("Approve in System Settings") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    if let loginError { Text(loginError).foregroundStyle(.red).font(.caption) }
                }
                .id(SettingsSection.interaction)

                Section("Camera Notes") {
                    Toggle("Promote Notes during meetings", isOn: $store.value.cameraNotesAutoPromoteInMeetings)
                    Toggle("Keep pinned Notes open on outside clicks", isOn: $store.value.cameraNotesStayOpen)
                    Toggle("Hide Notes from screen sharing", isOn: $store.value.cameraNotesConfig.hideFromScreenShare)
                    Toggle("Pause scrolling on hover", isOn: $store.value.cameraNotesConfig.pauseOnHover)
                }
                Section("App Volume") {
                    Toggle("Enable per-app volume", isOn: $store.value.perAppVolumeEnabled)
                    Toggle("Remember app levels", isOn: $store.value.rememberAppLevels)
                    if let reason = hub.appVolume.liveAvailabilityError {
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Reset App Volumes") { hub.appVolume.resetAll() }
                }
                Section("Pop-ups") {
                    ForEach(TransientKind.allCases, id: \.self) { kind in
                        Toggle(label(kind), isOn: Binding(
                            get: { store.value.shows(kind) },
                            set: { store.value.setPopup(kind, enabled: $0) }))
                    }
                    Text("Turn off volume or brightness to use the original macOS controls and HUD.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .id(SettingsSection.popups)

                Section("Privacy Indicator") {
                    Toggle("Show microphone and camera indicator", isOn: $store.value.privacyIndicatorEnabled)
                    Toggle("Show pop-up when capture starts", isOn: Binding(
                        get: { store.value.shows(.privacy) },
                        set: { store.value.setPopup(.privacy, enabled: $0) }))
                        .disabled(!store.value.privacyIndicatorEnabled)
                    if hub.privacy.monitoringDegraded {
                        Text("Some devices can't be monitored").font(.caption).foregroundStyle(.orange)
                    }
                    Text("Shows a compact orange (microphone) or green (camera) dot in the island and lists active apps in the Now tab. Camera app names are marked as likely because macOS does not report them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .id(SettingsSection.privacy)

                Section("Siri") {
                    Toggle("Glow while Siri is listening", isOn: $store.value.siriGlowEnabled)
                    Text("Say \u{201C}Hey Siri, start a 10 minute timer in Notch Island\u{201D}, or pause, resume, cancel and check it the same way. Plain \u{201C}set a timer\u{201D} stays with Apple\u{2019}s Clock. The same actions are in Shortcuts and Spotlight.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Quick Controls") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Show in Now tab")
                            .font(.callout.weight(.medium))
                        ForEach(orderedQuickControls, id: \.self) { control in
                            quickControlRow(control)
                        }
                        Text("Drag enabled controls or use the arrows to change their order in the island.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    LabeledContent("Focus shortcut") {
                        HStack(spacing: 6) {
                            Picker("Focus shortcut", selection: $store.value.focusShortcutName) {
                                Text("None").tag(String?.none)
                                if let current = store.value.focusShortcutName,
                                   !current.isEmpty,
                                   !availableShortcuts.contains(current) {
                                    Text("\(current) (Not Found)").tag(String?.some(current))
                                }
                                ForEach(availableShortcuts, id: \.self) { name in
                                    Text(name).tag(String?.some(name))
                                }
                            }
                            .labelsHidden()

                            Button {
                                refreshShortcuts()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .buttonStyle(.borderless)
                            .help("Refresh shortcuts list")
                            .accessibilityLabel("Refresh shortcuts list")
                        }
                    }

                    DisclosureGroup("How to create it", isExpanded: $showShortcutGuide) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("1. Open the Shortcuts app and click + to create a new shortcut.")
                            Text("2. Add the Set Focus action and set it to Toggle Do Not Disturb (or any Focus you prefer).")
                            Text("3. Name the shortcut (for example, “Toggle Focus”), then choose it in the picker above.")
                            Button("Open Shortcuts") {
                                openShortcutsApp()
                            }
                            .controlSize(.small)
                            .padding(.top, 2)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    }

                    Picker("Keep Awake default duration", selection: $store.value.keepAwakeDefaultMinutes) {
                        Text("30 minutes").tag(30)
                        Text("1 hour").tag(60)
                        Text("2 hours").tag(120)
                        Text("Until turned off").tag(0)
                    }
                    Text("Right-click or press and hold Keep Awake in the island to pick a different duration.")
                        .font(.caption).foregroundStyle(.secondary)

                    ForEach(hub.quickControls.states.filter { if case .needsPermission = $0.availability { return true }; return false }, id: \.control) { state in
                        if case let .needsPermission(permissionNote) = state.availability {
                        HStack {
                            Text(permissionNote)
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Open System Settings") {
                                let destination = state.control == .focus
                                    ? "x-apple.systempreferences:com.apple.Focus-Settings.extension"
                                    : "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
                                if let url = URL(string: destination) {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .controlSize(.small)
                        }
                        }
                    }
                }
                .id(SettingsSection.quickControls)

                Section("Clipboard") {
                    Toggle("Enable clipboard history", isOn: $store.value.clipboardEnabled)
                    Stepper(
                        "Keep up to \(store.value.clipboardLimit) unpinned items",
                        value: $store.value.clipboardLimit,
                        in: 10...100,
                        step: 5
                    )
                    .disabled(!store.value.clipboardEnabled)

                    Toggle("Keep history across launches", isOn: $store.value.clipboardPersistHistory)
                        .disabled(!store.value.clipboardEnabled)
                    Text("Pinned items always persist. Turn off to clear unpinned history when NotchIsland quits.")
                        .font(.caption).foregroundStyle(.secondary)

                    if let error = hub.clipboard.cleanupError {
                        HStack {
                            Text(error).font(.caption).foregroundStyle(.red)
                            Spacer()
                            Button("Retry") { hub.clipboard.retryCleanup() }
                        }
                    }

                    Toggle("Paste directly into frontmost app", isOn: $store.value.clipboardPasteDirectly)
                        .disabled(!store.value.clipboardEnabled)
                    if store.value.clipboardPasteDirectly && !axTrusted {
                        Text("Direct paste needs Accessibility permission; clicking currently copies to the clipboard.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Excluded apps")
                            Spacer()
                            Button("Add App…") { addExcludedApp() }
                                .controlSize(.small)
                        }
                        let excluded = store.value.clipboardExcludedBundleIDs.sorted()
                        if excluded.isEmpty {
                            Text("No excluded apps. Password manager concealed items are always skipped.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            ForEach(excluded, id: \.self) { bundleID in
                                HStack(spacing: 8) {
                                    Text(displayName(for: bundleID))
                                        .lineLimit(1)
                                    Spacer()
                                    Button {
                                        store.value.clipboardExcludedBundleIDs.remove(bundleID)
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Remove \(displayName(for: bundleID)) from excluded apps")
                                }
                                .font(.callout)
                            }
                        }
                    }
                }
                .id(SettingsSection.clipboard)

                Section("Screenshots") {
                    Toggle("Enable Screenshot Inbox", isOn: $store.value.screenshotsEnabled)

                    Picker("Tidy unkept screenshots", selection: $store.value.screenshotTidyDays) {
                        Text("Never").tag(0)
                        Text("After 1 day").tag(1)
                        Text("After 3 days").tag(3)
                        Text("After 7 days").tag(7)
                        Text("After 14 days").tag(14)
                        Text("After 30 days").tag(30)
                    }
                    .disabled(!store.value.screenshotsEnabled)

                    Text("Unkept screenshots older than this move to the Trash. Kept screenshots are never removed.")
                        .font(.caption).foregroundStyle(.secondary)

                    if hub.screenshots.managedRecoveryNeeded {
                        Text("Screenshot settings could not be restored.").font(.caption).foregroundStyle(.red)
                        Button("Restore Screenshot Settings") { managedScreenshots.restore(hub.screenshots) }
                    } else if store.value.screenshotsManaged {
                        LabeledContent("Location") {
                            HStack(spacing: 8) {
                                Text("~/Screenshots")
                                    .foregroundStyle(.secondary)
                                Button("Restore macOS Defaults") {
                                    managedScreenshots.restore(hub.screenshots)
                                }
                            }
                        }
                        Text("Managed mode is active: new screenshots save to ~/Screenshots with the floating thumbnail turned off.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Clean Desktop") {
                            Button("Use ~/Screenshots…") {
                                showManagedScreenshotsSheet = true
                            }
                        }
                        if hub.screenshots.needsDesktopAccess {
                            HStack {
                                Text("Watching ~/Desktop requires Desktop folder access.")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Open Settings") {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    if let error = managedScreenshots.error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                .id(SettingsSection.screenshots)

                Section("Meetings & Calendar") {
                    Picker("Meeting alert", selection: $store.value.meetingAlertMinutes) {
                        Text("Off").tag(0)
                        Text("1 minute before").tag(1)
                        Text("2 minutes before").tag(2)
                        Text("5 minutes before").tag(5)
                        Text("10 minutes before").tag(10)
                    }

                    if hub.calendarAccess == .granted {
                        let calendars = hub.availableCalendars()
                        Toggle("Watch all calendars", isOn: Binding(
                            get: { store.value.watchedCalendarIDs == nil },
                            set: { watchAll in
                                if watchAll {
                                    store.value.watchedCalendarIDs = nil
                                } else {
                                    store.value.watchedCalendarIDs = Set(calendars.map(\.id))
                                }
                            }
                        ))

                        if store.value.watchedCalendarIDs != nil {
                            ForEach(calendars, id: \.id) { calendar in
                                Toggle(isOn: Binding(
                                    get: { store.value.watchedCalendarIDs?.contains(calendar.id) ?? true },
                                    set: { enabled in
                                        var ids = store.value.watchedCalendarIDs ?? Set(calendars.map(\.id))
                                        if enabled { ids.insert(calendar.id) } else { ids.remove(calendar.id) }
                                        store.value.watchedCalendarIDs = ids
                                    }
                                )) {
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(calendarDotColor(calendar.color))
                                            .frame(width: 8, height: 8)
                                        Text(calendar.title)
                                        if !calendar.sourceTitle.isEmpty {
                                            Text(calendar.sourceTitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        HStack {
                            Text("Connect Calendar to show upcoming meetings and join links.")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Connect") {
                                if hub.calendarAccess == .denied { hub.reconnectCalendar() }
                                else { hub.connectCalendar() }
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .id(SettingsSection.meetings)

                Section("Activity API") {
                    Toggle("Allow scripts and agents to post activities", isOn: $store.value.activityAPIEnabled)

                    Toggle("Show agent activities", isOn: $store.value.agentsEnabled)
                    Toggle("Show system stats", isOn: $store.value.systemStatsEnabled)
                    hookRow("Claude Code", status: claudeHookStatus) {
                        claudeHookStatus = claudeHookStatus == .installed ? hooks.uninstallClaude() : hooks.installClaude()
                    }
                    hookRow("Codex", status: codexHookStatus) {
                        codexHookStatus = codexHookStatus == .installed ? hooks.uninstallCodex() : hooks.installCodex()
                    }
                    Text("Connect adds a small hook to Claude Code or Codex settings (a backup is kept). Only the agent, the project folder name and its state reach the island, never prompts or code. Codex asks you to trust new hooks once: run /hooks in Codex after connecting.")
                        .font(.caption).foregroundStyle(.secondary)
                    LabeledContent("Command-line tool") {
                        Button("Install Command-Line Tool…") {
                            installCLI()
                        }
                    }

                    if let cliStatusMessage {
                        Text(cliStatusMessage)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if cliShowPathHint {
                        HStack(spacing: 6) {
                            Text("export PATH=\"$HOME/.local/bin:$PATH\"")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Spacer()
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("export PATH=\"$HOME/.local/bin:$PATH\"", forType: .string)
                            }
                            .controlSize(.mini)
                        }
                    }
                    if let cliError {
                        Text(cliError).font(.caption).foregroundStyle(.red)
                    }
                }
                .id(SettingsSection.activityAPI)

                Section("Camera Mirror") {
                    LabeledContent("Camera access") {
                        HStack(spacing: 8) {
                            Text(cameraStatusText)
                                .foregroundStyle(.secondary)
                            if cameraAuth == .denied || cameraAuth == .restricted {
                                Button("Open System Settings") {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    Text("Camera access is requested only when you open the mirror. Video never leaves your Mac and is never recorded.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .id(SettingsSection.cameraMirror)

                Section("Menu Bar") {
                    if let tray = hub.notchedIsland?.tray {
                        Toggle("Tuck menu bar icons", isOn: Binding(get: { tray.tucking }, set: { tray.setTucking($0) }))
                            .disabled(!tray.dividerPlaced)
                        HStack {
                            Button("Place Divider") { tray.placeDivider(); NSApp.keyWindow?.orderOut(nil) }
                            Button("Confirm Placement") { tray.confirmDividerPlaced() }
                            Button("Reset Divider") { tray.resetDivider() }
                        }
                        Text("Command-drag the divider in the menu bar to choose which icons to tuck.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else { Text("Available on a notched display.").foregroundStyle(.secondary) }
                }
                .id(SettingsSection.menuBar)

                if let error = store.error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .frame(width: 520, height: 640)
            .sheet(isPresented: $showManagedScreenshotsSheet) {
                ManagedScreenshotsConfirmationSheet(
                    onCancel: { showManagedScreenshotsSheet = false },
                    onConfirm: {
                        Task { await managedScreenshots.enable(hub.screenshots) }
                        showManagedScreenshotsSheet = false
                    }
                )
            }
            .onAppear {
                refreshSystemStatus()
                scrollToTargetIfNeeded(proxy: proxy)
            }
            .onChange(of: router?.navigationToken ?? 0) { _, _ in
                scrollToTargetIfNeeded(proxy: proxy)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshSystemStatus()
            }
        }
    }

    // MARK: Quick Controls Helpers

    private var orderedQuickControls: [QuickControl] {
        let enabled = store.value.quickControls
        let remaining = QuickControl.allCases.filter { !enabled.contains($0) }
        return enabled + remaining
    }

    @ViewBuilder
    private func quickControlRow(_ control: QuickControl) -> some View {
        let enabledIndex = store.value.quickControls.firstIndex(of: control)
        let isEnabled = enabledIndex != nil
        let enabledCount = store.value.quickControls.count

        let row = HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { store.value.quickControls.contains(control) },
                set: { checked in
                    if checked {
                        if !store.value.quickControls.contains(control) {
                            store.value.quickControls.append(control)
                        }
                    } else {
                        store.value.quickControls.removeAll { $0 == control }
                    }
                }
            )) {
                HStack(spacing: 7) {
                    Image(systemName: control.symbol(isOn: false))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isEnabled ? .primary : .secondary)
                        .frame(width: 16)
                    Text(control.displayName)
                        .foregroundStyle(isEnabled ? .primary : .secondary)
                }
            }
            .toggleStyle(.checkbox)

            Spacer()

            if let index = enabledIndex {
                HStack(spacing: 4) {
                    Button {
                        moveQuickControl(at: index, by: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .disabled(index == 0)
                    .accessibilityLabel("Move \(control.displayName) up")

                    Button {
                        moveQuickControl(at: index, by: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .disabled(index >= enabledCount - 1)
                    .accessibilityLabel("Move \(control.displayName) down")

                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 2)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, 1)

        if isEnabled {
            row
                .draggable(control.rawValue)
                .dropDestination(for: String.self) { items, _ in
                    guard let raw = items.first,
                          let dragged = QuickControl(rawValue: raw),
                          dragged != control else { return false }
                    return reorderQuickControl(dragged, to: control)
                }
        } else {
            row
        }
    }

    private func moveQuickControl(at index: Int, by delta: Int) {
        let target = index + delta
        var list = store.value.quickControls
        guard list.indices.contains(index), list.indices.contains(target) else { return }
        let item = list.remove(at: index)
        list.insert(item, at: target)
        store.value.quickControls = list
    }

    @discardableResult
    private func reorderQuickControl(_ dragged: QuickControl, to destination: QuickControl) -> Bool {
        var list = store.value.quickControls
        guard let from = list.firstIndex(of: dragged),
              let to = list.firstIndex(of: destination),
              from != to else { return false }
        let item = list.remove(at: from)
        list.insert(item, at: to)
        store.value.quickControls = list
        return true
    }

    private func refreshShortcuts() {
        Task { availableShortcuts = await hub.quickControls.availableShortcuts() }
    }

    private func openShortcutsApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else if let url = URL(string: "shortcuts://") {
            NSWorkspace.shared.open(url)
        }
    }

    private func scrollToTargetIfNeeded(proxy: ScrollViewProxy) {
        guard let section = router?.targetSection else { return }
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                proxy.scrollTo(section, anchor: .top)
            }
        }
    }

    // MARK: System Status & Existing Helpers

    private func hookRow(_ title: String, status: HookStatus, action: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            switch status {
            case .conflict(let message):
                Text(message).font(.caption)
            case .error(let message):
                Text(message).font(.caption).foregroundStyle(.red)
                Button("Retry", action: action)
            case .installed, .notInstalled:
                Button(status == .installed ? "Disconnect" : "Connect", action: action)
            }
        }
    }

    private func refreshSystemStatus() {
        claudeHookStatus = hooks.claudeStatus()
        codexHookStatus = hooks.codexStatus()
        loginStatus = SMAppService.mainApp.status
        axTrusted = AXIsProcessTrusted()
        cameraAuth = AVCaptureDevice.authorizationStatus(for: .video)
        refreshShortcuts()
        hub.quickControls.refresh()
    }

    private var cameraStatusText: String {
        switch cameraAuth {
        case .authorized: "Allowed"
        case .notDetermined: "Asked on first use"
        case .denied, .restricted: "Denied"
        @unknown default: "Unknown"
        }
    }

    private func calendarDotColor(_ color: RGB) -> Color { color.swiftUIColor }
    private func calendarDotColor(_ color: NSColor) -> Color { Color(nsColor: color) }

    private func displayName(for bundleID: String) -> String {
        ArtworkView.appName(for: bundleID) ?? bundleID
    }

    private func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier,
              !bundleID.isEmpty else {
            return
        }
        store.value.clipboardExcludedBundleIDs.insert(bundleID)
    }

    private func installCLI() {
        cliError = nil
        do {
            let destination = try hub.activityAPI.installCommandLineTool()
            let binDir = destination.deletingLastPathComponent()
            cliStatusMessage = "Installed to ~/.local/bin/notchisland."
            let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
            let entries = pathEnv.split(separator: ":").map(String.init)
            cliShowPathHint = !entries.contains(binDir.path) && !entries.contains("~/.local/bin")
        } catch {
            cliError = error.localizedDescription
        }
    }

    private func label(_ kind: TransientKind) -> String {
        switch kind {
        case .volume: "Volume"
        case .brightness: "Brightness"
        case .charging: "Charging and power"
        case .lowBattery: "Low battery"
        case .bluetooth: "Bluetooth and AirPods"
        case .inputSource: "Input source"
        case .timerFinished: "Timer finished"
        case .screenshot: "Screenshots"
        case .meeting: "Meeting starting"
        case .activity: "Script and agent activity"
        case .privacy: "Microphone and camera"
        }
    }

    private func changeLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        loginStatus = SMAppService.mainApp.status
    }
}

struct ManagedScreenshotsConfirmationSheet: View {
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.primary)
                Text("Use ~/Screenshots?")
                    .font(.title3.bold())
            }

            Text("NotchIsland will save new screenshots to the Screenshots folder in your home folder and turn off the macOS floating thumbnail, since the island shows it instead. You can restore the macOS defaults at any time.")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Use ~/Screenshots", action: onConfirm)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 420)
    }
}
