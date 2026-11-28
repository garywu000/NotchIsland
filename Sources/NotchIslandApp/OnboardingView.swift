import AppKit
import Combine
import ApplicationServices
import CoreBluetooth
import EventKit
import IslandPlatform
import SwiftUI

@MainActor
final class OnboardingWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var store: SettingsStore?
    var isVisible: Bool { window?.isVisible == true }

    func show(store: SettingsStore, hub: ActivityHub) {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        self.store = store
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 540),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Welcome to NotchIsland"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = NSHostingView(rootView: OnboardingView(hub: hub) { [weak self] in self?.finish() })
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func finish() { window?.close() }
    func windowWillClose(_ notification: Notification) {
        store?.value.onboardingCompleted = true
        window = nil
    }
}

private struct OnboardingView: View {
    let hub: ActivityHub
    let finish: () -> Void
    @State private var refresh = Date.now
    @State private var page = 0
    @State private var managedConfirmation = false
    @State private var managedFailed = false
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = refresh
        // PLACEHOLDER (Codex): replaced by Gemini view
        VStack(alignment: .leading, spacing: 14) {
            if page == 1 {
                Text("Screenshots").font(.largeTitle.bold())
                Text("Screenshot Inbox can watch your Desktop with folder access, or use a managed Screenshots folder in your home folder.")
                Button("Use managed folder…") { managedConfirmation = true }
                if hub.screenshots.needsDesktopAccess { Text("To keep using Desktop, allow folder access in System Settings.") }
                if managedFailed { Text("Could not enable managed screenshots.").foregroundStyle(.red) }
                Spacer()
                Button("Continue") { page = 2 }.keyboardShortcut(.defaultAction)
            } else if page == 2 {
                Text("Camera mirror").font(.largeTitle.bold())
                Text("Open the mirror with ⌥⌘M. Camera access is requested on first use; video stays on your Mac and is never recorded.")
                Spacer()
                Button("Finish", action: finish).keyboardShortcut(.defaultAction)
            } else {
            Text("Make your notch useful").font(.largeTitle.bold())
            Text("These permissions are optional. You can skip any of them and revisit this guide from the menu bar.")
                .foregroundStyle(.secondary)
            Divider()
            permission("Accessibility", detail: "Read menu bar icon positions and replace the system volume and brightness HUD.",
                       granted: AXIsProcessTrusted(), action: "Grant") {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
            permission("Input Monitoring", detail: "Listen for hardware keys and Escape while other apps have focus.",
                       granted: CGPreflightListenEventAccess(), action: "Grant") { _ = CGRequestListenEventAccess() }
            permission("Calendar", detail: "Display your next meeting and its join link.",
                       granted: EKEventStore.authorizationStatus(for: .event) == .fullAccess, action: "Connect") {
                if EKEventStore.authorizationStatus(for: .event) == .denied { hub.reconnectCalendar() }
                else { hub.connectCalendar() }
            }
            permission("Bluetooth", detail: "Show headphone connections and battery levels.",
                       granted: CBManager.authorization == .allowedAlways, action: "Connect") { hub.requestBluetoothAccess() }
            Text("Now Playing uses a local helper. If a player ever requests Automation access, macOS will ask separately. No screen recording is required.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack {
                Text("Permissions update automatically.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Continue") { page = 1 }.keyboardShortcut(.defaultAction)
            }
            }
        }
        .confirmationDialog("Manage screenshots?", isPresented: $managedConfirmation, titleVisibility: .visible) {
            Button("Enable") { Task { managedFailed = !(await hub.screenshots.enableManaged()) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("NotchIsland will save new screenshots to the Screenshots folder in your home folder and turn off the macOS floating thumbnail, since the island shows it instead. You can restore the macOS defaults at any time.")
        }
        .padding(24)
        .frame(width: 520, height: 540)
        .onReceive(clock) { refresh = $0 }
    }

    private func permission(_ title: String, detail: String, granted: Bool, action: String,
                            request: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(granted ? Color.green : Color.secondary).font(.title2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Text(granted ? "Granted" : "Not granted").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action, action: request).disabled(granted)
        }
        .accessibilityValue("\(granted ? "Granted" : "Not granted")")
    }
}
