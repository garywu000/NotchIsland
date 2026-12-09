import IslandCore
import IslandPlatform
import SwiftUI

/// A row or column you rearrange by dragging. The held item follows the pointer and its neighbours slide out of the
/// way on the island's spring; the new order is saved when you let go. Every item can also be moved from its
/// context menu or with VoiceOver actions, so dragging is never the only way.
struct ReorderableStack<Item: Hashable, Cell: View>: View {
    let axis: Axis
    let items: [Item]
    var spacing: CGFloat = 6
    let name: (Item) -> String
    let commit: ([Item]) -> Void
    @ViewBuilder let cell: (Item, _ lifted: Bool) -> Cell

    @State private var live: [Item]?
    @State private var dragging: Item?
    @State private var startFrames: [Item: CGRect] = [:]
    /// Latest resting frames. A reference, so updating it during a drag doesn't redraw the stack, yet the next
    /// drag always starts from current positions (Codex 0.8.0 r2 #7).
    @State private var measured = FrameBox<Item>()
    @State private var pointer: CGFloat = 0
    /// True while a drag gesture is alive; it resets by itself when the gesture is cancelled.
    @GestureState private var gestureAlive = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let space = "reorder"

    private var shown: [Item] { live ?? items }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82) }

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: spacing)) : AnyLayout(VStackLayout(spacing: spacing))
        layout {
            ForEach(shown, id: \.self) { item in
                let lifted = dragging == item
                cell(item, lifted)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ReorderFrames.self, value: [AnyHashable(item): proxy.frame(in: .named(space))])
                    })
                    .scaleEffect(lifted ? 1.06 : 1)
                    .shadow(color: .black.opacity(lifted ? 0.35 : 0), radius: lifted ? 8 : 0, y: lifted ? 3 : 0)
                    .offset(x: axis == .horizontal ? offset(for: item) : 0, y: axis == .vertical ? offset(for: item) : 0)
                    .zIndex(lifted ? 1 : 0)
                    .gesture(drag(item))
                    .contextMenu {
                        Button("Move \(axis == .horizontal ? "Left" : "Up")") { move(item, by: -1) }
                            .disabled(shown.first == item)
                        Button("Move \(axis == .horizontal ? "Right" : "Down")") { move(item, by: 1) }
                            .disabled(shown.last == item)
                    }
                    .accessibilityAction(named: "Move \(axis == .horizontal ? "left" : "up")") { move(item, by: -1) }
                    .accessibilityAction(named: "Move \(axis == .horizontal ? "right" : "down")") { move(item, by: 1) }
                    .accessibilityHint("Drag, or use the actions, to change the order")
            }
        }
        .coordinateSpace(name: space)
        // A cancelled drag never reaches onEnded: put the item back without saving (Codex 0.8.0 r1 #3).
        .onChange(of: gestureAlive) { _, alive in
            // Wait a turn: on a normal drop, onEnded (which saves) must run first.
            guard !alive else { return }
            DispatchQueue.main.async { if dragging != nil { withAnimation(spring) { reset() } } }
        }
        .onPreferenceChange(ReorderFrames.self) { value in
            // While dragging, the snapshot from the start is what counts; writing every animated frame back into
            // state would redraw the whole stack each frame (0.8.0 performance pass).
            measured.frames = Dictionary(uniqueKeysWithValues: value.compactMap { key, rect in (key.base as? Item).map { ($0, rect) } })
        }
    }

    private func lead(_ r: CGRect) -> CGFloat { axis == .horizontal ? r.minX : r.minY }
    private func length(_ r: CGRect) -> CGFloat { axis == .horizontal ? r.width : r.height }

    /// Where the held item sits in the current order, from the sizes measured when the drag began, so the
    /// arithmetic doesn't chase the layout while it animates.
    private func restingCenter(of item: Item, in order: [Item]) -> CGFloat? {
        let spans = startFrames.mapValues { (lead($0), length($0)) }
        return ReorderMath.restingCenter(of: item, in: order, spans: spans, spacing: spacing)
    }

    private func offset(for item: Item) -> CGFloat {
        guard item == dragging, let resting = restingCenter(of: item, in: shown) else { return 0 }
        return pointer - resting
    }

    private func drag(_ item: Item) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(space))
            .updating($gestureAlive) { _, alive, _ in alive = true }
            .onChanged { value in
                if dragging == nil {
                    startFrames = measured.frames
                    dragging = item
                    live = items
                }
                guard let start = startFrames[item] else { return }
                let travel = axis == .horizontal ? value.translation.width : value.translation.height
                pointer = lead(start) + length(start) / 2 + travel
                let order = ReorderMath.order(moving: item, to: pointer, in: items,
                                              centers: startFrames.mapValues { lead($0) + length($0) / 2 })
                if order != live { withAnimation(spring) { live = order } }
            }
            .onEnded { _ in
                let order = live ?? items
                withAnimation(spring) {
                    reset()
                    if order != items { commit(order) }
                }
            }
    }

    private func reset() {
        dragging = nil
        live = nil
        startFrames = [:]
    }

    private func move(_ item: Item, by step: Int) {
        guard let from = items.firstIndex(of: item) else { return }
        let to = from + step
        guard items.indices.contains(to) else { return }
        var order = items
        order.swapAt(from, to)
        withAnimation(spring) { commit(order) }
        AccessibilityNotification.Announcement("\(name(item)), \(to + 1) of \(items.count)").post()
    }
}

