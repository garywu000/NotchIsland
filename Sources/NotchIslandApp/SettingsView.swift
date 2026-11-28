import AppKit
import ApplicationServices
import AVFoundation
import IslandCore
import IslandPlatform
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsWindow {
    private var window: NSWindow?

    func show(store: SettingsStore, hub: ActivityHub) {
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
        w.contentView = NSHostingView(rootView: SettingsView(store: store, hub: hub))
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct SettingsView: View {
    @Bindable var store: SettingsStore
    let hub: ActivityHub

    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var axTrusted = AXIsProcessTrusted()
    @State private var cameraAuth = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var showManagedScreenshotsSheet = false
    @State private var managedScreenshots = ManagedScreenshotConfirmation()
    @State private var cliStatusMessage: String?
    @State private var cliShowPathHint = false
    @State private var cliError: String?

    var body: some View {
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

            Section("Pop-ups") {
                ForEach(TransientKind.allCases, id: \.self) { kind in
                    Toggle(label(kind), isOn: Binding(
                        get: { store.value.shows(kind) },
                        set: { store.value.setPopup(kind, enabled: $0) }))
                }
                Text("Turn off volume or brightness to use the original macOS controls and HUD.")
                    .font(.caption).foregroundStyle(.secondary)
            }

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

            Section("Activity API") {
                Toggle("Allow scripts and agents to post activities", isOn: $store.value.activityAPIEnabled)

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
        .onAppear { refreshSystemStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemStatus()
        }
    }

    private func refreshSystemStatus() {
        loginStatus = SMAppService.mainApp.status
        axTrusted = AXIsProcessTrusted()
        cameraAuth = AVCaptureDevice.authorizationStatus(for: .video)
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
        let fm = FileManager.default
        let source = Bundle.main.url(forResource: "notchisland", withExtension: nil)
            ?? Bundle.main.resourceURL?.appendingPathComponent("notchisland")
        guard let source, fm.fileExists(atPath: source.path) else {
            cliError = "Bundled command-line tool not found."
            return
        }
        let binDir = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
        let destination = binDir.appendingPathComponent("notchisland")
        do {
            try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: source, to: destination)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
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
        case .privacy: "Privacy indicator" // PLACEHOLDER (Codex)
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
