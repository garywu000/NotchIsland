import AppKit
import IslandCore
import SwiftUI

struct NowPlayingCompactView: View {
    let info: NowPlayingInfo
    let style: CompactStyle
    let notchWidth: CGFloat

    private var tint: Color {
        info.artworkTint?.vibrantTint ?? .white.opacity(0.85)
    }

    var body: some View {
        CompactSlotLayout(style: style, notchWidth: notchWidth) {
            ArtworkView(artwork: info.artwork, bundleID: info.bundleID, size: 20, cornerRadius: 5)
        } trailing: {
            WaveformView(isPlaying: info.isPlaying, tint: tint, barWidth: 3, spacing: 2, maxHeight: 14)
        } singleWing: {
            HStack(spacing: 4) {
                ArtworkView(artwork: info.artwork, bundleID: info.bundleID, size: 16, cornerRadius: 4)
                WaveformView(isPlaying: info.isPlaying, tint: tint, barWidth: 2.5, spacing: 1.5, maxHeight: 11)
            }
        } chin: {
            HStack(spacing: 5) {
                ArtworkView(artwork: info.artwork, bundleID: info.bundleID, size: 14, cornerRadius: 4)
                WaveformView(isPlaying: info.isPlaying, tint: tint, barWidth: 2.5, spacing: 1.5, maxHeight: 11)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let title = info.title.isEmpty ? (ArtworkView.appName(for: info.bundleID) ?? "Now Playing") : info.title
        return "\(title), \(info.isPlaying ? "Playing" : "Paused")"
    }
}

struct TimerCompactView: View {
    let info: TimerInfo
    let style: CompactStyle
    let notchWidth: CGFloat

    var body: some View {
        if info.isPaused {
            compactContent(at: .now)
        } else {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                compactContent(at: ctx.date)
            }
        }
    }

    private func compactContent(at date: Date) -> some View {
        let paused = info.isPaused
        let remaining = info.remaining(at: date)
        let text = ActivityFormat.timerCompact(remaining)
        let tint = Color.orange.opacity(paused ? 0.65 : 1.0)
        let symbol = paused ? MediaSymbols.pause : MediaSymbols.timer
        let title = info.label.isEmpty ? "Timer" : info.label
        let accessibilityText = paused
            ? "\(title), \(text) remaining, paused"
            : "\(title), \(text) remaining"

        return CompactSlotLayout(style: style, notchWidth: notchWidth) {
            Image(systemName: symbol)
                .font(.system(size: paused ? 12 : 14, weight: .semibold))
                .foregroundStyle(tint)
        } trailing: {
            Text(text)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } singleWing: {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: paused ? 10 : 11, weight: .semibold))
                    .foregroundStyle(tint)
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        } chin: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: paused ? 10.5 : 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }
}

struct EventCompactView: View {
    let info: CalendarEventInfo
    let style: CompactStyle
    let notchWidth: CGFloat

    private var dotColor: Color { info.calendarColor.swiftUIColor }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let fullText = ActivityFormat.meetingCompact(start: info.start, now: ctx.date, narrow: false)
            let narrowText = ActivityFormat.meetingCompact(start: info.start, now: ctx.date, narrow: true)

            CompactSlotLayout(style: style, notchWidth: notchWidth) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
            } trailing: {
                Text(fullText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } singleWing: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                    Text(narrowText)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            } chin: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                    Text(fullText)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(info.title.isEmpty ? "Event" : info.title), \(fullText)")
        }
    }
}

struct ExternalActivityCompactView: View {
    let info: ExternalActivity
    let style: CompactStyle
    let notchWidth: CGFloat

    private var resolvedSymbol: String {
        (!info.symbol.isEmpty && NSImage(systemSymbolName: info.symbol, accessibilityDescription: nil) != nil)
            ? info.symbol
            : MediaSymbols.bolt
    }

    var body: some View {
        CompactSlotLayout(style: style, notchWidth: notchWidth) {
            Image(systemName: resolvedSymbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
        } trailing: {
            ExternalCompactIndicator(state: info.state, progress: info.progress, size: 15, lineWidth: 2)
        } singleWing: {
            HStack(spacing: 4) {
                Image(systemName: resolvedSymbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                ExternalCompactIndicator(state: info.state, progress: info.progress, size: 12, lineWidth: 1.75)
            }
        } chin: {
            HStack(spacing: 5) {
                Image(systemName: resolvedSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.90))
                Text(info.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                ExternalCompactIndicator(state: info.state, progress: info.progress, size: 12, lineWidth: 1.75)
            }
            .padding(.horizontal, 10)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        switch info.state {
        case .running:
            if let progress = info.progress {
                let pct = Int((min(max(0, progress), 1) * 100).rounded())
                return "\(info.title), \(pct) percent"
            }
            return "\(info.title), running"
        case .succeeded:
            return "\(info.title), succeeded"
        case .failed:
            return "\(info.title), failed"
        }
    }
}

private struct ExternalCompactIndicator: View {
    let state: ExternalActivity.State
    let progress: Double?
    let size: CGFloat
    let lineWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinning = false

    var body: some View {
        switch state {
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.green)

        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.red)

        case .running:
            if let progress {
                let clamped = min(max(0, progress), 1)
                ZStack {
                    Circle()
                        .stroke(.white.opacity(0.20), lineWidth: lineWidth)
                    Circle()
                        .trim(from: 0, to: max(0.04, clamped))
                        .stroke(.white, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: clamped)
                }
                .frame(width: size, height: size)
            } else {
                ZStack {
                    Circle()
                        .stroke(.white.opacity(0.18), lineWidth: lineWidth)
                    Circle()
                        .trim(from: 0, to: 0.30)
                        .stroke(.white.opacity(0.92), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(spinning ? 360 : 0))
                }
                .frame(width: size, height: size)
                .onAppear {
                    guard !reduceMotion else { return }
                    spinning = false
                    withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) {
                        spinning = true
                    }
                }
            }
        }
    }
}
