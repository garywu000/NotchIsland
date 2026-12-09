import AppKit
import IslandCore
import IslandPlatform
import SwiftUI

private struct HorizontalScrollEdges: Equatable {
    var canScrollLeading = false
    var canScrollTrailing = false
}

private struct LastTileClick {
    let itemID: UUID
    let uptime: TimeInterval
}

@MainActor
private final class WeakViewRef {
    weak var view: NSView?
}

struct ShelfView: View {
    let controller: IslandController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmingClear = false
    @State private var lastClick: LastTileClick?
    @State private var scrollEdges = HorizontalScrollEdges()
    @State private var hasMeasuredScrollGeometry = false

    private static let doubleClickWindow: TimeInterval = 0.3
    private static let clearConfirmationThreshold = 5
    private static let maxVisiblePerRow = 6

    init(controller: IslandController) {
        self.controller = controller
    }

    private var service: ShelfService { controller.hub.shelf }
    private var dropActions: DropActionsController { controller.hub.dropActions }

    var body: some View {
        let items = service.shelf.items
        let selection = service.shelf.selection

        VStack(alignment: .leading, spacing: 10) {
            if controller.hub.settings.screenshotsEnabled {
                ScreenshotStripView(controller: controller)
            }

            if let activity = controller.hub.activityAPI.activities.first(where: {
                $0.id == DropActionsController.activityID && $0.isInternal == true
            }) {
                ExternalActivityRow(info: activity, onCancel: { dropActions.cancel() })
            }

            VStack(alignment: .leading, spacing: 8) {
                headerRow(items: items, selection: selection)

                if items.isEmpty {
                    ShelfEmptyState()
                } else {
                    tilesStrip(items: items, selection: selection)
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onChange(of: items.count) { _, newCount in
            if newCount <= Self.clearConfirmationThreshold {
                confirmingClear = false
            }
            if newCount == 0 {
                lastClick = nil
                scrollEdges = HorizontalScrollEdges()
                hasMeasuredScrollGeometry = false
            }
        }
    }

    // MARK: Header

    private func headerRow(items: [ShelfItem], selection: Set<UUID>) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text("Shelf")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.68))

                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.42))
                }

                if !selection.isEmpty {
                    Text("· \(selection.count) selected")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            if dropActions.canUndo {
                HeaderTextButton(title: "Undo") { dropActions.undo(on: controller) }
                    .accessibilityLabel("Undo last file action")
            }
            if !items.isEmpty {
                clearControl(itemCount: items.count)
                    .disabled(dropActions.isRunning)
            }

            moreMenu(items: items, selection: selection)
        }
        .frame(minHeight: ActivityMetrics.controlSize)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.86), value: confirmingClear)
    }

    @ViewBuilder
    private func clearControl(itemCount: Int) -> some View {
        if confirmingClear && itemCount > Self.clearConfirmationThreshold {
            HStack(spacing: 5) {
                HeaderPillButton(title: "Cancel", isDestructive: false) {
                    controller.send(.backgroundTapped)
                    confirmingClear = false
                }
                HeaderPillButton(title: "Clear \(itemCount)", isDestructive: true) {
                    controller.send(.backgroundTapped)
                    confirmingClear = false
                    service.clear()
                }
                .accessibilityLabel("Confirm clear \(itemCount) items")
            }
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
        } else {
            HeaderTextButton(title: "Clear") {
                controller.send(.backgroundTapped)
                if itemCount > Self.clearConfirmationThreshold {
                    confirmingClear = true
                } else {
                    service.clear()
                }
            }
            .accessibilityLabel("Clear shelf")
            .transition(.opacity)
        }
    }

    private func moreMenu(items: [ShelfItem], selection: Set<UUID>) -> some View {
        let removeAfterDragBinding = Binding<Bool>(
            get: { service.removeAfterDragOut },
            set: { newValue in
                controller.send(.backgroundTapped)
                service.removeAfterDragOut = newValue
            }
        )

        return Menu {
            ShelfActionsMenu(controller: controller, ids: selection)
            ShelfTrashButton(controller: controller, ids: selection)
            Divider()
            Toggle("Remove after dragging out", isOn: removeAfterDragBinding)
            Divider()
            Button("Select All") {
                controller.send(.backgroundTapped)
                service.selectAll()
            }
            .disabled(items.isEmpty || selection.count == items.count)

            if !selection.isEmpty {
                Button("Deselect All") {
                    controller.send(.backgroundTapped)
                    service.deselectAll()
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: ActivityMetrics.controlSize, height: ActivityMetrics.controlSize)
                .background(Capsule().fill(.white.opacity(0.08)))
                .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Shelf options")
    }

    // MARK: Tiles Strip

    private func tilesStrip(items: [ShelfItem], selection: Set<UUID>) -> some View {
        let showTrailingFade = scrollEdges.canScrollTrailing
            || (!hasMeasuredScrollGeometry && items.count > Self.maxVisiblePerRow)

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4.8) {
                ForEach(items) { item in
                    ShelfTile(
                        item: item,
                        service: service,
                        isSelected: selection.contains(item.id),
                        controller: controller,
                        onClick: { modifiers in handleTileClick(item: item, modifiers: modifiers) },
                        onDragBegan: {
                            lastClick = nil
                            // Collapse so the windows under the island can take the drop.
                            controller.send(.collapseTapped)
                        },
                        onRemoveSingle: {
                            controller.send(.backgroundTapped)
                            if !dropActions.isRunning { service.remove([item.id]) }
                        },
                        onActionInteracted: {
                            controller.send(.backgroundTapped)
                        }
                    )
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
        }
        .onScrollGeometryChange(for: HorizontalScrollEdges.self) { geo in
            let offsetX = geo.contentOffset.x + geo.contentInsets.leading
            let maxOffset = max(0, geo.contentSize.width - geo.containerSize.width)
            return HorizontalScrollEdges(
                canScrollLeading: offsetX > 2,
                canScrollTrailing: maxOffset > 2 && offsetX < maxOffset - 2
            )
        } action: { _, newValue in
            hasMeasuredScrollGeometry = true
            scrollEdges = newValue
        }
        .mask {
            HStack(spacing: 0) {
                if scrollEdges.canScrollLeading {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 14)
                }
                Color.black
                if showTrailingFade {
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 14)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: scrollEdges)
        .frame(maxWidth: .infinity)
        .frame(height: 90)
        // Sideways swipes scroll the files only when there are more than fit; otherwise they change tabs.
        .background(TabScrollRegion(regions: controller.scrollRegions, tab: .shelf, id: "files",
                                    axis: scrollEdges.canScrollLeading || showTrailingFade ? .horizontal : nil))
    }

    private func handleTileClick(item: ShelfItem, modifiers: NSEvent.ModifierFlags) {
        controller.send(.backgroundTapped)
        confirmingClear = false

        if modifiers.contains(.command) {
            lastClick = nil
            service.select(item.id, gesture: .toggle)
            return
        }
        if modifiers.contains(.shift) {
            lastClick = nil
            service.select(item.id, gesture: .extend)
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if let previous = lastClick,
           previous.itemID == item.id,
           now - previous.uptime <= Self.doubleClickWindow {
            lastClick = nil
            service.open([item.id])
        } else {
            lastClick = LastTileClick(itemID: item.id, uptime: now)
            service.select(item.id, gesture: .single)
        }
    }
}

private struct ShelfActionsMenu: View {
    let controller: IslandController
    let ids: Set<UUID>

    var body: some View {
        let operations = controller.hub.dropActions
        let actions = operations.menuActions(for: ids, settings: controller.hub.settings)
        Menu("Actions") {
            ForEach(actions) { action in
                Button {
                    operations.run(action, selected: ids, on: controller)
                } label: {
                    Label(action.title, systemImage: action.symbol)
                }
            }
        }
        .disabled(actions.isEmpty || operations.isRunning)
    }
}

private struct ShelfTrashButton: View {
    let controller: IslandController
    let ids: Set<UUID>

    var body: some View {
        let operations = controller.hub.dropActions
        if operations.canTrashSelection(ids) {
            Button("Move to Trash", role: .destructive) {
                operations.run(.init(.trash), selected: ids, on: controller)
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(operations.isRunning)
        }
    }
}

// MARK: Tile

private struct ShelfTile: View {
    @Environment(\.islandAccent) private var accent
    let item: ShelfItem
    let service: ShelfService
    let isSelected: Bool
    let controller: IslandController
    let onClick: (NSEvent.ModifierFlags) -> Void
    let onDragBegan: () -> Void
    let onRemoveSingle: () -> Void
    let onActionInteracted: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isRemoveHovered = false
    @State private var isRemovePressed = false
    @State private var shareAnchorRef = WeakViewRef()

    private var kindBadgeSymbol: String? {
        switch item.kind {
        case .text: "text.quote"
        case .link: "link"
        case .file, .promisedFile, .image: nil
        }
    }

    private var truncationMode: Text.TruncationMode {
        switch item.kind {
        case .file, .promisedFile: .middle
        case .image, .text, .link: .tail
        }
    }

    private var accessibilityStatus: String {
        switch (isSelected, item.isMissing) {
        case (true, true): "Selected, original file missing"
        case (true, false): "Selected"
        case (false, true): "Original file missing"
        case (false, false): ""
        }
    }

    private func targetIDs() -> Set<UUID> {
        Set(service.shelf.dragSet(for: item.id).map(\.id))
    }

    var body: some View {
        VStack(spacing: 4) {
            thumbnailView
            Text(item.displayName)
                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1.0 : (isHovered ? 0.92 : 0.78)))
                .lineLimit(1)
                .truncationMode(truncationMode)
                .frame(width: 64)
                .opacity(item.isMissing ? 0.40 : 1.0)
        }
        .padding(.vertical, 4)
        .frame(width: 68, height: 82)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.12 : (isHovered ? 0.09 : 0.05)))
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(accent.selection, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .background(ShareAnchor(ref: shareAnchorRef))
        .overlay {
            ShelfDragSource(
                itemID: item.id,
                service: service,
                onDragBegan: onDragBegan,
                onClick: onClick
            )
        }
        .overlay(alignment: .topTrailing) {
            if isHovered {
                removeBadge
                    .offset(x: 2, y: -2)
                    .transition(.opacity)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
            if !hovering {
                isRemoveHovered = false
                isRemovePressed = false
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isSelected)
        .help(item.isMissing ? "\(item.displayName) — Original file not found" : item.displayName)
        .contextMenu { tileMenu }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.displayName)
        .accessibilityValue(accessibilityStatus)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction {
            onClick([])
        }
        .accessibilityAction(named: Text("Open")) {
            onActionInteracted()
            service.open(targetIDs())
        }
        .accessibilityAction(named: Text("Quick Look")) {
            onActionInteracted()
            service.quickLook(targetIDs())
        }
        .accessibilityAction(named: Text("Remove")) {
            onActionInteracted()
            if !controller.hub.dropActions.isRunning { service.remove(targetIDs()) }
        }
    }

    @ViewBuilder
    private var tileMenu: some View {
        ShelfActionsMenu(controller: controller, ids: targetIDs())
        Button("Open") {
            onActionInteracted()
            service.open(targetIDs())
        }
        Button("Quick Look") {
            onActionInteracted()
            service.quickLook(targetIDs())
        }
        Button("Reveal in Finder") {
            onActionInteracted()
            service.reveal(targetIDs())
        }
        Button("Copy") {
            onActionInteracted()
            service.copy(targetIDs())
        }
        Button("Share…") {
            onActionInteracted()
            if let anchorView = shareAnchorRef.view {
                service.share(targetIDs(), from: anchorView, rect: anchorView.bounds)
            }
        }
        Button("AirDrop") {
            onActionInteracted()
            service.airDrop(targetIDs())
        }
        Divider()
        ShelfTrashButton(controller: controller, ids: targetIDs())
        Button("Remove from Shelf") {
            onActionInteracted()
            service.remove(targetIDs())
        }
        .disabled(controller.hub.dropActions.isRunning)
    }

    private var thumbnailView: some View {
        ZStack {
            Image(nsImage: service.thumbnail(for: item))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 64, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .opacity(item.isMissing ? 0.40 : 1.0)
        }
        .frame(width: 64, height: 56)
        .overlay(alignment: .bottomTrailing) {
            if let symbol = kindBadgeSymbol {
                tileCornerGlyph(symbol: symbol)
                    .padding(2)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: kindBadgeSymbol == nil ? .bottomTrailing : .bottomLeading) {
            if item.isMissing {
                tileCornerGlyph(symbol: "exclamationmark.triangle")
                    .padding(2)
                    .allowsHitTesting(false)
            }
        }
    }

    private func tileCornerGlyph(symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white.opacity(0.92))
            .frame(width: 17, height: 17)
            .background(
                Circle()
                    .fill(.black.opacity(0.82))
                    .overlay(Circle().strokeBorder(.white.opacity(0.20), lineWidth: 0.75))
            )
    }

    private var removeBadge: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.86))
            Circle()
                .fill(.white.opacity(isRemoveHovered ? 0.24 : 0.14))
            Circle()
                .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
            Image(systemName: "xmark")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.92))
        }
        .frame(width: 18, height: 18)
        .scaleEffect(isRemovePressed && !reduceMotion ? 0.86 : 1.0)
        .animation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.7), value: isRemovePressed)
        .frame(width: ActivityMetrics.controlSize, height: ActivityMetrics.controlSize)
        .overlay {
            RemoveHitOverlay(
                onHoverChanged: { isRemoveHovered = $0 },
                onPressChanged: { isRemovePressed = $0 },
                onTap: onRemoveSingle
            )
        }
    }
}

