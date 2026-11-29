import AppKit
import IslandCore
import SwiftUI

// M8: coding agents (Claude Code, Codex, scripts) as live activities.
// Colour carries state only — white working, orange needs you, green done, red failed — so the
// island stays monochrome until something actually wants attention.

extension AgentState {
    var isFinishedState: Bool { self == .done || self == .failed }

    var tint: Color {
        switch self {
        case .working: .white
        case .needsInput: .orange
        case .done: .green
        case .failed: .red
        }
    }
}

/// The agent's glyph, held steady; the right wing carries the breathing cue.
struct AgentGlyph: View {
    let session: AgentSession
    let size: CGFloat

    /// Optical sizing: the concave sparkle reads small, the wide </> reads large.
    private var opticalSize: CGFloat {
        switch session.kind { case .claude: size + 1; case .codex: size - 1; case .other: size - 0.5 }
    }

    var body: some View {
        Image(systemName: session.symbol)
            .font(.system(size: opticalSize, weight: .semibold))
            .foregroundStyle(session.state == .needsInput ? Color.orange : .white.opacity(0.92))
            .frame(width: size + 3)
            .accessibilityHidden(true)
    }
}

/// Counts up from the start of the current run: "12s", "4m", "1h 05m".
struct AgentElapsedLabel: View {
    let since: Date
    let size: CGFloat
    var opacity: Double = 0.92

    var body: some View {
        TimelineView(AgentElapsedSchedule(since: since)) { context in
            Text(AgentFormat.elapsed(max(0, context.date.timeIntervalSince(since))))
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(opacity))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText())
        }
    }
}

/// Right-wing status that mirrors the glyph's size: elapsed time, a breathing dot, or a result mark.
struct AgentTrailingIndicator: View {
    let session: AgentSession
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var dot: some View {
        ZStack {
            Circle().fill(Color.orange.opacity(0.22)).frame(width: size, height: size)
            Circle().fill(Color.orange).frame(width: size * 0.56, height: size * 0.56)
        }
    }

    var body: some View {
        switch session.state {
        case .working:
            AgentElapsedLabel(since: session.startedAt, size: size - 1.5)
        case .needsInput:
            if reduceMotion {
                dot
            } else {
                dot.phaseAnimator([false, true]) { content, bright in
                    content.scaleEffect(bright ? 1 : 0.88).opacity(bright ? 1 : 0.75)
                } animation: { _ in .easeInOut(duration: 1.1) }
            }
        case .done, .failed:
            Image(systemName: session.state == .done ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(session.state.tint)
                .transition(.scale.combined(with: .opacity))
        }
    }
}

struct AgentCompactView<TrailingAccessory: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: AgentSession
    let style: CompactStyle
    let notchWidth: CGFloat
    @ViewBuilder let trailingAccessory: () -> TrailingAccessory

