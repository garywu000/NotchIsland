import SwiftUI

/// The island's outline: flush with the top of the screen, concave "ears" where it meets the
/// top bezel, and continuous rounded corners at the bottom.
///
/// The shape fills its whole rect; the ears take `earRadius` on each side of the body, so the
/// body (the part that matches the notch) is `rect.width - 2 * earRadius` wide.
struct IslandSilhouette: Shape {
    var bottomRadius: CGFloat
    var earRadius: CGFloat
    /// Never draw the body smaller than the hardware notch: a spring undershooting below it would be
    /// hidden behind the bezel and then "twitch" back out (Gemini visual QA #2).
    var minBodyWidth: CGFloat = 0
    var minHeight: CGFloat = 0
    var isFloating = false
    /// The drawing disappears once the animated footprint fits behind the hardware.
    /// Hit testing leaves this unset so the physical notch can still open the island.
    var hardwareTolerance: CGFloat?

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, earRadius) }
        set { bottomRadius = newValue.first; earRadius = newValue.second }
    }

    func path(in proposed: CGRect) -> Path {
        if isFloating {
            return RoundedRectangle(cornerRadius: bottomRadius, style: .continuous).path(in: proposed)
        }
        let ear0 = max(0, earRadius)
        if let tolerance = hardwareTolerance,
           ear0 <= tolerance,
           proposed.width <= minBodyWidth + tolerance,
           proposed.height <= minHeight + tolerance {
            return Path()
        }
        let bodyW = max(proposed.width - 2 * ear0, minBodyWidth)
        let rect = CGRect(x: proposed.midX - bodyW / 2 - ear0, y: proposed.minY,
                          width: bodyW + 2 * ear0, height: max(proposed.height, minHeight))
        let ear = max(0, min(earRadius, rect.width / 4, rect.height / 2))
        let bodyMinX = rect.minX + ear, bodyMaxX = rect.maxX - ear
        let r = max(0, min(bottomRadius, (bodyMaxX - bodyMinX) / 2, rect.height - ear))
        let k: CGFloat = 0.55   // control-point factor; a softer, more continuous corner than a circle arc
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Left ear: concave fillet from the top edge down into the body's side.
        p.addQuadCurve(to: CGPoint(x: bodyMinX, y: rect.minY + ear), control: CGPoint(x: bodyMinX, y: rect.minY))
        p.addLine(to: CGPoint(x: bodyMinX, y: rect.maxY - r))
        p.addCurve(to: CGPoint(x: bodyMinX + r, y: rect.maxY),
                   control1: CGPoint(x: bodyMinX, y: rect.maxY - r * (1 - k)),
                   control2: CGPoint(x: bodyMinX + r * (1 - k), y: rect.maxY))
        p.addLine(to: CGPoint(x: bodyMaxX - r, y: rect.maxY))
        p.addCurve(to: CGPoint(x: bodyMaxX, y: rect.maxY - r),
                   control1: CGPoint(x: bodyMaxX - r * (1 - k), y: rect.maxY),
                   control2: CGPoint(x: bodyMaxX, y: rect.maxY - r * (1 - k)))
        p.addLine(to: CGPoint(x: bodyMaxX, y: rect.minY + ear))
        // Right ear.
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: bodyMaxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
