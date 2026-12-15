import AppKit
import ImageIO
import IslandCore
import SwiftUI

struct ArtworkView: View {
    let artwork: Data?
    let bundleID: String?
    let size: CGFloat
    let cornerRadius: CGFloat

    init(artwork: Data?, bundleID: String?, size: CGFloat, cornerRadius: CGFloat) {
        self.artwork = artwork
        self.bundleID = bundleID
        self.size = size
        self.cornerRadius = cornerRadius
    }

    // Compact and expanded cards share the current cover through reversals.
    private static var lastCover: (data: Data, image: NSImage?)?
    private static func cover(_ data: Data) -> NSImage? {
        if let cached = lastCover, cached.data == data { return cached.image }
        let image = displayCover(data)
        lastCover = (data, image)
        return image
    }

    static func displayCover(_ data: Data) -> NSImage? {
        // The largest tile is 58 points. Decode big covers at more than four pixels per point
        // so compact and expanded tiles can share the bitmap without keeping a full album scan.
        let limit = 256
        guard let source = CGImageSourceCreateWithData(data as CFData,
                    [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) > limit,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: limit
              ] as CFDictionary)
        else { return NSImage(data: data) }
        return NSImage(cgImage: thumbnail, size: .zero)
    }

    /// True when the view falls back to the source app's icon (used to suppress duplicate badges).
    var isAppIconFallback: Bool {
        Self.isAppIconFallback(artwork: artwork, bundleID: bundleID)
    }

    static func isAppIconFallback(artwork: Data?, bundleID: String?) -> Bool {
        if let artwork, cover(artwork) != nil {
            return false
        }
        return appIcon(for: bundleID) != nil
    }

    private static var lastAppIcon: (bundleID: String, image: NSImage)?

    static func appIcon(for bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = lastAppIcon, cached.bundleID == bundleID { return cached.image }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        lastAppIcon = (bundleID, image)
        return image
    }

    static func appName(for bundleID: String?) -> String? {
        guard let bundleID, !bundleID.isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        if let bundle = Bundle(url: url),
           let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
               ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String),
           !name.isEmpty {
            return name
        }
        return FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
    }

    var body: some View {
        Group {
            if let artwork, let image = Self.cover(artwork) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else if let icon = Self.appIcon(for: bundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.white.opacity(0.15))
                    .frame(width: size, height: size)
                    .overlay {
                        Image(systemName: MediaSymbols.musicNote)
                            .font(.system(size: max(8, size * 0.44), weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
            }
        }
        .accessibilityHidden(true)
    }
}

struct WaveformView: View {
    let isPlaying: Bool
    let tint: Color
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 2
    var maxHeight: CGFloat = 14

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isPlaying: Bool, tint: Color, barWidth: CGFloat = 3, spacing: CGFloat = 2, maxHeight: CGFloat = 14) {
        self.isPlaying = isPlaying
        self.tint = tint
        self.barWidth = barWidth
        self.spacing = spacing
        self.maxHeight = maxHeight
    }

    var body: some View {
        // Six thinner bars in the footprint the four used to take, so every wing keeps its size: the extra bars make
        // the live waveform read as more precise (user request).
        let total = 4 * barWidth + 3 * spacing
        let gap = spacing * 0.75
        let bar = (total - CGFloat(WaveformBars.count - 1) * gap) / CGFloat(WaveformBars.count)
        WaveformBars(playing: isPlaying, reduced: reduceMotion, color: NSColor(tint),
                     width: bar, spacing: gap, height: maxHeight)
            .frame(width: total, height: maxHeight)
            .opacity(isPlaying ? 1 : 0.5)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: isPlaying)
            .accessibilityHidden(true)
    }
}

/// The render server interpolates the levels. No SwiftUI layout or timer is needed per audio frame.
private struct WaveformBars: NSViewRepresentable {
    let playing: Bool
    let reduced: Bool
    let color: NSColor
    let width, spacing, height: CGFloat

    func makeNSView(context: Context) -> Bars { Bars() }
    func updateNSView(_ view: Bars, context: Context) { view.update(self) }

    static let count = 6

    final class Bars: NSView {
        private let bars = (0..<WaveformBars.count).map { _ in CALayer() }
        private var animatedSize: CGSize?
        private static let peaks = [0.72, 0.95, 1, 0.88, 0.80, 0.62]
        private static let resting = [0.40, 0.75, 0.95, 0.55, 0.70, 0.45]
        private static let levels: [[Double]] = (0..<WaveformBars.count).map { index in
            // Integral harmonics give the loop the same value and slope at both ends.
            let phase = [0.2, 2.3, 4.1, 5.6, 1.1, 3.3][index]
            return (0...180).map { sample in
                let t = Double(sample) * 2 * .pi / 180
                let a = 0.55 * sin(t * Double(5 + index) + phase)
                let b = 0.30 * sin(t * Double(8 + index) + phase * 1.7)
                let c = 0.15 * sin(t * Double(12 + index) + phase * 0.6)
                return (min(1, max(-1, (a + b + c) * 1.45)) + 1) / 2
            }
        }

