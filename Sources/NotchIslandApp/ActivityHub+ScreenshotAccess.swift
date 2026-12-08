import AppKit

extension ActivityHub {
    func askForScreenshotFolder() {
        settingsStore?.value.screenshotDesktopAccessRequested = true
    }

    func openScreenshotFolderSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Restore macOS's screenshot location and corner preview for older installations once.
    func reconcileScreenshotAccess() {
        if screenshots.restoreSystemBehaviourOnce() {
            island?.showTransient(.notice(title: "Screenshots back on the Desktop", symbol: "camera.viewfinder"))
        }
    }
}
