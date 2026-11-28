import AppKit
import IslandCore
import IslandPlatform
import SwiftUI

private struct ClipboardScrollEdges: Equatable {
    var canScrollUp = false
    var canScrollDown = false
}

struct ClipboardTabView: View {
    let controller: IslandController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmingClear = false
    @State private var scrollContentHeight: CGFloat = 0
    @State private var scrollEdges = ClipboardScrollEdges()
    @State private var hasMeasuredScrollGeometry = false

    private static let rowHeight: CGFloat = 36
    private static let maxScrollHeight: CGFloat = 156
    private static let clearConfirmationThreshold = 5

    /// Rows are 36 pt with 2 pt spacing; with pinned entries both sections get a ~20 pt header.
    static func estimatedListHeight(pinned: Int, recent: Int) -> CGFloat {
        let rows = CGFloat(pinned + recent) * (rowHeight + 2) - 2
        return max(0, rows + (pinned > 0 ? 2 * 22 : 0))
    }

    init(controller: IslandController) {
        self.controller = controller
    }

    private var service: ClipboardHistoryService { controller.hub.clipboard }
    private var query: String { controller.clipboardQuery.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let allEntries = service.entries
        let displayed = query.isEmpty ? allEntries : service.search(query)
        let pinned = displayed.filter(\.isPinned)
        let recent = displayed.filter { !$0.isPinned }
        let unpinnedCount = allEntries.filter { !$0.isPinned }.count

        VStack(alignment: .leading, spacing: 6) {
            headerRow(totalCount: allEntries.count, unpinnedCount: unpinnedCount)

            if allEntries.isEmpty {
                ClipboardEmptyState(isSearchEmpty: false, query: "") {}
            } else if displayed.isEmpty {
                ClipboardEmptyState(isSearchEmpty: true, query: query) {
                    controller.send(.backgroundTapped)
                    controller.clipboardQuery = ""
                }
            } else {
                entriesList(pinned: pinned, recent: recent)
            }
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onChange(of: unpinnedCount) { _, newCount in
            if newCount <= Self.clearConfirmationThreshold {
                confirmingClear = false
            }
        }
    }

    // MARK: Header

    private func headerRow(totalCount: Int, unpinnedCount: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text("Clipboard")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.68))

