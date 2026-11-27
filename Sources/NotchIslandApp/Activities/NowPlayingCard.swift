import AppKit
import IslandCore
import SwiftUI

struct NowPlayingCard: View {
    let info: NowPlayingInfo
    let send: (MediaCommand) -> Void
    let openApp: (String) -> Void
    let interacted: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragFraction: Double?
    @State private var pendingSeek: (target: TimeInterval, until: Date)?
    @State private var isHoveringScrub = false
    @State private var isHoveringHeader = false

    init(info: NowPlayingInfo,
         send: @escaping (MediaCommand) -> Void,
         openApp: @escaping (String) -> Void,
         interacted: @escaping () -> Void) {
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
        VStack(alignment: .leading, spacing: 8) {
            headerRow
            scrubSection
                .padding(.top, 4)
            transportRow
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

    private var headerRow: some View {
        HStack(spacing: 14) {
            Button {
                if let bundleID = info.bundleID, !bundleID.isEmpty {
                    openApp(bundleID)
                }
            } label: {
                HStack(spacing: 14) {
                    artworkWithBadgeAndGlow
                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let artist = displayArtist {
                            Text(artist)
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
                .opacity(isHoveringHeader && canOpenSourceApp ? 0.88 : 1.0)
            }
            .buttonStyle(.plain)
            .disabled(!canOpenSourceApp)
            .onHover { isHoveringHeader = $0 }
            .accessibilityLabel(displayArtist.map { "\(displayTitle), \($0)" } ?? displayTitle)
            .accessibilityHint(canOpenSourceApp ? "Opens source app" : "")

            WaveformView(isPlaying: info.isPlaying, tint: tint, barWidth: 3, spacing: 2, maxHeight: 16)
                .padding(.trailing, 2)
        }
    }

    private var artworkWithBadgeAndGlow: some View {
        let artworkView = ArtworkView(artwork: info.artwork, bundleID: info.bundleID, size: 64, cornerRadius: 14)
        return artworkView
            .background {
                if info.artworkTint != nil {
                    RadialGradient(
                        stops: [
                            .init(color: tint.opacity(0.22), location: 0),
                            .init(color: tint.opacity(0.05), location: 0.50),
                            .init(color: .clear, location: 0.95),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: 92
                    )
                    .frame(width: 184, height: 184)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !artworkView.isAppIconFallback, let icon = ArtworkView.appIcon(for: info.bundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 16, height: 16)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(1.5)
                        .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(.black))
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        .offset(x: 2, y: 2)
                        .allowsHitTesting(false)
                }
            }
    }

    // MARK: Scrub Bar / Live Badge

    @ViewBuilder
    private var scrubSection: some View {
        if let duration = info.duration, duration > 0 {
            TimelineView(.periodic(from: .now, by: info.isPlaying ? 0.5 : 60)) { ctx in
                let currentElapsed = resolvedElapsed(at: ctx.date, duration: duration)
                let fraction = min(max(0, currentElapsed / duration), 1)
                let barHeight: CGFloat = (isHoveringScrub || dragFraction != nil) ? 6 : 4

                VStack(spacing: 0) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(.white.opacity(0.20))
                                .frame(height: barHeight)
                            Capsule()
                                .fill(.white)
                                .frame(width: max(barHeight, geo.size.width * fraction), height: barHeight)
                                .frame(maxWidth: geo.size.width, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if dragFraction == nil { interacted() }
                                    let f = min(max(0, value.location.x / max(1, geo.size.width)), 1)
                                    dragFraction = f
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
                    .frame(height: 24)
                    .padding(.vertical, -7)
                    .onHover { isHoveringScrub = $0 }
                    .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.75), value: barHeight)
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

                    HStack {
                        Text(ActivityFormat.mediaTime(currentElapsed))
                        Spacer()
                        Text(ActivityFormat.mediaRemaining(max(0, duration - currentElapsed)))
                    }
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 2)
                }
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
            .padding(.vertical, 4)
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

    private var transportRow: some View {
        HStack(spacing: 28) {
            TransportButton(
                symbol: MediaSymbols.previous,
                symbolSize: 20,
                hoverDiameter: 36,
                label: "Previous Track",
                reduceMotion: reduceMotion
            ) {
                interacted()
                send(.previous)
            }

            TransportButton(
                symbol: info.isPlaying ? MediaSymbols.pause : MediaSymbols.play,
                symbolSize: 26,
                hoverDiameter: 40,
                label: info.isPlaying ? "Pause" : "Play",
                reduceMotion: reduceMotion
            ) {
                interacted()
                send(.togglePlayPause)
            }

            TransportButton(
                symbol: MediaSymbols.next,
                symbolSize: 20,
                hoverDiameter: 36,
                label: "Next Track",
                reduceMotion: reduceMotion
            ) {
                interacted()
                send(.next)
            }
        }
        .frame(maxWidth: .infinity)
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
                .frame(width: 44, height: 36)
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
