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
