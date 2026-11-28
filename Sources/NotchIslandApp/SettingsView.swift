import AppKit
import IslandCore
import IslandPlatform
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsWindow {
    private var window: NSWindow?

    func show(store: SettingsStore, hub: ActivityHub) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 590),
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
    @State private var managedConfirmation = false
    @State private var featureMessage: String?
    @State private var managedBusy = false

    var body: some View {
        Form {
            Section("Interaction") {
                LabeledContent("Hover to open") {
                    Slider(value: $store.value.hoverDelay, in: 0.15...1, step: 0.05)
                    Text("\(Int(store.value.hoverDelay * 1000)) ms").monospacedDigit()
                        .frame(width: 62, alignment: .trailing)
                }
                LabeledContent("Toggle island", value: hub.shortcutAvailable ? "⌥⌘N" : "Shortcut unavailable")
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
            // PLACEHOLDER (Codex): replaced by Gemini view
            Section("Clipboard") {
                Toggle("Clipboard history", isOn: $store.value.clipboardEnabled)
                Stepper("History limit: \(store.value.clipboardLimit)", value: $store.value.clipboardLimit, in: 10...100)
                Toggle("Keep history between launches", isOn: $store.value.clipboardPersistHistory)
                Toggle("Paste directly when Accessibility is granted", isOn: $store.value.clipboardPasteDirectly)
                TextField("Excluded bundle IDs", text: Binding(
                    get: { store.value.clipboardExcludedBundleIDs.sorted().joined(separator: ", ") },
                    set: { store.value.clipboardExcludedBundleIDs = Set($0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }) }))
            }
            Section("Activity API") {
                Toggle("Enable activity API", isOn: $store.value.activityAPIEnabled)
                Button("Install Command-Line Tool…") {
                    do {
                        _ = try hub.activityAPI.installCommandLineTool()
                        featureMessage = "Installed in ~/.local/bin. Add that directory to your PATH."
                    } catch { featureMessage = error.localizedDescription }
                }
            }
            Section("Screenshots") {
                Toggle("Screenshot Inbox", isOn: $store.value.screenshotsEnabled)
                Stepper("Tidy: \(store.value.screenshotTidyDays == 0 ? "Never" : "\(store.value.screenshotTidyDays) days")", value: $store.value.screenshotTidyDays, in: 0...30)
                Toggle("Managed screenshots", isOn: Binding(get: { store.value.screenshotsManaged }, set: { enabled in
                    if enabled { managedConfirmation = true }
                    else if !hub.screenshots.restoreDefaults() { featureMessage = "Could not restore screenshot defaults." }
                })).disabled(managedBusy)
                if hub.screenshots.needsDesktopAccess {
                    Text("Allow Desktop folder access in Privacy & Security to see screenshots saved there.").font(.caption)
                }
            }
            Section("Meetings") {
                Stepper("Alert minutes: \(store.value.meetingAlertMinutes)", value: $store.value.meetingAlertMinutes, in: 0...30)
                Toggle("All calendars", isOn: Binding(get: { store.value.watchedCalendarIDs == nil }, set: { all in
                    store.value.watchedCalendarIDs = all ? nil : Set(hub.calendar.availableCalendars().map(\.id))
                }))
                if store.value.watchedCalendarIDs != nil {
                    ForEach(hub.calendar.availableCalendars(), id: \.id) { calendar in
                        Toggle(calendar.title + " · " + calendar.sourceTitle, isOn: Binding(
                            get: { store.value.watchedCalendarIDs?.contains(calendar.id) == true },
                            set: { enabled in
                                if enabled { store.value.watchedCalendarIDs?.insert(calendar.id) }
                                else { store.value.watchedCalendarIDs?.remove(calendar.id) }
                            }))
                    }
                }
            }
            Section("Camera") {
                LabeledContent("Open mirror", value: "⌥⌘M")
                Text("Camera access is requested only when you use the mirror.").font(.caption)
            }
            if let featureMessage { Text(featureMessage).font(.caption) }
            Section("Pop-ups") {
                ForEach(TransientKind.allCases, id: \.self) { kind in
                    Toggle(label(kind), isOn: Binding(
                        get: { store.value.shows(kind) },
                        set: { store.value.setPopup(kind, enabled: $0) }))
                }
                Text("Turn off volume or brightness to use the original macOS controls and HUD.")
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
        .confirmationDialog("Manage screenshots?", isPresented: $managedConfirmation, titleVisibility: .visible) {
            Button("Enable") {
                managedBusy = true
                Task {
                    if !(await hub.screenshots.enableManaged()) { featureMessage = "Could not enable managed screenshots." }
                    managedBusy = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("NotchIsland will save new screenshots to the Screenshots folder in your home folder and turn off the macOS floating thumbnail, since the island shows it instead. You can restore the macOS defaults at any time.")
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 590)
        .onAppear { loginStatus = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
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
        case .screenshot: "Screenshot"
        case .meeting: "Meeting starting"
        case .activity: "Activity finished"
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
