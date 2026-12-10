import AppKit
import IslandCore
import SwiftUI

struct NowPlayingCompactView<TrailingAccessory: View>: View {
    let info: NowPlayingInfo
    let style: CompactStyle
    let notchWidth: CGFloat
    @ViewBuilder let trailingAccessory: () -> TrailingAccessory

    init(
        info: NowPlayingInfo,
        style: CompactStyle,
        notchWidth: CGFloat,
        @ViewBuilder trailingAccessory: @escaping () -> TrailingAccessory
    ) {
        self.info = info
        self.style = style
        self.notchWidth = notchWidth
        self.trailingAccessory = trailingAccessory
    }

    @Environment(\.islandAccent) private var accent
    private var tint: Color { accent.media(for: info.artworkTint) }

    private var narrowTrailingWing: Bool {
        if case let .wings(_, t) = style, t > 0, t < 46 { return true }
        return false
    }

    /// Crowded menu bar: the right wing can be under 28 pt, so the waveform shrinks to fit (14.5 pt).
    private var tightTrailingWing: Bool {
        if case let .wings(_, t) = style, t > 0, t < 28 { return true }
        return false
    }

    private var tightArtSize: CGFloat? {
        if case let .wings(l, t) = style, t > 0, t < 28 { return min(17, l - 5) }   // 16 pt in a 21 pt wing
        return nil
    }

    var body: some View {
        CompactAccessorySlotLayout(
            style: style,
            notchWidth: notchWidth,
            activityAccessibilityLabel: accessibilityText
        ) {
            // Tight (crowded menu bar) wings get artwork scaled to the wing, mirroring the waveform.
            ArtworkView(artwork: info.artwork, bundleID: info.bundleID, size: tightArtSize ?? 20,
                        cornerRadius: tightArtSize == nil ? 5 : 4)
        } trailing: { hasAccessory in
            let small = (hasAccessory && narrowTrailingWing) || tightTrailingWing
            // Tight wings: 14.5 pt wide, mirroring the 16 pt artwork on the other side.
            WaveformView(
                isPlaying: info.isPlaying,
                tint: tint,
                barWidth: small ? 2.5 : 3,
                spacing: small ? 1.5 : 2,
                maxHeight: tightTrailingWing ? 13 : (small ? 12 : 14)
            )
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
        } trailingAccessory: {
            trailingAccessory()
        }
    }

    private var accessibilityText: String {
        let title = info.title.isEmpty ? (ArtworkView.appName(for: info.bundleID) ?? "Now Playing") : info.title
        return "\(title), \(info.isPlaying ? "Playing" : "Paused")"
    }
}

extension NowPlayingCompactView where TrailingAccessory == EmptyView {
    init(info: NowPlayingInfo, style: CompactStyle, notchWidth: CGFloat) {
        self.init(info: info, style: style, notchWidth: notchWidth) { EmptyView() }
    }
}

struct TimerCompactView<TrailingAccessory: View>: View {
    let info: TimerInfo
    let style: CompactStyle
    let notchWidth: CGFloat
    let hasPrivacyDots: Bool
    @ViewBuilder let trailingAccessory: () -> TrailingAccessory

    init(
        info: TimerInfo,
        style: CompactStyle,
        notchWidth: CGFloat,
        hasPrivacyDots: Bool = false,
        @ViewBuilder trailingAccessory: @escaping () -> TrailingAccessory
    ) {
        self.info = info
        self.style = style
        self.notchWidth = notchWidth
        self.hasPrivacyDots = hasPrivacyDots
        self.trailingAccessory = trailingAccessory
    }

