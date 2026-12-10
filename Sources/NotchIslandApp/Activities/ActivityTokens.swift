import AppKit
import IslandCore
import SwiftUI

/// Every SF Symbol name referenced by Milestone 2 & 3 views (verified by unit tests).
enum MediaSymbols {
    static let musicNote = "music.note"
    static let previous = "backward.fill"
    static let play = "play.fill"
    static let pause = "pause.fill"
    static let next = "forward.fill"
    static let timer = "timer"
    static let close = "xmark"
    static let calendar = "calendar"
    static let speakerMuted = "speaker.slash.fill"
    static let speakerWave1 = "speaker.wave.1.fill"
    static let speakerWave2 = "speaker.wave.2.fill"
    static let speakerWave3 = "speaker.wave.3.fill"
    static let sunMin = "sun.min.fill"
    static let sunMax = "sun.max.fill"
    static let bolt = "bolt.fill"
    static let battery100 = "battery.100percent"
    static let battery100Bolt = "battery.100percent.bolt"
    static let battery75 = "battery.75percent"
    static let battery50 = "battery.50percent"
    static let battery25 = "battery.25percent"
    static let battery0 = "battery.0percent"
    static let powerplug = "powerplug.fill"
    static let bluetoothFallback = "dot.radiowaves.left.and.right"
    static let wifi = "wifi"
    static let clock = "clock"
    static let controlCenter = "switch.2"
    static let focus = "moon.fill"
    static let inputMenu = "keyboard"
    static let siri = "waveform"
    static let spotlight = "magnifyingglass"
    static let display = "rectangle.on.rectangle"
    static let appDashed = "app.dashed"
    static let menuBar = "menubar.rectangle"
    static let lockShield = "lock.shield"
    static let checkmarkCircle = "checkmark.circle"
    static let chevronRight = "chevron.right"
    static let chevronDown = "chevron.down"

    static let all: [String] = [
        musicNote, previous, play, pause, next, timer, close, calendar,
        speakerMuted, speakerWave1, speakerWave2, speakerWave3,
        sunMin, sunMax, bolt,
        battery100, battery100Bolt, battery75, battery50, battery25, battery0,
        powerplug, bluetoothFallback,
        wifi, clock, controlCenter, focus, inputMenu, siri, spotlight, display,
        appDashed, menuBar, lockShield, checkmarkCircle, chevronRight, chevronDown,
    ]

    static func battery(for percent: Int) -> String {
        switch percent {
        case 88...: battery100
        case 63..<88: battery75
        case 38..<63: battery50
        case 13..<38: battery25
        default: battery0
        }
    }
}

extension RGB {
    var swiftUIColor: Color {
        Color(red: r, green: g, blue: b)
    }

    /// Clamps hue-preserving HSB to vibrant Dynamic Island levels (S 0.50…0.85, B 0.85…1.0).
    /// Neutral / near-black artwork falls back to soft white so bars and glows stay clean.
    var vibrantTint: Color {
        let color = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        guard s >= 0.12, b >= 0.08 else {
            return .white.opacity(0.85)
        }
        let clampedS = min(max(s, 0.50), 0.85)
        let clampedB = min(max(b, 0.85), 1.0)
        return Color(hue: Double(h), saturation: Double(clampedS), brightness: Double(clampedB))
    }
}

/// The 0.8.0 accent (Settings → Layout) for highlights and progress. With no colour chosen, everything keeps the
/// original look: white fills, the system accent for selection outlines.
struct IslandAccentStyle: Equatable {
    var rgb: RGB?
    var isClassic: Bool { rgb == nil }
    /// Level bars, meters and rings.
    var fill: Color { rgb?.swiftUIColor ?? .white }
    /// Outlines on a selected shelf item or screenshot.
    var selection: Color { rgb?.swiftUIColor ?? .accentColor }
    /// Waveform and progress for music whose artwork has no colour of its own.
    var media: Color { rgb?.swiftUIColor ?? .white.opacity(0.85) }
    /// Background of the selected tab.
    var selectedTab: Color { rgb.map { $0.swiftUIColor.opacity(0.42) } ?? .white.opacity(0.16) }
    /// Artwork colour first, then the accent.
    func media(for artwork: RGB?) -> Color { artwork?.vibrant?.swiftUIColor ?? media }
}

extension EnvironmentValues {
    @Entry var islandAccent = IslandAccentStyle(rgb: nil)
    /// On the external display pill nothing sits between the wings, so their content hugs the pill's two ends at the
    /// same inset instead of centring in each wing (0.8.1 symmetry pass). The notch keeps centred wings.
    @Entry var symmetricWings = false
}

enum ActivityMetrics {
    static let controlSize: CGFloat = 24
}

