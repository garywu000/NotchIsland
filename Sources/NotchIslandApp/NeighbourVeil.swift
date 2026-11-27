import AppKit
import SwiftUI

/// Blurs whatever is *behind* the panel (the real menu bar icons and app menus beside the notch).
/// Like the iPhone's status bar items blurring away as the island grows into their space.
struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.material = .hudWindow
        v.state = .active
        v.isEmphasized = false
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Two blur strips over the menu bar, one on each side of the island, strongest at the island's edge
/// and fading outward. `intensity` 0…1 is animated with the island's own spring.
struct NeighbourVeil: View {
    let islandFrameInPanel: CGRect   // island body in panel coordinates (top-left origin)
    let menuBarHeight: CGFloat
    let panelWidth: CGFloat
    let intensity: CGFloat
    var reach: CGFloat = 130           // how far beyond the island the blur reaches

    var body: some View {
        let left = max(0, islandFrameInPanel.minX)
        let right = max(0, panelWidth - islandFrameInPanel.maxX)
        HStack(spacing: 0) {
            strip(width: left, islandOnTrailingSide: true)
            Color.clear.frame(width: islandFrameInPanel.width)
            strip(width: right, islandOnTrailingSide: false)
        }
        .frame(width: panelWidth, height: menuBarHeight + 6, alignment: .leading)
        // Feather the bottom edge so the blur dissolves into the menu bar instead of ending in a hard line.
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7),
                                     .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .opacity(intensity * 0.92)
        .allowsHitTesting(false)
    }

    /// Opaque next to the island, clear `reach` points away from it.
    private func strip(width: CGFloat, islandOnTrailingSide: Bool) -> some View {
        let r = width > 0 ? min(1, reach / width) : 1          // fraction of the strip the blur covers
        let stops: [Gradient.Stop] = islandOnTrailingSide
            ? [.init(color: .clear, location: 1 - r), .init(color: .black, location: 1 - r * 0.45), .init(color: .black, location: 1)]
            : [.init(color: .black, location: 0), .init(color: .black, location: r * 0.45), .init(color: .clear, location: r)]
        return BehindWindowBlur()
            .frame(width: width)
            .mask(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
    }
}
