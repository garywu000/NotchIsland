import AppKit
import IslandCore
import IslandPlatform
import SwiftUI

struct NowPlayingCard: View {
    let info: NowPlayingInfo
    let send: (MediaCommand) -> Void
    let openApp: (String) -> Void
    let interacted: () -> Void
    let routes: AudioRouteService?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragFraction: Double?
    @State private var pendingSeek: (target: TimeInterval, until: Date)?
    @State private var isHoveringScrub = false
    @State private var isHoveringHeader = false

    init(info: NowPlayingInfo,
         send: @escaping (MediaCommand) -> Void,
         openApp: @escaping (String) -> Void,
         interacted: @escaping () -> Void,
         routes: AudioRouteService? = nil) {
        self.routes = routes
        self.info = info
        self.send = send
        self.openApp = openApp
        self.interacted = interacted
    }

    private var tint: Color {
        info.artworkTint?.vibrantTint ?? .white.opacity(0.85)
    }

    private var displayTitle: String {
        let trimmed = info.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return ArtworkView.appName(for: info.bundleID) ?? "Now Playing"
    }

    private var displayArtist: String? {
        let trimmed = info.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var canOpenSourceApp: Bool {
        if let id = info.bundleID, !id.isEmpty { return true }
        return false
    }

    var body: some View {
        // Proportions follow Apple's Dynamic Island player: artwork + stacked title/artist with a
        // tinted waveform, an inline time row, and a transport row centred on play/pause with
        // the output picker as the fourth evenly spaced slot.
        VStack(alignment: .leading, spacing: 0) {
            headerRow
                .padding(.top, 4)
            scrubSection
                .padding(.top, 12)
            transportRow
                .padding(.top, 6)
        }
        .onChange(of: info.title) { _, _ in
            dragFraction = nil
            pendingSeek = nil
        }
        .onChange(of: info.duration) { _, _ in
            dragFraction = nil
            pendingSeek = nil
        }
    }

    // MARK: Header (Artwork + Metadata + Waveform)

    private static let artworkSize: CGFloat = 52

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                if let bundleID = info.bundleID, !bundleID.isEmpty {
                    openApp(bundleID)
                }
            } label: {
                HStack(spacing: 12) {
                    ArtworkView(artwork: info.artwork, bundleID: info.bundleID,
                                size: Self.artworkSize, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        if let artist = displayArtist {
                            Text(artist)
                                .font(.system(size: 14))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
                .opacity(isHoveringHeader && canOpenSourceApp ? 0.85 : 1.0)
            }
            .buttonStyle(.plain)
            .disabled(!canOpenSourceApp)
            .onHover { isHoveringHeader = $0 }
            .accessibilityLabel(displayArtist.map { "\(displayTitle), \($0)" } ?? displayTitle)
            .accessibilityHint(canOpenSourceApp ? "Opens source app" : "")

            // Sits on the title line, like the reference, rather than the artwork centre.
            WaveformView(isPlaying: info.isPlaying, tint: tint, barWidth: 3, spacing: 2, maxHeight: 16)
                .offset(y: displayArtist == nil ? 0 : -8)
        }
        .frame(height: Self.artworkSize)
    }

    // MARK: Scrub Bar / Live Badge

    @ViewBuilder
    private var scrubSection: some View {
        if let duration = info.duration, duration > 0 {
            TimelineView(.periodic(from: .now, by: info.isPlaying ? 0.5 : 60)) { ctx in
                let currentElapsed = resolvedElapsed(at: ctx.date, duration: duration)
                let fraction = min(max(0, currentElapsed / duration), 1)
                let active = isHoveringScrub || dragFraction != nil
                let barHeight: CGFloat = active ? 7 : 5

                HStack(spacing: 9) {
                    Text(ActivityFormat.mediaTime(currentElapsed))
                        .frame(minWidth: 28, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(.white.opacity(0.18))
                                .frame(height: barHeight)
                            Capsule()
                                .fill(.white.opacity(active ? 0.95 : 0.6))
                                .frame(width: max(barHeight, geo.size.width * fraction), height: barHeight)
                                .frame(maxWidth: geo.size.width, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if dragFraction == nil { interacted() }
                                    dragFraction = min(max(0, value.location.x / max(1, geo.size.width)), 1)
                                }
                                .onEnded { value in
                                    let f = min(max(0, value.location.x / max(1, geo.size.width)), 1)
                                    let target = f * duration
                                    pendingSeek = (target: target, until: Date().addingTimeInterval(0.5))
                                    dragFraction = nil
                                    send(.seek(target))
                                }
                        )
                    }
                    .frame(height: 20)
                    .onHover { isHoveringScrub = $0 }
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.8), value: active)
                    .accessibilityElement()
                    .accessibilityLabel("Playback position")
                    .accessibilityValue("\(ActivityFormat.mediaTime(currentElapsed)) of \(ActivityFormat.mediaTime(duration))")
                    .accessibilityAdjustableAction { direction in
                        interacted()
                        let delta: TimeInterval = direction == .increment ? 10 : -10
                        let target = min(max(0, currentElapsed + delta), duration)
                        pendingSeek = (target: target, until: Date().addingTimeInterval(0.5))
                        send(.seek(target))
                    }
                    Text(ActivityFormat.mediaRemaining(max(0, duration - currentElapsed)))
                        .frame(minWidth: 28, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.55))
            }
        } else {
            HStack(spacing: 5) {
                Circle()
                    .fill(.red)
                    .frame(width: 6, height: 6)
                Text("LIVE")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.70))
            }
            .frame(height: 20)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Live broadcast")
        }
    }

    private func resolvedElapsed(at date: Date, duration: TimeInterval) -> TimeInterval {
        if let drag = dragFraction {
            return drag * duration
        }
        if let pending = pendingSeek, date < pending.until {
            return pending.target
        }
        return info.elapsed(at: date)
    }

    // MARK: Transport Controls

    /// Five evenly spaced slots centred on play/pause; the first is empty and the last holds the
    /// output picker, matching the reference's balance.
    private var transportRow: some View {
        GeometryReader { geo in
            let step = min(84, max(56, (geo.size.width - 40) / 4))
            let mid = geo.size.width / 2
            ZStack {
                TransportButton(symbol: MediaSymbols.previous, symbolSize: 20, hoverDiameter: 38,
                                label: "Previous Track", reduceMotion: reduceMotion) {
                    interacted()
                    send(.previous)
                }
                .position(x: mid - step, y: geo.size.height / 2)

                TransportButton(symbol: info.isPlaying ? MediaSymbols.pause : MediaSymbols.play,
                                symbolSize: 26, hoverDiameter: 44,
                                label: info.isPlaying ? "Pause" : "Play", reduceMotion: reduceMotion) {
                    interacted()
                    send(.togglePlayPause)
                }
                .position(x: mid, y: geo.size.height / 2)

                TransportButton(symbol: MediaSymbols.next, symbolSize: 20, hoverDiameter: 38,
                                label: "Next Track", reduceMotion: reduceMotion) {
                    interacted()
                    send(.next)
                }
                .position(x: mid + step, y: geo.size.height / 2)

                if let routes {
                    OutputRouteButton(service: routes, interacted: interacted)
                        .position(x: mid + 2 * step, y: geo.size.height / 2)
                }
            }
        }
        .frame(height: 40)
    }
}

