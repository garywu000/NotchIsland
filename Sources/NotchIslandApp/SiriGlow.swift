import IslandCore
import SwiftUI

// While Siri listens, the island's edge turns to liquid glass, in the family of Siri's orb:
// - arrival: a silver rim draws itself out from the bottom centre to both top corners on a spring (and pulls
//   back to the centre when Siri stops);
// - flow: two glass highlights pour down the two sides along the outline, split slightly like light through a
//   prism (ice leading, amber trailing), meet and bloom at the bottom centre, then flow back up. One slow clock,
//   mirrored, so both sides always match.
// It stays within about 10 pt of the notch, so Siri's own orb (about 40 pt below) is never covered. Outlines are
// open paths (or a loop from the top centre on a floating pill), so fraction 0.5 is always the bottom centre.

enum SiriGlowStyle {
    static let ice = Color(red: 0.66, green: 0.85, blue: 1.00)
    static let pearl = Color(red: 1.00, green: 0.98, blue: 0.94)
    static let amber = Color(red: 1.00, green: 0.66, blue: 0.32)

    static let cycle: TimeInterval = 4.4        // down to the centre and back up
    static let length: Double = 0.1            // each highlight, as a fraction of the outline
    static let prism: Double = 0.022            // how far the colours split apart
    static let arrive = Animation.spring(response: 0.65, dampingFraction: 0.82)
    static let leave = Animation.spring(response: 0.5, dampingFraction: 1)

    /// Where the left highlight is along the outline (0 = top-left tip, 0.5 = bottom centre); the right one
    /// mirrors it. Cosine-eased: it never jumps, and slows as it meets its twin.
    static func position(elapsed: TimeInterval, still: Bool) -> Double {
        let flow = still ? 0.45 : (1 - cos(2 * .pi * elapsed / cycle)) / 2
        return 0.05 + 0.42 * flow
    }

    /// 0…1: how close the twins are to meeting (drives the bloom at the bottom centre).
    static func bloom(position: Double) -> Double {
        let x = max(0, min(1, (position - 0.38) / 0.09))
        return x * x * (3 - 2 * x)
    }

    /// Silver glass edge: brighter along the bottom (where the light catches it), quieter up the sides.
    static let silver = LinearGradient(colors: [.white.opacity(0.55), .white], startPoint: .top, endPoint: .bottom)
}

/// One layer of the glow. `.halo` goes behind the black shell (only its outer half shows);
/// `.rim` goes on top, along the edge.
struct SiriGlowLayer<S: Shape>: View {
    enum Part { case halo, rim }
    let part: Part
    let shape: S
    let active: Bool
    var muted = false
    /// The island is open or showing a pop-up: off at once, without the fade, so the ring never rides
    /// along as the shell springs to a larger size (Codex review r1 #6).
    var hidden = false
    /// Hanging from the screen's top edge (the notch). A floating pill on another display glows all round.
    var edgeAnchored = true
    let reduceMotion: Bool
    var appearance: SiriWakeAppearance = .siriAI
    /// Debug renders: freeze the flow this long after it started (and show the rim fully drawn).
    var frozenTime: TimeInterval? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Each appearance starts its flow from the top tips (not wherever the wall clock happens to be).
    @State private var startedAt = Date()
    /// 0…1: how much of the rim has drawn out from the bottom centre.
    @State private var reveal: Double = 0

    private var still: Bool { reduceMotion || muted }