// MARK: Empty State & Header Controls

private struct ShelfEmptyState: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.white.opacity(0.45))
                .accessibilityHidden(true)

            Text("Drop files, images or text on the notch")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 84)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.09), lineWidth: 1)
                )
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: AppKit Helpers

/// Captures an NSView matching the tile bounds for NSSharingServicePicker without intercepting events.
private struct ShareAnchor: NSViewRepresentable {
    let ref: WeakViewRef

    func makeNSView(context: Context) -> PassThroughAnchorView {
        let view = PassThroughAnchorView()
        ref.view = view
        return view
    }

    func updateNSView(_ nsView: PassThroughAnchorView, context: Context) {
        ref.view = nsView
    }
}

private final class PassThroughAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Native hit-target above ShelfDragSource so clicking the hover ✕ never begins a drag or selects the tile.
private struct RemoveHitOverlay: NSViewRepresentable {
    let onHoverChanged: (Bool) -> Void
    let onPressChanged: (Bool) -> Void
    let onTap: () -> Void

    func makeNSView(context: Context) -> RemoveHitNSView {
        let view = RemoveHitNSView()
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: RemoveHitNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: RemoveHitNSView) {
        view.onHoverChanged = onHoverChanged
        view.onPressChanged = onPressChanged
        view.onTap = onTap
    }
}

