import AppKit
import IslandCore
import SwiftUI

extension QuickControl {
    var displayName: String {
        switch self {
        case .focus: "Focus"
        case .keepAwake: "Keep Awake"
        case .muteMicrophone: "Mute Microphone"
        case .darkMode: "Dark Mode"
        case .wifi: "Wi‑Fi"
        case .hideDesktopIcons: "Hide Desktop Icons"
        case .cameraNotes: "Camera Notes"
        case .lockScreen: "Lock Screen"
        }
    }

    var shortCaption: String {
        switch self {
        case .focus: "Focus"
        case .keepAwake: "Keep Awake"
        case .muteMicrophone: "Mute Mic"
        case .darkMode: "Dark Mode"
        case .wifi: "Wi‑Fi"
        case .hideDesktopIcons: "Desktop"
        case .cameraNotes: "Notes"
        case .lockScreen: "Lock"
        }
    }

    func symbol(isOn: Bool) -> String {
        switch self {
        case .focus: "moon.fill"
        case .keepAwake: isOn ? "cup.and.saucer.fill" : "cup.and.saucer"
        case .muteMicrophone: isOn ? "mic.slash.fill" : "mic.fill"
        case .darkMode: "circle.lefthalf.filled"
        case .wifi: isOn ? "wifi" : "wifi.slash"
        case .hideDesktopIcons: isOn ? "eye.slash.fill" : "square.grid.2x2"
        case .cameraNotes: "note.text"
        case .lockScreen: "lock.fill"
        }
    }
}

/// Control Center-style row of round 36 pt quick toggles at the bottom of the Now tab (height ≤ 52 pt).
struct QuickControlsRow: View {
    let states: [QuickControlState]
    let onToggle: (QuickControl) -> Void
    let onSelectKeepAwakeDuration: (Int) -> Void
    let onOpenSettings: (QuickControl) -> Void

    init(
        states: [QuickControlState],
        onToggle: @escaping (QuickControl) -> Void,
        onSelectKeepAwakeDuration: @escaping (Int) -> Void = { _ in },
        onOpenSettings: @escaping (QuickControl) -> Void = { _ in }
    ) {
        self.states = states
        self.onToggle = onToggle
        self.onSelectKeepAwakeDuration = onSelectKeepAwakeDuration
        self.onOpenSettings = onOpenSettings
    }

