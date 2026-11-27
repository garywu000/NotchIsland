import AppKit
import IslandCore
import IslandPlatform

/// Milestone 0 placeholder: an agent app (no Dock icon) with a small menu so it can be quit.
/// The island panel itself arrives in Milestone 1.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Notch Island")
        let menu = NSMenu()
        let notch = NotchGeometry.builtIn.map { "Notch: \(Int($0.notchRect.width)) × \(Int($0.notchRect.height)) pt" } ?? "No notch found"
        menu.addItem(withTitle: notch, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
