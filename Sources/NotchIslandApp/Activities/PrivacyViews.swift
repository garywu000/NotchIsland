import AppKit
import IslandCore
import SwiftUI

enum PrivacyCopy {
    static func microphoneAppNames(for usage: PrivacyUsage) -> [String] {
        usage.microphoneApps.compactMap { app in
            let trimmed = app.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    static func primaryApp(for usage: PrivacyUsage) -> CaptureApp? {
        if let micApp = usage.microphoneApps.first {
            return micApp
        }
        return usage.cameraOn ? usage.cameraLikelyApp : nil
    }

    static func appIcon(for app: CaptureApp?) -> NSImage? {
        guard let app else { return nil }
        if let icon = ArtworkView.appIcon(for: app.bundleID) {
            return icon
        }
        if app.pid > 0, let running = NSRunningApplication(processIdentifier: app.pid), let icon = running.icon {
            return icon
        }
        return nil
    }

    static func microphoneLabel(for usage: PrivacyUsage) -> String {
        let names = microphoneAppNames(for: usage)
        guard let first = names.first else { return "Microphone" }
        if names.count == 1 { return first }
        return "\(first) +\(names.count - 1)"
    }

    static func cameraLabel(for usage: PrivacyUsage) -> String {
        if let likely = usage.cameraLikelyApp {
            let trimmed = likely.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return "Camera (likely \(trimmed))"
            }
        }
        return "Camera"
    }

    static func deviceAttributedText(for usage: PrivacyUsage) -> AttributedString {
        if usage.microphoneOn && usage.cameraOn {
            var mic = AttributedString("Microphone")
            mic.foregroundColor = .orange
            var sep = AttributedString(" and ")
            sep.foregroundColor = .white.opacity(0.60)
            var cam = AttributedString("Camera")
            cam.foregroundColor = .green
            return mic + sep + cam
        }
        if usage.microphoneOn {
            var mic = AttributedString("Microphone")
            mic.foregroundColor = .orange
            return mic
        }
        if usage.cameraOn {
            var cam = AttributedString("Camera")
            cam.foregroundColor = .green
            return cam
        }
        var screen = AttributedString("Screen Recording")
        screen.foregroundColor = .red
        return screen
    }

    static func accessibilitySummary(for usage: PrivacyUsage) -> String {
        var parts: [String] = []
        if usage.microphoneOn {
            let names = microphoneAppNames(for: usage)
            let appList: String
            switch names.count {
            case 0: appList = ""
            case 1: appList = names[0]
            case 2: appList = "\(names[0]) and \(names[1])"
            default: appList = "\(names[0]) and \(names.count - 1) others"
            }
            if appList.isEmpty {
                parts.append(usage.microphoneMuted ? "Microphone in use, muted" : "Microphone in use")
            } else if usage.microphoneMuted {
                parts.append("Microphone in use by \(appList), muted")
            } else {
                parts.append("Microphone in use by \(appList)")
            }
        }
        if usage.cameraOn {
            if let likely = usage.cameraLikelyApp {
                let trimmed = likely.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    parts.append("Camera in use, likely \(trimmed)")
                } else {
                    parts.append("Camera in use")
                }
            } else {
                parts.append("Camera in use")
            }
        }
        if usage.screenRecording {
            parts.append("Screen recording active")
        }
        return parts.joined(separator: ", ")
    }

    static func announcement(for usage: PrivacyUsage) -> String {
        let summary = accessibilitySummary(for: usage)
        return summary.isEmpty ? "Privacy capture started" : summary
    }
}

/// Compact iPhone-style privacy indicator dots (green = camera, orange = microphone).
struct PrivacyDotsView: View {
    let usage: PrivacyUsage
    var dotSize: CGFloat = 6
    var spacing: CGFloat = 3

    init(usage: PrivacyUsage, dotSize: CGFloat = 6, spacing: CGFloat = 3) {
        self.usage = usage
        self.dotSize = dotSize
        self.spacing = spacing
    }

