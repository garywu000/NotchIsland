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
    private var level: CGFloat { CGFloat(batteryPercent ?? 100) / 100 }
    private var ringColor: Color {
        guard let p = batteryPercent else { return .green }
        return p <= 10 ? .red : p <= 20 ? .orange : .green
    }
    private var validSymbol: String {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil ? symbol : "headphones"
    }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: validSymbol)
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(.white)
                // Swings in from slightly below and turned, like the iPhone's AirPods render settling.
                .scaleEffect(arrived ? 1 : 0.55)
                .rotationEffect(.degrees(arrived ? 0 : -28))
                .offset(y: arrived ? 0 : 5)
                .opacity(arrived ? 1 : 0)
                .frame(width: wing)
            Color.clear.frame(width: notchWidth)
            ZStack {
                Circle().stroke(ringColor.opacity(0.25), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: fill)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if batteryPercent == nil {   // unknown level: a check instead of a fake reading
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(ringColor)
                        .opacity(fill > 0.5 ? 1 : 0)
                }
            }
            .frame(width: 21, height: 21)
            .frame(width: wing)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(batteryPercent.map { "\(name) connected, battery \($0) percent" } ?? "\(name) connected")
        .onAppear {
            if reduceMotion { arrived = true; fill = level; return }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.62).delay(0.08)) { arrived = true }
            withAnimation(.easeOut(duration: 0.85).delay(0.22)) { fill = level }
        }
    }
}
