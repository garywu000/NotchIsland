import IslandCore
import IslandPlatform
import SwiftUI

// M8: a quiet four-column system glance at the bottom of the Now tab. Same grid as Quick Controls
// (equal columns, centred), small rings instead of buttons, values in SF monospaced digits.
// Sampling runs only while the strip is on screen.

struct SystemStatsStrip: View {
    @Environment(\.islandAccent) private var accent
    let service: SystemStatsService

    var body: some View {
        let s = service.snapshot
        HStack(spacing: 0) {
            StatColumn(fraction: s.cpu, tint: ringTint(s.cpu),
                       value: s.cpu.map(SystemStatsFormat.percent) ?? "–", label: "CPU")
            Spacer(minLength: 8)
            StatColumn(fraction: s.memoryUsed, tint: memoryTint(s.memoryPressure),
                       value: s.memoryUsed.map(SystemStatsFormat.percent) ?? "–", label: "Memory")
            Spacer(minLength: 8)
            StatColumn(symbol: "arrow.up.arrow.down", badge: true,
                       value: s.netDown.map { "\u{2193} " + SystemStatsFormat.rate($0) } ?? "–",
                       label: s.netUp.map { "\u{2191} " + SystemStatsFormat.rate($0) } ?? "Network")
            if let battery = s.battery {
                Spacer(minLength: 8)
                StatColumn(fraction: Double(battery) / 100, tint: batteryTint(battery, charging: s.isCharging == true),
                           symbol: s.isCharging == true ? "bolt.fill" : nil,
                           value: "\(battery)%", label: batteryLabel(s))
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
        .onAppear { service.addViewer() }
        .onDisappear { service.removeViewer() }   // the sampler stops after the last visible strip
        .accessibilityElement(children: .contain)
        .accessibilityLabel("System")
    }

    private func ringTint(_ v: Double?) -> Color {
        guard let v else { return accent.fill }
        return v >= 0.9 ? .orange : accent.fill
    }

    private func memoryTint(_ p: MemoryPressure?) -> Color {
        switch p {
        case .warning?: .yellow
        case .critical?: .red
        default: accent.fill
        }
    }

    private func batteryTint(_ percent: Int, charging: Bool) -> Color {
        charging ? .green : percent <= 20 ? .red : accent.fill
    }

    private func batteryLabel(_ s: SystemSnapshot) -> String {
        if let minutes = s.batteryMinutes {
            return SystemStatsFormat.duration(minutes: minutes) + (s.isCharging == true ? " to full" : "")
        }
        if s.isCharged == true { return "Charged" }
        if s.isCharging == true { return "Charging" }
        return "Battery"
    }
}

private struct StatColumn: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    var fraction: Double? = nil
    var tint: Color = .white
    var symbol: String? = nil
    var badge = false
    let value: String
    let label: String

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                if badge {
                    Circle().fill(.white.opacity(0.10))
                } else {
                    Circle().stroke(.white.opacity(0.16), lineWidth: 2)
                }
                if let fraction {
                    Circle()
                        .trim(from: 0, to: min(1, max(0, fraction)))
                        .stroke(tint.opacity(0.9), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: fraction)
                }
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: badge ? 10 : 9, weight: .bold))
                        .foregroundStyle(fraction == nil ? Color.white.opacity(0.8) : tint)
                }
            }
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: value)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(contrast == .increased ? 0.9 : 0.6))
            }
            .lineLimit(1)
            .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}
