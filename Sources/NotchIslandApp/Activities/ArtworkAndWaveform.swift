import AppKit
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
        let image = NSImage(data: data)
        lastCover = (data, image)
        return image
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
        WaveformBars(playing: isPlaying, reduced: reduceMotion, color: NSColor(tint),
                     width: barWidth, spacing: spacing, height: maxHeight)
            .frame(width: 4 * barWidth + 3 * spacing, height: maxHeight)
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

    final class Bars: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        private var animatedSize: CGSize?
        private static let peaks = [0.78, 1, 0.92, 0.72]
        private static let resting = [0.45, 0.92, 0.60, 0.78]
        private static let levels: [[Double]] = (0..<4).map { index in
            // Integral harmonics give the loop the same value and slope at both ends.
            let phase = [0.2, 2.3, 4.1, 5.6][index]
            return (0...180).map { sample in
                let t = Double(sample) * 2 * .pi / 180
                let a = 0.55 * sin(t * Double(5 + index) + phase)
                let b = 0.30 * sin(t * Double(8 + index) + phase * 1.7)
                let c = 0.15 * sin(t * Double(12 + index) + phase * 0.6)
                return (min(1, max(-1, (a + b + c) * 1.45)) + 1) / 2
            }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            bars.forEach { layer?.addSublayer($0) }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(_ spec: WaveformBars) {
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