private struct TransportButton: View {
    let symbol: String
    let symbolSize: CGFloat
    let hoverDiameter: CGFloat
    let label: String
    let reduceMotion: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 48, height: 40)
                .background {
                    Circle()
                        .fill(.white.opacity(isHovered ? 0.10 : 0))
                        .frame(width: hoverDiameter, height: hoverDiameter)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
        .accessibilityLabel(label)
    }
}

/// AirPlay-style output picker. Shows the current route's glyph when audio leaves the Mac.
private struct OutputRouteButton: View {
    let service: AudioRouteService
    let interacted: () -> Void
    @State private var isHovered = false

    private var current: AudioRoute? { service.routes.first(where: \.isCurrent) }
    private var isLocal: Bool { current.map { $0.kind == .builtInSpeaker } ?? true }

    var body: some View {
        Menu {
            Section("Audio Output") {
                ForEach(service.routes) { route in
                    Toggle(isOn: Binding(get: { route.isCurrent },
                                         set: { on in if on { interacted(); service.select(route.id) } })) {
                        Label(route.name, systemImage: route.symbol)
                    }
                }
            }
            Divider()
            Button("Sound Settings\u{2026}") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
        } label: {
            Image(systemName: isLocal ? "airplay.audio" : (current?.symbol ?? "airplay.audio"))
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(isLocal ? Color.white.opacity(0.6) : Color.accentColor)
                .frame(width: 40, height: 40)
                .background(Circle().fill(.white.opacity(isHovered ? 0.10 : 0)))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHovered = $0 }
        .simultaneousGesture(TapGesture().onEnded { interacted(); service.refresh() })   // pins a hover-opened island while the menu is open
        .accessibilityLabel("Audio output")
        .accessibilityValue(current?.name ?? "")
    }
}
