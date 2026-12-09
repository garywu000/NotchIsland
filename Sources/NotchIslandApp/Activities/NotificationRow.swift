import AppKit
import IslandCore
import SwiftUI

/// Prototype: a macOS notification repeated in the island. App icon, "App · Title" over the message, and for a call,
/// Decline and Accept that press the real banner's buttons. Clicking the row opens it like the banner does.
struct NotificationRow: View {
    let note: MirroredNotification
    let compact: Bool
    let hub: ActivityHub?
    let onDismiss: () -> Void

    @State private var hovered: String?
    @State private var closeHovered = false

    private var badge: CGFloat { compact ? 18 : 28 }

    private var heading: String {
        if note.title.isEmpty || note.title == note.app { return note.groupLabel }
        // Compact rows have no second label, so a group from several people says so here (Codex review r1 #8).
        return compact ? "\(note.groupLabel) · \(note.title)" : note.title
    }

    var body: some View {
        HStack(spacing: compact ? 8 : 10) {
            Button(action: open) {
                HStack(spacing: compact ? 8 : 10) {
                    icon
                    if compact {
                        Text(note.body.isEmpty ? heading : "\(heading): \(note.body)")
                            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                            .lineLimit(1).truncationMode(.tail)
                    } else {
                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 5) {
                                Text(heading).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                    .layoutPriority(1)
                                if !note.title.isEmpty, note.title != note.app {
                                    Text(note.groupLabel).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                                }
                            }
                            if !note.body.isEmpty {
                                Text(note.body).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.66))
                            }
                        }
                        .lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .accessibilityLabel("Open \(note.app) notification")

            if note.additionalCount > 0 {
                Text(note.additionalCount >= 100 ? "99+" : "+\(note.additionalCount)")
                    .font(.system(size: compact ? 9 : 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.78))
                    .padding(.horizontal, 5)
                    .frame(height: compact ? 15 : 18)
                    .background(.white.opacity(0.11), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel(badgeLabel)
            }

            ForEach(note.actions, id: \.self) { action in pill(action) }
            closeButton
        }
        .accessibilityElement(children: .contain)
    }

    private var badgeLabel: String {
        let count = note.additionalCount >= 100 ? "At least 100" : "\(note.additionalCount)"
        if note.peopleCount > 1 { return "\(count) more from \(note.peopleCount) people in \(note.app)" }
        return "\(count) more from \(note.app)"
    }

    @ViewBuilder private var icon: some View {
        if let image = appIcon() {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                .frame(width: badge, height: badge)
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: compact ? 4.5 : 7, style: .continuous)
                .fill(.white.opacity(0.14))
                .frame(width: badge, height: badge)
                .overlay {
                    Image(systemName: note.isCall ? "phone.fill" : "bell.fill")
                        .font(.system(size: compact ? 10 : 13, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                }
                .accessibilityHidden(true)
        }
    }

    private func pill(_ action: String) -> some View {
        let accept = MirroredNotificationParser.isAccept(action)
        let on = hovered == action
        let name = MirroredNotificationParser.actionName(action)
        return Button {
            guard let hub else { return }
            let succeeded = hub.notificationMirror.perform(action, on: note)
            onDismiss()
            if !succeeded { hub.island?.showTransient(.notice(title: "Call action unavailable", symbol: "phone.fill")) }
        } label: {
            Image(systemName: accept ? "phone.fill" : "phone.down.fill")
                .font(.system(size: compact ? 9 : 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: compact ? 26 : 40, height: compact ? 18 : 26)
                .background(Capsule().fill((accept ? Color.green : Color.red).opacity(on ? 0.85 : 1)))
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { hovered = $0 ? action : (hovered == action ? nil : hovered) }
        .accessibilityLabel(name)
    }

    private var closeButton: some View {
        Button(action: onDismiss) {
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
        .accessibilityLabel("Dismiss notification")
    }

    private func open() {
        hub?.notificationMirror.open(note)
        onDismiss()
    }

    private func appIcon() -> NSImage? {
        if let id = note.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.runningApplications.first {
            note.matchesSource(name: $0.localizedName, bundleIdentifier: $0.bundleIdentifier)
        }?.icon
    }
}
