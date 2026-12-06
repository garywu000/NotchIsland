import AppKit
import IslandCore
import SwiftUI

/// AirPods connecting while something plays (user request: "make the transition smooth").
///
/// One view draws both states — Now Playing compact (cover │ waveform) and the AirPods bloom
/// (AirPods │ battery ring) — so nothing is torn down mid-transition. Each wing's width comes from the
/// same state change that moves the island's edges, inside the same spring, so the content glides
/// outward/inward *with* the shape. On each side one glyph blurs and shrinks away while the other
/// blurs and grows in at the same spot: a morph, not a cross-fade of two separate layers.
struct ConnectionMorphView: View {
    struct Device: Equatable { var name: String; var symbol: String; var battery: Int? }

    let info: NowPlayingInfo
    let device: Device?          // nil = Now Playing compact
    let compactWing: CGFloat     // Now Playing wing width on this menu bar
    let notchWidth: CGFloat
    /// Microphone / camera / screen-recording dots beside the waveform, like the iPhone's orange dot.
    var privacy: PrivacyUsage = .init()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fill: CGFloat = 0

    private var connecting: Bool { device != nil }
    private var showsDots: Bool { !privacy.isEmpty }
    /// Crowded menu bar (wings under 28 pt): cover (16 pt) and waveform (14.5 pt) shrink so each keeps
    /// a ~2.5 pt margin inside its wing, mirroring each other (user request: symmetric, not cramped).
    private var tight: Bool { compactWing < 28 }
    private var wing: CGFloat { connecting ? 60 : compactWing }
    private var tint: Color { info.artworkTint?.vibrantTint ?? .white.opacity(0.85) }
    private var level: CGFloat { CGFloat(min(100, max(0, device?.battery ?? 0))) / 100 }
    private var ringColor: Color {
        guard let p = device?.battery else { return .gray }
        return p <= 10 ? .red : p <= 20 ? .orange : .green
    }

    // The two glyphs OVERLAP: the incoming one starts at once and the outgoing one lingers a little, so at
    // the midpoint both are half-dissolved in the same spot — one thing turning into another, with no empty
    // frame between them (the first recording showed ~100 ms of bare black with a gap).
    private func incoming(_ isIncoming: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.18) }
        return isIncoming ? .spring(response: 0.36, dampingFraction: 0.84) : .easeOut(duration: 0.24)
    }

    var body: some View {
        HStack(spacing: 0) {
            // Leading wing: cover ⇄ AirPods
            ZStack {
                ArtworkView(artwork: info.artwork, bundleID: info.bundleID,
                            size: tight ? max(12, min(17, compactWing - 5)) : 20, cornerRadius: tight ? 4 : 5)
                    .morph(visible: !connecting, reduceMotion: reduceMotion)
                    .animation(incoming(!connecting), value: connecting)
                Image(systemName: Self.validSymbol(device?.symbol))
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(.white)
                    .rotationEffect(.degrees(connecting || reduceMotion ? 0 : -24))
                    .morph(visible: connecting, reduceMotion: reduceMotion)
                    .animation(incoming(connecting), value: connecting)
            }
            .frame(width: wing)

            Color.clear.frame(width: notchWidth)   // the camera

            // Trailing wing: waveform ⇄ battery ring, with the privacy dots beside the waveform. The dots used to be
            // left out here, so a call with music playing showed no microphone dot at all.
            ZStack {
                HStack(spacing: 3) {
                    WaveformView(isPlaying: info.isPlaying && !connecting, tint: tint,
                                 barWidth: tight || showsDots ? 2.5 : 3, spacing: tight || showsDots ? 1.5 : 2,
                                 maxHeight: tight ? 13 : (showsDots ? 12 : 14))
                    if showsDots { PrivacyDotsView(usage: privacy).fixedSize() }
                }
                .morph(visible: !connecting, reduceMotion: reduceMotion)
                .animation(incoming(!connecting), value: connecting)
                ring
                    .morph(visible: connecting, reduceMotion: reduceMotion)
                    .animation(incoming(connecting), value: connecting)
            }
            .frame(width: wing)
        }
        .frame(maxHeight: .infinity)
        .onChange(of: connecting) { _, now in startFill(now) }
        .onChange(of: device?.battery) { _, _ in
            guard connecting else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { fill = level }
        }
        .onAppear { startFill(connecting) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device.map { d in d.battery.map { "\(d.name) connected, battery \($0) percent" } ?? "\(d.name) connected" }
                            ?? "Now playing \(info.title)")
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(ringColor.opacity(0.25), lineWidth: 3)
            Circle()
                .trim(from: 0, to: fill)
                .stroke(ringColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let battery = device?.battery {
                Text("\(min(100, max(0, battery)))")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .frame(width: 21, height: 21)
    }

    /// The ring starts empty and fills once the island has (nearly) settled, like the iPhone.
    private func startFill(_ isConnecting: Bool) {
        guard isConnecting else { return }
        if reduceMotion { fill = level; return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { fill = 0 }
        withAnimation(.easeOut(duration: 0.75).delay(0.16)) { fill = level }
    }

    static func validSymbol(_ name: String?) -> String {
        guard let name, NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil else { return "headphones" }
        return name
    }
}

private extension View {
    /// Appear/disappear in place: scale + blur + opacity (blur off under Reduce Motion).
    func morph(visible: Bool, reduceMotion: Bool) -> some View {
        self
            .scaleEffect(visible || reduceMotion ? 1 : 0.78)
            .blur(radius: visible || reduceMotion ? 0 : 4)
            .opacity(visible ? 1 : 0)
    }
}
