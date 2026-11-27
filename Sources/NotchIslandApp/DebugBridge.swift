import AppKit
import IslandCore

/// Milestone 1 debug channel for visual QA, off unless enabled with
/// `defaults write dev.notchisland.app DebugCommands -bool YES`.
/// Commands arrive as distributed notifications named "dev.notchisland.debug" with the command
/// as the object string, e.g. `SpikeLab island pin`.
@MainActor
final class DebugBridge {
    private let island: IslandController
    private var backdrop: NSWindow?
    private var observer: NSObjectProtocol?

    init?(island: IslandController) {
        guard UserDefaults.standard.bool(forKey: "DebugCommands") else { return nil }
        self.island = island
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("dev.notchisland.debug"), object: nil, queue: .main) { [weak self] note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated { self?.run(command) }
        }
    }

    private func run(_ command: String) {
        let parts = command.split(separator: ":").map(String.init)
        switch parts.first {
        case "pin": if !island.presentation.isExpanded { island.togglePinned() }
        case "close": if island.presentation.isExpanded { island.togglePinned() }
        case "hover": island.send(.timerFired(.dwellOpen))   // only works while a dwell is pending
        case "demo-on": island.setDemoActivity(true)
        case "demo-off": island.setDemoActivity(false)
        case "chin-on": island.previewChin = true
        case "chin-off": island.previewChin = false
        case "tab": if let t = parts.dropFirst().first.flatMap(ExpandedTab.init(rawValue:)) { island.send(.selectTab(t)) }
        case "backdrop-on": showBackdrop(true)
        case "backdrop-off": showBackdrop(false)
        default: NSLog("NotchIsland debug: unknown command \(command)")
        }
    }

    /// A plain window just under the menu bar, so screenshots show the island but none of the user's windows.
    private func showBackdrop(_ on: Bool) {
        if !on { backdrop?.orderOut(nil); backdrop = nil; return }
        guard backdrop == nil, let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else { return }
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
        w.backgroundColor = NSColor(calibratedWhite: 0.55, alpha: 1)
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .stationary]
        w.orderFrontRegardless()
        backdrop = w
    }
}
