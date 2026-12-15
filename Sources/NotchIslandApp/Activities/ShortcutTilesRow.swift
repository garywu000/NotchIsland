import IslandCore
import SwiftUI

/// 0.10.0: your pinned Apple Shortcuts, one click each, under the quick controls in the Now tab. Same size and
/// shape as the quick controls; a tile spins while its shortcut runs, then shows a check or a warning.
struct ShortcutTilesRow: View {
    let tiles: [ShortcutTile]
    /// Runs the shortcut; true when it finished without an error.
    let run: (ShortcutTile) async -> Bool

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tiles) { tile in
                ShortcutTileButton(tile: tile, run: run)
                    .frame(maxWidth: .infinity)
            }
            // Keep tiles the same width as the quick controls above (four or more per row).
            ForEach(0..<max(0, 4 - tiles.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shortcuts")
    }
}

private struct ShortcutTileButton: View {
    let tile: ShortcutTile
    let run: (ShortcutTile) async -> Bool

    private enum Phase: Equatable { case idle, running, done, failed }
    @State private var phase = Phase.idle
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            guard phase != .running else { return }
            phase = .running
            Task {
                let ok = await run(tile)
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.78)) { phase = ok ? .done : .failed }
                try? await Task.sleep(for: .seconds(ok ? 1.2 : 2.5))
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { phase = .idle }
            }
        } label: {
            VStack(spacing: 1) {
                ZStack {
                    Circle()
                        .fill(.white.opacity(isHovered ? 0.22 : 0.16))
                        .frame(width: 36, height: 36)
                    switch phase {
                    case .running:
                        ProgressView().controlSize(.small).tint(.white)
                    case .done:
                        Image(systemName: "checkmark").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(.white)
                            .transition(.scale.combined(with: .opacity))
                    case .failed:
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.orange)
                            .transition(.scale.combined(with: .opacity))
                    case .idle:
                        Image(systemName: tile.symbol).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 44, height: 44)
                Text(phase == .failed ? "Failed" : tile.name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(phase == .failed ? Color.orange : .white.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity)
                    .frame(height: 11)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
        .help("Run “\(tile.name)”")
        .accessibilityLabel(tile.name)
        .accessibilityHint("Runs this shortcut")
        .accessibilityValue(phase == .running ? "Running" : phase == .failed ? "Failed" : "")
    }
}
