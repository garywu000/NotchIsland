import AppKit
import IslandCore
import SwiftUI

// M8: coding agents (Claude Code, Codex, scripts) as live activities.
// Colour carries state only — white working, orange needs you, green done, red failed — so the
// island stays monochrome until something actually wants attention.

extension AgentState {
    /// Row order in the Now tab: what wants you first, then what is running, then results.
    var listRank: Int {
        switch self { case .needsInput: 0; case .working: 1; case .failed: 2; case .done: 3 }
    }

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
    @State private var breathe = false

    var body: some View {
        switch session.state {
        case .working:
            AgentElapsedLabel(since: session.startedAt, size: size - 1.5)
        case .needsInput:
            ZStack {
                Circle().fill(Color.orange.opacity(0.22)).frame(width: size, height: size)
                Circle().fill(Color.orange).frame(width: size * 0.56, height: size * 0.56)
            }
            .scaleEffect(breathe ? 1 : 0.88)
            .opacity(breathe ? 1 : 0.75)
                .onAppear {
                    guard !reduceMotion else { breathe = true; return }
                    withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { breathe = true }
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
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: session.state)
    }

    private var chinText: String {
        session.state == .needsInput ? "\(session.displayName) needs you" : session.displayName
    }

    private var accessibilityText: String { AgentRow.statusText(session, now: Date()) }
}

/// One agent in the Now tab, styled like the other activity rows (26 pt badge, 13.5 pt title).
struct AgentRow: View {
    let session: AgentSession
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @State private var hovered = false
    @State private var openHovered = false

    static func statusText(_ s: AgentSession, now: Date) -> String {
        switch s.state {
        case .working: "\(s.displayName) · Working · \(AgentFormat.elapsed(max(0, now.timeIntervalSince(s.startedAt))))"
        case .needsInput: "\(s.displayName) · \(s.detail ?? "Waiting for you")"
        case .done, .failed: "\(s.displayName) · \(AgentFormat.finished(s))"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(session.state == .working ? Color.white.opacity(0.10) : session.state.tint.opacity(0.18))
                .frame(width: 26, height: 26)
                .overlay {
                    Image(systemName: session.symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(session.state == .working ? Color.white.opacity(0.9) : session.state.tint)
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.project.isEmpty ? session.displayName : session.project)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Group {
                    if session.state == .working {
                        TimelineView(AgentElapsedSchedule(since: session.startedAt)) { context in
                            Text(Self.statusText(session, now: context.date))
                        }
                    } else {
                        Text(Self.statusText(session, now: .now))   // static: nothing counts
                    }
                }
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
                .contentTransition(.numericText())
            }
            Spacer(minLength: 8)

            if hovered && (session.state == .done || session.state == .failed) {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(.white.opacity(0.08)))
                }
                .buttonStyle(IslandPressButtonStyle())
                .transition(.opacity)
                .accessibilityLabel("Dismiss")
            }
            Button(action: onOpen) {
                let urgent = session.state == .needsInput
                Text(urgent ? "Respond" : "Open")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(urgent ? Color.orange : .white)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 66)
                    .frame(height: 24)
                    .background(Capsule().fill(urgent ? Color.orange.opacity(openHovered ? 0.32 : 0.22)
                                                      : Color.white.opacity(openHovered ? 0.22 : 0.14)))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressButtonStyle())
            .onHover { openHovered = $0 }
            .accessibilityLabel(session.state == .needsInput ? "Respond to \(session.displayName)" : "Open \(session.displayName)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovered = h } }
        .accessibilityElement(children: .contain)
    }
}

/// The pop-up when an agent finishes: project first, like the rows; one line in the compact banner.
struct AgentFinishedRow: View {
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
                .symbolEffect(.bounce, value: session.finishedAt)
                .accessibilityHidden(true)
        }
    }
}

extension Array where Element == AgentSession {
    var listOrdered: [AgentSession] {
        sorted { ($0.state.listRank, $1.updatedAt) < ($1.state.listRank, $0.updatedAt) }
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

/// The Now tab lists at most this many agents (most urgent first), then a quiet "N more" line,
/// so Quick Controls and the stats strip are never pushed out of the capped card.
enum AgentListLimit { static let visible = 3 }
