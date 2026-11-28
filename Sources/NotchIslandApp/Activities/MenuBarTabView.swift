import AppKit
import IslandCore
import SwiftUI

enum MenuBarTabState: Equatable {
    case noAccess
    case scanning
    case items([TrayItem], tucking: Bool, dividerPlaced: Bool)
}

struct MenuBarTabActions {
    var open: (String) -> Void
    var setTucking: (Bool) -> Void
    var placeDivider: () -> Void
    var openAccessibilitySettings: () -> Void
    var dividerPlaced: () -> Void
    var interacted: () -> Void
}

private struct ScrollEdgeState: Equatable {
    var canScrollUp = false
    var canScrollDown = false
}

struct MenuBarTabView: View {
    let state: MenuBarTabState
    let actions: MenuBarTabActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showInMenuBar = false
    @State private var scrollContentHeight: CGFloat = 0
    @State private var scrollEdges = ScrollEdgeState()
    @State private var hasMeasuredScrollGeometry = false

    /// Leaves room for header (22 pt) + spacing (6 pt) inside the 234 pt body budget (330 pt card cap).
    private static let maxScrollHeight: CGFloat = 204

    init(state: MenuBarTabState, actions: MenuBarTabActions) {
        self.state = state
        self.actions = actions
    }

    var body: some View {
        Group {
            switch state {
            case .noAccess:
                NoAccessCard {
                    actions.interacted()
                    actions.openAccessibilitySettings()
                }
            case .scanning:
                ScanningSkeletonView()
            case let .items(items, tucking, dividerPlaced):
                itemsBody(items: items, tucking: tucking, dividerPlaced: dividerPlaced)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Items State

    private func itemsBody(items: [TrayItem], tucking: Bool, dividerPlaced: Bool) -> some View {
        let hidden = items.filter { $0.placement == .hiddenByMacOS }
        let tucked = items.filter { $0.placement == .tucked }
        let visible = items.filter { $0.placement == .visible }
        let showSectionHeaders = !hidden.isEmpty && !tucked.isEmpty
        let showBottomFade = scrollEdges.canScrollDown
            || (!hasMeasuredScrollGeometry && scrollContentHeight > Self.maxScrollHeight + 2)

        return VStack(alignment: .leading, spacing: 6) {
            trayHeader(
                hiddenCount: hidden.count,
                tuckedCount: tucked.count,
                totalCount: items.count,
                tucking: tucking,
                dividerPlaced: dividerPlaced
            )

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 8) {
                    if !hidden.isEmpty {
                        sectionBlock(title: "Hidden", items: hidden, showHeader: showSectionHeaders)
                    }

                    if !tucked.isEmpty {
                        sectionBlock(title: "Tucked", items: tucked, showHeader: showSectionHeaders)
                    }

                    if hidden.isEmpty && tucked.isEmpty {
                        if items.isEmpty {
                            EmptyScanRow()
                        } else {
                            EverythingFitsRow()
                        }
                    }

                    if !dividerPlaced {
                        DividerSetupCard(
                            onPlaceDivider: {
                                actions.placeDivider()
                            },
                            onDone: {
                                actions.interacted()
                                actions.dividerPlaced()
                            }
                        )
                    }

                    if !visible.isEmpty {
                        visibleDisclosureSection(items: visible)
                    }
                }
                .padding(.bottom, 4)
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
            .onScrollGeometryChange(for: ScrollEdgeState.self) { geo in
                let offsetY = geo.contentOffset.y + geo.contentInsets.top
                let maxOffset = max(0, geo.contentSize.height - geo.containerSize.height)
                return ScrollEdgeState(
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
            .frame(height: scrollContentHeight > 0 ? min(scrollContentHeight, Self.maxScrollHeight) : nil)
            .frame(maxHeight: Self.maxScrollHeight)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: items)
    }

    private func trayHeader(
        hiddenCount: Int,
        tuckedCount: Int,
        totalCount: Int,
        tucking: Bool,
        dividerPlaced: Bool
    ) -> some View {
        HStack(spacing: 8) {
            if hiddenCount > 0 && tuckedCount > 0 {
                Text("\(hiddenCount) hidden · \(tuckedCount) tucked")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
            } else if hiddenCount > 0 {
                HStack(spacing: 5) {
                    Text("Hidden")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.68))
                    Text("\(hiddenCount)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.42))
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            } else if tuckedCount > 0 {
                HStack(spacing: 5) {
                    Text("Tucked")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.68))
                    Text("\(tuckedCount)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.42))
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            } else {
                Text(totalCount == 0 ? "Menu Bar" : "All visible")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Text("Tuck")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(dividerPlaced ? 0.78 : 0.40))

                Toggle(
                    "Tuck",
                    isOn: Binding(
                        get: { tucking },
                        set: { newValue in
                            actions.interacted()
                            actions.setTucking(newValue)
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(!dividerPlaced)
                .opacity(dividerPlaced ? 1.0 : 0.45)
                .accessibilityLabel("Tuck menu bar icons")
                .accessibilityHint(
                    dividerPlaced
                        ? "Hides icons to the left of the divider"
                        : "Place the divider first to enable tucking"
                )
            }
            .help(
                dividerPlaced
                    ? "Hide menu bar icons to the left of the │ divider"
                    : "Place the │ divider first to enable tucking"
            )
        }
        .frame(height: 22)
    }

    private func sectionBlock(title: String, items: [TrayItem], showHeader: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if showHeader {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.60))
                    Text("\(items.count)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.40))
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }

            TrayTileGrid(items: items) { id in
                actions.open(id)
            }
        }
    }

    private func visibleDisclosureSection(items: [TrayItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VisibleDisclosureRow(
                count: items.count,
                isExpanded: showInMenuBar
            ) {
                actions.interacted()
                withAnimation(
                    reduceMotion
                        ? .easeOut(duration: 0.18)
                        : .spring(response: 0.26, dampingFraction: 0.86)
                ) {
                    showInMenuBar.toggle()
                }
            }

            if showInMenuBar {
                TrayTileGrid(items: items) { id in
                    actions.open(id)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -4)))
            }
        }
    }
}

// MARK: Grid & Tiles

private struct TrayTileGrid: View {
    let items: [TrayItem]
    let onOpen: (String) -> Void

    private static let columnsPerRow = 6

    private var rows: [[TrayItem]] {
        stride(from: 0, to: items.count, by: Self.columnsPerRow).map { start in
            Array(items[start..<min(start + Self.columnsPerRow, items.count)])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 4.4) {
                    ForEach(row) { item in
                        TrayTile(item: item) {
                            onOpen(item.id)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TrayTile: View {
    let item: TrayItem
    let onOpen: () -> Void

    private let presentation: TrayItemPresentation
    @State private var appIcon: NSImage?
    @State private var isHovered = false

    init(item: TrayItem, onOpen: @escaping () -> Void) {
        self.item = item
        self.onOpen = onOpen
        let resolved = TrayItemPresentation.resolve(item)
        self.presentation = resolved
        _appIcon = State(initialValue: resolved.isSystemItem ? nil : ArtworkView.appIcon(for: item.bundleID))
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 4) {
                iconView
                Text(presentation.displayName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(isHovered ? 1.0 : 0.72))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 2)
            .frame(width: 69, height: 58)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white.opacity(isHovered ? 0.10 : 0))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { isHovered = $0 }
        .onChange(of: item.bundleID) { _, newBundleID in
            appIcon = presentation.isSystemItem ? nil : ArtworkView.appIcon(for: newBundleID)
        }
        .help(presentation.tooltip)
        .contextMenu {
            Button("Open") {
                onOpen()
            }
        }
        .accessibilityLabel(presentation.displayName)
        .accessibilityHint("Opens \(presentation.displayName) menu bar menu")
        .accessibilityAction(named: Text("Open")) {
            onOpen()
        }
    }

    @ViewBuilder
    private var iconView: some View {
        if let appIcon, !presentation.isSystemItem {
            Image(nsImage: appIcon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.white.opacity(0.14))
                .frame(width: 28, height: 28)
                .overlay {
                    Image(systemName: presentation.symbolName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .accessibilityHidden(true)
        }
    }
}

// MARK: Supporting Rows & States

private struct VisibleDisclosureRow: View {
    let count: Int
    let isExpanded: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text("In Menu Bar (\(count))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(isHovered ? 0.85 : 0.65))
                Spacer(minLength: 8)
                Image(systemName: isExpanded ? MediaSymbols.chevronDown : MediaSymbols.chevronRight)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white.opacity(isHovered ? 0.10 : 0.06))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("In Menu Bar, \(count) items")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityHint(isExpanded ? "Collapses visible menu bar icons" : "Shows visible menu bar icons")
    }
}

private struct DividerSetupCard: View {
    let onPlaceDivider: () -> Void
    let onDone: () -> Void

    @State private var isPlaceHovered = false
    @State private var isDoneHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Choose Icons to Tuck")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button(action: onPlaceDivider) {
                    Text("Place Divider")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Capsule().fill(.white.opacity(isPlaceHovered ? 0.22 : 0.14)))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isPlaceHovered = $0 }
                .help("Close the island so you can see and ⌘-drag the │ divider")

                Button(action: onDone) {
                    Text("Done")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Capsule().fill(.white.opacity(isDoneHovered ? 0.16 : 0.08)))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isDoneHovered = $0 }
                .help("Mark the │ divider as placed and enable Tuck")
            }

            Text("Hold ⌘ and drag \(Text("│").fontWeight(.medium).foregroundStyle(Color.white)) in your menu bar to the right of icons you want to tuck.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(0.06))
        )
    }
}

private struct EverythingFitsRow: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: MediaSymbols.checkmarkCircle)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(.green.opacity(0.85))
                .accessibilityHidden(true)
            Text("Everything fits in your menu bar.")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(0.06))
        )
        .accessibilityElement(children: .combine)
    }
}

