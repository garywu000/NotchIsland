import AppKit
import IslandCore
import SwiftUI

// M9a pop-ups: system alerts (hot, low memory, stuck app), Caps Lock and desktop switch.
// Layout follows the privacy pop-up: icon, two short lines, actions on the right; the banner variant is one 28 pt line.

extension SystemAlertCopy.Tint {
    var color: Color {
        switch self { case .orange: .orange; case .yellow: .yellow; case .red: .red }
    }
}

struct SystemAlertRow: View {
    let alert: SystemAlert
    let compact: Bool
    let hub: ActivityHub?
    let onDismiss: () -> Void

    @State private var hovered: SystemAlertCopy.Action?
    @State private var closeHovered = false

    private var badge: CGFloat { compact ? 18 : 28 }

    /// Focus can move while an alert waits in the queue: re-check at display time that Quit never targets
    /// the app in front (Codex receipt note).
    private var actions: [SystemAlertCopy.Action] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return SystemAlertCopy.actions(alert).filter { $0 != .quit || SystemAlertCopy.quitTarget(alert)?.pid != front }
    }

    var body: some View {
        HStack(spacing: compact ? 8 : 10) {
            icon
            if compact {
                Text(SystemAlertCopy.banner(alert))
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.tail)
            } else {
                VStack(alignment: .leading, spacing: 1.5) {
                    Group {
                        if case let .stuckApp(app, _) = alert, !SystemAlertCopy.stuckNameOnly(app) {
                            HStack(spacing: 0) {
                                Text(app.name).lineLimit(1).truncationMode(.tail)
                                Text(SystemAlertCopy.stuckAppReason).fixedSize()
                            }
                        } else {
                            Text(SystemAlertCopy.title(alert))
                        }
                    }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    Text(SystemAlertCopy.subtitle(alert))
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.62))
                }
                .lineLimit(1).truncationMode(.tail)
                .layoutPriority(1)   // the words matter more than the gap before the buttons
            }
            Spacer(minLength: 0)
            // The banner keeps only the safe action; Quit needs the room and the context of the full pop-up.
            ForEach(compact ? Array(actions.prefix(1)) : actions, id: \.self) { action in
                pill(action)
            }
            // A hairline and extra room keep Quit from sitting right against the close button (visual QA #1).
            if !compact && actions.contains(.quit) {
                Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 18)
            }
            closeButton
        }
        .contextMenu { if case let .stuckApp(app, _) = alert, app.bundleID != nil { ignoreButton(app) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SystemAlertCopy.announcement(alert))
        .accessibilityActions {
            if case let .stuckApp(app, _) = alert, app.bundleID != nil { ignoreButton(app) }
        }
    }

    @ViewBuilder private var icon: some View {
        let tint = SystemAlertCopy.tint(alert).color
        if case let .stuckApp(app, _) = alert, let image = appIcon(app) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                .frame(width: badge, height: badge)
                .overlay(alignment: .bottomTrailing) {
                    // Knockout ring so the flame reads on orange or red app icons (design review #12).
                    Image(systemName: "flame.fill")
                        .font(.system(size: compact ? 7 : 9.5, weight: .bold)).foregroundStyle(.orange)
                        .padding(compact ? 1.5 : 2)
                        .background(Circle().fill(.black))
                        .offset(x: compact ? 2 : 3, y: compact ? 2 : 3)
                }
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: compact ? 4.5 : 7, style: .continuous)
                .fill(tint.opacity(0.2))
                .frame(width: badge, height: badge)
                .overlay {
                    Image(systemName: SystemAlertCopy.symbol(alert))
                        .font(.system(size: compact ? 10 : 14, weight: .semibold)).foregroundStyle(tint)
                }
                .accessibilityHidden(true)
        }
    }

    private func pill(_ action: SystemAlertCopy.Action) -> some View {
        let quit = action == .quit
        let on = hovered == action
        return Button { perform(action) } label: {
            Text(SystemAlertCopy.label(action))
                .font(.system(size: compact ? 10.5 : 11, weight: .semibold))
                .foregroundStyle(quit ? Color(red: 1, green: 0.42, blue: 0.4) : .white)
                .fixedSize()
                .padding(.horizontal, compact ? 8 : 11)
                .frame(height: compact ? 18 : 26)
                .background(Capsule().fill(quit ? Color.red.opacity(on ? 0.3 : 0.2) : Color.white.opacity(on ? 0.2 : 0.13)))
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { hovered = $0 ? action : (hovered == action ? nil : hovered) }
        .accessibilityLabel(SystemAlertCopy.accessibilityLabel(action, alert: alert))
    }

    private func ignoreButton(_ app: AlertApp) -> some View {
        Button("Don’t Alert for \(app.name)") {
            hub?.ignoreAlerts(for: app)
            onDismiss()
        }
    }

    private var closeButton: some View {
        Button {
            hub?.acknowledgeAlert(alert)
            onDismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: compact ? 8.5 : 9.5, weight: .bold))
                .foregroundStyle(.white.opacity(closeHovered ? 0.95 : 0.6))
                .frame(width: compact ? 18 : 22, height: compact ? 18 : 22)
                .background(Circle().fill(.white.opacity(closeHovered ? 0.16 : 0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { closeHovered = $0 }
        .padding(.leading, 2)
        .accessibilityLabel("Dismiss alert")
    }

    private func perform(_ action: SystemAlertCopy.Action) {
        switch action {
        case .details: hub?.openActivityMonitor()
        case .show: if case let .stuckApp(app, _) = alert { hub?.showAlertApp(app) }
        case .quit:
            if let app = SystemAlertCopy.quitTarget(alert),
               app.pid != NSWorkspace.shared.frontmostApplication?.processIdentifier { hub?.quitAlertApp(app) }
        }
        hub?.acknowledgeAlert(alert)
        onDismiss()
    }

    private func appIcon(_ app: AlertApp) -> NSImage? {
        if let running = NSRunningApplication(processIdentifier: app.pid), let icon = running.icon { return icon }
        guard let id = app.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

struct CapsLockRow: View {
    let on: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: on ? "capslock.fill" : "capslock")
                .font(.system(size: compact ? 13 : 15, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                .frame(width: compact ? 18 : 22)
            Text(SystemAlertCopy.capsLock(on: on))
                .font(.system(size: compact ? 12 : 13, weight: .semibold)).foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
            // A dimmed dot when off keeps the two states the same shape (design review #13).
            Circle().fill(on ? Color.green : Color.white.opacity(0.18)).frame(width: 6, height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SystemAlertCopy.capsLock(on: on))
    }
}

struct SpaceSwitchRow: View {
    let index: Int
    let count: Int
    let label: String?
    let compact: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: compact ? 12 : 14, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                .frame(width: compact ? 18 : 22)
            Text(SystemAlertCopy.space(index: index, label: label))
                .font(.system(size: compact ? 12 : 13, weight: .semibold)).foregroundStyle(.white)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if SystemAlertCopy.spaceUsesDots(count: count) {
                HStack(spacing: 3.5) {
                    ForEach(1...count, id: \.self) { i in
                        Circle().fill(.white.opacity(i == index ? 0.95 : 0.25)).frame(width: 5, height: 5)
                    }
                }
            } else {
                Text("\(index) / \(count)")
                    .font(.system(size: compact ? 11 : 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SystemAlertCopy.spaceAnnouncement(index: index, label: label))
    }
}
