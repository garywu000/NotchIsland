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

    /// Stops listening (called when the island is torn down) (Codex r2 #8).
    func invalidate() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        showBackdrop(false)
    }

    private func run(_ command: String) {
        // Re-check on every command: turning DebugCommands off takes effect without a relaunch (Codex review M1 #12).
        guard UserDefaults.standard.bool(forKey: "DebugCommands") else { return }
        let parts = command.split(separator: ":").map(String.init)
        switch parts.first {
        case "pin": if !island.presentation.isExpanded { island.togglePinned() }
        case "close": if island.presentation.isExpanded { island.togglePinned() }
        case "anticipate":   // simulate the pointer resting on the notch (real timers then run)
            let n = island.geometry.notchRect
            island.send(.pointerMoved(CGPoint(x: n.midX, y: n.midY), time: ProcessInfo.processInfo.systemUptime, buttonsDown: false))
        case "hover":        // simulate a completed dwell: hover-opened (no grabber)
            let n = island.geometry.notchRect
            island.send(.pointerMoved(CGPoint(x: n.midX, y: n.midY), time: ProcessInfo.processInfo.systemUptime, buttonsDown: false))
            island.send(.timerFired(.dwellOpen))
        case "wings":        // e.g. wings:38.5 or wings:67.5:0 — preview measured wings without Accessibility
            let l = parts.count > 1 ? Double(parts[1]) ?? 38.5 : 38.5
            let r = parts.count > 2 ? Double(parts[2]) ?? l : l
            guard l.isFinite, r.isFinite, (0...200).contains(l), (0...200).contains(r) else { return }
            island.compactOverride = .wings(leading: l, trailing: r)
        case "backdrop-dark": showBackdrop(true, white: 0.12)
        case "demo-on": island.setDemoActivity(true)
        case "demo-off": island.setDemoActivity(false)
        case "chin-on": island.previewChin = true
        case "chin-off": island.previewChin = false
        case "tab": if let t = parts.dropFirst().first.flatMap(ExpandedTab.init(rawValue:)) { island.send(.selectTab(t)) }
        case "backdrop-on": showBackdrop(true, white: 0.55)
        case "backdrop-off": showBackdrop(false)
        default: NSLog("NotchIsland debug: unknown command \(command)")
        }
    }

    /// A plain window just under the menu bar, so screenshots show the island but none of the user's windows.
    private func showBackdrop(_ on: Bool, white: CGFloat = 0.55) {
        backdrop?.orderOut(nil); backdrop = nil
        guard on, let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else { return }
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
        w.backgroundColor = NSColor(calibratedWhite: white, alpha: 1)
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .stationary]
        w.orderFrontRegardless()
        backdrop = w
    }
}
