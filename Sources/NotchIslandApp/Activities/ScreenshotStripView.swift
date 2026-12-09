import AppKit
import IslandCore
import IslandPlatform
import SwiftUI

private struct ScreenshotScrollEdges: Equatable {
    var canScrollLeading = false
    var canScrollTrailing = false
}

private struct LastScreenshotClick {
    let url: URL
    let uptime: TimeInterval
}

@MainActor
private final class ScreenshotShareAnchorRef {
    weak var view: NSView?
}

struct ScreenshotStripView: View {
    let controller: IslandController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: Set<URL> = []
    @State private var selectionAnchor: URL?
    @State private var lastClick: LastScreenshotClick?
    @State private var scrollEdges = ScreenshotScrollEdges()
    @State private var hasMeasuredScrollGeometry = false

    private static let doubleClickWindow: TimeInterval = 0.3
    private static let maxVisiblePerRow = 4

    init(controller: IslandController) {
        self.controller = controller
    }

    private var service: ScreenshotService { controller.hub.screenshots }

    private var tidyLabel: String {
        let days = controller.hub.settings.screenshotTidyDays
        if days <= 0 { return "Tidy: Off" }
        return days == 1 ? "Tidy: 1 day" : "Tidy: \(days) days"
    }

    var body: some View {
        let items = service.items

        VStack(alignment: .leading, spacing: 6) {
            headerRow(items: items)

            if service.desktopNotAsked || service.needsDesktopAccess {
                DesktopAccessPromptCard(needsSettings: service.needsDesktopAccess) {
                    controller.send(.backgroundTapped)
                    if service.needsDesktopAccess {
                        controller.hub.openScreenshotFolderSettings()
                    } else {
                        controller.hub.askForScreenshotFolder()
                    }
                }
            } else if items.isEmpty {
                ScreenshotEmptyStrip()
            } else {
                thumbnailsStrip(items: items)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onChange(of: items.map(\.url)) { _, urls in
            let valid = Set(urls)
            selection = selection.intersection(valid)
            if let anchor = selectionAnchor, !valid.contains(anchor) {
                selectionAnchor = nil
            }
            if urls.isEmpty {
                lastClick = nil
                scrollEdges = ScreenshotScrollEdges()
                hasMeasuredScrollGeometry = false
            }
        }
    }

    // MARK: Header

    private func headerRow(items: [ScreenshotItem]) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text("Screenshots")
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

            Text(tidyLabel)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
        }
        .frame(height: 20)
    }

    // MARK: Thumbnails Strip

