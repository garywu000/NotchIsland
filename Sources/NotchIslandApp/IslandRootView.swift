import IslandCore
import SwiftUI

/// Everything drawn inside the fixed panel: the black silhouette and its content.
struct IslandRootView: View {
    let controller: IslandController
    /// Motion blur on the island's content while it morphs (the iPhone smears content mid-transition).
    @State private var contentBlur: CGFloat = 0

    /// How much the menu bar items beside the island blur away: fully when expanded, a little while
    /// the island "notices" the pointer or is pressed.
    private var veilIntensity: CGFloat {
        switch controller.presentation {
        case .expanded: 1
        case .anticipation: 0.45
        default: controller.pressed ? 0.3 : 0
        }
    }

    var body: some View {
        let spec = controller.spec
        let ear = spec.earRadius
        let shape = IslandSilhouette(bottomRadius: spec.bottomRadius, earRadius: ear)
        let presentation = controller.presentation
        let lifted = presentation != .idle || controller.launchPulse   // rim + shadow only when not hiding as the notch
        // The panel is centred on the notch; asymmetric wings shift the shape sideways.
        let offsetX = spec.frame.midX - controller.geometry.notchRect.midX

        // Island body in panel coordinates (panel is centred on the notch, top-left origin).
        let bodyInPanel = CGRect(x: IslandPanel.size.width / 2 + offsetX - spec.frame.width / 2, y: 0,
                                 width: spec.frame.width, height: spec.frame.height)

        ZStack(alignment: .topLeading) {
            NeighbourVeil(islandFrameInPanel: bodyInPanel, menuBarHeight: controller.geometry.menuBarHeight,
                          panelWidth: IslandPanel.size.width, intensity: veilIntensity)
            shape
                .fill(.black)
                .overlay {
                    // Faint inner rim so the card doesn't dissolve into dark apps (design review #11),
                    // fading out towards the top ears.
                    shape.stroke(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.12)],
                                                startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        .opacity(lifted ? 1 : 0)
                }
                .overlay(alignment: .top) {
                    IslandContent(controller: controller)
                        .frame(width: spec.frame.width, height: spec.frame.height)
                        .blur(radius: contentBlur)
                }
                .clipShape(shape)
                .shadow(color: .black.opacity(presentation.isExpanded ? 0.45 : 0), radius: 18, y: 8)
                .frame(width: spec.frame.width + 2 * ear, height: spec.frame.height)
                // Press: squeeze slightly towards the top before opening (released → springs out).
                .scaleEffect(x: controller.pressed ? 0.95 : 1, y: controller.pressed ? 0.9 : 1, anchor: .top)
                .frame(width: IslandPanel.size.width, alignment: .top)
                .offset(x: offsetX)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Notch Island")
        }
        .frame(width: IslandPanel.size.width, height: IslandPanel.size.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .onChange(of: controller.presentation) { _, _ in
            guard !controller.reduceMotion else { return }
            // Smear the content at the start of every morph, then let it come back into focus.
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { contentBlur = 7 }
            withAnimation(.easeOut(duration: 0.38).delay(0.04)) { contentBlur = 0 }
        }
    }
}

private struct IslandContent: View {
    let controller: IslandController

    var body: some View {
        switch controller.presentation {
        case let .expanded(mode, tab):
            ExpandedView(controller: controller, mode: mode, tab: tab)
                .transition(AnyTransition.asymmetric(
                    insertion: AnyTransition(.blurReplace).combined(with: .scale(scale: 0.95, anchor: .top))
                        .animation(.easeOut(duration: 0.22).delay(0.08)),
                    removal: AnyTransition.opacity.animation(.easeIn(duration: 0.08))))
        case .compact:
            CompactView(controller: controller)
                .transition(AnyTransition.opacity.animation(.easeOut(duration: 0.15).delay(0.08)))
        case .idle, .anticipation:
            Color.clear
        }
    }
}

// MARK: Expanded

private struct ExpandedView: View {
    let controller: IslandController
    let mode: OpenMode
    let tab: ExpandedTab

