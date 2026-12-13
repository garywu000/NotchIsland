import AppKit
import IslandCore
import IslandPlatform
import SwiftUI
import UniformTypeIdentifiers

struct TransientView: View {
    let event: TransientEvent
    let controller: IslandController?
    let onDismiss: (() -> Void)?

    init(event: TransientEvent, controller: IslandController? = nil, onDismiss: (() -> Void)? = nil) {
        self.event = event
        self.controller = controller
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 32)
            if case let .screenshotTaken(url) = event {
                ScreenshotTransientContent(
                    url: url,
                    controller: controller,
                    onDismiss: dismissAction
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 82)
            } else {
                TransientContentRow(
                    event: event,
                    compactBanner: false,
                    controller: controller,
                    onDismiss: dismissAction
                )
                .padding(.horizontal, [.privacy, .systemAlert].contains(event.kind) ? 18 : 22)
                .padding(.bottom, [.privacy, .systemAlert].contains(event.kind) ? 4 : 3)
                .frame(height: event.kind.extraHeight).frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Pointer on an interactive pop-up: it waits for you (design review #2/#6).
        .onHover { hovering in if event.kind.acceptsClicks { controller?.send(.transientHover(hovering)) } }
        .accessibilityElement(children: event.kind.acceptsClicks ? .contain : .combine)
        .accessibilityLabel(TransientAnnouncement.text(for: event))
    }

    private func dismissAction() {
        if let onDismiss {
            onDismiss()
        } else {
            controller?.send(.escape)
        }
    }
}

struct TransientBanner: View {
    let event: TransientEvent
    let controller: IslandController?
    let onDismiss: (() -> Void)?

    init(event: TransientEvent, controller: IslandController? = nil, onDismiss: (() -> Void)? = nil) {
        self.event = event
        self.controller = controller
        self.onDismiss = onDismiss
    }

    private var bannerWidth: CGFloat {
        switch event.kind {
        case .volume, .brightness: 240
        case .systemAlert, .notification: 420
        case .capsLock, .spaceSwitch: 224
        case .copied: 132
        case .meeting: 360
        case .privacy: 288
        case .screenshot, .activity: 268
        default: 244
        }
    }

    var body: some View {
        TransientContentRow(
            event: event,
            compactBanner: true,
            controller: controller,
            onDismiss: {
                if let onDismiss {
                    onDismiss()
                } else {
                    controller?.send(.escape)
                }
            }
        )
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .frame(minWidth: 0, idealWidth: bannerWidth, maxWidth: bannerWidth)
        .frame(height: 28)
        .onHover { hovering in if event.kind.acceptsClicks { controller?.send(.transientHover(hovering)) } }
        .background(Capsule().fill(.white.opacity(0.08)))
        .accessibilityElement(children: event.kind.acceptsClicks ? .contain : .combine)
        .accessibilityLabel(TransientAnnouncement.text(for: event))
    }
}

enum TransientAnnouncement {
    static func text(for event: TransientEvent) -> String {
        switch event {
        case let .systemAlert(alert): return SystemAlertCopy.announcement(alert)
        case let .capsLock(on): return SystemAlertCopy.capsLock(on: on)
        case .copied: return "Copied"
        case let .appNotification(note):
            return [note.isCall ? "Call from \(note.title.isEmpty ? note.app : note.title)" : note.app,
                    note.isCall ? "" : note.title, note.body].filter { !$0.isEmpty }.joined(separator: ", ")
        case let .spaceSwitch(index, _, label): return SystemAlertCopy.spaceAnnouncement(index: index, label: label)
        case let .volume(level, muted):
            if level < 0 { return "Volume unavailable" }
            if muted || level <= 0.001 { return "Muted" }
            let pct = Int((min(max(0, level), 1) * 100).rounded())
            return "Volume \(pct) percent"

        case let .brightness(level):
            let pct = Int((min(max(0, level), 1) * 100).rounded())
            return "Brightness \(pct) percent"

        case let .charging(isCharging, percent):
            let pct = min(max(0, percent), 100)
            return isCharging ? "Charging, \(pct) percent" : "On Battery, \(pct) percent"

        case let .notice(title, _): return title
        case let .fullyCharged(percent):
            let pct = min(max(0, percent), 100)
            return "Fully Charged, \(pct) percent"

        case let .notCharging(percent):
            let pct = min(max(0, percent), 100)
            return "Not Charging, \(pct) percent"

        case let .lowBattery(percent):
            return "Low Battery, \(min(max(0, percent), 100)) percent"

        case let .bluetoothConnected(name, _, batteryPercent):
            let device = name.isEmpty ? "Bluetooth device" : name
            if let pct = batteryPercent {
                return "\(device) connected, \(min(max(0, pct), 100)) percent"
            }
            return "\(device) connected"

        case let .inputSource(name, shortName):
            let label = name.isEmpty ? shortName : name
            return label.isEmpty ? "Input source changed" : "Input source \(label)"

        case let .timerFinished(label):
            return label.isEmpty ? "Timer Done" : "Timer Done, \(label)"

        case .screenshotTaken:
            return "Screenshot captured. Drag anywhere or click to mark up."

        case let .meetingStarting(info):
            let title = info.title.isEmpty ? "Meeting" : info.title
            return "\(title) starting soon"

        case let .agentFinished(s): return "\(s.displayName) \(AgentFormat.finished(s))"
        case let .activityFinished(activity):
            let status = activity.state == .failed ? "failed" : "finished"
            if let subtitle = activity.subtitle, !subtitle.isEmpty {
                return "\(activity.title) \(status), \(subtitle)"
            }
            return "\(activity.title) \(status)"

        case let .captureStarted(start):
            return PrivacyCopy.announcement(for: start.presentationUsage)
        }
    }
}

private struct ScreenshotTransientContent: View {
    let url: URL
    /// Where the file is now: Keep moves it into Kept/, and every later action must follow it (Codex 0.9.0 sweep #16).
    @State private var movedURL: URL?
    private var current: URL { movedURL ?? url }
    let controller: IslandController?
    let onDismiss: () -> Void