                if totalCount > 0 {
                    Text("\(totalCount)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.42))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            if !query.isEmpty {
                QueryChip(
                    query: query,
                    onEdit: {
                        controller.send(.backgroundTapped)
                        controller.beginClipboardSearch()
                    },
                    onClear: {
                        controller.send(.backgroundTapped)
                        controller.clipboardQuery = ""
                    }
                )
            }

            Spacer(minLength: 8)

            if unpinnedCount > 0 {
                clearControl(unpinnedCount: unpinnedCount)
            }

            SearchTriggerButton(hasQuery: !query.isEmpty) {
                controller.send(.backgroundTapped)
                controller.beginClipboardSearch()
            }
        }
        .frame(height: 22)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.86), value: confirmingClear)
    }

    @ViewBuilder
    private func clearControl(unpinnedCount: Int) -> some View {
        if confirmingClear && unpinnedCount > Self.clearConfirmationThreshold {
            HStack(spacing: 5) {
                ClipboardHeaderPill(title: "Cancel", isDestructive: false) {
                    controller.send(.backgroundTapped)
                    confirmingClear = false
                }
                ClipboardHeaderPill(title: "Clear \(unpinnedCount)", isDestructive: true) {
                    controller.send(.backgroundTapped)
                    confirmingClear = false
                    service.clearUnpinned()
                }
                .accessibilityLabel("Confirm clear \(unpinnedCount) unpinned items")
            }
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
        } else {
            ClipboardHeaderTextButton(title: "Clear") {
                controller.send(.backgroundTapped)
                if unpinnedCount > Self.clearConfirmationThreshold {
                    confirmingClear = true
                } else {
                    service.clearUnpinned()
                }
            }
            .accessibilityLabel("Clear unpinned clipboard history")
            .transition(.opacity)
        }
    }

    // MARK: Entries List

    private func entriesList(pinned: [ClipboardEntry], recent: [ClipboardEntry]) -> some View {
        let showBottomFade = scrollEdges.canScrollDown
            || (!hasMeasuredScrollGeometry && scrollContentHeight > Self.maxScrollHeight + 2)

        return TimelineView(.periodic(from: .now, by: 30)) { ctx in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    if !pinned.isEmpty {
                        sectionHeader(title: "Pinned", symbol: "pin.fill")
                        ForEach(Array(pinned.enumerated()), id: \.element.id) { index, entry in
                            ClipboardEntryRow(
                                entry: entry,
                                shortcutNumber: index < 9 ? index + 1 : nil,
                                now: ctx.date,
                                service: service,
                                onPaste: {
                                    controller.send(.backgroundTapped)
                                    Task { _ = await service.paste(entry.id) }
                                },
                                onCopy: {
                                    controller.send(.backgroundTapped)
                                    service.copy(entry.id)
                                },
                                onTogglePin: {
                                    controller.send(.backgroundTapped)
                                    service.pin(entry.id, !entry.isPinned)
                                },
                                onRemove: {
                                    controller.send(.backgroundTapped)
                                    service.remove(entry.id)
                                },
                                onDragBegan: {
                                    controller.send(.collapseTapped)
                                }
                            )
                        }
                    }

                    if !recent.isEmpty {
                        if !pinned.isEmpty {
                            sectionHeader(title: "Recent", symbol: nil)
                                .padding(.top, 4)
                        }
                        ForEach(Array(recent.enumerated()), id: \.element.id) { offset, entry in
                            let overallIndex = pinned.count + offset
                            ClipboardEntryRow(
                                entry: entry,
                                shortcutNumber: overallIndex < 9 ? overallIndex + 1 : nil,
                                now: ctx.date,
                                service: service,
                                onPaste: {
                                    controller.send(.backgroundTapped)
                                    Task { _ = await service.paste(entry.id) }
                                },
                                onCopy: {
                                    controller.send(.backgroundTapped)
                                    service.copy(entry.id)
                                },
                                onTogglePin: {
                                    controller.send(.backgroundTapped)
                                    service.pin(entry.id, !entry.isPinned)
                                },
                                onRemove: {
                                    controller.send(.backgroundTapped)
                                    service.remove(entry.id)
                                },
                                onDragBegan: {
                                    controller.send(.collapseTapped)
                                }
                            )
                        }
                    }
                }
                .padding(.bottom, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { scrollContentHeight = geo.size.height }
                            .onChange(of: geo.size.height) { _, newHeight in
                                scrollContentHeight = newHeight
                            }
                    }
                )
            }
            .onScrollGeometryChange(for: ClipboardScrollEdges.self) { geo in
                let offsetY = geo.contentOffset.y + geo.contentInsets.top
                let maxOffset = max(0, geo.contentSize.height - geo.containerSize.height)
                return ClipboardScrollEdges(
                    canScrollUp: offsetY > 2,
                    canScrollDown: maxOffset > 2 && offsetY < maxOffset - 2
                )
            } action: { _, newValue in
                hasMeasuredScrollGeometry = true
                scrollEdges = newValue
            }
            .mask {
                VStack(spacing: 0) {
                    if scrollEdges.canScrollUp {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: 12)
                    }
                    Color.black
                    if showBottomFade {
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 16)
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: scrollEdges)
            // A height known up front (no second measuring pass), so the card sizes correctly on first appearance.
            .frame(height: min(Self.estimatedListHeight(pinned: pinned.count, recent: recent.count), Self.maxScrollHeight))
        }
    }

    private func sectionHeader(title: String, symbol: String?) -> some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.42))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.46))
        }
        .padding(.horizontal, 6)
        .frame(height: 16)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Row

private struct ClipboardEntryRow: View {
    let entry: ClipboardEntry
    let shortcutNumber: Int?
    let now: Date
    let service: ClipboardHistoryService
    let onPaste: () -> Void
    let onCopy: () -> Void
    let onTogglePin: () -> Void
    let onRemove: () -> Void
    let onDragBegan: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isPinHovered = false
    @State private var isPinPressed = false

    private var relativeTime: String {
        ClipboardTimeFormat.relative(entry.date, relativeTo: now)
    }

    private var kindSymbol: String {
        switch entry.kind {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .files: "doc.on.doc"
        }
    }

    private var sourceIcon: NSImage? {
        ArtworkView.appIcon(for: entry.sourceBundleID)
    }

