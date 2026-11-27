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

    /// True when the view falls back to the source app's icon (used to suppress duplicate badges).
    var isAppIconFallback: Bool {
        Self.isAppIconFallback(artwork: artwork, bundleID: bundleID)
    }

    static func isAppIconFallback(artwork: Data?, bundleID: String?) -> Bool {
        if let artwork, NSImage(data: artwork) != nil {
            return false
        }
        return appIcon(for: bundleID) != nil
    }

    static func appIcon(for bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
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
            if let artwork, let image = NSImage(data: artwork) {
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
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying || reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: spacing) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(tint)
                        .frame(width: barWidth, height: barHeight(index: index, time: t))
                }
            }
            .frame(height: maxHeight)
            .opacity(isPlaying ? 1.0 : 0.50)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: isPlaying)
        }
        .accessibilityHidden(true)
    }

    private func barHeight(index: Int, time t: TimeInterval) -> CGFloat {
        let minBar = barWidth
        guard isPlaying else { return minBar }
        let envelope: [CGFloat] = [0.78, 1.0, 0.92, 0.72]
        if reduceMotion {
            let staticLevels: [CGFloat] = [0.45, 0.92, 0.60, 0.78]
            return max(minBar, maxHeight * staticLevels[index])
        }
        let freqs: [(Double, Double, Double)] = [
            (4.7, 7.9, 12.3),
            (6.1, 9.7, 14.9),
            (5.3, 8.9, 13.7),
            (6.7, 10.7, 15.1),
        ]
        let phases: [Double] = [0.2, 2.3, 4.1, 5.6]
        let (f1, f2, f3) = freqs[index]
        let p = phases[index]
        let raw = 0.55 * sin(t * f1 + p)
                + 0.30 * sin(t * f2 + p * 1.7)
                + 0.15 * sin(t * f3 + p * 0.6)
        let boosted = max(-1.0, min(1.0, raw * 1.45))
        let normalized = (boosted + 1.0) * 0.5
        let peak = max(minBar, maxHeight * envelope[index])
        return minBar + CGFloat(normalized) * (peak - minBar)
    }
}