    @State private var localKept: Bool?
    @State private var isKeepHovered = false
    @State private var isThumbnailHovered = false

    private var isKept: Bool {
        if let localKept { return localKept }
        return controller?.hub.screenshots.items.first(where: { $0.url == current })?.isKept ?? false
    }

    private var thumbnailImage: NSImage {
        if let service = controller?.hub.screenshots {
            return service.thumbnail(for: current)
        }
        return NSImage(contentsOf: current) ?? NSWorkspace.shared.icon(for: .image)
    }

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                Image(nsImage: thumbnailImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 84, height: 52)
                    .clipped()
            }
            .frame(width: 84, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(.white.opacity(isThumbnailHovered ? 0.34 : 0.16), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .overlay {
                if let service = controller?.hub.screenshots {
                    ScreenshotDragSource(
                        urls: [current],
                        service: service,
                        onDragBegan: onDismiss,
                        onClick: { _ in
                            service.markup(current)
                            onDismiss()
                        }
                    )
                } else {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            NSWorkspace.shared.open(current)
                            onDismiss()
                        }
                }
            }
            .onHover { isThumbnailHovered = $0 }
            .accessibilityLabel("Screenshot thumbnail")
            .accessibilityHint("Drag to share, or click to mark up")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Screenshot")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Button {
                        let next = !isKept
                        localKept = next
                        if next {
                            if let moved = controller?.hub.screenshots.keep(current) { movedURL = moved }
                        } else {
                            if let moved = controller?.hub.screenshots.unkeep(current) { movedURL = moved }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: isKept ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(isKept ? "Kept" : "Keep")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(
                            Capsule().fill(.white.opacity(isKept ? 0.24 : (isKeepHovered ? 0.20 : 0.12)))
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(IslandPressButtonStyle())
                    .onHover { isKeepHovered = $0 }
                    .accessibilityLabel(isKept ? "Unkeep screenshot" : "Keep screenshot")
                }

                Text("Drag anywhere · Click to mark up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct TransientContentRow: View {
    let event: TransientEvent
    let compactBanner: Bool
    let controller: IslandController?
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var timerPulse = false
    @State private var isJoinHovered = false
    @State private var isDismissHovered = false
    @State private var isKeepHovered = false
    @State private var isMuteHovered = false
    @State private var localScreenshotKept: Bool?
    @State private var muteError: String?

    private var iconSize: CGFloat { compactBanner ? 14 : 17 }
    private var iconSlotWidth: CGFloat { compactBanner ? 18 : 22 }
    private var titleSize: CGFloat { compactBanner ? 12 : 13 }

    var body: some View {
        Group {
            switch event {
            case let .volume(level, muted):
                if let controller, controller.hub.settings.perAppVolumeEnabled, compactBanner {
                    Button { controller.openTab(.audio) } label: { volumeRow(level: level, muted: muted) }.buttonStyle(.plain)
                } else { volumeRow(level: level, muted: muted) }
            case let .systemAlert(alert):
                SystemAlertRow(alert: alert, compact: compactBanner, hub: controller?.hub, onDismiss: onDismiss)
            case let .capsLock(on):
                CapsLockRow(on: on, compact: compactBanner)
            case let .copied(sequence):
                CopiedRow(sequence: sequence)
            case let .appNotification(note):
                NotificationRow(note: note, compact: compactBanner, hub: controller?.hub, onDismiss: onDismiss)
            case let .spaceSwitch(index, count, label):
                SpaceSwitchRow(index: index, count: count, label: label, compact: compactBanner)
            case let .brightness(level):
                brightnessRow(level: level)
            case let .charging(isCharging, percent):
                chargingRow(isCharging: isCharging, percent: percent)
            case let .notice(title, symbol):   // added by Claude (M3 review #5)
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: compactBanner ? 13 : 15, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    Text(title).font(.system(size: titleSize, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 0)
                }
            case let .fullyCharged(percent):
                fullyChargedRow(percent: percent)
            case let .notCharging(percent):
                notChargingRow(percent: percent)
            case let .lowBattery(percent):
                lowBatteryRow(percent: percent)
            case let .bluetoothConnected(name, symbol, batteryPercent):
                bluetoothRow(name: name, symbol: symbol, batteryPercent: batteryPercent)
            case let .inputSource(name, shortName):
                inputSourceRow(name: name, shortName: shortName)
            case let .timerFinished(label):
                timerFinishedRow(label: label)
            case let .screenshotTaken(url):
                screenshotBannerRow(url: url)
            case let .meetingStarting(info):
                meetingStartingRow(info: info)
            case let .agentFinished(session):
                AgentFinishedRow(session: session, compact: compactBanner, iconSlotWidth: iconSlotWidth)
            case let .activityFinished(activity):
                activityFinishedRow(activity: activity)
            case let .captureStarted(start):
                captureStartedRow(usage: start.presentationUsage)
            }
        }
        .onAppear { updateTimerPulse() }
        .onChange(of: event) { _, _ in
            localScreenshotKept = nil
            muteError = nil
            updateTimerPulse()
        }
    }

    private func updateTimerPulse() {
        guard event.kind == .timerFinished, !reduceMotion else {
            timerPulse = false
            return
        }
        timerPulse = false
        withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
            timerPulse = true
        }
    }

    // MARK: Volume & Brightness

    private func volumeRow(level: Double, muted: Bool) -> some View {
        let unavailable = level < 0
        let clamped = min(max(0, level), 1)
        let isSilent = unavailable || muted || clamped <= 0.001
        let symbol: String = if isSilent {
            MediaSymbols.speakerMuted
        } else if clamped < 0.34 {
            MediaSymbols.speakerWave1
        } else if clamped < 0.67 {
            MediaSymbols.speakerWave2
        } else {
            MediaSymbols.speakerWave3
        }

        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white.opacity(isSilent ? 0.55 : 1.0))
                .frame(width: iconSlotWidth)
            LevelCapsuleBar(level: isSilent ? 0 : clamped, dimmed: unavailable, height: compactBanner ? 5 : 6)
        }
    }