private final class RemoveHitNSView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onPressChanged: ((Bool) -> Void)?
    var onTap: (() -> Void)?

    private var trackingAreaRef: NSTrackingArea?
    private var isTrackingPress = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        isTrackingPress = true
        onPressChanged?(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isTrackingPress else { return }
        let local = convert(event.locationInWindow, from: nil)
        onPressChanged?(bounds.contains(local))
    }

    override func mouseUp(with event: NSEvent) {
        guard isTrackingPress else { return }
        isTrackingPress = false
        onPressChanged?(false)
        let local = convert(event.locationInWindow, from: nil)
        if bounds.contains(local) {
            onTap?()
        }
    }
}

/// Which way a scrollable area inside the island scrolls on its own.
enum ScrollAxis: Sendable { case vertical, horizontal }

/// Scrollable areas inside the island, in window coordinates, without intercepting input. A two-finger swipe over
/// one goes to it only along its own axis; across it the swipe still belongs to the island (switch tabs, close).
/// Before, the Menu Bar tab claimed every swipe, so swiping right into it left no way back, and the screenshot
/// strip claimed none, so swiping through screenshots changed tabs instead (friend's report).
@MainActor
final class TabScrollRegions {
    private let views = NSMapTable<NSString, NSView>.strongToWeakObjects()
    private var axes: [String: ScrollAxis] = [:]

