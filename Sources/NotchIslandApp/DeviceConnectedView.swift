import AppKit
import SwiftUI

/// The connected device and its charge sit on either side of the camera.
struct DeviceConnectedView: View {
    let name: String
    let symbol: String
    let batteryPercent: Int?
    let notchWidth: CGFloat
    let wingWidth: CGFloat
    var animates = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    @State private var fill: CGFloat = 0

    private var shouldAnimate: Bool { animates && !reduceMotion }
    private var level: CGFloat { BatteryRing.level(batteryPercent) }

    var body: some View {
        let settled = arrived || !shouldAnimate
        let scale = min(1, wingWidth / 24)
        HStack(spacing: 0) {
            AirPodsGlyph(symbol: symbol, arrived: settled)
                .scaleEffect(scale)
                .frame(width: wingWidth)
            Color.clear.frame(width: notchWidth)
            BatteryRing(percent: batteryPercent, fill: shouldAnimate ? fill : level, showsMark: settled)
                .scaleEffect(scale)
                .frame(width: wingWidth)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(batteryPercent.map { "\(name) connected, battery \($0) percent" } ?? "\(name) connected")
        .onChange(of: batteryPercent) { _, _ in
            withAnimation(shouldAnimate ? .easeOut(duration: 0.24) : nil) { fill = level }
        }
        .onAppear {
            guard shouldAnimate else { arrived = true; fill = level; return }
            withAnimation(.easeOut(duration: 0.28)) { arrived = true }
            withAnimation(.easeOut(duration: 0.48).delay(0.10)) { fill = level }
        }
    }
}

/// A device-specific silhouette with a soft highlight across the body.
struct AirPodsGlyph: View {
    let symbol: String
    let arrived: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let resolved = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil ? symbol : "headphones"
        Image(systemName: resolved)
            .font(.system(size: 16, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(
                LinearGradient(stops: [.init(color: .white, location: 0),
                                       .init(color: Color(white: 0.90), location: 0.52),
                                       .init(color: Color(white: 0.68), location: 1)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .rotation3DEffect(.degrees(arrived || reduceMotion ? 0 : 18), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
            .scaleEffect(arrived || reduceMotion ? 1 : 0.9)
            .offset(y: arrived || reduceMotion ? 0 : 1)
            .opacity(arrived ? 1 : 0)
    }
}

struct BatteryRing: View {
    let percent: Int?
    let fill: CGFloat
    var showsMark = true

    static func level(_ percent: Int?) -> CGFloat { CGFloat(min(100, max(0, percent ?? 0))) / 100 }

    private var tint: Color {
        guard let percent else { return .gray }
        if percent <= 10 { return Color(red: 1, green: 0.35, blue: 0.36) }
        if percent <= 20 { return Color(red: 1, green: 0.67, blue: 0.30) }
        return Color(red: 0.32, green: 0.89, blue: 0.64)
    }

    var body: some View {
        ZStack {
            Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1.8)
            Circle()
                .trim(from: 0, to: fill)
                .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(0.9)
            if percent == nil {
                Image(systemName: "checkmark")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .opacity(showsMark ? 1 : 0)
            }
        }
        .frame(width: 16, height: 16)
    }
}
