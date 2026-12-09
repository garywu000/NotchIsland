import IslandCore
import IslandPlatform
import SwiftUI

/// The Simple layout (Settings → General): one calm card instead of tabs. The player always owns the left; the right
/// holds two widgets the user picks (top and bottom), like a pair of small widgets beside a media control.
struct SimpleLayoutView: View {
    let controller: IslandController
    /// Debug renders only: show these widgets instead of the saved choice.
    var topOverride: SimpleWidget? = nil
    var bottomOverride: SimpleWidget? = nil

    private var hub: ActivityHub { controller.hub }
    private func interacted() { controller.send(.backgroundTapped) }   // using a control pins a hover-opened island

    var body: some View {
        let settings = hub.settings
        HStack(alignment: .top, spacing: 16) {
            Group {
                if let info = nowPlaying {
                    // The same Apple-style player as the Now tab: artwork, title and waveform; a progress bar with
                    // elapsed and remaining time; transport with the AirPlay picker.
                    NowPlayingCard(info: info, send: { hub.send($0) }, openApp: { hub.openApp($0) },
                                   interacted: { interacted() }, routes: hub.audioRoutes, transportMinStep: 44)
                } else {
                    SimplePlayer(info: nil, send: { _ in }, openApp: { _ in })
                }
            }
            .frame(width: 224, alignment: .topLeading)
            Rectangle().fill(.white.opacity(0.08)).frame(width: 1).padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 10) {
                widget(topOverride ?? settings.simpleTopWidget)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                widget(bottomOverride ?? settings.simpleBottomWidget)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 22)
        .padding(.bottom, 2)
    }

    private var nowPlaying: NowPlayingInfo? {
        if case let .nowPlaying(info)? = hub.center.activities[.nowPlaying] { return info }
        return nil
    }

    @ViewBuilder private func widget(_ kind: SimpleWidget) -> some View {
        Group {
            switch kind {
            case .calendar:
                SimpleCalendarWidget(events: hub.todayEvents, connected: hub.calendarAccess == .granted,
                                     open: { interacted(); hub.openCalendar() },
                                     connect: { interacted(); hub.connectCalendar() })
            case .agents:
                SimpleAgentsWidget(sessions: hub.settings.agentsEnabled ? hub.agents.board.sessions : [])
            case .timer:
                SimpleTimerWidget(timer: timerInfo,
                                  start: { interacted(); hub.startTimer($0) },
                                  pauseResume: { interacted(); hub.pauseResumeTimer() },
                                  cancel: { interacted(); hub.cancelTimer() })
            case .battery:
                SimpleBatteryWidget(service: hub.systemStats,
                                    devices: hub.settings.deviceBatteries ? hub.deviceBatteries : nil)
            case .system:
                SimpleSystemWidget(service: hub.systemStats)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58, alignment: .topLeading)
    }

    private var timerInfo: TimerInfo? {
        if case let .timer(info)? = hub.center.activities[.timer] { return info }
        return nil
    }
}

// MARK: Player

private struct SimplePlayer: View {
    let info: NowPlayingInfo?
    let send: (MediaCommand) -> Void
    let openApp: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                if let id = info?.bundleID, !id.isEmpty { openApp(id) }
            } label: {
                Group {
                    if let info {
                        ArtworkView(artwork: info.artwork, bundleID: info.bundleID, size: 58, cornerRadius: 12)
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.white.opacity(0.08))
                            .overlay(Image(systemName: "music.note").font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.35)))
                            .frame(width: 58, height: 58)
                    }
                }
                .shadow(color: .black.opacity(0.5), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(info?.bundleID?.isEmpty != false)
            .help(info.flatMap { ArtworkView.appName(for: $0.bundleID) }.map { "Open \($0)" } ?? "")

            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1)

            HStack(spacing: 0) {
                control("backward.fill", size: 15, label: "Previous") { send(.previous) }
                Spacer(minLength: 0)
                control(info?.isPlaying == true ? "pause.fill" : "play.fill", size: 21,
                        label: info?.isPlaying == true ? "Pause" : "Play") { send(.togglePlayPause) }
                Spacer(minLength: 0)
                control("forward.fill", size: 15, label: "Next") { send(.next) }
            }
            .frame(width: 132)
            .disabled(info == nil)
            .opacity(info == nil ? 0.3 : 1)
        }
    }

    private var title: String {
        guard let info else { return "Not Playing" }
        let t = info.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? (ArtworkView.appName(for: info.bundleID) ?? "Now Playing") : t
    }

    private var subtitle: String {
        guard let info else { return "Play something to control it here" }
        let a = info.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? (ArtworkView.appName(for: info.bundleID) ?? " ") : a
    }

    private func control(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 34, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressButtonStyle())
        .accessibilityLabel(label)
    }
}