    var body: some View {
        if !usage.isEmpty {
            HStack(spacing: spacing) {
                if usage.cameraOn {
                    dot(color: .green, opacity: 1.0)
                }
                if usage.microphoneOn {
                    dot(color: .orange, opacity: usage.microphoneMuted ? 0.55 : 1.0)
                }
                if usage.screenRecording {
                    dot(color: .red, opacity: 1.0)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PrivacyCopy.accessibilitySummary(for: usage))
        }
    }

    private func dot(color: Color, opacity: Double) -> some View {
        Circle()
            .fill(color.opacity(opacity))
            .frame(width: dotSize, height: dotSize)
            .shadow(color: color.opacity(opacity * 0.65), radius: 3, x: 0, y: 0)
    }
}

/// Compact island layout when only privacy capture is active (no other live activity).
struct PrivacyCompactView: View {
    let usage: PrivacyUsage
    let style: CompactStyle
    let notchWidth: CGFloat

    init(usage: PrivacyUsage, style: CompactStyle, notchWidth: CGFloat) {
        self.usage = usage
        self.style = style
        self.notchWidth = notchWidth
    }

    var body: some View {
        CompactSlotLayout(style: style, notchWidth: notchWidth) {
            Color.clear
        } trailing: {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                PrivacyDotsView(usage: usage)
            }
            .padding(.trailing, 7)
        } singleWing: {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                PrivacyDotsView(usage: usage)
            }
            .padding(.trailing, 7)
        } chin: {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                PrivacyDotsView(usage: usage)
            }
            .padding(.horizontal, 12)
        }
    }
}

/// Expanded Now-tab row shown at the top whenever microphone, camera or screen recording is active.
struct PrivacyInUseRow: View {
    let usage: PrivacyUsage
    let onToggleMute: () -> Void

    @State private var isMuteHovered = false

    init(usage: PrivacyUsage, onToggleMute: @escaping () -> Void = {}) {
        self.usage = usage
        self.onToggleMute = onToggleMute
    }

    var body: some View {
        if !usage.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    summaryContent
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if usage.microphoneOn {
                        muteButton
                    } else if usage.cameraOn {
                        Text("Turn off in the app")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.48))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }

            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .help(usage.cameraOn ? "The camera can only be turned off in the app using it." : "")
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(.white.opacity(0.07), lineWidth: 0.75)
                    )
            )
            .accessibilityElement(children: .contain)
        }
    }

    private var summaryContent: some View {
        HStack(spacing: 6) {
            if usage.microphoneOn {
                HStack(spacing: 4) {
                    Image(systemName: usage.microphoneMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.orange.opacity(usage.microphoneMuted ? 0.60 : 1.0))
                        .accessibilityHidden(true)
                    Text(PrivacyCopy.microphoneLabel(for: usage))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(usage.microphoneMuted ? 0.65 : 0.94))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            if usage.microphoneOn && usage.cameraOn {
                separatorDot
            }

            if usage.cameraOn {
                HStack(spacing: 4) {
                    Image(systemName: "video.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    cameraText
                }
            }

            if usage.screenRecording {
                if usage.microphoneOn || usage.cameraOn {
                    separatorDot
                }
                HStack(spacing: 4) {
                    Image(systemName: "record.circle")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text(usage.microphoneOn || usage.cameraOn ? "Screen" : "Screen Recording")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.90))
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PrivacyCopy.accessibilitySummary(for: usage))
    }

    @ViewBuilder
    private var cameraText: some View {
        if let likely = usage.cameraLikelyApp {
            let trimmed = likely.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                HStack(spacing: 3) {
                    Text("Camera")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(1)
                        .fixedSize()
                    Text("(likely \(trimmed))")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.56))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            } else {
                Text("Camera")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)
            }
        } else {
            Text("Camera")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(1)
        }
    }

    private var separatorDot: some View {
        Text("·")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white.opacity(0.35))
            .accessibilityHidden(true)
    }

    private var muteButton: some View {
        let muted = usage.microphoneMuted
        return Button(action: onToggleMute) {
            HStack(spacing: 4) {
                Image(systemName: muted ? "mic.fill" : "mic.slash.fill")
                    .font(.system(size: 9.5, weight: .bold))
                Text(muted ? "Unmute" : "Mute")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(muted ? Color.black : Color.orange)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(
                Capsule().fill(
                    muted
                        ? Color.orange.opacity(isMuteHovered ? 0.88 : 1.0)
                        : Color.orange.opacity(isMuteHovered ? 0.30 : 0.20)
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isMuteHovered = $0 }
        .accessibilityLabel(muted ? "Unmute microphone" : "Mute microphone")
    }
}
