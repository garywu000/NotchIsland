import IslandCore
import SwiftUI

/// Keeps the music and device content mounted in their respective wings during the connection animation.
struct ConnectionMorphView: View {
    struct Device: Equatable { var name: String; var symbol: String; var battery: Int? }

    let info: NowPlayingInfo
    let device: Device?          // nil = Now Playing compact
    let compactLeading: CGFloat
    let compactTrailing: CGFloat
    let bluetoothWing: CGFloat
    let notchWidth: CGFloat
    /// Microphone / camera / screen-recording dots beside the waveform, like the iPhone's orange dot.
    var privacy: PrivacyUsage = .init()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fill: CGFloat = 0
    @State private var lastDevice: Device?

    private var connecting: Bool { device != nil }
    private var showsDots: Bool { !privacy.isEmpty }
    /// Crowded menu bar (wings under 28 pt): cover (16 pt) and waveform (14.5 pt) shrink so each keeps
    /// a ~2.5 pt margin inside its wing, mirroring each other (user request: symmetric, not cramped).
    private var tight: Bool { min(compactLeading, compactTrailing) < 28 }
    private var displayedDevice: Device? { device ?? lastDevice }
    @Environment(\.islandAccent) private var accent
    private var tint: Color { accent.media(for: info.artworkTint) }
    private var deviceScale: CGFloat { min(1, bluetoothWing / 24) }

    private func incoming(_ isIncoming: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.18) }
        return .easeOut(duration: isIncoming ? 0.28 : 0.19)
    }

    var body: some View {
        HStack(spacing: 0) {
            // Leading wing: cover ⇄ AirPods
            ZStack {
                ArtworkView(artwork: info.artwork, bundleID: info.bundleID,
                            size: tight ? max(12, min(17, compactLeading - 5)) : 20, cornerRadius: tight ? 4 : 5)
                    .morph(visible: !connecting, reduceMotion: reduceMotion)
                    .animation(incoming(!connecting), value: connecting)
                AirPodsGlyph(symbol: displayedDevice?.symbol ?? "headphones", arrived: connecting)
                    .scaleEffect(deviceScale)
                    .animation(incoming(connecting), value: connecting)
            }
            .frame(width: connecting ? bluetoothWing : compactLeading)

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
                BatteryRing(percent: displayedDevice?.battery,
                            fill: reduceMotion ? BatteryRing.level(displayedDevice?.battery) : fill)
                    .scaleEffect(deviceScale)
                    .morph(visible: connecting, reduceMotion: reduceMotion)
                    .animation(incoming(connecting), value: connecting)
            }
            .frame(width: connecting ? bluetoothWing : compactTrailing)
        }
        .frame(maxHeight: .infinity)
        .onChange(of: device, initial: true) { old, new in
            guard let new else { return }
            let entering = old == nil || lastDevice == nil
            lastDevice = new
            updateFill(BatteryRing.level(new.battery), entering: entering)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device.map { d in d.battery.map { "\(d.name) connected, battery \($0) percent" } ?? "\(d.name) connected" }
                            ?? "Now playing \(info.title)")
    }

    private func updateFill(_ level: CGFloat, entering: Bool) {
        if reduceMotion { fill = level; return }
        if entering {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { fill = 0 }
        }
        let animation: Animation = entering ? .easeOut(duration: 0.48).delay(0.10) : .easeOut(duration: 0.24)
        withAnimation(animation) { fill = level }
    }
}

private extension View {
    /// Appear/disappear in place: scale + blur + opacity (blur off under Reduce Motion).
    func morph(visible: Bool, reduceMotion: Bool) -> some View {
        self
            .scaleEffect(visible || reduceMotion ? 1 : 0.9)
            .blur(radius: visible || reduceMotion ? 0 : 1)
            .opacity(visible ? 1 : 0)
    }
}
