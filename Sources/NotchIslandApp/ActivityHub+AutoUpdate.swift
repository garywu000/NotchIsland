import CoreGraphics
import Foundation
import IslandCore

/// Updates that install themselves (user request: "quit itself and update without the user having to care").
/// A release found by the background check is installed once the person has stepped away — see `QuietInstallRule` — and the
/// new copy says "Updated to X" the next time the island is seen. A failure leaves the current copy as it was.
extension ActivityHub {
    private static var quietTimer: Timer?

    func scheduleQuietInstall() {
        guard Self.quietTimer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tryQuietInstall() }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        Self.quietTimer = timer
    }

    func cancelQuietInstall() {
        Self.quietTimer?.invalidate()
        Self.quietTimer = nil
    }

    private func tryQuietInstall() {
        guard settings.autoInstallUpdates, settings.updateChecksEnabled, updates.availableRelease != nil else {
            if updates.availableRelease == nil { cancelQuietInstall() }
            return
        }
        switch updates.state {
        case .downloading, .installing, .checking: return
        case .failed: cancelQuietInstall(); return   // no retry loop of downloads; Settings still offers it
        default: break
        }
        guard QuietInstallRule().allows(currentMoment()) else { return }
        // The timer keeps running: if the moment passes during the download, the swap waits for the next one.
        updates.mayRelaunch = { [weak self] in self.map { QuietInstallRule().allows($0.currentMoment()) } ?? false }
        updates.install(quiet: true)
    }

    private func currentMoment() -> QuietInstallRule.Moment {
        // Seconds since the last keyboard, mouse or trackpad input; needs no permission.
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        let open = islands.contains { $0.presentation.isExpanded || $0.presentation == .dropTarget || $0.dropInterface != nil }
        return .init(idleSeconds: idle, islandOpen: open, mediaPlaying: liveNowPlaying?.isPlaying == true,
                     captureActive: !privacy.usage.isEmpty, dragging: islands.contains { $0.presentation == .dropTarget },
                     busy: currentTimer != nil || dropActions.isRunning)
    }
}