    var body: some View {
        HStack(spacing: 9) {
            leadingGraphic

            Text(entry.preview)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(isHovered ? 1.0 : 0.90))
                .lineLimit(1)
                .truncationMode(entry.kind == .files ? .middle : .tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 7) {
                if isHovered, let shortcutNumber {
                    Text("⌘\(shortcutNumber)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.50))
                        .padding(.horizontal, 5)
                        .frame(height: 17)
                        .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(.white.opacity(0.08)))
                        .transition(.opacity)
                }

                if isHovered || entry.isPinned {
                    pinControl
                        .transition(.opacity)
                }

                Text(relativeTime)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.42))
                    .frame(minWidth: 24, alignment: .trailing)

                if let sourceIcon {
                    Image(nsImage: sourceIcon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 16, height: 16)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .opacity(0.88)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.white.opacity(isHovered ? 0.11 : 0.05))
        )
        .overlay {
            ClipboardRowDragSource(
                entryID: entry.id,
                service: service,
                onClick: onPaste,
                onDragBegan: onDragBegan
            )
        }
        .overlay(alignment: .trailing) {
            if isHovered || entry.isPinned {
                pinHitTarget
                    .padding(.trailing, trailingPinOffset)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
            if !hovering {
                isPinHovered = false
                isPinPressed = false
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .contextMenu {
            Button("Paste") { onPaste() }
            Button("Copy") { onCopy() }
            Button(entry.isPinned ? "Unpin" : "Pin") { onTogglePin() }
            Divider()
            Button("Remove", role: .destructive) { onRemove() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Click to paste")
        .accessibilityAction { onPaste() }
        .accessibilityAction(named: Text("Copy")) { onCopy() }
        .accessibilityAction(named: Text(entry.isPinned ? "Unpin" : "Pin")) { onTogglePin() }
        .accessibilityAction(named: Text("Remove")) { onRemove() }
    }

    private var trailingPinOffset: CGFloat {
        // Aligns native hit target over the visual pin icon (padding 8 + app icon + time).
        let iconSpace: CGFloat = sourceIcon != nil ? 23 : 0
        return 8 + iconSpace + 31
    }

    @ViewBuilder
    private var leadingGraphic: some View {
        if entry.kind == .image {
            Image(nsImage: service.thumbnail(for: entry))
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                )
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.white.opacity(0.09))
                .frame(width: 24, height: 24)
                .overlay {
                    Image(systemName: kindSymbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.74))
                }
                .accessibilityHidden(true)
        }
    }

    private var pinControl: some View {
        Image(systemName: entry.isPinned ? "pin.fill" : "pin")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.white.opacity(entry.isPinned ? 0.90 : (isPinHovered ? 0.85 : 0.48)))
            .frame(width: 22, height: 22)
            .background(
                Circle().fill(.white.opacity(isPinHovered ? 0.18 : (entry.isPinned && isHovered ? 0.10 : 0)))
            )
            .scaleEffect(isPinPressed && !reduceMotion ? 0.86 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.7), value: isPinPressed)
            .accessibilityHidden(true)
    }

    private var pinHitTarget: some View {
        ClipboardPinHitOverlay(
            onHoverChanged: { isPinHovered = $0 },
            onPressChanged: { isPinPressed = $0 },
            onTap: onTogglePin
        )
        .frame(width: 22, height: 22)
    }

    private var accessibilityLabel: String {
        var parts = [entry.preview]
        if entry.isPinned { parts.append("Pinned") }
        parts.append(relativeTime)
        return parts.joined(separator: ", ")
    }
}

// MARK: Header & Empty State Helpers

private struct QueryChip: View {
    let query: String
    let onEdit: () -> Void
    let onClear: () -> Void

    @State private var isClearHovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onEdit) {
                HStack(spacing: 4) {
                    Image(systemName: MediaSymbols.spotlight)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                    Text(query)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search query \(query)")

            Button(action: onClear) {
                Image(systemName: MediaSymbols.close)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(isClearHovered ? 0.95 : 0.60))
                    .frame(width: 14, height: 14)
                    .background(Circle().fill(.white.opacity(isClearHovered ? 0.18 : 0)))
            }
            .buttonStyle(.plain)
            .onHover { isClearHovered = $0 }
            .accessibilityLabel("Clear search")
        }
        .padding(.leading, 7)
        .padding(.trailing, 4)
        .frame(height: 20)
        .frame(maxWidth: 160)
        .background(Capsule().fill(.white.opacity(0.14)))
    }
}