    private func thumbnailsStrip(items: [ScreenshotItem]) -> some View {
        let showTrailingFade = scrollEdges.canScrollTrailing
            || (!hasMeasuredScrollGeometry && items.count > Self.maxVisiblePerRow)

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { item in
                    let dragURLs = targetURLs(for: item.url, in: items)
                    ScreenshotTile(
                        item: item,
                        service: service,
                        isSelected: selection.contains(item.url),
                        targetURLs: dragURLs,
                        onClick: { modifiers in handleClick(item: item, in: items, modifiers: modifiers) },
                        onDragBegan: {
                            lastClick = nil
                            controller.send(.collapseTapped)
                        },
                        onActionInteracted: {
                            controller.send(.backgroundTapped)
                        }
                    )
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 3)
        }
        .onScrollGeometryChange(for: ScreenshotScrollEdges.self) { geo in
            let offsetX = geo.contentOffset.x + geo.contentInsets.leading
            let maxOffset = max(0, geo.contentSize.width - geo.containerSize.width)
            return ScreenshotScrollEdges(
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
        .frame(height: 58)
        // More screenshots than fit: sideways swipes here scroll through them instead of changing tabs.
        .background(TabScrollRegion(regions: controller.scrollRegions, tab: .shelf, id: "screenshots",
                                    axis: scrollEdges.canScrollLeading || showTrailingFade ? .horizontal : nil))
    }

    // MARK: Selection

    private func targetURLs(for url: URL, in items: [ScreenshotItem]) -> [URL] {
        guard selection.contains(url) else { return [url] }
        let ordered = items.map(\.url).filter { selection.contains($0) }
        return ordered.isEmpty ? [url] : ordered
    }

    private func handleClick(item: ScreenshotItem, in items: [ScreenshotItem], modifiers: NSEvent.ModifierFlags) {
        controller.send(.backgroundTapped)
        // Focus moves to the screenshots: Delete and ⌘⌫ must not act on a Shelf file selected earlier.
        controller.hub.shelf.deselectAll()

        if modifiers.contains(.command) {
            lastClick = nil
            if selection.contains(item.url) {
                selection.remove(item.url)
            } else {
                selection.insert(item.url)
                selectionAnchor = item.url
            }
            return
        }

        if modifiers.contains(.shift),
           let anchor = selectionAnchor,
           let startIndex = items.firstIndex(where: { $0.url == anchor }),
           let endIndex = items.firstIndex(where: { $0.url == item.url }) {
            lastClick = nil
            let lower = min(startIndex, endIndex)
            let upper = max(startIndex, endIndex)
            selection = Set(items[lower...upper].map(\.url))
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if let previous = lastClick,
           previous.url == item.url,
           now - previous.uptime <= Self.doubleClickWindow {
            lastClick = nil
            service.markup(item.url)
        } else {
            lastClick = LastScreenshotClick(url: item.url, uptime: now)
            selection = [item.url]
            selectionAnchor = item.url
        }
    }
}

// MARK: Tile

private struct ScreenshotTile: View {
    @Environment(\.islandAccent) private var accent
    let item: ScreenshotItem
    let service: ScreenshotService
    let isSelected: Bool
    let targetURLs: [URL]
    let onClick: (NSEvent.ModifierFlags) -> Void
    let onDragBegan: () -> Void
    let onActionInteracted: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var shareAnchorRef = ScreenshotShareAnchorRef()

    private var fileName: String {
        item.url.deletingPathExtension().lastPathComponent
    }

    var body: some View {
        ZStack {
            Image(nsImage: service.thumbnail(for: item.url))
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 84, height: 52)
                .clipped()
        }
        .frame(width: 84, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSelected ? accent.selection : Color.white.opacity(isHovered ? 0.30 : 0.14),
                    lineWidth: isSelected ? 2 : 0.75
                )
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            if item.isKept {
                HStack(spacing: 2.5) {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                    Text("Kept")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .padding(.horizontal, 5)
                .frame(height: 15)
                .background(
                    Capsule()
                        .fill(.black.opacity(0.76))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.75))
                )
                .padding(4)
                .allowsHitTesting(false)
            }
        }
        .background(ScreenshotShareAnchor(ref: shareAnchorRef))
        .overlay {
            ScreenshotDragSource(
                urls: Set(targetURLs),
                service: service,
                onDragBegan: onDragBegan,
                onClick: onClick
            )
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isSelected)
        .help(item.isKept ? "\(fileName) — Kept" : fileName)
        .contextMenu {
            Button("Markup") {
                onActionInteracted()
                service.markup(item.url)
            }
            Button("Copy") {
                onActionInteracted()
                service.copy(Set(targetURLs))
            }
            Button("Share…") {
                onActionInteracted()
                if let anchorView = shareAnchorRef.view {
                    service.share(Set(targetURLs), from: anchorView, rect: anchorView.bounds)
                }
            }
            Button(item.isKept ? "Unkeep" : "Keep") {
                onActionInteracted()
                for url in targetURLs {
                    if item.isKept {
                        service.unkeep(url)
                    } else {
                        service.keep(url)
                    }
                }
            }
            Button("Reveal in Finder") {
                onActionInteracted()
                service.reveal(Set(targetURLs))
            }
            Divider()
            Button("Move to Trash", role: .destructive) {
                onActionInteracted()
                service.trash(Set(targetURLs))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(fileName)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction { onClick([]) }
        .accessibilityAction(named: Text("Markup")) {
            onActionInteracted()
            service.markup(item.url)
        }
        .accessibilityAction(named: Text(item.isKept ? "Unkeep" : "Keep")) {
            onActionInteracted()
            if item.isKept { service.unkeep(item.url) } else { service.keep(item.url) }
        }
        .accessibilityAction(named: Text("Move to Trash")) {
            onActionInteracted()
            service.trash(Set(targetURLs))
        }
    }

    private var accessibilityValue: String {
        switch (isSelected, item.isKept) {
        case (true, true): "Selected, kept"
        case (true, false): "Selected"
        case (false, true): "Kept"
        case (false, false): ""
        }
    }
}

// MARK: Empty & Desktop Access Prompt States

private struct ScreenshotEmptyStrip: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .accessibilityHidden(true)

            Text("Recent screenshots will appear here")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                )
        )
        .accessibilityElement(children: .combine)
    }
}

private struct DesktopAccessPromptCard: View {
    let needsSettings: Bool
    let onAllow: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.white.opacity(0.10))
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("Allow Desktop Access")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("Show screenshots saved to your Desktop.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onAllow) {
                Text(needsSettings ? "Open Settings…" : "Allow")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule().fill(.white.opacity(isHovered ? 0.22 : 0.14)))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressButtonStyle())
            .onHover { isHovered = $0 }
            .accessibilityLabel(needsSettings ? "Open Desktop folder privacy settings" : "Allow Desktop access for screenshots")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(.white.opacity(0.06))
        )
    }
}

// MARK: Shared Screenshot Drag Source & Anchor

private struct ScreenshotShareAnchor: NSViewRepresentable {
    let ref: ScreenshotShareAnchorRef

    func makeNSView(context: Context) -> ScreenshotPassThroughView {
        let view = ScreenshotPassThroughView()
        ref.view = view
        return view
    }

    func updateNSView(_ nsView: ScreenshotPassThroughView, context: Context) {
        ref.view = nsView
    }
}

private final class ScreenshotPassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
