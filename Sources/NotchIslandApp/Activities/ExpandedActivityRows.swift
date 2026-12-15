import AppKit
import IslandCore
import IslandPlatform
import SwiftUI

@MainActor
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
    var openExternalURL: (URL) -> Void = { SafeURLOpener.openActivity($0) }
    var openMirror: (() -> Void)? = nil
    var togglePrivacyMute: (() -> Bool)? = nil
    var toggleQuickControl: ((QuickControl) -> Void)? = nil
    var setKeepAwakeDuration: ((Int) -> Void)? = nil
    var openSettings: ((SettingsSection?) -> Void)? = nil
}

private struct IdentifiedActivity: Identifiable {
    let id: String
    let activity: LiveActivity

    init(_ activity: LiveActivity) {
        self.activity = activity
        switch activity {
        case .nowPlaying:
            self.id = "nowPlaying"
        case let .timer(info):
            self.id = "timer:\(info.id.uuidString)"
        case let .upcomingEvent(info):
            self.id = "event:\(info.id)"
        case let .agent(s): self.id = "agent:\(s.id)" // M8 view: Claude
        case let .external(info):
            self.id = "external:\(info.id)"
        }
    }
}

struct NowTabView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandFinishedAgents = false
    let activities: [LiveActivity]
    let showCalendarConnect: Bool
    let showTimerPresets: Bool
    let actions: NowTabActions
    let controller: IslandController?
    let privacyUsage: PrivacyUsage?
    let canMutePrivacy: Bool?
    let quickControlStates: [QuickControlState]?
    let agentSessions: [AgentSession]?
    let systemStats: SystemStatsService?
    let deviceBatteries: DeviceBatteryService?

    init(
        activities: [LiveActivity],
        showCalendarConnect: Bool,
        showTimerPresets: Bool,
        actions: NowTabActions,
        controller: IslandController? = nil,
        privacyUsage: PrivacyUsage? = nil,
        canMutePrivacy: Bool? = nil,
        quickControlStates: [QuickControlState]? = nil,
        agentSessions: [AgentSession]? = nil,
        systemStats: SystemStatsService? = nil,
        deviceBatteries: DeviceBatteryService? = nil
    ) {
        self.activities = activities
        self.showCalendarConnect = showCalendarConnect
        self.showTimerPresets = showTimerPresets
        self.actions = actions
        self.controller = controller
        self.privacyUsage = privacyUsage
        self.canMutePrivacy = canMutePrivacy
        self.quickControlStates = quickControlStates
        self.agentSessions = agentSessions
        self.systemStats = systemStats
        self.deviceBatteries = deviceBatteries
    }

    private var resolvedPrivacyUsage: PrivacyUsage {
        if let privacyUsage { return privacyUsage }
        guard let controller, controller.hub.settings.privacyIndicatorEnabled else { return .none }
        return controller.hub.privacy.usage
    }

    private var resolvedAgentSessions: [AgentSession] {
        if let agentSessions { return agentSessions }
        return controller?.hub.agents.board.sessions ?? []
    }

    private var resolvedQuickControls: [QuickControlState] {
        if let quickControlStates { return quickControlStates }
        return controller?.hub.quickControls.states ?? []
    }

    private var notesAction: (() -> Void)? {
        guard let controller, controller.hub.notesPromoted else { return nil }
        return { controller.openTab(.notes) }
    }

    var body: some View {
        let hasNowPlaying = activities.contains { $0.kind == .nowPlaying }
        let hasTimer = activities.contains { $0.kind == .timer }
        let hasEvent = activities.contains { $0.kind == .upcomingEvent }
        let urgentEventFirst = activities.first?.kind == .upcomingEvent
        let privacy = resolvedPrivacyUsage
        let controls = resolvedQuickControls
        let agentSessions = resolvedAgentSessions
        // Busy: the player trades its tall layout for one line so the card fits without scrolling.
        let otherLines = (privacy.isEmpty ? 0 : 1)
            + activities.filter { [.timer, .upcomingEvent, .external].contains($0.kind) }.count
            + (agentSessions.isEmpty ? 0 : AgentGroupLayout(sessions: agentSessions, expandFinished: expandFinishedAgents).lineCount)
        let condensePlayer = NowTabDensity.condensePlayer(otherLines: otherLines)

        VStack(alignment: .leading, spacing: 8) {
            if let openMirror = actions.openMirror {
                HStack {
                    Spacer(minLength: 0)
                    MirrorHeaderButton {
                        actions.interacted()
                        openMirror()
                    }
                }
                .frame(minHeight: ActivityMetrics.controlSize)
            }

            if !privacy.isEmpty {
                PrivacyInUseRow(usage: privacy, canMute: canMutePrivacy ?? (controller?.hub.privacy.canMuteMicrophone == true), onNotes: notesAction) {
                    actions.interacted()
                    if let toggle = actions.togglePrivacyMute {
                        return toggle()
                    } else {
                        return controller?.hub.privacy.setMicrophoneMuted(!privacy.microphoneMuted) == true
                    }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if !hasNowPlaying && !urgentEventFirst {
                NothingPlayingSlot()
            }

            ForEach(activities.map(IdentifiedActivity.init)) { entry in
                switch entry.activity {
                case let .nowPlaying(info):
                    NowPlayingCard(
                        info: info,
                        send: actions.send,
                        openApp: actions.openApp,
                        interacted: actions.interacted,
                        routes: controller?.hub.audioRoutes,
                        condensed: condensePlayer
                    )
                    // During Focus the closed island leaves music out: say why, quietly (design review #10).
                    .overlay(alignment: .topTrailing) {
                        if controller?.hub.hidesNowPlayingForFocus == true {
                            Image(systemName: "moon.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color(red: 0.6, green: 0.55, blue: 1).opacity(0.85))
                                .padding(4)
                                .help("Hidden from the closed island during Focus")
                                .accessibilityLabel("Hidden from the closed island during Focus")
                        }
                    }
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
                        }, onNotes: notesAction,
                        onHide: controller.map { c in { actions.interacted(); c.hub.dismissMeeting(info) } }
                    )
                case .agent: EmptyView()   // every session is listed in the Agents block below
                case let .external(info):
                    ExternalActivityRow(info: info, onCancel: info.id == DropActionsController.activityID && info.isInternal == true
                                        ? controller.map { controller in { controller.hub.dropActions.cancel() } } : nil) { url in
                        actions.interacted()
                        actions.openExternalURL(url)
                    }
                }
            }

            // A meeting hidden from the closed island stays listed here, so it can be brought back.
            if let hidden = controller?.hub.dismissedMeeting, !hasEvent {
                EventRow(info: hidden, onJoin: { url in actions.interacted(); actions.join(url) },
                         onOpenCalendar: { actions.interacted(); actions.openCalendar() },
                         onShowAgain: { actions.interacted(); controller?.hub.restoreMeeting(hidden) })
                    .transition(.opacity)
            }

            if !agentSessions.isEmpty {
                AgentGroupCard(sessions: agentSessions, expandFinished: $expandFinishedAgents,
                               onOpen: { session in actions.interacted(); controller?.hub.agents.open(session) },
                               onDismiss: { shown in actions.interacted(); controller?.hub.agents.dismissFinished(shown) },
                               onInteract: actions.interacted)
                    .transition(.opacity.combined(with: .move(edge: .top)))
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

            if !controls.isEmpty {
                QuickControlsRow(
                    states: controls,
                    onToggle: { control in
                        actions.interacted()
                        if let toggle = actions.toggleQuickControl {
                            toggle(control)
                        } else if let service = controller?.hub.quickControls {
                            Task { await service.toggle(control) }
                        }
                    },
                    onSelectKeepAwakeDuration: { minutes in
                        actions.interacted()
                        if let setDuration = actions.setKeepAwakeDuration {
                            setDuration(minutes)
                        } else if let service = controller?.hub.quickControls {
                            Task { await service.toggle(.keepAwake) }
                        }
                    },
                    onOpenSettings: { _ in
                        actions.interacted()
                        if let openSettings = actions.openSettings {
                            openSettings(.quickControls)
                        } else {
                            NotificationCenter.default.post(
                                name: .notchIslandOpenSettings,
                                object: SettingsSection.quickControls
                            )
                        }
                    }
                )
                .padding(.top, 2)
            }

            if let controller, !controller.hub.settings.shortcutTiles.isEmpty {
                ShortcutTilesRow(tiles: controller.hub.settings.shortcutTiles) { tile in
                    actions.interacted()
                    return await controller.hub.quickControls.runShortcut(tile.name)
                }
                .padding(.top, 2)
            }

            if let stats = systemStats ?? controller.flatMap({ $0.hub.settings.systemStatsEnabled ? $0.hub.systemStats : nil }) {
                SystemStatsStrip(service: stats)
                    .padding(.top, 2)
            }

            if let batteries = deviceBatteries ?? controller.flatMap({ $0.hub.settings.deviceBatteries ? $0.hub.deviceBatteries : nil }) {
                DeviceBatteryStrip(service: batteries)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        // The in-use row slides in from the top; the card's own spring grows the island to match.
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: resolvedPrivacyUsage.isEmpty)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: condensePlayer)
        .onAppear {
            controller?.hub.refreshQuickControlsSoon()
        }
    }
}

private struct MirrorHeaderButton: View {
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("Mirror")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.white.opacity(isHovered ? 0.94 : 0.68))
            .padding(.horizontal, 8)
            .frame(minHeight: ActivityMetrics.controlSize)
            .background(Capsule().fill(.white.opacity(isHovered ? 0.16 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
        .help("Open Camera Mirror (⌥⌘M)")
        .accessibilityLabel("Open Camera Mirror")
    }
}

struct ExternalActivityRow: View {
    let info: ExternalActivity
    let onOpen: (URL) -> Void
    let onCancel: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpenHovered = false
    @State private var indeterminatePhase: CGFloat = -0.35

    init(info: ExternalActivity, onCancel: (() -> Void)? = nil,
         onOpen: @escaping (URL) -> Void = { SafeURLOpener.openActivity($0) }) {
        self.info = info
        self.onOpen = onOpen
        self.onCancel = onCancel
    }

    private var resolvedSymbol: String {
        (!info.symbol.isEmpty && NSImage(systemSymbolName: info.symbol, accessibilityDescription: nil) != nil)
            ? info.symbol
            : MediaSymbols.bolt
    }

    private var badgeFill: Color {
        switch info.state {
        case .running: .white.opacity(0.10)
        case .succeeded: .green.opacity(0.18)
        case .failed: .red.opacity(0.20)
        }
    }

    private var badgeTint: Color {
        switch info.state {
        case .running: .white.opacity(0.90)
        case .succeeded: .green
        case .failed: .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(badgeFill)
                    .frame(width: 26, height: 26)
                    .overlay {
                        Image(systemName: resolvedSymbol)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(badgeTint)
                    }
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let subtitle = info.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailingStatus

                if let onCancel {
                    Button("Cancel", action: onCancel)
                        .buttonStyle(.borderless)
                        .font(.system(size: 11.5, weight: .semibold))
                        .accessibilityLabel("Cancel \(info.title)")
                }

                if let openURL = info.openURL {
                    Button {
                        onOpen(openURL)
                    } label: {
                        Text("Open")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Capsule().fill(.white.opacity(isOpenHovered ? 0.22 : 0.14)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(IslandPressButtonStyle())
                    .onHover { isOpenHovered = $0 }
                    .accessibilityLabel("Open \(info.title)")
                }
            }

            if info.state == .running {
                progressBar
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white.opacity(0.06))
        )
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var trailingStatus: some View {
        switch info.state {
        case .running:
            if let progress = info.progress {
                let pct = Int((min(max(0, progress), 1) * 100).rounded())
                Text("\(pct)%")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.65))
            }
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.green)
                .accessibilityLabel("Succeeded")
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.red)
                .accessibilityLabel("Failed")
        }
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.14))

                if let progress = info.progress {
                    let clamped = min(max(0, progress), 1)
                    Capsule()
                        .fill(.white.opacity(0.88))
                        .frame(width: max(4, geo.size.width * clamped))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: clamped)
                } else {
                    let segmentWidth = max(28, geo.size.width * 0.30)
                    Capsule()
                        .fill(.white.opacity(0.70))
                        .frame(width: segmentWidth)
                        .offset(x: reduceMotion ? (geo.size.width - segmentWidth) / 2 : geo.size.width * indeterminatePhase)
                }
            }
            .clipShape(Capsule())
        }
        .frame(maxWidth: .infinity)
        .frame(height: 3.5)
        .onAppear {
            guard info.progress == nil, !reduceMotion else { return }
            indeterminatePhase = -0.35
            withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: false)) {
                indeterminatePhase = 1.05
            }
        }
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
    let onNotes: (() -> Void)?
    /// Hide from the closed island for the rest of the meeting (user, 2026-11-30).
    var onHide: (() -> Void)? = nil
    /// Already hidden: the row offers Show Again instead.
    var onShowAgain: (() -> Void)? = nil

    @State private var isRowHovered = false
    @State private var isJoinHovered = false
    @State private var isHideHovered = false

    init(info: CalendarEventInfo, onJoin: @escaping (URL) -> Void, onOpenCalendar: @escaping () -> Void, onNotes: (() -> Void)? = nil,
         onHide: (() -> Void)? = nil, onShowAgain: (() -> Void)? = nil) {
        self.info = info
        self.onJoin = onJoin
        self.onOpenCalendar = onOpenCalendar
        self.onNotes = onNotes
        self.onHide = onHide
        self.onShowAgain = onShowAgain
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

            if let onNotes { NotesChip(action: onNotes) }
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
            if let onShowAgain {
                Button(action: onShowAgain) {
                    Text("Show Again")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Capsule().fill(.white.opacity(isHideHovered ? 0.2 : 0.13)))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isHideHovered = $0 }
                .accessibilityLabel("Show \(title) in the closed island again")
            } else if let onHide {
                Button(action: onHide) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(isHideHovered ? 0.95 : 0.6))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.white.opacity(isHideHovered ? 0.16 : 0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isHideHovered = $0 }
                .help("Hide from the closed island until it ends")
                .accessibilityLabel("Hide \(title) from the closed island")
            }
        }
        .opacity(onShowAgain != nil ? 0.7 : 1)   // a hidden meeting reads as set aside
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
                    .frame(width: ActivityMetrics.controlSize, height: ActivityMetrics.controlSize)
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