    var body: some View {
        if info.isPaused {
            compactContent(at: .now)
        } else {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                compactContent(at: ctx.date)
            }
        }
    }

    /// Narrow wings on a crowded menu bar: a smaller label instead of one cut short.
    private var narrowWings: Bool {
        if case let .wings(_, t) = style, t > 0, t < 40 { return true }
        return false
    }

    @ViewBuilder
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

        if hasPrivacyDots, case let .wings(leading, trailing) = style, leading > 0, trailing > 0 {
            CompactSlotLayout(style: style, notchWidth: notchWidth) {
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityLabel(accessibilityText)
            } trailing: {
                trailingAccessory().fixedSize()
            } singleWing: {
                EmptyView()
            } chin: {
                EmptyView()
            }
            .accessibilityElement(children: .combine)
        } else {
            standardContent(text: text, symbol: symbol, tint: tint, paused: paused, label: accessibilityText)
        }
    }

    private func standardContent(text: String, symbol: String, tint: Color, paused: Bool, label: String) -> some View {
        CompactAccessorySlotLayout(
            style: style,
            notchWidth: notchWidth,
            activityAccessibilityLabel: label
        ) {
            Image(systemName: symbol)
                .font(.system(size: paused ? 12 : 14, weight: .semibold))
                .foregroundStyle(tint)
        } trailing: { hasAccessory in
            Text(text)
                .font(.system(size: hasAccessory || narrowWings ? 11.5 : 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(hasAccessory ? 0.66 : 0.7)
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
                    .minimumScaleFactor(0.75)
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
        } trailingAccessory: {
            trailingAccessory()
        }
    }
}

extension TimerCompactView where TrailingAccessory == EmptyView {
    init(info: TimerInfo, style: CompactStyle, notchWidth: CGFloat) {
        self.init(info: info, style: style, notchWidth: notchWidth) { EmptyView() }
    }
}

struct EventCompactView<TrailingAccessory: View>: View {
    let info: CalendarEventInfo
    let style: CompactStyle
    let notchWidth: CGFloat
    @ViewBuilder let trailingAccessory: () -> TrailingAccessory

    init(
        info: CalendarEventInfo,
        style: CompactStyle,
        notchWidth: CGFloat,
        @ViewBuilder trailingAccessory: @escaping () -> TrailingAccessory
    ) {
        self.info = info
        self.style = style
        self.notchWidth = notchWidth
        self.trailingAccessory = trailingAccessory
    }

    private var dotColor: Color { info.calendarColor.swiftUIColor }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let fullText = ActivityFormat.meetingCompact(start: info.start, end: info.end, now: ctx.date, narrow: false)
            let narrowText = ActivityFormat.meetingCompact(start: info.start, end: info.end, now: ctx.date, narrow: true)
            let accessibilityText = "\(info.title.isEmpty ? "Event" : info.title), \(fullText)"

            CompactAccessorySlotLayout(
                style: style,
                notchWidth: notchWidth,
                activityAccessibilityLabel: accessibilityText
            ) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
            } trailing: { hasAccessory in
                Text(hasAccessory ? narrowText : fullText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(hasAccessory ? 0.66 : 0.7)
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
                        .minimumScaleFactor(0.75)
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
            } trailingAccessory: {
                trailingAccessory()
            }
        }
    }
}

extension EventCompactView where TrailingAccessory == EmptyView {
    init(info: CalendarEventInfo, style: CompactStyle, notchWidth: CGFloat) {
        self.init(info: info, style: style, notchWidth: notchWidth) { EmptyView() }
    }
}

struct ExternalActivityCompactView<TrailingAccessory: View>: View {
    let info: ExternalActivity
    let style: CompactStyle
    let notchWidth: CGFloat
    @ViewBuilder let trailingAccessory: () -> TrailingAccessory

    init(
        info: ExternalActivity,
        style: CompactStyle,
        notchWidth: CGFloat,
        @ViewBuilder trailingAccessory: @escaping () -> TrailingAccessory
    ) {
        self.info = info
        self.style = style
        self.notchWidth = notchWidth
        self.trailingAccessory = trailingAccessory
    }

    private var resolvedSymbol: String {
        (!info.symbol.isEmpty && NSImage(systemSymbolName: info.symbol, accessibilityDescription: nil) != nil)
            ? info.symbol
            : MediaSymbols.bolt
    }