private struct EmptyScanRow: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: MediaSymbols.menuBar)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .accessibilityHidden(true)
            Text("No menu bar icons found.")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(0.06))
        )
        .accessibilityElement(children: .combine)
    }
}

private struct NoAccessCard: View {
    let onOpenSettings: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.white.opacity(0.10))
                .frame(width: 34, height: 34)
                .overlay {
                    Image(systemName: MediaSymbols.lockShield)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Allow Accessibility")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Allow Accessibility to see hidden menu bar icons.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onOpenSettings) {
                Text("Open Settings…")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Capsule().fill(.white.opacity(isHovered ? 0.22 : 0.14)))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressButtonStyle())
            .onHover { isHovered = $0 }
            .accessibilityLabel("Open Accessibility Settings")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white.opacity(0.06))
        )
    }
}

private struct ScanningSkeletonView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        let opacity = pulse ? 0.13 : 0.07

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Capsule()
                    .fill(.white.opacity(opacity))
                    .frame(width: 72, height: 10)
                Spacer()
                Capsule()
                    .fill(.white.opacity(opacity))
                    .frame(width: 52, height: 14)
            }
            .frame(height: 22)

            HStack(spacing: 4.4) {
                ForEach(0..<6, id: \.self) { _ in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(.white.opacity(opacity))
                            .frame(width: 28, height: 28)
                        Capsule()
                            .fill(.white.opacity(opacity))
                            .frame(width: 42, height: 7)
                    }
                    .frame(width: 69, height: 58)
                }
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scanning menu bar icons")
    }
}

