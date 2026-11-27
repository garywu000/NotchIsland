import IslandCore
import SwiftUI

struct NowTabActions {
    var send: (MediaCommand) -> Void
    var openApp: (String) -> Void
    var startTimer: (TimeInterval) -> Void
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
    let actions: NowTabActions

    var body: some View {
        let hasNowPlaying = activities.contains { $0.kind == .nowPlaying }
        let hasTimer = activities.contains { $0.kind == .timer }
        let hasEvent = activities.contains { $0.kind == .upcomingEvent }
        let urgentEventFirst = activities.first?.kind == .upcomingEvent

        VStack(alignment: .leading, spacing: 8) {
            if !hasNowPlaying && !urgentEventFirst {
                NothingPlayingSlot()
            }

            ForEach(activities, id: \.kind) { activity in
                switch activity {
                case let .nowPlaying(info):
                    NowPlayingCard(
                        info: info,
                        send: actions.send,
                        openApp: actions.openApp,
                        interacted: actions.interacted
                    )
                case let .timer(info):
                    TimerRow(info: info) {
                        actions.interacted()
                        actions.cancelTimer()
                    }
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

            if !hasTimer {
                TimerPresetsRow { duration in
                    actions.interacted()
                    actions.startTimer(duration)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct NothingPlayingSlot: View {
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.white.opacity(0.10))
                .frame(width: 38, height: 38)
                .overlay {
                    Image(systemName: MediaSymbols.musicNote)
                        .font(.system(size: 16, weight: .semibold))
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
        .frame(height: 52)
        .accessibilityElement(children: .combine)
    }
}

struct TimerRow: View {
    let info: TimerInfo
    let onCancel: () -> Void

    @State private var isCancelHovered = false

    init(info: TimerInfo, onCancel: @escaping () -> Void) {
        self.info = info
        self.onCancel = onCancel
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let remaining = info.remaining(at: ctx.date)
            let progress = info.totalDuration > 0 ? min(max(0, remaining / info.totalDuration), 1) : 0
            let timeText = ActivityFormat.timerExpanded(remaining)
            let title = info.label.isEmpty ? "Timer" : info.label

            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(Color.orange.opacity(0.25), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(Color.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: MediaSymbols.timer)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)

                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text(timeText)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.orange)

                Button(action: onCancel) {
                    Image(systemName: MediaSymbols.close)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.white.opacity(isCancelHovered ? 0.24 : 0.16)))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isCancelHovered = $0 }
                .accessibilityLabel("Cancel \(title)")
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
            .accessibilityElement(children: .contain)
        }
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
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text("Timer")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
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
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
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
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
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
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.green.opacity(isJoinHovered ? 0.34 : 0.24)))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isJoinHovered = $0 }
                .accessibilityLabel("Join \(title)")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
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
                    .padding(.vertical, 5)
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
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
    }
}