    var body: some View {
        let drawn = frozenTime != nil ? 1 : reveal
        Group {
            if appearance == .siriAI { glassGlow(drawn) }
            else { quietGlow(drawn) }
        }
        .opacity(active ? (muted ? 0.35 : 1) : 0)
        .animation(active ? .easeOut(duration: 0.25) : .easeInOut(duration: 0.45), value: active)
        .opacity(hidden ? 0 : 1)
        .animation(hidden ? nil : .easeOut(duration: 0.3).delay(0.35), value: hidden)
        .onAppear { if active { arrive() } }
        .onChange(of: active) { _, now in
            if now { arrive() }
            else { withAnimation(reduceMotion ? nil : leaveMotion) { reveal = 0 } }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glassGlow(_ drawn: Double) -> some View {
        TimelineView(.animation(paused: !active || hidden || still || frozenTime != nil)) { context in
            let elapsed = frozenTime ?? context.date.timeIntervalSince(startedAt)
            let p = SiriGlowStyle.position(elapsed: elapsed, still: still)
            let bloom = still ? 0 : SiriGlowStyle.bloom(position: p)
            switch part {
            case .halo:
                if !reduceTransparency {   // Reduce Transparency: the crisp rim alone
                    ZStack {
                        // Soft shadow (reads on light pages) and glass light (reads on dark ones), centred on the edge.
                        revealed(drawn).stroke(.black.opacity(0.26), style: round(8)).blur(radius: 6)
                        revealed(drawn).stroke(.white.opacity(0.55), style: round(6)).blur(radius: 6)
                        highlights(at: p, width: 12, colours: true).blur(radius: 7).opacity(drawn)
                        highlights(at: p, width: 6, colours: false).blur(radius: 3).opacity(drawn)
                        // Where the twins meet, the light pools for a moment.
                        shape.trim(from: 0.5 - 0.06, to: 0.5 + 0.06)
                            .stroke(SiriGlowStyle.pearl, style: round(16)).blur(radius: 9)
                            .opacity(bloom * drawn)
                    }
                }
            case .rim:
                ZStack {
                    // A graphite hairline under the silver, so the glass edge reads on a white page too.
                    revealed(drawn).stroke(Color(white: 0.45).opacity(0.5), style: round(3))
                    revealed(drawn).stroke(SiriGlowStyle.silver, style: round(2))
                    highlights(at: p, width: 3.2, colours: true).opacity(drawn)
                }
            }
        }
    }

    @ViewBuilder
    private func quietGlow(_ drawn: Double) -> some View {
        let intelligence = appearance == .appleIntelligence
        // Match the two sides by using a vertical gradient. The alternate styles draw once per wake.
        let light = intelligence
            ? [Color(red: 0.52, green: 0.69, blue: 1), Color(red: 0.75, green: 0.52, blue: 1)]
            : [Color(white: 0.65), Color(white: 0.92)]
        let ink = LinearGradient(colors: light, startPoint: .top, endPoint: .bottom)
        if part == .rim {
            revealed(drawn).stroke(ink, style: round(intelligence ? 2 : 1.25))
        } else if intelligence && !reduceTransparency {
            revealed(drawn).stroke(ink.opacity(0.44), style: round(5))
                .blur(radius: 4)
        }
    }

    private var leaveMotion: Animation {
        appearance == .siriAI ? SiriGlowStyle.leave : .easeInOut(duration: 0.30)
    }

    private func arrive() {
        startedAt = Date()
        let motion = appearance == .siriAI ? SiriGlowStyle.arrive : .easeOut(duration: 0.36)
        withAnimation(reduceMotion ? nil : motion) { reveal = 1 }
    }

    private func round(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }

    /// The outline drawn out symmetrically from the bottom centre.
    private func revealed(_ amount: Double) -> some Shape {
        shape.trim(from: 0.5 - amount / 2, to: 0.5 + amount / 2)
    }

    /// The twin highlights at `p` and `1 - p`: soft streaks of light that taper at both ends (stacked trims of
    /// growing length, so the middle is brightest), with a faint prism fringe when `colours` is on: ice ahead
    /// (towards the centre), amber behind.
    @ViewBuilder
    private func highlights(at p: Double, width: CGFloat, colours: Bool) -> some View {
        let h = SiriGlowStyle.length / 2, d = SiriGlowStyle.prism
        ZStack {
            ForEach([false, true], id: \.self) { mirrored in
                let centre = mirrored ? 1 - p : p
                let ahead = mirrored ? -d : d           // the centre lies ahead of both twins
                if colours {
                    segment(centre + ahead, h * 0.9).stroke(SiriGlowStyle.ice.opacity(0.85), style: round(width))
                        .blur(radius: 1.2)
                    segment(centre - ahead, h * 0.9).stroke(SiriGlowStyle.amber.opacity(0.9), style: round(width))
                        .blur(radius: 1.2)
                }
                ForEach(1...5, id: \.self) { i in
                    segment(centre, h * Double(i) / 5).stroke(SiriGlowStyle.pearl.opacity(0.45), style: round(width))
                }
            }
        }
        .blur(radius: colours ? 0.6 : 0)
    }

    private func segment(_ centre: Double, _ half: Double) -> some Shape {
        shape.trim(from: max(0, centre - half), to: min(1, centre + half))
    }
}
