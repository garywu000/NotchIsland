import AppKit
import SwiftUI

/// Blurs whatever is *behind* the panel (the real menu bar icons and app menus beside the notch).
/// Like the iPhone's status bar items blurring away as the island grows into their space.
struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        // Tight defocus (like the iPhone's status bar icons), not fog. No fallback material: a tinted
        // system material looks worse than no blur, so without the private layer there is simply no veil.
        PureBackdropBlurView(radius: 7) ?? NSView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// An untinted blur of what's behind the window: the window server's backdrop layer with only a
/// gaussian blur (what system materials are built on, minus their tint and vibrancy).
/// PRIVATE API (CABackdropLayer, CAFilter): returns nil if either class is unavailable.
final class PureBackdropBlurView: NSView {
    init?(radius: CGFloat) {
        // Check every private class, selector and property before touching it, so an OS change disables
        // the veil instead of raising an Objective-C exception (Codex review M1 #6).
        guard let backdropClass = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              backdropClass.instancesRespond(to: NSSelectorFromString("setWindowServerAware:")),
              let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
              (filterClass as AnyObject).responds(to: NSSelectorFromString("filterWithType:")),
              let blur = filterClass.perform(NSSelectorFromString("filterWithType:"), with: "gaussianBlur")?
                .takeUnretainedValue() as? NSObject,
              blur.responds(to: NSSelectorFromString("inputKeys")),
              let inputs = blur.value(forKey: "inputKeys") as? [String], inputs.contains("inputRadius")
        else { return nil }
        super.init(frame: .zero)
        wantsLayer = true
        let backdrop = backdropClass.init()
        backdrop.setValue(true, forKey: "windowServerAware")   // sample other windows, not just our own
        blur.setValue(radius, forKey: "inputRadius")
        if inputs.contains("inputNormalizeEdges") { blur.setValue(true, forKey: "inputNormalizeEdges") }
        backdrop.filters = [blur]
        backdrop.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(backdrop)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        layer?.sublayers?.first?.frame = bounds
    }
}

/// Two blur strips over the menu bar, one on each side of the island, strongest at the island's edge
/// and fading outward. `intensity` 0…1 is animated with the island's own spring.
struct NeighbourVeil: View, Animatable {
    let islandFrameInPanel: CGRect   // island body in panel coordinates (top-left origin)
    let menuBarHeight: CGFloat
    let panelWidth: CGFloat
    var reach: CGFloat               // how far beyond the island the blur reaches (animated: sweeps outward)
    var intensity: CGFloat

    /// Reach and intensity interpolate together, so the blur eases away on collapse instead of snapping off.
    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(reach, intensity) }
        set { reach = newValue.first; intensity = newValue.second }
    }

    var body: some View {
        let left = max(0, islandFrameInPanel.minX)
        let right = max(0, panelWidth - islandFrameInPanel.maxX)
        HStack(spacing: 0) {
            strip(width: left, islandOnTrailingSide: true)
            Color.clear.frame(width: islandFrameInPanel.width)
            strip(width: right, islandOnTrailingSide: false)
        }
        .frame(width: panelWidth, height: menuBarHeight, alignment: .leading)
        // Feather the bottom edge inside the menu bar so the blur never spills below it.
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.55),
                                     .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .opacity(intensity)
        .allowsHitTesting(false)
    }

    /// Opaque next to the island, clear `reach` points away from it.
    private func strip(width: CGFloat, islandOnTrailingSide: Bool) -> some View {
        let r = width > 0 ? max(0.001, min(1, reach / width)) : 1   // fraction of the strip the blur covers
        let stops: [Gradient.Stop] = islandOnTrailingSide
            ? [.init(color: .clear, location: 1 - r), .init(color: .black, location: 1 - r * 0.45), .init(color: .black, location: 1)]
            : [.init(color: .black, location: 0), .init(color: .black, location: r * 0.45), .init(color: .clear, location: r)]
        return BehindWindowBlur()
            .frame(width: width)
            .mask(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
    }
}
