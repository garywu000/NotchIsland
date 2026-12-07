import AppKit
import CoreGraphics
import IslandCore

/// Screenshots work the way macOS users expect with nothing to set up (user: "fix these automatically"):
/// the preview stays in the corner, files land on the Desktop, and the island shows them in its shelf.
extension ActivityHub {
    private static var needsAccessSince: Date?

    /// Runs on the hub's 5-second tick.
    func reconcileScreenshotAccess() {
        // Once: undo the separate-Screenshots-folder mode, which turned the corner preview off.
        if screenshots.restoreSystemBehaviourOnce() {
            island?.showTransient(.notice(title: "Screenshots back on the Desktop", symbol: "camera.viewfinder"))
        }
        // macOS never lets an app give itself Desktop access; the person flips one switch. If macOS's own
        // question didn't get an answer, take them to that switch once, while they're at the Mac. The island
        // picks the change up within seconds (ScreenshotService retries), no relaunch.
        guard settings.screenshotsEnabled, screenshots.needsDesktopAccess,
              let store = settingsStore, !store.value.desktopAccessNudged else { Self.needsAccessSince = nil; return }
        let since = Self.needsAccessSince ?? .now
        Self.needsAccessSince = since
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard Date.now.timeIntervalSince(since) > 30, idle < 10 else { return }
        store.value.desktopAccessNudged = true
        island?.showTransient(.notice(title: "Turn on Desktop for screenshots", symbol: "folder.fill"))
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }
}