@MainActor private final class FrameBox<Item: Hashable> {
    var frames: [Item: CGRect] = [:]
}

/// The arithmetic behind ReorderableStack, along one axis.
enum ReorderMath {
    /// The order with `item` placed by where the pointer is: after every other item whose centre it has passed.
    static func order<Item: Hashable>(moving item: Item, to pointer: CGFloat, in items: [Item], centers: [Item: CGFloat]) -> [Item] {
        var order = items.filter { $0 != item }
        let index = order.filter { centers[$0].map { $0 < pointer } ?? false }.count
        order.insert(item, at: index)
        return order
    }

    /// Centre of `item` when the items sit in `order`, packed from the first one's start with `spacing` between.
    /// `spans` are each item's (start, length) when the drag began.
    static func restingCenter<Item: Hashable>(of item: Item, in order: [Item], spans: [Item: (CGFloat, CGFloat)],
                                              spacing: CGFloat) -> CGFloat? {
        guard var position = order.compactMap({ spans[$0]?.0 }).min() else { return nil }
        for other in order {
            guard let span = spans[other] else { return nil }
            if other == item { return position + span.1 / 2 }
            position += span.1 + spacing
        }
        return nil
    }
}

private struct ReorderFrames: PreferenceKey {
    static var defaultValue: [AnyHashable: CGRect] { [:] }
    static func reduce(value: inout [AnyHashable: CGRect], nextValue: () -> [AnyHashable: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Settings → Layout, Standard: the island's tab row, drawn the way the island draws it. Now stays first.
struct TabOrderEditor: View {
    @Bindable var store: SettingsStore
    let accent: RGB?

    private var movable: [ExpandedTab] {
        TabOrder.ordered(ExpandedTab.visibleTabs, by: store.value.tabOrder).filter { $0 != .now }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                pill(.now, selected: true, lifted: false)
                    .help("Now always comes first")
                ReorderableStack(axis: .horizontal, items: movable, name: \.title,
                                 commit: { store.value.tabOrder = $0.map(\.rawValue) }) { tab, lifted in
                    pill(tab, selected: false, lifted: lifted)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .environment(\.colorScheme, .dark)
            Text("Drag the tabs to change their order. Now always comes first.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tab order")
    }

    private func pill(_ tab: ExpandedTab, selected: Bool, lifted: Bool) -> some View {
        let hidden = store.value.hiddenStandardTabs.contains(tab.rawValue)
        return Text(tab.title)
            .font(.system(size: 12, weight: .medium))
            .strikethrough(hidden)
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(Capsule().fill(selected ? IslandAccentStyle(rgb: accent).selectedTab
                                       : .white.opacity(lifted ? 0.22 : 0.08)))
            .foregroundStyle(.white.opacity(selected || lifted ? 1 : hidden ? 0.35 : 0.7))
            .contentShape(Capsule())
            .accessibilityLabel(tab.title + (hidden ? ", hidden" : ""))
    }
}

/// Settings → Layout, Simple: the five widgets in a column. The first two are the ones the island shows (top right,
/// then bottom right); drag one into the first two places to show it.
struct SimpleWidgetOrderEditor: View {
    @Bindable var store: SettingsStore

    private var order: [SimpleWidget] { store.value.simpleWidgetOrder }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ReorderableStack(axis: .vertical, items: order, spacing: 4, name: \.title,
                             commit: { store.value.setSimpleWidgetOrder($0) }) { widget, lifted in
                row(widget, slot: order.firstIndex(of: widget) ?? 2, lifted: lifted)
            }
            Text("Drag a widget into the top two places to show it in the island.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ widget: SimpleWidget, slot: Int, lifted: Bool) -> some View {
        let shown = slot < 2
        return HStack(spacing: 10) {
            Image(systemName: widget.symbol).frame(width: 18)
                .foregroundStyle(shown ? Color.accentColor : .secondary)
            Text(widget.title).foregroundStyle(shown ? .primary : .secondary)
            Spacer()
            Text(slot == 0 ? "Top right" : slot == 1 ? "Bottom right" : "Not shown")
                .font(.caption).foregroundStyle(.secondary)
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(lifted ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(shown ? 0.06 : 0.025)))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(slot == 0 ? "Top right" : slot == 1 ? "Bottom right" : "Not shown")
    }
}

/// Settings → Layout: the accent colour, as swatches like System Settings' own, with a small preview of the island.
struct AccentPicker: View {
    @Bindable var store: SettingsStore
    let sources: AccentSources
    /// Reads the wallpaper once so its swatch can show the colour before it's chosen.
    var sampleWallpaper: () -> Void = {}
    /// The colour panel sends a change for every pixel the pointer crosses: show them at once, save the last one
    /// a moment later (Codex 0.8.0 r1 #4).
    @State private var draftCustom: RGB?
    @State private var saveCustom: Task<Void, Never>?

    var body: some View {
        let chosen = store.value.accent
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(IslandAccent.fixed) { swatch($0, selected: $0 == chosen) }
                Divider().frame(height: 20).padding(.horizontal, 4)
                ForEach(IslandAccent.dynamic) { swatch($0, selected: $0 == chosen) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(chosen.title).font(.callout.weight(.semibold))
                if let detail = chosen.detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                if chosen == .custom {
                    ColorPicker("Custom color", selection: customBinding, supportsOpacity: false).labelsHidden()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            preview(IslandAccentStyle(rgb: chosen.resolved(liveSources)))
        }
        .onAppear(perform: sampleWallpaper)
    }

    private var liveSources: AccentSources {
        var s = sources
        if let draftCustom { s.custom = draftCustom }
        return s
    }

    private var customBinding: Binding<Color> {
        Binding(get: { (draftCustom ?? store.value.customAccent).swiftUIColor },
                set: { color in
                    guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
                    let rgb = RGB(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
                    guard rgb.isValid else { return }
                    draftCustom = rgb
                    saveCustom?.cancel()
                    saveCustom = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        guard !Task.isCancelled else { return }
                        store.value.customAccent = rgb
                        draftCustom = nil
                    }
                })
    }

    /// What a dynamic swatch shows inside: the colour it would give right now, if there is one.
    private func current(_ accent: IslandAccent) -> Color? {
        accent.resolved(liveSources)?.swiftUIColor
    }

    private func swatch(_ accent: IslandAccent, selected: Bool) -> some View {
        Button { store.value.accent = accent } label: {
            ZStack {
                switch accent {
                case .wallpaper, .music, .system, .custom:
                    Circle().fill(current(accent) ?? Color(white: 0.85))
                    Image(systemName: symbol(accent)).font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white).shadow(color: .black.opacity(0.4), radius: 1)
                default:
                    Circle().fill(accent.rgb?.swiftUIColor ?? .white)
                }
                Circle().strokeBorder(.black.opacity(0.25), lineWidth: 0.5)
            }
            .frame(width: 20, height: 20)
            .padding(3)
            .overlay(Circle().strokeBorder(selected ? Color.primary.opacity(0.55) : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(accent.title)
        .accessibilityLabel(accent.title)
        .accessibilityHint(accent.detail ?? "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func symbol(_ accent: IslandAccent) -> String {
        switch accent {
        case .wallpaper: "photo"
        case .music: "music.note"
        case .system: "applelogo"
        default: "eyedropper"
        }
    }

    /// A tab, a level bar and a meter, the three places the accent shows.
    private func preview(_ style: IslandAccentStyle) -> some View {
        HStack(spacing: 14) {
            Text("Now").font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 7).padding(.vertical, 5)
                .background(Capsule().fill(style.selectedTab))
            Image(systemName: "speaker.wave.2.fill").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(style.fill).frame(width: g.size.width * 0.62)
                }
            }
            .frame(height: 6)
            ZStack {
                Circle().stroke(.white.opacity(0.15), lineWidth: 3)
                Circle().trim(from: 0, to: 0.4).stroke(style.fill, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.easeOut(duration: 0.2), value: style)
        .accessibilityHidden(true)
    }
}