// MARK: Widgets

/// Small caps header shared by the widgets (the Calendar widget shows the date instead).
private struct WidgetHeader: View {
    let widget: SimpleWidget
    var body: some View {
        Label(widget.title, systemImage: widget.symbol)
            .font(.system(size: 10, weight: .semibold))
            .textCase(.uppercase)
            .foregroundStyle(.white.opacity(0.45))
            .labelStyle(.titleAndIcon)
    }
}

private struct SimpleCalendarWidget: View {
    let events: [CalendarEventInfo]
    let connected: Bool
    let open: () -> Void
    let connect: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    if !connected {
                        Button("Connect Calendar", action: connect)
                            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(.blue)
                        Text("Shows today's events here.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                    } else if events.isEmpty {
                        Text("No more events today").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                    } else {
                        ForEach(events.prefix(2), id: \.id) { event in
                            Button(action: open) { row(event, now: ctx.date) }.buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: -2) {
                    Text(ctx.date, format: .dateTime.weekday(.abbreviated))
                        .font(.system(size: 10, weight: .bold)).textCase(.uppercase).foregroundStyle(.red)
                    Text(ctx.date, format: .dateTime.day())
                        .font(.system(size: 28, weight: .light)).monospacedDigit().foregroundStyle(.white)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func row(_ e: CalendarEventInfo, now: Date) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(red: e.calendarColor.r, green: e.calendarColor.g, blue: e.calendarColor.b))
                .frame(width: 3, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(e.title.isEmpty ? "Event" : e.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                Text(e.start <= now ? "Now – \(e.end.formatted(date: .omitted, time: .shortened))"
                     : "\(e.start.formatted(date: .omitted, time: .shortened)) – \(e.end.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)).monospacedDigit()
            }
            .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

private struct SimpleAgentsWidget: View {
    let sessions: [AgentSession]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(widget: .agents)
            if sessions.isEmpty {
                Text("Nothing running").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
            } else {
                ForEach(ordered.prefix(2)) { s in
                    HStack(spacing: 6) {
                        Image(systemName: s.kind == .codex ? "chevron.left.forwardslash.chevron.right" : "sparkle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(s.kind == .codex ? Color.white.opacity(0.8) : Color(red: 0.85, green: 0.47, blue: 0.34))
                            .frame(width: 14)
                        Text(s.project.isEmpty ? s.displayName : s.project)
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(state(s).text).font(.system(size: 11, weight: .medium)).foregroundStyle(state(s).color)
                    }
                }
            }
        }
    }

    /// Needs-input first (it's waiting on you), then working, then finished.
    private var ordered: [AgentSession] {
        func rank(_ s: AgentSession) -> Int { switch s.state { case .needsInput: 0; case .working: 1; case .failed: 2; case .done: 3 } }
        return sessions.sorted { (rank($0), $1.updatedAt) < (rank($1), $0.updatedAt) }
    }

    private func state(_ s: AgentSession) -> (text: String, color: Color) {
        switch s.state {
        case .working: ("Working", .white.opacity(0.55))
        case .needsInput: ("Needs you", .orange)
        case .done: ("Done", .green)
        case .failed: ("Stopped", .red)
        }
    }
}

private struct SimpleTimerWidget: View {
    let timer: TimerInfo?
    let start: (TimeInterval) -> Void
    let pauseResume: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(widget: .timer)
            if let timer {
                HStack(spacing: 10) {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(Self.clock(timer.remaining(at: ctx.date)))
                            .font(.system(size: 24, weight: .medium)).monospacedDigit()
                            .foregroundStyle(timer.pausedRemaining == nil ? Color.orange : Color.white.opacity(0.55))
                    }
                    Spacer(minLength: 0)
                    round(timer.pausedRemaining == nil ? "pause.fill" : "play.fill",
                          label: timer.pausedRemaining == nil ? "Pause timer" : "Resume timer", action: pauseResume)
                    round("xmark", label: "Cancel timer", action: cancel)
                }
            } else {
                HStack(spacing: 6) {
                    ForEach([5, 15, 25], id: \.self) { m in
                        Button { start(Double(m) * 60) } label: {
                            Text("\(m) min").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(.orange.opacity(0.16)))
                        }
                        .buttonStyle(IslandPressButtonStyle())
                    }
                }
            }
        }
    }