    var body: some View {
        CompactAccessorySlotLayout(style: style, notchWidth: notchWidth, activityAccessibilityLabel: accessibilityText) {
            AgentGlyph(session: session, size: 13.5)
        } trailing: { hasAccessory in
            AgentTrailingIndicator(session: session, size: hasAccessory ? 13 : 14.5)
        } singleWing: {
            HStack(spacing: 4) {
                AgentGlyph(session: session, size: 11.5)
                AgentTrailingIndicator(session: session, size: 12.5)
            }
        } chin: {
            HStack(spacing: 5) {
                AgentGlyph(session: session, size: 11)
                Text(chinText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(session.state == .needsInput ? Color.orange : .white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                AgentTrailingIndicator(session: session, size: 12.5)
            }
            .padding(.horizontal, 6)
        } trailingAccessory: {
            trailingAccessory()
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: session.state)
    }

    private var chinText: String {
        session.state == .needsInput ? "\(session.displayName) needs you" : session.displayName
    }

    private var accessibilityText: String { AgentRow.statusText(session, now: Date()) }
}

/// The Now tab's agents: one grouped card (like an inset list) with a 36 pt line per agent and
/// hairline separators, so several agents cost little height next to the player. Two or more
/// finished agents fold into one summary line that expands on tap.
struct AgentGroupCard: View {
    let sessions: [AgentSession]
    /// Owned by the Now tab, which also counts the card's lines to decide the player's density.
    @Binding var expandFinished: Bool
    let onOpen: (AgentSession) -> Void
    /// Dismisses finished sessions as shown (the service skips any that restarted since).
    let onDismiss: ([AgentSession]) -> Void
    var onInteract: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = AgentGroupLayout(sessions: sessions, expandFinished: expandFinished)
        VStack(spacing: 0) {
            ForEach(Array(layout.rows.enumerated()), id: \.element.id) { index, session in
                if index > 0 { AgentSeparator() }
                AgentRow(session: session, onOpen: { onOpen(session) }, onDismiss: { onDismiss([session]) })
                    .transition(.opacity)
            }
            if !layout.folded.isEmpty {
                if !layout.rows.isEmpty { AgentSeparator() }
                AgentFinishedSummaryRow(sessions: layout.folded,
                                        onExpand: { onInteract(); expandFinished = true },   // pins a hover-opened island
                                        onClear: { onDismiss(layout.folded) })
                    .transition(.opacity)
            }
            if layout.hiddenCount > 0 {
                AgentSeparator(centered: true)
                Text("\(layout.hiddenCount) more \(layout.hiddenCount == 1 ? "agent" : "agents")")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: layout)
        .onChange(of: sessions.contains { $0.state.isFinishedState }) { _, anyFinished in
            if !anyFinished { expandFinished = false }   // fold again once the results are gone
        }
    }
}

private struct AgentSeparator: View {
    /// Above the centred "more" footer the hairline is symmetric; between rows it starts past the badge.
    var centered = false
    var body: some View {
        Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5)
            .padding(.leading, centered ? 8 : 42).padding(.trailing, 8)
    }
}

/// One agent line: glyph badge, project, the agent's name (or what it needs), then elapsed time,
/// a result mark or the Respond button. The whole line opens the agent's terminal or app.
struct AgentRow: View {
    let session: AgentSession
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @State private var hovered = false

    @FocusState private var dismissFocused: Bool

    static func statusText(_ s: AgentSession, now: Date) -> String {
        switch s.state {
        case .working: "\(s.displayName) · Working · \(AgentFormat.elapsed(max(0, now.timeIntervalSince(s.startedAt))))"
        case .needsInput: "\(s.displayName) · \(s.detail ?? "Waiting for you")"
        case .done, .failed: "\(s.displayName) · \(AgentFormat.finished(s))"
        }
    }

    private var urgent: Bool { session.state == .needsInput }
    private var title: String { session.project.isEmpty ? session.displayName : session.project }
    private var secondary: String {
        if urgent { return session.detail ?? "Waiting for you" }
        return session.project.isEmpty ? "" : session.displayName
    }

