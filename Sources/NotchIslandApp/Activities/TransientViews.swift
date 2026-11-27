import AppKit
import IslandCore
import SwiftUI

struct TransientView: View {
    let event: TransientEvent

    init(event: TransientEvent) {
        self.event = event
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 32)
            TransientContentRow(event: event, compactBanner: false)
                .padding(.horizontal, 20)
                .frame(height: 32).frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(TransientAnnouncement.text(for: event))
    }
}

struct TransientBanner: View {
    let event: TransientEvent

    init(event: TransientEvent) {
        self.event = event
    }

    var body: some View {
        TransientContentRow(event: event, compactBanner: true)
            .padding(.horizontal, 14)
            .frame(height: 28).frame(maxWidth: .infinity)
            .background(Capsule().fill(.white.opacity(0.08)))
            .padding(.horizontal, 22)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(TransientAnnouncement.text(for: event))
    }
}

enum TransientAnnouncement {
    static func text(for event: TransientEvent) -> String {
        switch event {
        case let .volume(level, muted):
            if level < 0 { return "Volume unavailable" }
            if muted || level <= 0.001 { return "Muted" }
            let pct = Int((min(max(0, level), 1) * 100).rounded())
            return "Volume \(pct) percent"

        case let .brightness(level):
            let pct = Int((min(max(0, level), 1) * 100).rounded())
            return "Brightness \(pct) percent"

        case let .charging(isCharging, percent):
            let pct = min(max(0, percent), 100)
            return isCharging ? "Charging, \(pct) percent" : "On Battery, \(pct) percent"

        case let .lowBattery(percent):
            return "Low Battery, \(min(max(0, percent), 100)) percent"

        case let .bluetoothConnected(name, _, batteryPercent):
            let device = name.isEmpty ? "Bluetooth device" : name
            if let pct = batteryPercent {
                return "\(device) connected, \(min(max(0, pct), 100)) percent"
            }
            return "\(device) connected"

        case let .inputSource(name, shortName):
            let label = name.isEmpty ? shortName : name
            return label.isEmpty ? "Input source changed" : "Input source \(label)"

        case let .timerFinished(label):
            return label.isEmpty ? "Timer Done" : "Timer Done, \(label)"
        }
    }
}

private struct TransientContentRow: View {
    let event: TransientEvent
    let compactBanner: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var timerPulse = false

    private var iconSize: CGFloat { compactBanner ? 14 : 17 }
    private var titleSize: CGFloat { compactBanner ? 12 : 13 }

    var body: some View {
        Group {
            switch event {
            case let .volume(level, muted):
                volumeRow(level: level, muted: muted)
            case let .brightness(level):
                brightnessRow(level: level)
            case let .charging(isCharging, percent):
                chargingRow(isCharging: isCharging, percent: percent)
            case let .lowBattery(percent):
                lowBatteryRow(percent: percent)
            case let .bluetoothConnected(name, symbol, batteryPercent):
                bluetoothRow(name: name, symbol: symbol, batteryPercent: batteryPercent)
            case let .inputSource(name, shortName):
                inputSourceRow(name: name, shortName: shortName)
            case let .timerFinished(label):
                timerFinishedRow(label: label)
            }
        }
        .onAppear { updateTimerPulse() }
        .onChange(of: event.kind) { _, _ in updateTimerPulse() }
    }