    private func round(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Circle().fill(.white.opacity(0.14)))
        }
        .buttonStyle(IslandPressButtonStyle())
        .accessibilityLabel(label)
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct SimpleBatteryWidget: View {
    let service: SystemStatsService
    var devices: DeviceBatteryService? = nil

    var body: some View {
        let snap = service.snapshot
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(widget: .battery)
            if let level = snap.battery {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(level)%").font(.system(size: 24, weight: .medium)).monospacedDigit().foregroundStyle(.white)
                    Image(systemName: snap.isCharging == true ? "battery.100percent.bolt" : Self.symbol(level))
                        .font(.system(size: 16)).symbolRenderingMode(.hierarchical)
                        .foregroundStyle(level <= 20 && snap.isCharging != true ? Color.red : Color.green)
                    Spacer(minLength: 0)
                    Text(detail(snap)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
            } else {
                Text("No battery").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
            }
            if let devices { SimpleDeviceLine(service: devices) }
        }
        .onAppear { service.addViewer() }
        .onDisappear { service.removeViewer() }
    }

    private func detail(_ s: SystemSnapshot) -> String {
        if s.isCharged == true { return "Charged" }
        guard let m = s.batteryMinutes, m > 0 else { return s.isCharging == true ? "Charging" : "" }
        let time = m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
        return s.isCharging == true ? "\(time) to full" : "\(time) left"
    }

    static func symbol(_ level: Int) -> String {
        switch level { case ..<13: "battery.0percent"; case ..<38: "battery.25percent"; case ..<63: "battery.50percent"; case ..<88: "battery.75percent"; default: "battery.100percent" }
    }
}

/// Up to three accessories as icon + charge, under the Mac's own battery.
private struct SimpleDeviceLine: View {
    let service: DeviceBatteryService

    var body: some View {
        HStack(spacing: 10) {
            ForEach(service.devices.prefix(3)) { device in
                if let level = device.headline {
                    HStack(spacing: 3) {
                        Image(systemName: device.symbol).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                        Text("\(level)%").font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(level <= 20 ? Color.red : .white.opacity(0.85))
                    }
                    .fixedSize()
                    .help(DeviceBatteryRules.shortName(device.name))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(device.accessibilityText)
                }
            }
        }
        .frame(minHeight: service.devices.isEmpty ? 0 : 14)
        .onAppear { service.addViewer() }
        .onDisappear { service.removeViewer() }
    }
}

private struct SimpleSystemWidget: View {
    @Environment(\.islandAccent) private var accent
    let service: SystemStatsService

    var body: some View {
        let snap = service.snapshot
        VStack(alignment: .leading, spacing: 7) {
            WidgetHeader(widget: .system)
            meter("CPU", snap.cpu)
            meter("Memory", snap.memoryUsed)
        }
        .onAppear { service.addViewer() }
        .onDisappear { service.removeViewer() }
    }

    private func meter(_ name: String, _ value: Double?) -> some View {
        let v = min(1, max(0, value ?? 0))
        return HStack(spacing: 8) {
            Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6)).frame(width: 48, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(v > 0.85 ? Color.orange : accent.isClassic ? Color.white.opacity(0.85) : accent.fill).frame(width: g.size.width * v)
                }
            }
            .frame(height: 5)
            Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")
                .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.8)).frame(width: 34, alignment: .trailing)
        }
        .animation(.easeOut(duration: 0.4), value: v)
    }
}