    var body: some View {
        if !states.isEmpty {
            HStack(spacing: 6) {
                ForEach(states, id: \.control) { state in
                    QuickControlButton(
                        state: state,
                        onToggle: { onToggle(state.control) },
                        onSelectKeepAwakeDuration: onSelectKeepAwakeDuration,
                        onOpenSettings: { onOpenSettings(state.control) }
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .overlay(alignment: .top) {
                if let error = states.compactMap(\.lastError).first {
                    Text(error)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                        .padding(4)
                        .background(.black, in: RoundedRectangle(cornerRadius: 5))
                        .offset(y: -18)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Quick controls")
        }
    }
}

private struct QuickControlButton: View {
    let state: QuickControlState
    let onToggle: () -> Void
    let onSelectKeepAwakeDuration: (Int) -> Void
    let onOpenSettings: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var suppressNextTap = false

    private var isAvailable: Bool {
        state.availability == .available
    }

    private var isUnavailable: Bool {
        if case .unavailable = state.availability { return true }
        return false
    }

    private var needsAttention: Bool {
        switch state.availability {
        case .needsSetup, .needsPermission: true
        case .available, .unavailable: false
        }
    }

    private var statusMessage: String? {
        switch state.availability {
        case .available: nil
        case let .needsSetup(msg), let .needsPermission(msg), let .unavailable(msg): msg
        }
    }

    private var caption: String {
        switch state.control {
        case .muteMicrophone:
            if state.availability == .unavailable("Mute state unavailable") { return "Mute" }
            return state.isOn ? "Mic Muted" : state.control.shortCaption
        case .keepAwake:
            return state.isOn ? Self.remainingText(until: state.endsAt, now: Date()) : state.control.shortCaption
        case .focus:
            if state.isOn, let detail = state.detail, !detail.isEmpty {
                return detail
            }
            return state.control.shortCaption
        default:
            return state.control.shortCaption
        }
    }

    private var circleFill: Color {
        if isUnavailable {
            return .white.opacity(0.06)
        }
        if needsAttention {
            return .white.opacity(isHovered ? 0.16 : 0.09)
        }
        if state.isOn {
            if state.control == .muteMicrophone { return .orange.opacity(isHovered ? 0.88 : 1.0) }
            // Keep Awake is a quiet, timed state: a soft fill with its arc instead of a solid disc.
            if state.control == .keepAwake { return .white.opacity(isHovered ? 0.22 : 0.16) }
            return .white.opacity(isHovered ? 0.92 : 1.0)
        }
        return .white.opacity(isHovered ? 0.18 : 0.11)
    }

    private var symbolForeground: Color {
        if isUnavailable {
            return .white.opacity(0.30)
        }
        if needsAttention {
            return .white.opacity(0.62)
        }
        if state.isOn {
            return state.control == .muteMicrophone || state.control == .keepAwake ? .white : .black
        }
        return .white.opacity(isHovered ? 0.96 : 0.86)
    }

    private var captionForeground: Color {
        if isUnavailable { return .white.opacity(0.30) }
        if state.isOn && isAvailable { return state.control == .muteMicrophone ? .orange : .white.opacity(0.90) }
        return .white.opacity(isHovered ? 0.78 : 0.56)
    }

    var body: some View {
        let baseButton = Button {
            if suppressNextTap {
                suppressNextTap = false
                return
            }
            switch state.availability {
            case .needsSetup: onOpenSettings()
            case .available, .needsPermission: onToggle()
            case .unavailable: break
            }
        } label: {
            VStack(spacing: 1) {
                ZStack {
                    Circle()
                        .fill(circleFill)
                        .frame(width: 36, height: 36)

                    Image(systemName: state.control.symbol(isOn: state.isOn && isAvailable))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(symbolForeground)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .symbolEffect(.bounce, options: .speed(1.4), value: reduceMotion ? false : state.isOn)
                }
                .overlay {
                    // Keep Awake: a thin arc on the button's own edge, centred at the top, that shortens
                    // evenly from both ends as the session runs out (same size as every other control).
                    if state.control == .keepAwake && state.isOn {
                        KeepAwakeRing(startedAt: state.startedAt, endsAt: state.endsAt, reduceMotion: reduceMotion)
                            .frame(width: 36, height: 36)
                            .transition(.opacity)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if needsAttention {
                        attentionBadge
                            .offset(x: 2, y: -1)
                    } else if state.control == .muteMicrophone && state.isLive && !state.isOn {
                        // The microphone is live right now (iPhone-style orange dot).
                        Circle().fill(.orange).frame(width: 7, height: 7)
                            .shadow(color: .orange.opacity(0.7), radius: 3)
                            .offset(x: 1, y: 1)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.78), value: state.isOn)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.isLive)
                .frame(width: 44, height: 44)

                Text(caption)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(captionForeground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
                    .frame(height: 11)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressButtonStyle())
        .disabled(isUnavailable)
        .onHover { isHovered = $0 }
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(accessibilityHint)

        if state.control == .keepAwake && isAvailable {
            baseButton
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                        suppressNextTap = true
                        presentKeepAwakeMenu()
                        DispatchQueue.main.async {
                            suppressNextTap = false
                        }
                    }
                )
                .contextMenu {
                    Button("30 Minutes") { onSelectKeepAwakeDuration(30) }
                    Button("1 Hour") { onSelectKeepAwakeDuration(60) }
                    Button("2 Hours") { onSelectKeepAwakeDuration(120) }
                    Button("Until Turned Off") { onSelectKeepAwakeDuration(0) }
                    if state.isOn {
                        Divider()
                        Button("Turn Off") { onToggle() }
                    }
                }
        } else {
            baseButton
        }
    }

    static func remainingText(until end: Date?, now: Date) -> String {
        guard let end else { return "On" }
        let minutes = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes >= 60 { return minutes % 60 == 0 ? "\(minutes / 60)h left" : "\(minutes / 60)h \(minutes % 60)m left" }
        return "\(minutes)m left"
    }

    private var attentionBadge: some View {
        ZStack {
            Circle()
                .fill(.black)
                .frame(width: 14, height: 14)
            Circle()
                .fill(.white.opacity(0.88))
                .frame(width: 11.5, height: 11.5)
            Image(systemName: "exclamationmark")
                .font(.system(size: 7.5, weight: .black))
                .foregroundStyle(.black)
        }
        .accessibilityHidden(true)
    }

    private var helpText: String {
        if let error = state.lastError { return error }
        if let statusMessage, !statusMessage.isEmpty {
            return statusMessage
        }
        if state.control == .keepAwake {
            if state.isOn, let detail = state.detail, !detail.isEmpty {
                return "Keep Awake (\(detail)) · Right-click or hold for duration"
            }
            return "Keep Awake · Right-click or hold for duration"
        }
        if let detail = state.detail, !detail.isEmpty {
            return "\(state.control.displayName) (\(detail))"
        }
        return state.control.displayName
    }

    private var accessibilityLabel: String {
        state.control.displayName
    }

    private var accessibilityValue: String {
        if let error = state.lastError { return error }
        switch state.availability {
        case .available:
            if state.control == .lockScreen { return "" }
            if state.isOn, let detail = state.detail, !detail.isEmpty {
                return "On, \(detail)"
            }
            return state.isOn ? "On" : "Off"
        case let .needsSetup(msg):
            return "Needs setup, \(msg)"
        case let .needsPermission(msg):
            return "Needs permission, \(msg)"
        case let .unavailable(msg):
            return "Unavailable, \(msg)"
        }
    }

    private var accessibilityHint: String {
        if case .needsSetup = state.availability { return "Opens Settings" }
        if case .needsPermission = state.availability { return "Retries permission, then opens Settings if needed" }
        if state.control == .keepAwake && isAvailable {
            return "Click to toggle, or right-click to choose duration"
        }
        return ""
    }

    private func presentKeepAwakeMenu() {
        let menu = NSMenu()
        let target = KeepAwakeMenuTarget(
            onSelectDuration: onSelectKeepAwakeDuration,
            onTurnOff: onToggle
        )
        let options: [(title: String, minutes: Int)] = [
            ("30 Minutes", 30),
            ("1 Hour", 60),
            ("2 Hours", 120),
            ("Until Turned Off", 0),
        ]
        for option in options {
            let item = NSMenuItem(
                title: option.title,
                action: #selector(KeepAwakeMenuTarget.selectDuration(_:)),
                keyEquivalent: ""
            )
            item.target = target
            item.tag = option.minutes
            menu.addItem(item)
        }
        if state.isOn {
            menu.addItem(.separator())
            let offItem = NSMenuItem(
                title: "Turn Off",
                action: #selector(KeepAwakeMenuTarget.turnOff(_:)),
                keyEquivalent: ""
            )
            offItem.target = target
            menu.addItem(offItem)
        }
        withExtendedLifetime(target) {
            _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }
}

@MainActor
private final class KeepAwakeMenuTarget: NSObject {
    let onSelectDuration: (Int) -> Void
    let onTurnOff: () -> Void

    init(onSelectDuration: @escaping (Int) -> Void, onTurnOff: @escaping () -> Void) {
        self.onSelectDuration = onSelectDuration
        self.onTurnOff = onTurnOff
    }

    @objc func selectDuration(_ sender: NSMenuItem) {
        onSelectDuration(sender.tag)
    }

    @objc func turnOff(_ sender: NSMenuItem) {
        onTurnOff()
    }
}

/// Remaining-time ring for Keep Awake; a faint full ring when it runs until turned off.
private struct KeepAwakeRing: View {
    let startedAt: Date?
    let endsAt: Date?
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            let fraction: Double = {
                guard let startedAt, let endsAt, endsAt > startedAt else { return 1 }
                return min(1, max(0, endsAt.timeIntervalSince(context.date) / endsAt.timeIntervalSince(startedAt)))
            }()
            ZStack {
                Circle().strokeBorder(.white.opacity(0.10), lineWidth: 1.5)
                // Rotated so 0.5 sits at the top: trimming 0.5 ± f/2 keeps the arc symmetric.
                Circle()
                    .inset(by: 0.75)
                    .trim(from: 0.5 - fraction / 2, to: 0.5 + fraction / 2)
                    .stroke(.white.opacity(endsAt == nil ? 0.45 : 0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: fraction)
            }
        }
        .accessibilityHidden(true)
    }
}