    var body: some View {
        let notchWidth = controller.geometry.notchRect.width
        VStack(spacing: 10) {
            // Header beside the notch: date left, time right; the notch area itself collapses a pinned island.
            HStack(spacing: 0) {
                TimelineView(.everyMinute) { ctx in
                    HStack(spacing: 0) {
                        Text(ctx.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear
                            .frame(width: notchWidth)
                            .contentShape(Rectangle())
                            .onTapGesture { controller.send(.collapseTapped) }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel("Close island")
                        Text(ctx.date, format: .dateTime.hour().minute())
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 22)
            .frame(height: controller.geometry.menuBarHeight)

            HStack(spacing: 6) {
                ForEach(ExpandedTab.allCases, id: \.self) { t in
                    Button { controller.send(.selectTab(t)) } label: {
                        Text(t.title)
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Capsule().fill(.white.opacity(t == tab ? 0.16 : 0)))
                            .foregroundStyle(.white.opacity(t == tab ? 1 : 0.6))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(t == tab ? [.isSelected] : [])
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sections")

            EmptyStateView(tab: tab)
                .id(tab)
                .transition(AnyTransition.opacity.combined(with: .offset(y: 4)))
                .frame(maxHeight: .infinity)

            // Pinned cue + close target (design review #3).
            Capsule()
                .fill(.white.opacity(0.35))
                .frame(width: 28, height: 4)
                .padding(.vertical, 4).padding(.horizontal, 20)
                .contentShape(Rectangle())
                .onTapGesture { controller.send(.collapseTapped) }
                .opacity(mode == .pinned ? 1 : 0)
                .allowsHitTesting(mode == .pinned)
                .accessibilityLabel("Close island")
                .accessibilityAddTraits(.isButton)
        }
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            // Clicking the card's background pins a hover-opened island.
            Color.black.opacity(0.001).onTapGesture { controller.send(.backgroundTapped) }
        }
        .animation(controller.reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.28, dampingFraction: 0.86), value: tab)
        .animation(.easeOut(duration: 0.2), value: mode)
    }
}

private struct EmptyStateView: View {
    let tab: ExpandedTab

    var body: some View {
        let (symbol, title, body) = tab.emptyState
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text(body).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
        .accessibilityElement(children: .combine)
    }
}

extension ExpandedTab {
    var title: String {
        switch self { case .now: "Now"; case .menuBar: "Menu Bar"; case .shelf: "Shelf" }
    }
    /// Milestone 1 placeholders: honest about what isn't built yet (design review #5).
    var emptyState: (symbol: String, title: String, body: String) {
        switch self {
        case .now: ("music.note", "Now Playing", "Media controls and live activities arrive in the next update.")
        case .menuBar: ("menubar.rectangle", "Menu Bar", "Icons macOS hides beside the notch will appear here in a later update.")
        case .shelf: ("tray.and.arrow.down", "File Shelf", "Drag-and-drop file holding arrives in a later update.")
        }
    }
}

// MARK: Compact (demo activity, Milestone 1 only)

private struct CompactView: View {
    let controller: IslandController
    @State private var pulse = false

    var body: some View {
        let notchWidth = controller.geometry.notchRect.width
        Group {
            switch controller.machine.compactStyle {
            case let .wings(leading, trailing):
                HStack(spacing: 0) {
                    dot(size: 8).frame(width: leading).opacity(leading > 0 ? 1 : 0)
                    Color.clear.frame(width: notchWidth)
                    Text("Demo").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: trailing).opacity(trailing > 0 ? 1 : 0)
                }
                .frame(maxHeight: .infinity)
            case .chin:
                // 22 pt visible strip below the camera: glyph + short label.
                HStack(spacing: 6) {
                    dot(size: 7)
                    Text("Demo").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 4)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Demo activity")
        .onAppear {
            guard !controller.reduceMotion else { pulse = true; return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse = true }
        }
    }

    private func dot(size: CGFloat) -> some View {
        Circle().fill(.green).frame(width: size, height: size)
            .scaleEffect(pulse ? 1 : 0.6).opacity(pulse ? 1 : 0.5)
    }
}
