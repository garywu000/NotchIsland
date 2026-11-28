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
