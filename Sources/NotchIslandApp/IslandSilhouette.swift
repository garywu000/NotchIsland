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
    /// For the Siri glow: true circular top flares (as the hardware notch has), and no stroke along the screen's
    /// top edge (the path stays open, a U from ear tip to ear tip).
    var hardwareEdge = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, earRadius) }
        set { bottomRadius = newValue.first; earRadius = newValue.second }
    }

    func path(in proposed: CGRect) -> Path {
        if isFloating {
            guard hardwareEdge else {
                return RoundedRectangle(cornerRadius: bottomRadius, style: .continuous).path(in: proposed)
            }
            // For the glow: one loop starting and ending at the top centre, mirrored about the bottom centre.
            let r = min(bottomRadius, proposed.height / 2, proposed.width / 2)
            var p = Path()
            p.move(to: CGPoint(x: proposed.midX, y: proposed.minY))
            p.addLine(to: CGPoint(x: proposed.minX + r, y: proposed.minY))
            p.addArc(tangent1End: CGPoint(x: proposed.minX, y: proposed.minY), tangent2End: CGPoint(x: proposed.minX, y: proposed.maxY), radius: r)
            p.addArc(tangent1End: CGPoint(x: proposed.minX, y: proposed.maxY), tangent2End: CGPoint(x: proposed.maxX, y: proposed.maxY), radius: r)
            p.addArc(tangent1End: CGPoint(x: proposed.maxX, y: proposed.maxY), tangent2End: CGPoint(x: proposed.maxX, y: proposed.minY), radius: r)
            p.addArc(tangent1End: CGPoint(x: proposed.maxX, y: proposed.minY), tangent2End: CGPoint(x: proposed.minX, y: proposed.minY), radius: r)
            p.closeSubpath()
            return p
        }
        let ear0 = max(0, earRadius)
        if let tolerance = hardwareTolerance,
           ear0 <= tolerance,
           proposed.width <= minBodyWidth + tolerance,
           proposed.height <= minHeight + tolerance {
            return Path()
        }
        let bodyW = max(proposed.width - 2 * ear0, minBodyWidth)
        let height = max(proposed.height, minHeight)
        // Clamp the ear before positioning, so a clamped ear can't widen the body (Codex cross-check).
        let ear = max(0, min(ear0, (bodyW + 2 * ear0) / 4, height / 2))
        let rect = CGRect(x: proposed.midX - bodyW / 2 - ear, y: proposed.minY,
                          width: bodyW + 2 * ear, height: height)
        let bodyMinX = rect.minX + ear, bodyMaxX = rect.maxX - ear
        let r = max(0, min(bottomRadius, (bodyMaxX - bodyMinX) / 2, rect.height - ear))
        let k: CGFloat = 0.55   // control-point factor; a softer, more continuous corner than a circle arc
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Left ear: concave fillet from the top edge down into the body's side.
        if hardwareEdge {
            p.addArc(tangent1End: CGPoint(x: bodyMinX, y: rect.minY), tangent2End: CGPoint(x: bodyMinX, y: rect.minY + ear), radius: ear)
            p.addLine(to: CGPoint(x: bodyMinX, y: rect.minY + ear))
        } else {
            p.addQuadCurve(to: CGPoint(x: bodyMinX, y: rect.minY + ear), control: CGPoint(x: bodyMinX, y: rect.minY))
        }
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
        if hardwareEdge {
            p.addArc(tangent1End: CGPoint(x: bodyMaxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: ear)
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            return p   // open: nothing drawn along the screen's top edge
        }
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: bodyMaxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// The hardware notch as an open U with continuous ("squircle") bottom corners, for the Siri glow on the bare
/// notch (the variant that matched the hardware by eye). It starts at the top-left tip and ends at the top-right
/// one, so a trim fraction of 0.5 is always the bottom centre and the two halves mirror each other.
struct ContinuousNotchOutline: Shape {
    var size: CGSize          // the notch, already grown to the visible glass edge
    var bottomRadius: CGFloat

    func path(in proposed: CGRect) -> Path {
        let minX = proposed.midX - size.width / 2, maxX = proposed.midX + size.width / 2
        let top = proposed.minY, bottom = proposed.minY + size.height
        // A continuous corner starts bending ~1.53 r from the vertex and eases in (approximated with one cubic
        // whose handles sit near the vertex).
        let a = min(bottomRadius * 1.528, size.width / 2, size.height)
        let k: CGFloat = 0.64
        var p = Path()
        p.move(to: CGPoint(x: minX, y: top))
        p.addLine(to: CGPoint(x: minX, y: bottom - a))
        p.addCurve(to: CGPoint(x: minX + a, y: bottom),
                   control1: CGPoint(x: minX, y: bottom - a + k * a), control2: CGPoint(x: minX + a - k * a, y: bottom))
        p.addLine(to: CGPoint(x: maxX - a, y: bottom))
        p.addCurve(to: CGPoint(x: maxX, y: bottom - a),
                   control1: CGPoint(x: maxX - a + k * a, y: bottom), control2: CGPoint(x: maxX, y: bottom - a + k * a))
        p.addLine(to: CGPoint(x: maxX, y: top))
        return p
    }
}