private struct SearchTriggerButton: View {
    let hasQuery: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: MediaSymbols.spotlight)
                    .font(.system(size: 10, weight: .semibold))
                Text("Search")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.white.opacity(hasQuery || isHovered ? 0.92 : 0.68))
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(.white.opacity(isHovered ? 0.16 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
        .accessibilityLabel("Search clipboard history")
    }
}

private struct ClipboardHeaderTextButton: View {
    let title: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(isHovered ? 0.90 : 0.58))
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(Capsule().fill(.white.opacity(isHovered ? 0.10 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
    }
}

private struct ClipboardHeaderPill: View {
    let title: String
    let isDestructive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isDestructive ? Color.red : Color.white.opacity(0.82))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(
                    Capsule().fill(
                        isDestructive
                            ? Color.red.opacity(isHovered ? 0.30 : 0.20)
                            : Color.white.opacity(isHovered ? 0.16 : 0.10)
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
    }
}

private struct ClipboardEmptyState: View {
    let isSearchEmpty: Bool
    let query: String
    let onClearSearch: () -> Void

    @State private var isClearHovered = false

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: isSearchEmpty ? MediaSymbols.spotlight : "doc.on.clipboard")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(.white.opacity(0.45))
                .accessibilityHidden(true)

            if isSearchEmpty {
                Text("No matches for “\(query)”")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Button(action: onClearSearch) {
                    Text("Clear Search")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(Capsule().fill(.white.opacity(isClearHovered ? 0.20 : 0.12)))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isClearHovered = $0 }
            } else {
                Text("Clipboard history is empty")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Text("Items you copy appear here. Passwords are skipped.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.50))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 92)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.09), lineWidth: 1)
                )
        )
        .accessibilityElement(children: isSearchEmpty ? .contain : .combine)
    }
}

// MARK: Relative Time

private enum ClipboardTimeFormat {
    static func relative(_ date: Date, relativeTo now: Date) -> String {
        let delta = max(0, now.timeIntervalSince(date))
        if delta < 45 { return "now" }
        let mins = Int(delta / 60)
        if mins < 60 { return "\(max(1, mins))m" }
        let hours = Int(delta / 3600)
        if hours < 24 { return "\(hours)h" }
        let days = Int(delta / 86_400)
        if days < 7 { return "\(days)d" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

// MARK: Native Drag & Pin Hit Overlays

private struct ClipboardRowDragSource: NSViewRepresentable {
    let entryID: UUID
    let service: ClipboardHistoryService
    let onClick: () -> Void
    let onDragBegan: () -> Void

    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        view.configuration = self
        return view
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {
        nsView.configuration = self
    }

    final class DragNSView: NSView, NSDraggingSource {
        var configuration: ClipboardRowDragSource?
        private var downPoint: NSPoint?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            downPoint = event.locationInWindow
        }

        override func mouseDragged(with event: NSEvent) {
            guard let downPoint, let configuration,
                  hypot(event.locationInWindow.x - downPoint.x, event.locationInWindow.y - downPoint.y) >= 3 else {
                return
            }
            self.downPoint = nil
            let item = configuration.service.dragItem(for: configuration.entryID)
            let location = convert(event.locationInWindow, from: nil)
            item.draggingFrame = NSRect(x: location.x - 24, y: location.y - 24, width: 48, height: 48)
            beginDraggingSession(with: [item], event: event, source: self)
            configuration.onDragBegan()
        }

        override func mouseUp(with event: NSEvent) {
            guard downPoint != nil else { return }
            downPoint = nil
            configuration?.onClick()
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }
    }
}

private struct ClipboardPinHitOverlay: NSViewRepresentable {
    let onHoverChanged: (Bool) -> Void
    let onPressChanged: (Bool) -> Void
    let onTap: () -> Void

    func makeNSView(context: Context) -> PinHitNSView {
        let view = PinHitNSView()
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: PinHitNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: PinHitNSView) {
        view.onHoverChanged = onHoverChanged
        view.onPressChanged = onPressChanged
        view.onTap = onTap
    }
}

private final class PinHitNSView: NSView {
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