// MARK: System Item Display Name & Symbol Mapping

@MainActor
private struct TrayItemPresentation {
    let displayName: String
    let symbolName: String
    let tooltip: String
    let isSystemItem: Bool

    private static let systemOwners: Set<String> = [
        "menubaragent",
        "systemuiserver",
        "textinputmenuagent",
        "controlcenter",
        "control center",
        "spotlight",
        "siri",
        "airplayuiagent",
        "notificationcenter",
        "windowserver",
    ]

    private static let systemBundleIDs: Set<String> = [
        "com.apple.menubaragent",
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.textinputmenuagent",
        "com.apple.spotlight",
        "com.apple.siri",
        "com.apple.siri.launcher",
        "com.apple.airplayuiagent",
        "com.apple.notificationcenterui",
    ]

    static func resolve(_ item: TrayItem) -> TrayItemPresentation {
        let trimmedOwner = item.owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerOwner = trimmedOwner.lowercased()
        let lowerBundle = item.bundleID?.lowercased() ?? ""
        let lowerTitle = trimmedTitle.lowercased()

        let isSystem = systemOwners.contains(lowerOwner) || systemBundleIDs.contains(lowerBundle)

        if isSystem {
            let (name, symbol) = resolveSystemItem(
                lowerOwner: lowerOwner,
                lowerBundle: lowerBundle,
                lowerTitle: lowerTitle,
                trimmedTitle: trimmedTitle
            )
            let tooltip = makeTooltip(displayName: name, rawTitle: trimmedTitle)
            return TrayItemPresentation(
                displayName: name,
                symbolName: symbol,
                tooltip: tooltip,
                isSystemItem: true
            )
        }

        let name: String = if !trimmedOwner.isEmpty {
            trimmedOwner
        } else if let bundleName = ArtworkView.appName(for: item.bundleID), !bundleName.isEmpty {
            bundleName
        } else if !trimmedTitle.isEmpty {
            trimmedTitle
        } else {
            "App"
        }

        let tooltip = makeTooltip(displayName: name, rawTitle: trimmedTitle)
        return TrayItemPresentation(
            displayName: name,
            symbolName: MediaSymbols.appDashed,
            tooltip: tooltip,
            isSystemItem: false
        )
    }