    var body: some View {
        CompactAccessorySlotLayout(
            style: style,
            notchWidth: notchWidth,
            activityAccessibilityLabel: accessibilityText
        ) {
            Image(systemName: resolvedSymbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
        } trailing: { hasAccessory in
            // Timed activities mirror the glyph on the left: same size, weight and colour (user request).
            if info.state == .running, info.endsAt != nil {
                RemainingLabel(endsAt: info.endsAt, size: hasAccessory ? 11.5 : 13)
            } else {
                ExternalCompactIndicator(
                    state: info.state,
                    progress: info.progress,
                    size: hasAccessory ? 13 : 15,
                    lineWidth: hasAccessory ? 1.75 : 2
                )
            }
        } singleWing: {
            HStack(spacing: 4) {
                Image(systemName: resolvedSymbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                if info.state == .running, info.endsAt != nil {
                    RemainingLabel(endsAt: info.endsAt, size: 11.5)
                } else {
                    ExternalCompactIndicator(state: info.state, progress: info.progress, size: 12, lineWidth: 1.75)
                }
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
                if info.state == .running, info.endsAt != nil {
                    RemainingLabel(endsAt: info.endsAt, size: 11.5, opacity: 0.6)
                } else {
                    ExternalCompactIndicator(state: info.state, progress: info.progress, size: 12, lineWidth: 1.75)
                }
            }
            .padding(.horizontal, 6)
        } trailingAccessory: {
            trailingAccessory()
        }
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

extension ExternalActivityCompactView where TrailingAccessory == EmptyView {
    init(info: ExternalActivity, style: CompactStyle, notchWidth: CGFloat) {
        self.init(info: info, style: style, notchWidth: notchWidth) { EmptyView() }
    }
}

/// Extends `CompactSlotLayout` with an optional far-trailing accessory slot (such as privacy dots)
/// that never covers activity content and leaves layouts untouched when empty.
struct CompactAccessorySlotLayout<
    Leading: View,
    Trailing: View,
    SingleWing: View,
    Chin: View,
    Accessory: View
>: View {
    let style: CompactStyle
    let notchWidth: CGFloat
    let activityAccessibilityLabel: String
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: (Bool) -> Trailing
    @ViewBuilder let singleWing: () -> SingleWing
    @ViewBuilder let chin: () -> Chin
    @ViewBuilder let trailingAccessory: () -> Accessory
    @Environment(\.symmetricWings) private var symmetricWings

    var body: some View {
        Group(subviews: trailingAccessory()) { subviews in
            if subviews.isEmpty {
                CompactSlotLayout(
                    style: style,
                    notchWidth: notchWidth,
                    leading: leading,
                    trailing: { trailing(false) },
                    singleWing: singleWing,
                    chin: chin
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel(activityAccessibilityLabel)
            } else {
                layoutWithAccessory(subviews)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private func layoutWithAccessory(_ subviews: SubviewsCollection) -> some View {
        switch style {
        case let .wings(l, t) where l > 0 && t > 0:
            HStack(spacing: 0) {
                leading()
                    .padding(.leading, symmetricWings ? (t < 44 ? 5 : 7) : 0)   // the same inset as the trailing side
                    .frame(width: l, alignment: symmetricWings ? .leading : .center).frame(maxHeight: .infinity)
                    .accessibilityHidden(true)
                Color.clear
                    .frame(width: notchWidth)
                    .accessibilityHidden(true)
                HStack(spacing: t < 44 ? 3 : 4) {
                    trailing(true)
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(activityAccessibilityLabel)
                    subviews
                        .fixedSize()
                }
                .padding(.leading, t < 44 ? 1 : 2)
                .padding(.trailing, t < 44 ? 5 : 7)
                .frame(width: t).frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case let .wings(l, t) where l > 0 && t == 0:
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    singleWing()
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(activityAccessibilityLabel)
                    subviews
                        .fixedSize()
                }
                .padding(.leading, 6)
                .padding(.trailing, 5)
                .frame(width: l).frame(maxHeight: .infinity)
                Color.clear
                    .frame(width: notchWidth)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case let .wings(l, t) where l == 0 && t > 0:
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: notchWidth)
                    .accessibilityHidden(true)
                HStack(spacing: 4) {
                    singleWing()
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(activityAccessibilityLabel)
                    subviews
                        .fixedSize()
                }
                .padding(.leading, 5)
                .padding(.trailing, 7)
                .frame(width: t).frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        default:
            VStack(spacing: 0) {
                Spacer(minLength: 32)
                HStack(spacing: 6) {
                    chin()
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(activityAccessibilityLabel)
                    subviews
                        .fixedSize()
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 2)
                .frame(height: 22).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                // Indeterminate: a small dot that slowly breathes, instead of an endless spinner (user:
                // "the forever looping circle is distracting"). Static under Reduce Motion.
                Circle()
                    .fill(.white)
                    .frame(width: size * 0.42, height: size * 0.42)
                    .opacity(reduceMotion ? 0.8 : (spinning ? 0.85 : 0.35))
                    .frame(width: size, height: size)
                    .onAppear {
                        guard !reduceMotion else { return }
                        spinning = false
                        withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { spinning = true }
                    }
            }
        }
    }
}

/// Time left for a timed activity ("42m"), refreshed every 15 s, in the glyph's own style.
private struct RemainingLabel: View {
    let endsAt: Date?
    let size: CGFloat
    var opacity: Double = 0.92

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            Text(ExternalActivity.compactRemaining(until: endsAt, now: context.date) ?? "")
                .font(.system(size: size, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(opacity))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText(countsDown: true))
        }
    }
}
