import IslandCore
import SwiftUI

struct NowTabActions {
    var send: (MediaCommand) -> Void
    var openApp: (String) -> Void
    var startTimer: (TimeInterval) -> Void
    var pauseResumeTimer: () -> Void = {}
    var cancelTimer: () -> Void
    var join: (URL) -> Void
    var openCalendar: () -> Void
    var connectCalendar: () -> Void
    var dismissCalendarConnect: () -> Void
    var interacted: () -> Void
}

struct NowTabView: View {
    let activities: [LiveActivity]
    let showCalendarConnect: Bool
    let showTimerPresets: Bool
    let actions: NowTabActions

    var body: some View {
        let hasNowPlaying = activities.contains { $0.kind == .nowPlaying }
        let hasTimer = activities.contains { $0.kind == .timer }
        let hasEvent = activities.contains { $0.kind == .upcomingEvent }
        let urgentEventFirst = activities.first?.kind == .upcomingEvent

        VStack(alignment: .leading, spacing: 10) {
            if !hasNowPlaying && !urgentEventFirst {
                NothingPlayingSlot()
            }

            ForEach(Array(activities.enumerated()), id: \.offset) { _, activity in
                switch activity {
                case let .nowPlaying(info):
                    NowPlayingCard(
                        info: info,
                        send: actions.send,
                        openApp: actions.openApp,
                        interacted: actions.interacted
                    )
                case let .timer(info):
                    TimerRow(
                        info: info,
                        onPauseResume: {
                            actions.interacted()
                            actions.pauseResumeTimer()
                        },
                        onCancel: {
                            actions.interacted()
                            actions.cancelTimer()
                        }
                    )
                case let .external(info): // PLACEHOLDER (Codex): replaced by Gemini view
                    Text(info.title)
                case let .upcomingEvent(info):
                    EventRow(
                        info: info,
                        onJoin: { url in
                            actions.interacted()
                            actions.join(url)
                        },
                        onOpenCalendar: {
                            actions.interacted()
                            actions.openCalendar()
                        }
                    )
                }
            }

            if !hasNowPlaying && urgentEventFirst {
                NothingPlayingSlot()
            }

            if !hasEvent && showCalendarConnect {
                CalendarConnectRow(
                    onConnect: {
                        actions.interacted()
                        actions.connectCalendar()
                    },
                    onDismiss: {
                        actions.interacted()
                        actions.dismissCalendarConnect()
                    }
                )
            }

            if !hasTimer && showTimerPresets {
                TimerPresetsRow { duration in
                    actions.interacted()
                    actions.startTimer(duration)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct NothingPlayingSlot: View {
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.white.opacity(0.10))
                .frame(width: 40, height: 40)
                .overlay {
                    Image(systemName: MediaSymbols.musicNote)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Nothing Playing")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Play something in any app to control it here.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct TimerRow: View {
    let info: TimerInfo
    let onPauseResume: () -> Void
    let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPauseHovered = false
    @State private var isCancelHovered = false

    init(info: TimerInfo, onPauseResume: @escaping () -> Void = {}, onCancel: @escaping () -> Void) {
        self.info = info
        self.onPauseResume = onPauseResume
        self.onCancel = onCancel
    }

    var body: some View {
        if info.isPaused {
            rowContent(at: .now)
        } else {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                rowContent(at: ctx.date)
            }
        }
    }

    private func rowContent(at date: Date) -> some View {
        let paused = info.isPaused
        let remaining = info.remaining(at: date)
        let progress = info.totalDuration > 0 ? min(max(0, remaining / info.totalDuration), 1) : 0
        let timeText = ActivityFormat.timerExpanded(remaining)
        let title = info.label.isEmpty ? "Timer" : info.label

        return HStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(Color.orange.opacity(paused ? 0.18 : 0.24), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        Color.orange.opacity(paused ? 0.55 : 1.0),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                Image(systemName: paused ? MediaSymbols.pause : MediaSymbols.timer)
                    .font(.system(size: paused ? 9.5 : 10.5, weight: .semibold))
                    .foregroundStyle(Color.orange.opacity(paused ? 0.65 : 1.0))
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(paused ? 0.78 : 0.90))
                .lineLimit(1)

            Spacer(minLength: 8)

            Text(timeText)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.orange.opacity(paused ? 0.65 : 1.0))
                .accessibilityLabel(paused ? "\(timeText) remaining, paused" : "\(timeText) remaining")

            HStack(spacing: 2) {
                Button(action: onPauseResume) {
                    Image(systemName: paused ? MediaSymbols.play : MediaSymbols.pause)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(paused ? Color.black : Color.orange)
                        .offset(x: paused ? 0.75 : 0)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .frame(width: 26, height: 26)
                        .background(
                            Circle().fill(
                                paused
                                    ? Color.orange.opacity(isPauseHovered ? 0.88 : 1.0)
                                    : Color.orange.opacity(isPauseHovered ? 0.30 : 0.22)
                            )
                        )
                        .frame(width: 30, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isPauseHovered = $0 }
                .accessibilityLabel(paused ? "Resume \(title)" : "Pause \(title)")

                Button(action: onCancel) {
                    Image(systemName: MediaSymbols.close)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.white.opacity(isCancelHovered ? 0.24 : 0.16)))
                        .frame(width: 30, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isCancelHovered = $0 }
                .accessibilityLabel("Cancel \(title)")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
        .accessibilityElement(children: .contain)
    }
}

struct TimerPresetsRow: View {
    let onStart: (TimeInterval) -> Void

    private static let presets: [(minutes: Int, seconds: TimeInterval)] = [
        (1, 60),
        (5, 300),
        (10, 600),
        (25, 1500),
    ]

    init(onStart: @escaping (TimeInterval) -> Void) {
        self.onStart = onStart
    }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: MediaSymbols.timer)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text("Timer")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                ForEach(Self.presets, id: \.minutes) { preset in
                    TimerPresetPill(minutes: preset.minutes) {
                        onStart(preset.seconds)
                    }
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 7)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
    }
}

private struct TimerPresetPill: View {
    let minutes: Int
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text("\(minutes) min")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Capsule().fill(.white.opacity(isHovered ? 0.20 : 0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
        .accessibilityLabel("Start \(minutes) minute timer")
    }
}

struct EventRow: View {
    let info: CalendarEventInfo
    let onJoin: (URL) -> Void
    let onOpenCalendar: () -> Void

    @State private var isRowHovered = false
    @State private var isJoinHovered = false

    init(info: CalendarEventInfo, onJoin: @escaping (URL) -> Void, onOpenCalendar: @escaping () -> Void) {
        self.info = info
        self.onJoin = onJoin
        self.onOpenCalendar = onOpenCalendar
    }

    var body: some View {
        let title = info.title.isEmpty ? "Event" : info.title
        let rangeText = ActivityFormat.meetingTimeRange(start: info.start, end: info.end)

        HStack(spacing: 10) {
            Button(action: onOpenCalendar) {
                HStack(spacing: 10) {
                    Capsule()
                        .fill(info.calendarColor.swiftUIColor)
                        .frame(width: 3, height: 24)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(rangeText)
                            .font(.system(size: 12, weight: .regular, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isRowHovered = $0 }
            .accessibilityLabel("\(title), \(rangeText)")
            .accessibilityHint("Opens in Calendar")

            if let joinURL = info.joinURL {
                Button {
                    onJoin(joinURL)
                } label: {
                    Text("Join")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.green.opacity(isJoinHovered ? 0.34 : 0.24)))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isJoinHovered = $0 }
                .accessibilityLabel("Join \(title)")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 9)
        .frame(height: 44)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white.opacity(isRowHovered ? 0.10 : 0.06))
        )
    }
}

struct CalendarConnectRow: View {
    let onConnect: () -> Void
    let onDismiss: () -> Void

    @State private var isConnectHovered = false
    @State private var isDismissHovered = false

    init(onConnect: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.onConnect = onConnect
        self.onDismiss = onDismiss
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: MediaSymbols.calendar)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("Upcoming Meetings")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("See your next event and join with one click.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onConnect) {
                Text("Connect")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Capsule().fill(.white.opacity(isConnectHovered ? 0.22 : 0.14)))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressButtonStyle())
            .onHover { isConnectHovered = $0 }
            .accessibilityLabel("Connect Calendar")

            Button(action: onDismiss) {
                Image(systemName: MediaSymbols.close)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(.white.opacity(isDismissHovered ? 0.12 : 0)))
                    .contentShape(Circle())
            }
            .buttonStyle(IslandPressButtonStyle())
            .onHover { isDismissHovered = $0 }
            .accessibilityLabel("Dismiss calendar prompt")
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
    }
}