    private func brightnessRow(level: Double) -> some View {
        let clamped = min(max(0, level), 1)
        let symbol = clamped < 0.30 ? MediaSymbols.sunMin : MediaSymbols.sunMax
        let scale: CGFloat = reduceMotion ? 1.0 : (0.88 + 0.16 * clamped)
        let rotation: Double = reduceMotion ? 0 : (45 * clamped)

        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white)
                .scaleEffect(scale)
                .rotationEffect(.degrees(rotation))
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.9), value: clamped)
                .frame(width: iconSlotWidth)
            LevelCapsuleBar(level: clamped, dimmed: false, height: compactBanner ? 5 : 6)
        }
    }

    // MARK: Power

    private func chargingRow(isCharging: Bool, percent: Int) -> some View {
        let pct = min(max(0, percent), 100)
        return HStack(spacing: 8) {
            Image(systemName: isCharging ? MediaSymbols.bolt : MediaSymbols.battery(for: pct))
                .font(.system(
                    size: isCharging ? iconSize : (compactBanner ? 13 : 16),
                    weight: isCharging ? .semibold : .regular
                ))
                .foregroundStyle(isCharging ? .green : .white)
                .frame(width: iconSlotWidth)

            Text(isCharging ? "Charging" : "On Battery")
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text("\(pct)%")
                .font(.system(size: titleSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isCharging ? .green : .white.opacity(0.75))
        }
    }

    private func fullyChargedRow(percent: Int) -> some View {
        let pct = min(max(0, percent), 100)
        return HStack(spacing: 8) {
            Image(systemName: MediaSymbols.battery100Bolt)
                .font(.system(size: compactBanner ? 13 : 16, weight: .medium))
                .foregroundStyle(.green)
                .frame(width: compactBanner ? 20 : 24)

            Text("Fully Charged")
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text("\(pct)%")
                .font(.system(size: titleSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.green)
        }
    }

    private func notChargingRow(percent: Int) -> some View {
        let pct = min(max(0, percent), 100)
        return HStack(spacing: 8) {
            Image(systemName: MediaSymbols.powerplug)
                .font(.system(size: compactBanner ? 13 : 15.5, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: iconSlotWidth)

            Text("Not Charging")
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text("\(pct)%")
                .font(.system(size: titleSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private func lowBatteryRow(percent: Int) -> some View {
        let pct = min(max(0, percent), 100)
        return HStack(spacing: 8) {
            Image(systemName: pct <= 5 ? MediaSymbols.battery0 : MediaSymbols.battery25)
                .font(.system(size: compactBanner ? 13 : 16, weight: .regular))
                .foregroundStyle(.red)
                .frame(width: iconSlotWidth)

            Text("Low Battery")
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text("\(pct)%")
                .font(.system(size: titleSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.red)
        }
    }

    // MARK: Bluetooth

    private func bluetoothRow(name: String, symbol: String, batteryPercent: Int?) -> some View {
        let validSymbol = (!symbol.isEmpty && NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)
            ? symbol
            : MediaSymbols.bluetoothFallback

        return HStack(spacing: 8) {
            Image(systemName: validSymbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: iconSlotWidth)

            Text(name.isEmpty ? "Bluetooth" : name)
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            if let pct = batteryPercent {
                let clamped = min(max(0, pct), 100)
                HStack(spacing: 4) {
                    Text("\(clamped)%")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))
                    Image(systemName: MediaSymbols.battery(for: clamped))
                        .font(.system(size: compactBanner ? 12 : 14, weight: .regular))
                        .foregroundStyle(clamped <= 20 ? .red : .green)
                }
            } else {
                Text("Connected")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.60))
            }
        }
    }

    // MARK: Input Source

    private func inputSourceRow(name: String, shortName: String) -> some View {
        let badge = shortName.isEmpty ? String(name.prefix(2)).uppercased() : shortName
        let resolvedBadge = badge.isEmpty ? "A" : badge
        let resolvedName = name.isEmpty ? resolvedBadge : name

        return HStack(spacing: 9) {
            Text(resolvedBadge)
                .font(.system(size: compactBanner ? 11 : 12.5, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: compactBanner ? 18 : 22).frame(height: compactBanner ? 17 : 20)
                .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(.white.opacity(0.18)))

            Text(resolvedName)
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)
        }
    }

    // MARK: Timer Done

    private func timerFinishedRow(label: String) -> some View {
        let closeSize: CGFloat = compactBanner ? 18 : 20
        return HStack(spacing: 8) {
            Image(systemName: MediaSymbols.timer)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.orange)
                .scaleEffect(timerPulse && !reduceMotion ? 1.10 : 1.0)
                .frame(width: iconSlotWidth)

            HStack(spacing: 6) {
                Text("Timer Done")
                    .font(.system(size: titleSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: MediaSymbols.close)
                .font(.system(size: compactBanner ? 8.5 : 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.60))
                .frame(width: closeSize, height: closeSize)
                .background(Circle().fill(.white.opacity(0.12)))
                .accessibilityHidden(true)
        }
    }

    // MARK: Screenshot (Banner)

    private func screenshotBannerRow(url: URL) -> some View {
        let isKept = localScreenshotKept
            ?? controller?.hub.screenshots.items.first(where: { $0.url == url })?.isKept
            ?? false
        let thumb: NSImage = controller?.hub.screenshots.thumbnail(for: url)
            ?? NSImage(contentsOf: url)
            ?? NSWorkspace.shared.icon(for: .image)

        return HStack(spacing: 7) {
            Image(nsImage: thumb)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 24, height: 15)
                .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                .overlay {
                    if let service = controller?.hub.screenshots {
                        ScreenshotDragSource(
                            urls: [url],
                            service: service,
                            onDragBegan: onDismiss,
                            onClick: { _ in service.markup(url) }
                        )
                    }
                }

            Text("Screenshot")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 6)

            Button {
                let next = !isKept
                localScreenshotKept = next
                if next {
                    controller?.hub.screenshots.keep(url)
                } else {
                    controller?.hub.screenshots.unkeep(url)
                }
            } label: {
                Text(isKept ? "Kept" : "Keep")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(height: 18)
                    .background(Capsule().fill(.white.opacity(isKept ? 0.24 : (isKeepHovered ? 0.20 : 0.14))))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressButtonStyle())
            .onHover { isKeepHovered = $0 }
        }
    }

    // MARK: Meeting Starting

    private func meetingStartingRow(info: CalendarEventInfo) -> some View {
        let title = info.title.isEmpty ? "Meeting" : info.title
        let closeSize: CGFloat = compactBanner ? 18 : 20

        return TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let countdown = meetingCountdownText(start: info.start, now: ctx.date)

            HStack(spacing: 7) {
                Circle()
                    .fill(info.calendarColor.swiftUIColor)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.system(size: compactBanner ? 11.5 : 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(countdown)
                    .font(.system(size: compactBanner ? 11 : 11.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
                    .fixedSize()

                Spacer(minLength: 4)

                if let controller, controller.hub.settings.cameraNotesAutoPromoteInMeetings, info.joinURL != nil {
                    NotesChip {
                        if let agenda = AgendaCleaner.clean(info.notes) { controller.hub.cameraNotes.selectScratch(agenda, title: "Calendar Agenda") }
                        controller.openTab(.notes)
                    }
                }
                if let joinURL = info.joinURL {
                    Button {
                        if let controller {
                            controller.hub.join(joinURL)
                        } else {
                            SafeURLOpener.openMeeting(joinURL, calendar: CalendarService())
                        }
                        onDismiss()
                    } label: {
                        Text("Join")
                            .font(.system(size: compactBanner ? 11 : 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, compactBanner ? 9 : 11)
                            .frame(height: compactBanner ? 20 : 22)
                            .background(Capsule().fill(Color.green.opacity(isJoinHovered ? 0.88 : 1.0)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(IslandPressButtonStyle())
                    .onHover { isJoinHovered = $0 }
                    .accessibilityLabel("Join \(title)")
                }

                Button(action: onDismiss) {
                    Image(systemName: MediaSymbols.close)
                        .font(.system(size: compactBanner ? 8 : 8.5, weight: .bold))
                        .foregroundStyle(.white.opacity(isDismissHovered ? 0.90 : 0.60))
                        .frame(width: closeSize, height: closeSize)
                        .background(Circle().fill(.white.opacity(isDismissHovered ? 0.22 : 0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isDismissHovered = $0 }
                .accessibilityLabel("Dismiss meeting alert")
            }
        }
    }

    private func meetingCountdownText(start: Date, now: Date) -> String {
        let delta = start.timeIntervalSince(now)
        if delta <= 45 { return "now" }
        let mins = max(1, Int(ceil(delta / 60)))
        return "in \(mins) min"
    }

    // MARK: Activity Finished

    private func activityFinishedRow(activity: ExternalActivity) -> some View {
        let validSymbol = (!activity.symbol.isEmpty
            && NSImage(systemSymbolName: activity.symbol, accessibilityDescription: nil) != nil)
            ? activity.symbol
            : MediaSymbols.bolt
        let failed = activity.state == .failed
        let statusSymbol = failed ? "xmark.circle.fill" : "checkmark.circle.fill"
        let statusColor: Color = failed ? .red : .green

        return HStack(spacing: 8) {
            Image(systemName: validSymbol)
                .font(.system(size: compactBanner ? 13 : 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.90))
                .frame(width: iconSlotWidth)

            if compactBanner {
                HStack(spacing: 5) {
                    Text(activity.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let subtitle = activity.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.60))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0.5) {
                    Text(activity.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let subtitle = activity.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.60))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            Spacer(minLength: 6)

            Image(systemName: statusSymbol)
                .font(.system(size: compactBanner ? 14 : 16, weight: .semibold))
                .foregroundStyle(statusColor)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let openURL = activity.openURL {
                SafeURLOpener.openActivity(openURL)
            }
            onDismiss()
        }
    }

    // MARK: Privacy Capture Started

    private func captureStartedRow(usage: PrivacyUsage) -> some View {
        let primaryApp = PrivacyCopy.primaryApp(for: usage)
        let monitor = controller?.hub.privacy
        let isMuted = monitor?.microphoneMuted == true
        let badgeSize: CGFloat = compactBanner ? 18 : 28

        return HStack(spacing: compactBanner ? 8 : 10) {
            captureAppIcon(app: primaryApp, usage: usage, size: badgeSize)

            // Two short lines that fit 272 pt: who (confirmed mic app, else the camera guess marked "likely"),
            // then which devices, each in its iOS colour. The camera is never attributed with certainty.
            VStack(alignment: .leading, spacing: compactBanner ? 0.5 : 1.5) {
                let copy = PrivacyPresentation.popupCopy(usage)
                Text(copy.title).foregroundStyle(.white)
                HStack(spacing: 0) {
                    if let mic = copy.microphone { Text(mic).foregroundStyle(.orange) }
                    if copy.microphone != nil && copy.camera != nil { Text(" · ").foregroundStyle(.white.opacity(0.5)) }
                    if let cam = copy.camera { Text(cam).foregroundStyle(.green) }
                }
                .font(.system(size: compactBanner ? 10.5 : 11.5, weight: .medium))
            }
            .font(.system(size: compactBanner ? 11 : 13, weight: .semibold))
            .lineLimit(1)
            .truncationMode(.tail)

            Spacer(minLength: 6)

            if usage.microphoneOn {
                Button {
                    if monitor?.setMicrophoneMuted(!isMuted) != true {
                        muteError = isMuted ? "Couldn't unmute" : "Couldn't mute"
                    } else { muteError = nil }
                } label: {
                    Text(muteError ?? (isMuted ? "Muted" : "Mute"))
                        .font(.system(size: compactBanner ? 10.5 : 11, weight: .semibold))
                        .foregroundStyle(isMuted ? Color.black : Color.orange)
                        .padding(.horizontal, compactBanner ? 8 : 12)
                        .frame(height: compactBanner ? 18 : 26)
                        .background(
                            Capsule().fill(
                                isMuted
                                    ? Color.orange.opacity(isMuteHovered ? 0.88 : 1.0)
                                    : Color.orange.opacity(isMuteHovered ? 0.30 : 0.22)
                            )
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandPressButtonStyle())
                .disabled(monitor?.canMuteMicrophone != true)
                .task(id: muteError) {
                    guard muteError != nil else { return }
                    do { try await Task.sleep(for: .seconds(4)) } catch { return }
                    muteError = nil
                }
                .onHover { isMuteHovered = $0 }
                .accessibilityLabel(isMuted ? "Unmute microphone" : "Mute microphone")
            }
        }
    }

    @ViewBuilder
    private func captureAppIcon(app: CaptureApp?, usage: PrivacyUsage, size: CGFloat) -> some View {
        if let icon = PrivacyCopy.appIcon(for: app) {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityHidden(true)
        } else {
            let tint: Color = usage.cameraOn && !usage.microphoneOn ? .green : (usage.microphoneOn ? .orange : .red)
            let symbol = usage.cameraOn && !usage.microphoneOn ? "video.fill" : (usage.microphoneOn ? "mic.fill" : "record.circle")
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .fill(tint.opacity(0.22))
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: max(9.5, size * 0.50), weight: .semibold))
                        .foregroundStyle(tint)
                }
                .accessibilityHidden(true)
        }
    }
}

private struct LevelCapsuleBar: View {
    let level: Double
    let dimmed: Bool
    let height: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandAccent) private var accent

    var body: some View {
        let clamped = min(max(0, level), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(dimmed ? 0.15 : 0.20))
                if !dimmed && clamped > 0.001 {
                    Capsule()
                        .fill(accent.fill)
                        .frame(width: max(height, geo.size.width * clamped))
                        .frame(maxWidth: geo.size.width, alignment: .leading)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.90), value: clamped)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }
}

/// The ⌘C check as a 28 pt banner while the island is open.
private struct CopiedRow: View {
    let sequence: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stroke: CGFloat = 0

    var body: some View {
        HStack(spacing: 7) {
            CopiedCheck(stroke: stroke, size: 15)
            Text("Copied").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .task(id: sequence) {
            stroke = reduceMotion ? 1 : 0
            if !reduceMotion { withAnimation(.easeOut(duration: 0.28).delay(0.05)) { stroke = 1 } }
        }
    }
}
