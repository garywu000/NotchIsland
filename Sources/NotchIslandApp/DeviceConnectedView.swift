import AppKit
import SwiftUI

/// iPhone-style "AirPods connected" bloom (user request): the island grows sideways; the device swings in
/// on the left wing and a green ring on the right wing fills to the battery level. Nothing sits under
/// the camera. Written by Claude (not part of Gemini's view set).
struct DeviceConnectedView: View {
    let name: String
    let symbol: String
    let batteryPercent: Int?
    let notchWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    @State private var fill: CGFloat = 0

    private var wing: CGFloat { 60 }
    private var level: CGFloat { CGFloat(min(100, max(0, batteryPercent ?? 0))) / 100 }
    private var ringColor: Color {
        guard let p = batteryPercent else { return .gray }
        return p <= 10 ? .red : p <= 20 ? .orange : .green
    }
    private var validSymbol: String {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil ? symbol : "headphones"
    }

    var body: some View {
        HStack(spacing: 0) {
            AirPodsGlyph(symbol: validSymbol, arrived: arrived)
                .frame(width: wing)
            Color.clear.frame(width: notchWidth)
            BatteryRing(percent: batteryPercent, fill: fill, color: ringColor, showsMark: arrived)
                .frame(width: wing)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(batteryPercent.map { "\(name) connected, battery \($0) percent" } ?? "\(name) connected")
        .onChange(of: batteryPercent) { _, _ in
            if reduceMotion { fill = level }
            else { withAnimation(.easeOut(duration: 0.4)) { fill = level } }
        }
        .onAppear {
            if reduceMotion { arrived = true; fill = level; return }
            // The device turns to face you with a little settle (as on iPhone), then the ring sweeps to the level.
            withAnimation(.spring(response: 0.55, dampingFraction: 0.74).delay(0.05)) { arrived = true }
            withAnimation(.timingCurve(0.3, 0, 0.2, 1, duration: 0.9).delay(0.28)) { fill = level }
        }
    }
}

/// The connected device as on iPhone: a bright, softly shaded render that turns in 3D to face you as it arrives.
struct AirPodsGlyph: View {
    let symbol: String
    let arrived: Bool
    var size: CGFloat = 23
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .regular))
            .symbolRenderingMode(.hierarchical)
            // White plastic under a studio light: bright on top, a touch of silver underneath, a faint bloom.
            .foregroundStyle(LinearGradient(colors: [.white, Color(white: 0.80)], startPoint: .top, endPoint: .bottom))
            .shadow(color: .white.opacity(0.22), radius: 2.5)
            .rotation3DEffect(.degrees(arrived || reduceMotion ? 0 : 72), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
            .rotationEffect(.degrees(arrived || reduceMotion ? 0 : -10))
            .scaleEffect(arrived ? 1 : (reduceMotion ? 0.95 : 0.6))
            .blur(radius: arrived || reduceMotion ? 0 : 3)
            .opacity(arrived ? 1 : 0)
    }
}

/// iPhone-style battery ring: a thick ring on a dark track, no number inside (VoiceOver reads the level).
struct BatteryRing: View {
    let percent: Int?
    let fill: CGFloat
    let color: Color
    var showsMark = true

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: 3.4)
            Circle()
                .trim(from: 0, to: fill)
                .stroke(color, style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.45), radius: 2)
            if percent == nil {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
                    .opacity(showsMark ? 1 : 0)
            }
        }
        .frame(width: 22, height: 22)
    }
}