    var body: some View {
        HStack(spacing: 4) {
            openButton
            if session.state.isFinishedState {
                Button(action: onDismiss) {
                    Image(systemName: hovered || dismissFocused ? "xmark.circle.fill" :
                          session.state == .done ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(hovered || dismissFocused ? .white : session.state.tint)
                        .frame(width: ActivityMetrics.controlSize, height: ActivityMetrics.controlSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandPressButtonStyle())
                .focused($dismissFocused)
                .accessibilityLabel("Dismiss \(title)")
                .help("Dismiss \(title)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(hovered ? 0.06 : 0)))
        .onHover { hovered = $0 }
    }

    private var openButton: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(session.state == .working ? Color.white.opacity(0.10) : session.state.tint.opacity(0.18))
                    .frame(width: 22, height: 22)
                    .overlay {
                        Image(systemName: session.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(session.state == .working ? Color.white.opacity(0.9) : session.state.tint)
                    }
                    .padding(.trailing, 2)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                if !secondary.isEmpty {
                    Text(secondary)
                        .font(.system(size: 12))
                        .foregroundStyle(urgent ? Color.orange.opacity(0.9) : .white.opacity(0.5))
                        .truncationMode(.tail)
                }
                Spacer(minLength: 6)
                trailing
            }
            .lineLimit(1)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressButtonStyle())
        .accessibilityLabel(session.project.isEmpty ? session.displayName : "\(session.project), \(session.displayName)")
        .accessibilityValue(accessibilityState)
        .accessibilityHint(urgent ? "Opens \(session.displayName) to respond" : "Opens \(session.displayName)")
    }

    private var accessibilityState: String {
        switch session.state {
        case .working: "Working, \(AgentFormat.elapsed(max(0, Date().timeIntervalSince(session.startedAt))))"
        case .needsInput: session.detail ?? "Waiting for you"
        case .done, .failed: AgentFormat.finished(session)
        }
    }

    /// "1m 32s" for a success (the green check says done), "Failed · 2m" for a failure.
    private var resultText: String {
        let text = AgentFormat.finished(session)
        if session.state == .done, text.hasPrefix("Done \u{00B7} ") { return String(text.dropFirst(7)) }
        return text
    }

    @ViewBuilder private var trailing: some View {
        switch session.state {
        case .working:
            AgentElapsedLabel(since: session.startedAt, size: 12, opacity: 0.62)
                .fixedSize()
        case .needsInput:
            Text("Respond")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 10)
                .frame(minHeight: ActivityMetrics.controlSize)
                .background(Capsule().fill(Color.orange.opacity(hovered ? 0.32 : 0.22)))
                .fixedSize()
        case .done, .failed:
            Text(resultText)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize()
        }
    }
}

/// Two or more finished agents as one line: "2 finished" with their projects; tap to list them.
struct AgentFinishedSummaryRow: View {
    let sessions: [AgentSession]
    let onExpand: () -> Void
    let onClear: () -> Void
    @State private var hovered = false

    private var failedCount: Int { sessions.filter { $0.state == .failed }.count }
    private var names: String {
        sessions.map { $0.project.isEmpty ? $0.displayName : $0.project }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onExpand) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill((failedCount > 0 ? Color.red : .green).opacity(0.18))
                        .frame(width: 22, height: 22)
                        .overlay {
                            Image(systemName: failedCount > 0 ? "exclamationmark" : "checkmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(failedCount > 0 ? Color.red : .green)
                        }
                        .padding(.trailing, 2)
                    Text("\(sessions.count) finished")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .layoutPriority(1)
                    Text(failedCount > 0 ? "\(failedCount) failed · \(names)" : names)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                        .truncationMode(.tail)
                    Spacer(minLength: 6)
                }
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(sessions.count) agents finished: \(names)")
            .accessibilityHint("Shows each agent")

            Button(action: onClear) {
                Text("Clear")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .frame(minHeight: ActivityMetrics.controlSize)
                    .background(Capsule().fill(.white.opacity(hovered ? 0.18 : 0.12)))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressButtonStyle())
            .accessibilityLabel("Clear finished agents")
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(hovered ? 0.06 : 0)))
        .onHover { hovered = $0 }
    }
}

/// The pop-up when an agent finishes: project first, like the rows; one line in the compact banner.
struct AgentFinishedRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: AgentSession
    let compact: Bool
    let iconSlotWidth: CGFloat

    private var title: String { session.project.isEmpty ? session.displayName : session.project }
    private var failed: Bool { session.state == .failed }

    var body: some View {
        HStack(spacing: 8) {
            if compact {
                Image(systemName: session.symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: iconSlotWidth)
                HStack(spacing: 5) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    Text(AgentFormat.finished(session)).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.6))
                }
                .lineLimit(1)
            } else {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.white.opacity(0.10))
                    .frame(width: 24, height: 24)
                    .overlay(Image(systemName: session.symbol).font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9)))
                    .frame(width: iconSlotWidth)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .lineLimit(1).truncationMode(.middle)
                    Text("\(session.displayName) · \(AgentFormat.finished(session))")
                        .font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            Image(systemName: failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: compact ? 14 : 16, weight: .semibold))
                .foregroundStyle(failed ? Color.red : .green)
                .symbolEffect(.bounce, value: reduceMotion ? nil : session.finishedAt)
                .accessibilityHidden(true)
        }
    }
}

/// Ticks only when the elapsed label can change: every second for the first minute, then on each
/// minute boundary measured from the start.
struct AgentElapsedSchedule: TimelineSchedule {
    let since: Date
    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next = startDate
        return AnyIterator {
            let current = next
            let elapsed = current.timeIntervalSince(since)
            if elapsed < 60 {
                next = current.addingTimeInterval(1)
            } else {
                let minutes = (elapsed / 60).rounded(.down) + 1
                next = since.addingTimeInterval(minutes * 60)
            }
            return current
        }
    }
}
