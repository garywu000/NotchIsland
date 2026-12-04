import AppKit
import ApplicationServices
import AVFoundation
import Combine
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
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 560),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Welcome to NotchIsland"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = NSHostingView(rootView: OnboardingView(store: store, hub: hub) { [weak self] in self?.finish() })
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
    enum Page: Int, CaseIterable {
        case permissions
        case screenshots
        case camera
    }

    let store: SettingsStore
    let hub: ActivityHub
    let finish: () -> Void

    @State private var page: Page = .permissions
    @State private var refresh = Date.now
    @State private var showManagedScreenshotsSheet = false
    @State private var managedScreenshots = ManagedScreenshotConfirmation()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = refresh
        VStack(alignment: .leading, spacing: 14) {
            Group {
                switch page {
                case .permissions:
                    permissionsPage
                case .screenshots:
                    screenshotsPage
                case .camera:
                    cameraPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            footerBar
        }
        .padding(24)
        .frame(width: 520, height: 560)
        .onReceive(clock) { refresh = $0 }
        .sheet(isPresented: $showManagedScreenshotsSheet) {
            ManagedScreenshotsConfirmationSheet(
                onCancel: { showManagedScreenshotsSheet = false },
                onConfirm: {
                    Task { await managedScreenshots.enable(hub.screenshots) }
                    showManagedScreenshotsSheet = false
                }
            )
        }
    }

    // MARK: Page 1 — Permissions

    private var permissionsPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Make your notch useful").font(.largeTitle.bold())
            Text("These permissions are optional. You can skip any of them and revisit this guide from the menu bar.")
                .foregroundStyle(.secondary)
            Divider()
            permission(PermissionNames.accessibility(), detail: "In \(PermissionNames.accessibilityPath()). Read menu bar icon positions, paste clipboard items directly, and replace the system volume and brightness HUD, and show the Caps Lock pop-up.",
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
            Text("Permissions update automatically.").font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Page 2 — Screenshots

    private var screenshotsPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Screenshot Inbox").font(.largeTitle.bold())
                    Text("Drag new screenshots straight out of the notch, mark them up in a click, and let old ones tidy themselves to Trash.")
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: store.value.screenshotsManaged ? "checkmark.circle.fill" : "folder.fill")
                        .font(.title2)
                        .foregroundStyle(store.value.screenshotsManaged ? Color.green : Color.secondary)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Use ~/Screenshots (Recommended)")
                            .font(.headline)
                        Text("Saves new screenshots to your Screenshots folder and turns off the floating thumbnail so they appear in the island immediately. No Desktop permission needed, and reversible in Settings.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if store.value.screenshotsManaged {
                        Button("Restore") {
                            managedScreenshots.restore(hub.screenshots)
                        }
                    } else {
                        Button("Set Up…") {
                            showManagedScreenshotsSheet = true
                        }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.secondary.opacity(0.08))
                )

                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: hub.screenshots.needsDesktopAccess ? "lock.shield" : "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(hub.screenshots.needsDesktopAccess ? Color.secondary : Color.green)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Keep saving to Desktop")
                            .font(.headline)
                        Text(hub.screenshots.needsDesktopAccess
                             ? "NotchIsland needs Desktop folder permission in System Settings to watch screenshots saved on your Desktop."
                             : "NotchIsland can read your current screenshot folder without changing macOS settings.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if hub.screenshots.needsDesktopAccess {
                        Button("Open Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.secondary.opacity(0.08))
                )
            }

            if let error = managedScreenshots.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Text("You can also disable Screenshot Inbox or adjust the tidy-up schedule anytime in Settings.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    // MARK: Page 3 — Camera Mirror

    private var cameraPage: some View {
        let cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Camera Mirror").font(.largeTitle.bold())
                    Text("A quick glance before you join a call, right below your MacBook camera.")
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                cameraDetailRow(
                    symbol: "command",
                    title: "Open anytime with ⌥⌘M",
                    detail: "Or click Mirror in the Now tab. The camera turns off the moment the island closes."
                )
                cameraDetailRow(
                    symbol: "hand.raised.fill",
                    title: "Asked only when you need it",
                    detail: "NotchIsland will not request Camera access until the first time you open the mirror."
                )
                cameraDetailRow(
                    symbol: "lock.fill",
                    title: "Private by design",
                    detail: "Video never leaves your Mac and is never recorded or saved."
                )
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.secondary.opacity(0.08))
            )

            HStack(spacing: 8) {
                Image(systemName: cameraStatus == .authorized ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(cameraStatus == .authorized ? Color.green : Color.secondary)
                Text(cameraStatusLabel(cameraStatus))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if cameraStatus == .denied || cameraStatus == .restricted {
                    Button("Open Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: Footer & Helpers

    private var footerBar: some View {
        HStack {
            if page != .permissions {
                Button("Back") {
                    if let prev = Page(rawValue: page.rawValue - 1) {
                        page = prev
                    }
                }
            }

            Spacer()

            HStack(spacing: 6) {
                ForEach(Page.allCases, id: \.self) { p in
                    Circle()
                        .fill(p == page ? Color.primary : Color.secondary.opacity(0.35))
                        .frame(width: 6, height: 6)
                }
            }

            Spacer()

            if page == .camera {
                Button("Continue", action: finish)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Next") {
                    if let next = Page(rawValue: page.rawValue + 1) {
                        page = next
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func cameraDetailRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cameraStatusLabel(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: "Camera permission: Granted"
        case .notDetermined: "Camera permission: Will ask on first use"
        case .denied, .restricted: "Camera permission: Denied in System Settings"
        @unknown default: "Camera permission: Unknown"
        }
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
