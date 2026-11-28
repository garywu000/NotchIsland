import AppKit
import IslandCore
import IslandPlatform

/// Milestone 1 debug channel for visual QA, off unless enabled with
/// `defaults write dev.notchisland.app DebugCommands -bool YES`.
/// Commands arrive as distributed notifications named "dev.notchisland.debug" with the command
/// as the object string, e.g. `SpikeLab island pin`.
@MainActor
final class DebugBridge {
    private let island: IslandController
    private let settings: SettingsStore
    private var backdrop: NSWindow?
    private var observer: NSObjectProtocol?

    init?(island: IslandController, settings: SettingsStore) {
        guard UserDefaults.standard.bool(forKey: "DebugCommands") else { return nil }
        self.island = island
        self.settings = settings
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
        case "shelf-drop-target": island.send(.fileDragApproached)
        case "shelf-cancel": island.send(.fileDragExited)
        case "external-pill":
            if parts.last == "on" { settings.value.externalPillEnabled = true }
            if parts.last == "off" { settings.value.externalPillEnabled = false }
        case "settings-diagnostics":
            let value = settings.value
            UserDefaults.standard.set("hover=\(value.hoverDelay), volume=\(value.shows(.volume)), brightness=\(value.shows(.brightness)), nowPlaying=\(value.nowPlayingEnabled), onboarding=\(value.onboardingCompleted)", forKey: "LastSettingsDiagnostics")
        case "diagnostics":
            let text = "\(island.hub.keyDiagnostics); \(island.diagnosticSummary)"
            NSLog("NotchIsland diagnostics: \(text)")
            UserDefaults.standard.set(text, forKey: "LastDiagnostics")   // readable with `defaults read` (no media data)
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
        case "sample-track":   // privacy-safe Now Playing for screenshots
            let playing = parts.dropFirst().first != "paused"
            island.hub.sampleNowPlaying = NowPlayingInfo(title: "Midnight City", artist: "Sample Artist", album: "Sample",
                duration: 243, elapsed: 61, elapsedTimestamp: .now, isPlaying: playing, bundleID: "com.apple.Music",
                artwork: DebugBridge.sampleArtwork, artworkTint: RGB(r: 0.55, g: 0.35, b: 0.95))
        case "sample-off": island.hub.sampleNowPlaying = nil
        case "timer": island.hub.startTimer(parts.count > 1 ? Double(parts[1]) ?? 300 : 300)
        case "timer-cancel": island.hub.cancelTimer()
        case "timer-pause": island.hub.pauseResumeTimer()
        case "tray-scan":   // tray scan health (counts only)
            Task { @MainActor in
                let scan = await MenuBarService().scanItems(dividerID: nil, tucking: false, geometry: island.geometry)
                let text = scan.map { "items=\($0.items.count), complete=\($0.isComplete), canTuck=\($0.canTuck), retained=\($0.retainedIDs.count), invalidated=\($0.invalidatedIDs.count)" } ?? "no access"
                UserDefaults.standard.set(text, forKey: "LastTrayScan")
            }
        case "transient":   // e.g. transient:volume:0.6, transient:charging, transient:bluetooth …
            let v = parts.count > 2 ? Double(parts[2]) ?? 0.6 : 0.6
            let event: TransientEvent? = switch parts.dropFirst().first {
            case "volume": .volume(level: v, muted: false)
            case "mute": .volume(level: v, muted: true)
            case "brightness": .brightness(level: v)
            case "charging": .charging(isCharging: true, percent: 82)
            case "battery": .charging(isCharging: false, percent: 64)
            case "low": .lowBattery(percent: 10)
            case "bluetooth": .bluetoothConnected(name: "AirPods Pro", symbol: "airpods.pro", batteryPercent: 85)
            case "input": .inputSource(name: "Pinyin – Simplified", shortName: "拼")
            case "done": .timerFinished(label: "5 min")
            case "full": .fullyCharged(percent: 100)
            case "hold": .notCharging(percent: 80)
            default: nil
            }
            if let event { island.showTransient(event) }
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
    /// A generated gradient "album cover" (no real artwork leaves the machine).
    static let sampleArtwork: Data? = {
        let img = NSImage(size: NSSize(width: 120, height: 120), flipped: false) { r in
            NSGradient(colors: [NSColor(calibratedRed: 0.95, green: 0.35, blue: 0.55, alpha: 1),
                                NSColor(calibratedRed: 0.35, green: 0.30, blue: 0.95, alpha: 1)])?.draw(in: r, angle: -45)
            return true
        }
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }()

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
