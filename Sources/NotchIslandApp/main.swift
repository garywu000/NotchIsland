import AppKit
import ApplicationServices
import IslandCore
import IslandPlatform

/// Agent app (no Dock icon). Milestone 1: the island panel plus a small debug menu.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var island: IslandController?
    /// Activities and services live as long as the app, independent of the notched display.
    private let hub = ActivityHub()
    private let settings = SettingsStore()
    private let settingsWindow = SettingsWindow()
    private let onboarding = OnboardingWindow()
    private var debug: DebugBridge?

    func applicationDidFinishLaunching(_ notification: Notification) {
        hub.applySettings(settings.value)
        settings.onChange = { [weak self] value in self?.hub.applySettings(value) }
        hub.start()
        syncWithDisplays()
        // Create the island when a notched display appears (e.g. lid opened after launching in clamshell
        // mode) and tear it down cleanly when it goes away (Codex review M1 #9).
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncWithDisplays() }
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Notch Island")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        if !settings.value.onboardingCompleted { openOnboarding() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        debug?.invalidate()
        island?.shutdown()
        hub.stop()
    }

    private func syncWithDisplays() {
        if let g = NotchGeometry.builtIn, island == nil {
            island = IslandController(geometry: g, hub: hub)
            debug = island.flatMap { DebugBridge(island: $0, settings: settings) }
        } else if NotchGeometry.builtIn == nil, let old = island {
            debug?.invalidate()
            debug = nil
            old.shutdown()
            island = nil
        }
    }

    /// Rebuilt each time it opens so titles and checkmarks reflect the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let hasNotch = island != nil
        let info = NotchGeometry.builtIn.map { "Notch: \(Int($0.notchRect.width)) × \(Int($0.notchRect.height)) pt" }
            ?? "No notched display connected"
        menu.addItem(withTitle: info, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        add(menu, "Settings…", #selector(openSettings), ",", enabled: true)
        add(menu, "Permission Guide…", #selector(openOnboarding), "", enabled: true)
        let live = island?.machine.hasLiveActivity ?? false
        add(menu, live ? "End demo activity" : "Start demo activity", #selector(toggleDemo), "d", enabled: hasNotch)
        add(menu, island?.presentation.isExpanded == true ? "Close island" : "Pin open", #selector(togglePinned), "p", enabled: hasNotch)
        let chin = add(menu, "Preview chin layout", #selector(toggleChin), "", enabled: hasNotch)
        chin.state = island?.previewChin == true ? .on : .off
        if let tray = island?.tray, tray.dividerPlaced {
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
            add(menu, "Grant Accessibility…", #selector(grantAccessibility), "", enabled: true)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Notch Island", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, enabled: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    /// Wing clearance (reading menu bar icon positions) and Esc-to-close need Accessibility.
    @objc private func grantAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    @objc private func toggleTuck() {
        guard let tray = island?.tray else { return }
        if tray.tucking { tray.showTuckedIcons() } else { tray.setTucking(true) }
    }

    @objc private func openOnboarding() { onboarding.show(store: settings, hub: hub) }

    @objc private func openSettings() { settingsWindow.show(store: settings, hub: hub) }

    @objc private func reconnectCalendar() { hub.reconnectCalendar() }

    @objc private func toggleDemo() { island.map { $0.setDemoActivity(!$0.machine.hasLiveActivity) } }
    @objc private func togglePinned() { island?.togglePinned() }
    @objc private func toggleChin() { island.map { $0.previewChin.toggle() } }
}

signal(SIGPIPE, SIG_IGN)   // a dead helper pipe must never kill the app (Codex review M2 #1)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