        private var spec: WaveformBars?
        private var link: CADisplayLink?
        private var showingLive = false
        private var occlusionObserver: NSObjectProtocol?
        private var enabledObserver: NSObjectProtocol?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            bars.forEach { layer?.addSublayer($0) }
            // Settings → Live waveform: switch between live and built-in bars right away, mid-song.
            enabledObserver = NotificationCenter.default.addObserver(forName: LiveWaveform.enabledChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reconcileLive() }
            }
        }
        required init?(coder: NSCoder) { nil }
        isolated deinit {
            link?.invalidate()
            if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
            if let enabledObserver { NotificationCenter.default.removeObserver(enabledObserver) }
            LiveWaveform.shared.removeViewer(ObjectIdentifier(self))
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
            occlusionObserver = window.map { w in
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reconcileLive() }
                }
            }
            reconcileLive()
        }

        /// Live levels only while this bar set is on screen and playing (and motion isn't reduced): then it counts as a
        /// viewer, which is what keeps the audio tap running, and a 30 fps display link drives the heights.
        private func reconcileLive() {
            let visible = window?.occlusionState.contains(.visible) == true
            // Live levels off or not allowed: the built-in loop animates by itself, so no display link at all
            // (it used to tick 20–30 times a second finding nothing; Codex 0.9.0 sweep #18).
            let live = LiveWaveform.shared.enabled && LiveWaveform.shared.permitted
            let wanted = live && visible && spec?.playing == true && spec?.reduced == false
            if wanted {
                LiveWaveform.shared.addViewer(ObjectIdentifier(self))
                if link == nil {
                    let l = displayLink(target: self, selector: #selector(tick))
                    l.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
                    l.add(to: .main, forMode: .common)
                    link = l
                }
            } else {
                LiveWaveform.shared.removeViewer(ObjectIdentifier(self))
                link?.invalidate(); link = nil
                if showingLive { showingLive = false; animatedSize = nil; if let spec { update(spec) } }
            }
        }

        @objc private func tick() {
            guard let spec else { return }
            guard let levels = LiveWaveform.shared.frame() else {
                // No live audio (not permitted, silent, or still starting): hand back to the built-in loop.
                if showingLive { showingLive = false; animatedSize = nil; update(spec) }
                return
            }
            CATransaction.begin()
            CATransaction.setAnimationDuration(1.0 / 30)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
            for (i, bar) in bars.enumerated() {
                if !showingLive { bar.removeAnimation(forKey: "playing"); bar.removeAnimation(forKey: "settling") }
                let base = spec.width
                // A little life even in quiet passages, never taller than the loop's own peak.
                let h = base + max(0.06, CGFloat(levels[i])) * (Self.peaks[i] * spec.height - base)
                bar.bounds = CGRect(x: 0, y: 0, width: base, height: h)
            }
            CATransaction.commit()
            showingLive = true
        }

        func update(_ spec: WaveformBars) {
            self.spec = spec
            defer { reconcileLive() }
            if showingLive && spec.playing && !spec.reduced {
                // Live levels own the heights; only colour and geometry follow the spec here.
                CATransaction.begin(); CATransaction.setDisableActions(true)
                for (i, bar) in bars.enumerated() {
                    bar.cornerRadius = spec.width / 2
                    bar.backgroundColor = spec.color.cgColor
                    bar.position = CGPoint(x: spec.width / 2 + CGFloat(i) * (spec.width + spec.spacing), y: spec.height / 2)
                }
                CATransaction.commit()
                return
            }
            let size = CGSize(width: spec.width, height: spec.height)
            let animate = spec.playing && !spec.reduced
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, bar) in bars.enumerated() {
                let base = spec.width
                let visibleHeight = bar.presentation()?.bounds.height ?? bar.bounds.height
                let h = spec.playing ? max(base, Self.resting[i] * spec.height) : base
                bar.bounds = CGRect(x: 0, y: 0, width: base, height: h)
                bar.cornerRadius = base / 2
                bar.backgroundColor = spec.color.cgColor
                bar.position = CGPoint(x: base / 2 + CGFloat(i) * (base + spec.spacing), y: spec.height / 2)
                if animate && animatedSize != size {
                    let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
                    let span = max(0, Self.peaks[i] * spec.height - base)
                    animation.values = Self.levels[i].map { base + span * $0 }
                    animation.duration = 2 * .pi
                    let now = CACurrentMediaTime()
                    animation.beginTime = bar.convertTime(now, from: nil)
                    animation.timeOffset = now.truncatingRemainder(dividingBy: animation.duration)
                    animation.repeatCount = .infinity
                    bar.removeAnimation(forKey: "settling")
                    bar.add(animation, forKey: "playing")
                } else if spec.reduced {
                    bar.removeAllAnimations()
                } else if !animate && animatedSize != nil {
                    bar.removeAnimation(forKey: "playing")
                    let settling = CABasicAnimation(keyPath: "bounds.size.height")
                    settling.fromValue = visibleHeight
                    settling.toValue = h
                    settling.duration = 0.32
                    settling.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    bar.add(settling, forKey: "settling")
                }
            }
            CATransaction.commit()
            animatedSize = animate ? size : nil
        }
    }
}
