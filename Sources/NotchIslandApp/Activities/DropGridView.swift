import IslandCore
import SwiftUI

/// The action grid that blooms out of the notch while something is dragged toward it.
/// Motion: tiles arrive in a short wave radiating out from the camera as the island opens; the tile under
/// the drag lifts (1.05×, top-lit glass, one icon bounce on entry) while the others recede a little, and the
/// caption cross-fades to say exactly what a drop will do. Reduce Motion keeps only opacity changes.
struct DropGridView: View {
    let actions: [DropAction]
    let hover: Int?
    let count: Int
    let reduceMotion: Bool
    let keyboard: Bool

    @State private var arrived: Bool

    /// `animateIn: false` renders the settled grid (off-screen QA renders never run onAppear).
    init(actions: [DropAction], hover: Int?, count: Int, reduceMotion: Bool, animateIn: Bool = true, keyboard: Bool = false) {
        self.actions = actions; self.hover = hover; self.count = count; self.reduceMotion = reduceMotion
        self.keyboard = keyboard
        _arrived = State(initialValue: !animateIn)
    }

    private var hoverSpring: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.24, dampingFraction: 0.76)
    }

    /// Centre-out wave from the camera: columns further from the middle and the second row start later (max ~85 ms).
    private func arrivalDelay(_ index: Int) -> Double {
        let col = index % DropGridLayout.columns, row = index / DropGridLayout.columns
        return 0.025 + Double(abs(col - DropGridLayout.columns / 2)) * 0.018 + Double(row) * 0.024
    }

    var body: some View {
        let layout = DropGridLayout(count: actions.count)
        let hovered = hover.flatMap { actions.indices.contains($0) ? $0 : nil }
        ZStack(alignment: .topLeading) {
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                let frame = layout.frame(ofTile: index)
                DropTile(action: action, isDefault: index == 0, hovered: hovered == index,
                         receding: hovered != nil && hovered != index, reduceMotion: reduceMotion)
                    .position(x: frame.midX, y: frame.midY)
                    .zIndex(hovered == index ? 1 : 0)
                    .opacity(arrived ? 1 : 0)
                    .scaleEffect(arrived || reduceMotion ? 1 : 0.84, anchor: .top)
                    .offset(y: arrived || reduceMotion ? 0 : -8)
                    .animation(reduceMotion ? .easeOut(duration: 0.16)
                               : .spring(response: 0.28, dampingFraction: 0.82).delay(arrivalDelay(index)),
                               value: arrived)
            }
            caption(for: hovered.map { actions[$0] } ?? actions.first ?? DropAction(.shelf),
                    active: hovered != nil, destructive: hovered.map { actions[$0].kind == .trash } ?? false)
                .frame(width: DropGridLayout.width - 2 * DropGridLayout.padding, height: 18)
                // Centred in the band below the last row (8 pt above, 6 pt below) so a lifted tile never touches it.
                .position(x: DropGridLayout.width / 2, y: layout.height - 15)
                .opacity(arrived ? 1 : 0)
                .animation(.easeOut(duration: 0.16).delay(reduceMotion ? 0 : 0.07), value: arrived)
        }
        .frame(width: DropGridLayout.width, height: layout.height)
        .animation(hoverSpring, value: hover)
        .allowsHitTesting(false)
        .onAppear { arrived = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drop actions")
    }

    private func caption(for action: DropAction, active: Bool, destructive: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: action.symbol).font(.system(size: 11, weight: .semibold))
            Text(captionText(for: action)).monospacedDigit()
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(destructive ? Color(red: 1, green: 0.48, blue: 0.46) : .white.opacity(active ? 0.9 : 0.56))
        .lineLimit(1)
        .id(action.id)   // a new action cross-fades instead of re-typing in place
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 3)))
        // A plain ease for the text, so the tile spring never makes the caption bounce.
        .transaction { $0.animation = .easeOut(duration: reduceMotion ? 0.12 : 0.16) }
    }

    private func captionText(for action: DropAction) -> String {
        let files = count == 1 ? "1 file" : "\(count) files"
        let items = count == 1 ? "1 item" : "\(count) items"
        let images = count == 1 ? "1 image" : "\(count) images"
        switch action.kind {
        case .shelf: return keyboard ? "Keep \(items) on the Shelf" : "Drop to keep \(items) on the Shelf"
        case let .rename(_, folder): return folder == nil ? "Rename \(files)" : action.title
        case .moveTo: return "Move \(files) to \(action.title.dropFirst("Move to ".count))"
        case .copyTo: return "Copy \(files) to \(action.title.dropFirst("Copy to ".count))"
        case .zip: return "Zip \(files)"
        case .combinePDF: return "Combine \(files) into a PDF"
        case .airDrop: return "AirDrop \(items)"
        case .share: return "Share \(items)…"
        case .trash: return "Move \(files) to the Trash"
        case let .imageConvert(preset): return "\(preset.title): \(images)"
        case .extractText: return "Extract text from \(files)"
        case .copyPath: return "Copy the path of \(files)"
        case .reveal: return "Show \(files) in Finder"
        default: return action.title
        }
    }
}