    /// A nil axis means the area has nothing to scroll right now, so it claims no swipes.
    func register(_ view: NSView, tab: ExpandedTab, id: String = "", axis: ScrollAxis?) {
        let key = "\(tab.rawValue)#\(id)"
        views.setObject(view, forKey: key as NSString)
        axes[key] = axis
    }

    /// Centre of a registered area in window coordinates (debug bridge: aim a simulated swipe at it).
    func center(tab: ExpandedTab, id: String) -> CGPoint? {
        guard let view = views.object(forKey: "\(tab.rawValue)#\(id)" as NSString), view.window != nil else { return nil }
        return view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }

    /// The axis the content under the pointer scrolls by itself, or nil when the island owns every swipe there.
    func axis(_ presentation: IslandPresentation, location: CGPoint, window: NSWindow?) -> ScrollAxis? {
        guard case let .expanded(_, tab) = presentation else { return nil }
        var found: ScrollAxis?
        for (key, axis) in axes where key.hasPrefix("\(tab.rawValue)#") {
            guard let window, let view = views.object(forKey: key as NSString), view.window === window,
                  view.bounds.contains(view.convert(location, from: nil)) else { continue }
            if axis == .horizontal { return .horizontal }   // a sideways strip inside a list wins where it is
            found = axis
        }
        // These tabs are long lists or text from top to bottom.
        if found == nil, [.menuBar, .notes, .audio].contains(tab) { return .vertical }
        return found
    }
}

struct TabScrollRegion: NSViewRepresentable {
    let regions: TabScrollRegions
    let tab: ExpandedTab
    var id: String = ""
    var axis: ScrollAxis? = .vertical

    func makeNSView(context: Context) -> NSView { PassThroughAnchorView() }
    func updateNSView(_ view: NSView, context: Context) { regions.register(view, tab: tab, id: id, axis: axis) }
}
