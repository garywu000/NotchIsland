import AppKit
import ImageIO
import IslandCore
import Observation

/// The average colour of the desktop picture, for the "Match Wallpaper" accent. It reads the wallpaper file (never
/// the screen), only while that accent is chosen, and only again when the file or Space changes. The decode is a
/// 48 px thumbnail off the main thread.
@MainActor @Observable
public final class WallpaperTintService {
    public private(set) var average: RGB?
    @ObservationIgnored public private(set) var lastReadMicroseconds = 0
    @ObservationIgnored public private(set) var lastURL: URL?
    /// The screen whose wallpaper counts: the one with the notch.
    @ObservationIgnored public var screen: () -> NSScreen? = { NSScreen.main }
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var lastKey: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pendingURL: URL?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var fixture = false

    public init() {}

    public var active = false {
        didSet {
            guard active != oldValue else { return }
            if active { start() } else { stop() }
        }
    }

    private func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, name) in [(workspace, NSWorkspace.activeSpaceDidChangeNotification),
                               (workspace, NSWorkspace.didWakeNotification),
                               (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            observers.append((center, token))
        }
        refresh()
    }

    private func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        generation += 1   // a read still running is ignored when it lands
        pendingURL = nil
        lastKey = nil
    }

    isolated deinit { stop() }

    /// Cheap when nothing changed. Also called when the island opens, since macOS posts nothing when the wallpaper
    /// changes. Only the URL lookup runs on main; the file's date check and the decode run on one worker at a time,
    /// and a request that arrives meanwhile is folded into a single follow-up read of the latest wallpaper
    /// (Codex review 0.8.0 r1 #5, #6). `evenIfInactive`: one read for the Settings swatch, without watching.
    public func refresh(evenIfInactive: Bool = false) {
        guard active || evenIfInactive, !fixture, let screen = screen() else { return }
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else {
            // No wallpaper for this Space: don't keep the last Space's colour, and drop any read in flight.
            generation += 1
            pendingURL = nil   // a read queued for the previous Space must not land here (Codex 0.8.0 r2 #1)
            lastKey = nil
            lastURL = nil
            if average != nil { average = nil }
            return
        }
        guard task == nil else {
            // The read in flight is superseded and won't publish; the latest request is read next. Always, even when
            // it's the one in flight again (A → B → A must end on A, not on the queued B; Codex 0.9.0 sweep #20).
            generation += 1
            pendingURL = url
            return
        }
        read(url)
    }

    private func read(_ url: URL) {
        generation += 1
        let request = generation, known = lastKey
        lastURL = url
        task = Task { @MainActor [weak self] in
            let started = DispatchTime.now().uptimeNanoseconds
            let result = await Task.detached(priority: .utility) { () -> (key: String, rgb: RGB?)? in
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                let key = "\(url.path)|\(modified?.timeIntervalSince1970 ?? 0)"
                return key == known ? nil : (key, Self.averageColor(of: url))
            }.value
            guard let self else { return }
            self.task = nil
            if request == self.generation, let result {
                self.lastReadMicroseconds = Int((DispatchTime.now().uptimeNanoseconds - started) / 1000)
                // Only a successful read is remembered, so a failed one is tried again next time.
                // The key always describes what's shown: a failed read forgets it, so returning to the last good
                // wallpaper reads it again instead of staying white (Codex 0.8.0 r2 #2).
                self.lastKey = result.rgb != nil ? result.key : nil
                if self.average != result.rgb { self.average = result.rgb }
            }
            if let next = self.pendingURL {
                self.pendingURL = nil
                if self.active { self.read(next) }
            }
        }
    }

    /// Debug renders: a fixed wallpaper colour (nil goes back to reading the real one).
    public func inject(_ rgb: RGB?) {
        fixture = rgb != nil
        generation += 1
        lastKey = nil
        average = rgb
        if rgb == nil { refresh() }
    }

    /// Mean colour of a small thumbnail. Nil if the file can't be read (a folder of rotating pictures, say).
    nonisolated static func averageColor(of url: URL) -> RGB? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 48,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let w = 16, h = 16
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var r = 0, g = 0, b = 0
        for i in stride(from: 0, to: pixels.count, by: 4) { r += Int(pixels[i]); g += Int(pixels[i + 1]); b += Int(pixels[i + 2]) }
        let n = Double(w * h) * 255
        return RGB(r: Double(r) / n, g: Double(g) / n, b: Double(b) / n)
    }
}