/// One action: glass tile, SF Symbol, up to two lines of title. Icons share one baseline across the grid.
/// The default (Shelf) tile is lit at rest so "just drop it" is obvious; Trash carries a red hint at rest
/// and turns to red glass when hovered.
private struct DropTile: View {
    let action: DropAction
    let isDefault: Bool
    let hovered: Bool
    let receding: Bool
    let reduceMotion: Bool

    @State private var entries = 0   // bounce once per hover entry, never on exit

    private static let red = Color(red: 1, green: 0.27, blue: 0.25)
    private static let redText = Color(red: 1, green: 0.48, blue: 0.46)

    var body: some View {
        let destructive = action.kind == .trash
        let armed = isDefault && !hovered && !receding
        VStack(spacing: 5) {
            Image(systemName: action.symbol)
                .font(.system(size: 20, weight: .medium))
                .symbolVariant(armed || hovered ? .fill : .none)
                .symbolEffect(.bounce.up, options: .speed(1.35), value: entries)
                .foregroundStyle(destructive ? Self.redText.opacity(hovered ? 1 : 0.88) : .white)
                .frame(height: 24)
                .accessibilityHidden(true)
            Text(action.title)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(2)
                .lineSpacing(-1)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.92)
                .frame(height: 26, alignment: .top)
                .foregroundStyle(destructive && hovered ? Color(red: 1, green: 0.9, blue: 0.9)
                                 : .white.opacity(hovered || armed ? 0.95 : 0.8))
        }
        .padding(.top, 11)
        .padding(.horizontal, 6)
        .frame(width: DropGridLayout.tile.width, height: DropGridLayout.tile.height, alignment: .top)
        .background { surface(destructive: destructive, armed: armed) }
        .scaleEffect(reduceMotion ? 1 : (hovered ? 1.05 : (receding ? 0.97 : 1)))
        .offset(y: hovered && !reduceMotion ? -1.5 : 0)
        .opacity(receding ? 0.68 : 1)
        .onChange(of: hovered) { _, now in if now && !reduceMotion { entries += 1 } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(hovered ? .isSelected : [])
    }

    private func surface(destructive: Bool, armed: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let fill: [Color] = destructive
            ? (hovered ? [Self.red.opacity(0.34), Self.red.opacity(0.18)] : [Self.red.opacity(0.09), Self.red.opacity(0.04)])
            : hovered ? [.white.opacity(0.2), .white.opacity(0.12)]
            : armed ? [.white.opacity(0.13), .white.opacity(0.065)]
            : [.white.opacity(0.08), .white.opacity(0.04)]
        let rim: [Color] = destructive
            ? (hovered ? [Self.redText.opacity(0.55), Self.redText.opacity(0.24)] : [Self.redText.opacity(0.16), Self.redText.opacity(0.16)])
            : hovered ? [.white.opacity(0.42), .white.opacity(0.14)]
            : armed ? [.white.opacity(0.24), .white.opacity(0.24)]
            : [.white.opacity(0.07), .white.opacity(0.07)]
        return shape
            .fill(LinearGradient(colors: fill, startPoint: .top, endPoint: .bottom))
            .overlay { shape.strokeBorder(LinearGradient(colors: rim, startPoint: .top, endPoint: .bottom), lineWidth: hovered || armed ? 1 : 0.75) }
    }
}
