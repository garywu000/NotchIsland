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

/// Reused alpha textures keep the gradients off the main thread's drawing path
/// while SwiftUI moves and scales the masks.
enum MaskTexture {
    static func make(width: Int, height: Int, opacity: (Double, Double) -> Double) -> CGImage {
        var bytes = Data(count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let pixels = buffer.bindMemory(to: UInt8.self)
            for row in 0..<height {
                for column in 0..<width {
                    let x = Double(column) / Double(width - 1)
                    let y = Double(row) / Double(height - 1)
                    let alpha = max(0, min(1, opacity(x, y)))
                    pixels[(row * width + column) * 4 + 3] = UInt8((alpha * 255).rounded())
                }
            }
        }
        let provider = CGDataProvider(data: bytes as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}

/// Two blur strips over the menu bar, one on each side of the island, strongest at the island's edge
/// and fading outward. `intensity` 0…1 is animated with the island's own spring.
struct NeighbourVeil: View {
    let islandFrameInPanel: CGRect   // island body in panel coordinates (top-left origin)
    let menuBarHeight: CGFloat
    let panelWidth: CGFloat
    var reach: CGFloat               // how far beyond the island the blur reaches (animated: sweeps outward)
    var intensity: CGFloat

    var body: some View {
        let left = max(0, islandFrameInPanel.minX)
        let right = max(0, panelWidth - islandFrameInPanel.maxX)
        HStack(spacing: 0) {
            strip(width: left, islandOnTrailingSide: true)
            Color.clear.frame(width: islandFrameInPanel.width)
            strip(width: right, islandOnTrailingSide: false)
        }
        .frame(width: panelWidth, height: menuBarHeight, alignment: .leading)
        .opacity(intensity)
        .allowsHitTesting(false)
    }

    private static let fade = MaskTexture.make(width: 128, height: 48) { x, y in
        min(1, (1 - x) / 0.55) * min(1, (1 - y) / 0.45)
    }

    /// Opaque next to the island, clear `reach` points away from it.
    private func strip(width: CGFloat, islandOnTrailingSide: Bool) -> some View {
        let edge: Alignment = islandOnTrailingSide ? .trailing : .leading
        return BehindWindowBlur()
            .frame(width: 120, height: menuBarHeight)
            .mask(alignment: edge) {
                Image(decorative: Self.fade, scale: 1)
                    .resizable()
                    .scaleEffect(x: islandOnTrailingSide ? -1 : 1)
                    .frame(width: max(0, min(width, reach)))
            }
            .frame(width: width, alignment: edge)
            .clipped()
    }
}