enum ActivityFormat {
    static func mediaTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return "\(hours):\(twoDigits(mins)):\(twoDigits(secs))"
        }
        return "\(mins):\(twoDigits(secs))"
    }

    static func mediaRemaining(_ seconds: TimeInterval) -> String {
        "-\(mediaTime(seconds))"
    }

    /// Compact timer string; switches to `1h05` at ≥ 60 min so narrow single wings never clip.
    static func timerCompact(_ remaining: TimeInterval) -> String {
        let total = max(0, Int(ceil(remaining)))
        if total >= 3600 {
            let hours = total / 3600
            let mins = (total % 3600) / 60
            return "\(hours)h\(twoDigits(mins))"
        }
        return "\(total / 60):\(twoDigits(total % 60))"
    }

    static func timerExpanded(_ remaining: TimeInterval) -> String {
        let total = max(0, Int(ceil(remaining)))
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return "\(hours):\(twoDigits(mins)):\(twoDigits(secs))"
        }
        return "\(mins):\(twoDigits(secs))"
    }

    static func meetingCompact(start: Date, end: Date? = nil, now: Date, narrow: Bool) -> String {
        let delta = start.timeIntervalSince(now)
        // Under way for more than 5 minutes: how long is left, rather than "Now" for the whole meeting.
        if let end, delta < -300, end > now {
            let left = max(1, Int(ceil(end.timeIntervalSince(now) / 60)))
            return narrow ? "\(left)m" : "\(left)m left"
        }
        if delta <= 60 {
            return "Now"
        }
        let mins = max(1, Int(ceil(delta / 60)))
        return narrow ? "\(mins)m" : "in \(mins)m"
    }

    static func meetingTimeRange(start: Date, end: Date) -> String {
        let startStr = start.formatted(date: .omitted, time: .shortened)
        guard end > start else { return startStr }
        let endStr = end.formatted(date: .omitted, time: .shortened)
        return "\(startStr) – \(endStr)"
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}

/// Spring scale press feedback matching Apple's Dynamic Island controls.
struct IslandPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.90 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.7),
                       value: configuration.isPressed)
    }
}

/// Shared layout skeleton for all three compact styles (two wings, single wing, chin).
/// Never places content inside the camera region.
struct CompactSlotLayout<Leading: View, Trailing: View, SingleWing: View, Chin: View>: View {
    @Environment(\.symmetricWings) private var symmetricWings
    static var pillEdgeInset: CGFloat { 10 }
    let style: CompactStyle
    let notchWidth: CGFloat
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let singleWing: () -> SingleWing
    @ViewBuilder let chin: () -> Chin

    var body: some View {
        switch style {
        case let .wings(l, t) where l > 0 && t > 0:
            HStack(spacing: 0) {
                // Narrow wings keep content off the island's rounded outer ends.
                leading()
                    .padding(.leading, symmetricWings ? Self.pillEdgeInset : l < 40 ? 4 : 0)
                    .frame(width: l, alignment: symmetricWings ? .leading : .center).frame(maxHeight: .infinity)
                Color.clear
                    .frame(width: notchWidth)
                trailing()
                    .padding(.trailing, symmetricWings ? Self.pillEdgeInset : t < 40 ? 4 : 0)
                    .frame(width: t, alignment: symmetricWings ? .trailing : .center).frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case let .wings(l, t) where l > 0 && t == 0:
            HStack(spacing: 0) {
                singleWing()
                    .frame(width: l).frame(maxHeight: .infinity)
                Color.clear
                    .frame(width: notchWidth)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case let .wings(l, t) where l == 0 && t > 0:
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: notchWidth)
                singleWing()
                    .frame(width: t).frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        default:
            VStack(spacing: 0) {
                Spacer(minLength: 32)
                chin()
                    .padding(.bottom, 2)
                    .frame(height: 22).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct HeaderTextButton: View {
    let title: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(isHovered ? 0.90 : 0.58))
                .padding(.horizontal, 6)
                .frame(minWidth: ActivityMetrics.controlSize, minHeight: ActivityMetrics.controlSize)
                .background(Capsule().fill(.white.opacity(isHovered ? 0.10 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
    }
}

struct HeaderPillButton: View {
    let title: String
    let isDestructive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isDestructive ? Color.red : Color.white.opacity(0.82))
                .padding(.horizontal, 8)
                .frame(minWidth: ActivityMetrics.controlSize, minHeight: ActivityMetrics.controlSize)
                .background(
                    Capsule().fill(
                        isDestructive
                            ? Color.red.opacity(isHovered ? 0.30 : 0.20)
                            : Color.white.opacity(isHovered ? 0.16 : 0.10)
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
    }
}