    private static func resolveSystemItem(
        lowerOwner: String,
        lowerBundle: String,
        lowerTitle: String,
        trimmedTitle: String
    ) -> (String, String) {
        if lowerOwner == "textinputmenuagent" || lowerBundle == "com.apple.textinputmenuagent"
            || lowerTitle.contains("input") || lowerTitle.contains("keyboard") {
            return ("Input Menu", MediaSymbols.inputMenu)
        }
        if lowerOwner == "spotlight" || lowerBundle == "com.apple.spotlight"
            || lowerTitle.contains("spotlight") {
            return ("Spotlight", MediaSymbols.spotlight)
        }
        if lowerOwner == "siri" || lowerBundle.hasPrefix("com.apple.siri")
            || lowerTitle.contains("siri") {
            let siriSymbol = NSImage(systemSymbolName: "siri", accessibilityDescription: nil) != nil
                ? "siri"
                : MediaSymbols.siri
            return ("Siri", siriSymbol)
        }
        if lowerTitle.contains("wi-fi") || lowerTitle.contains("wi\u{2011}fi")
            || lowerTitle.contains("wifi") || lowerTitle.contains("airport") {
            return ("Wi\u{2011}Fi", MediaSymbols.wifi)
        }
        if lowerTitle.contains("battery") || lowerTitle.contains("power")
            || lowerTitle.contains("charging") || lowerTitle.contains("charged") {
            return ("Battery", MediaSymbols.battery100)
        }
        if lowerTitle.contains("control center") || lowerTitle.contains("controlcenter") {
            return ("Control Center", MediaSymbols.controlCenter)
        }
        if lowerTitle.contains("focus") || lowerTitle.contains("do not disturb") {
            return ("Focus", MediaSymbols.focus)
        }
        if lowerTitle.contains("clock") || lowerTitle.contains("date") || looksLikeClockTime(lowerTitle) {
            return ("Clock", MediaSymbols.clock)
        }
        if lowerTitle.contains("sound") || lowerTitle.contains("volume") || lowerTitle.contains("audio") {
            return ("Sound", MediaSymbols.speakerWave2)
        }
        if lowerTitle.contains("bluetooth") {
            return ("Bluetooth", MediaSymbols.bluetoothFallback)
        }
        if lowerTitle.contains("display") || lowerTitle.contains("screen mirroring")
            || lowerTitle.contains("mirroring") || lowerTitle.contains("airplay") {
            return ("Display", MediaSymbols.display)
        }
        if lowerOwner == "controlcenter" || lowerOwner == "control center"
            || lowerBundle == "com.apple.controlcenter" {
            return (trimmedTitle.isEmpty ? "Control Center" : trimmedTitle, MediaSymbols.controlCenter)
        }
        if !trimmedTitle.isEmpty {
            return (trimmedTitle, MediaSymbols.menuBar)
        }
        return ("System", MediaSymbols.menuBar)
    }

    /// macOS's Clock status item reports the formatted time (e.g. "Fri Nov 27 8:29 PM") as its AX title.
    private static func looksLikeClockTime(_ text: String) -> Bool {
        guard let colon = text.firstIndex(of: ":"),
              colon > text.startIndex else { return false }
        let before = text[text.index(before: colon)]
        let afterIndex = text.index(after: colon)
        guard afterIndex < text.endIndex else { return false }
        return before.isNumber && text[afterIndex].isNumber
    }

    private static func makeTooltip(displayName: String, rawTitle: String) -> String {
        guard !rawTitle.isEmpty,
              rawTitle.caseInsensitiveCompare(displayName) != .orderedSame else {
            return displayName
        }
        return "\(displayName) — \(rawTitle)"
    }
}