    private func updateTimerPulse() {
        guard event.kind == .timerFinished, !reduceMotion else {
            timerPulse = false
            return
        }
        timerPulse = false
        withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
            timerPulse = true
        }
    }

    // MARK: Volume & Brightness

    private func volumeRow(level: Double, muted: Bool) -> some View {
        let unavailable = level < 0
        let clamped = min(max(0, level), 1)
        let isSilent = unavailable || muted || clamped <= 0.001
        let symbol: String = if isSilent {
            MediaSymbols.speakerMuted
        } else if clamped < 0.34 {
            MediaSymbols.speakerWave1
        } else if clamped < 0.67 {
            MediaSymbols.speakerWave2
        } else {
            MediaSymbols.speakerWave3
        }

        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white.opacity(isSilent ? 0.55 : 1.0))
                .frame(width: 22)
            LevelCapsuleBar(level: isSilent ? 0 : clamped, dimmed: unavailable, height: compactBanner ? 5 : 6)
        }
    }

    private func brightnessRow(level: Double) -> some View {
        let clamped = min(max(0, level), 1)
        let symbol = clamped < 0.30 ? MediaSymbols.sunMin : MediaSymbols.sunMax
        let scale: CGFloat = reduceMotion ? 1.0 : (0.88 + 0.16 * clamped)
        let rotation: Double = reduceMotion ? 0 : (45 * clamped)

        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white)
                .scaleEffect(scale)
                .rotationEffect(.degrees(rotation))
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.9), value: clamped)
                .frame(width: 22)
            LevelCapsuleBar(level: clamped, dimmed: false, height: compactBanner ? 5 : 6)
        }
    }

    // MARK: Power

    private func chargingRow(isCharging: Bool, percent: Int) -> some View {
        let pct = min(max(0, percent), 100)
        return HStack(spacing: 10) {
            Image(systemName: isCharging ? MediaSymbols.bolt : MediaSymbols.battery(for: pct))
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(isCharging ? .green : .white)
                .frame(width: 22)

            Text(isCharging ? "Charging" : "On Battery")
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text("\(pct)%")
                .font(.system(size: titleSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isCharging ? .green : .white.opacity(0.75))
        }
    }

    private func lowBatteryRow(percent: Int) -> some View {
        let pct = min(max(0, percent), 100)
        return HStack(spacing: 10) {
            Image(systemName: pct <= 10 ? MediaSymbols.battery0 : MediaSymbols.battery25)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.red)
                .frame(width: 22)

            Text("Low Battery")
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text("\(pct)%")
                .font(.system(size: titleSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.red)
        }
    }

    // MARK: Bluetooth

    private func bluetoothRow(name: String, symbol: String, batteryPercent: Int?) -> some View {
        let validSymbol = (!symbol.isEmpty && NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)
            ? symbol
            : MediaSymbols.bluetoothFallback

        return HStack(spacing: 10) {
            Image(systemName: validSymbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22)

            Text(name.isEmpty ? "Bluetooth" : name)
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            if let pct = batteryPercent {
                let clamped = min(max(0, pct), 100)
                HStack(spacing: 4) {
                    Text("\(clamped)%")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))
                    Image(systemName: MediaSymbols.battery(for: clamped))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(clamped <= 20 ? .red : .green)
                }
            } else {
                Text("Connected")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.60))
            }
        }
    }

    // MARK: Input Source

    private func inputSourceRow(name: String, shortName: String) -> some View {
        let badge = shortName.isEmpty ? String(name.prefix(2)).uppercased() : shortName
        let resolvedBadge = badge.isEmpty ? "A" : badge
        let resolvedName = name.isEmpty ? resolvedBadge : name

        return HStack(spacing: 10) {
            Text(resolvedBadge)
                .font(.system(size: compactBanner ? 11 : 13, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: compactBanner ? 20 : 24).frame(height: compactBanner ? 18 : 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.18)))

            Text(resolvedName)
                .font(.system(size: titleSize, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)
        }
    }

    // MARK: Timer Done

    private func timerFinishedRow(label: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: MediaSymbols.timer)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.orange)
                .scaleEffect(timerPulse && !reduceMotion ? 1.14 : 1.0)
                .frame(width: 22)

            HStack(spacing: 6) {
                Text("Timer Done")
                    .font(.system(size: titleSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: MediaSymbols.close)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.60))
                .frame(width: 20, height: 20)
                .background(Circle().fill(.white.opacity(0.12)))
                .accessibilityHidden(true)
        }
    }
}

private struct LevelCapsuleBar: View {
    let level: Double
    let dimmed: Bool
    let height: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let clamped = min(max(0, level), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(dimmed ? 0.15 : 0.20))
                if !dimmed && clamped > 0.001 {
                    Capsule()
                        .fill(.white)
                        .frame(width: max(height, geo.size.width * clamped))
                        .frame(maxWidth: geo.size.width, alignment: .leading)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.90), value: clamped)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }
}
