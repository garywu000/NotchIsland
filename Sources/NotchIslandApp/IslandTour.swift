import AppKit
import IslandCore
import SwiftUI

extension Notification.Name {
    static let notchIslandStartTour = Notification.Name("dev.notchisland.startTour")
}

/// One stop of the live tour: what the callout says, and what the real island does while it's shown.
struct TourStep {
    enum Action: Equatable {
        case close
        case open(ExpandedTab)
        case popup(TransientEvent)
    }
    /// An action and when it runs, in seconds after the step appears.
    struct Beat { let after: TimeInterval; let action: Action }

    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    let script: [Beat]

    /// The stops for this island: only tabs that are shown, and the Simple layout's single page when it's on.
    @MainActor static func steps(for island: IslandController) -> [TourStep] {
        let settings = island.hub.settings
        let simple = settings.simpleLayout
        let tabs = TabOrder.ordered(island.geometry.tabs, by: settings.tabOrder)
            .filter { $0 != .now && !settings.hiddenStandardTabs.contains($0.rawValue) }
        var steps: [TourStep] = [
            TourStep(symbol: "sparkles", tint: .blue, title: "This is Notch Island",
                     detail: "It lives around your camera and stays the size of the notch until there’s something to show.",
                     script: [Beat(after: 0, action: .close)]),
            TourStep(symbol: "cursorarrow.motionlines", tint: .indigo, title: "Point at the notch to open it",
                     detail: simple
                        ? "Rest the pointer on the notch or click it; ⌥⌘N works from anywhere. The Simple layout shows what’s playing and two widgets you pick in Settings."
                        : "Rest the pointer on the notch or click it; ⌥⌘N works from anywhere. The Now tab shows what’s playing, your next meeting, timers and quick controls.",
                     script: [Beat(after: 0, action: .open(.now))]),
        ]
        if !simple {
            for tab in tabs {
                switch tab {
                case .clipboard:
                    steps.append(TourStep(symbol: "doc.on.clipboard", tint: .orange, title: "Clipboard",
                                          detail: "Everything you copy, newest first. Click an item to copy it again, or start typing to search.",
                                          script: [Beat(after: 0, action: .open(.clipboard))]))
                case .shelf:
                    steps.append(TourStep(symbol: "tray.full.fill", tint: .teal, title: "Shelf",
                                          detail: "Drag files onto the notch to park them here, then drag them out to any app or folder. Drop on an action to AirDrop, zip or resize.",
                                          script: [Beat(after: 0, action: .open(.shelf))]))
                case .menuBar:
                    steps.append(TourStep(symbol: "menubar.rectangle", tint: .blue, title: "Menu Bar",
                                          detail: "Menu bar icons that macOS hides behind the notch are kept here, one click away.",
                                          script: [Beat(after: 0, action: .open(.menuBar))]))
                default: break
                }
            }
        }
        let swipeTab = simple ? nil : tabs.first
        steps.append(TourStep(symbol: "hand.draw", tint: .purple, title: "Swipe with two fingers",
                              detail: swipeTab == nil
                                ? "Swipe down on the notch to open it and up to close it. Escape closes it too."
                                : "Swipe down on the notch to open it, sideways to change tabs and up to close it. Escape closes it too.",
                              script: [Beat(after: 0, action: .open(.now))]
                                + (swipeTab.map { [Beat(after: 1.1, action: .open($0)), Beat(after: 2.2, action: .open(.now))] } ?? [])
                                + [Beat(after: swipeTab == nil ? 1.4 : 3.3, action: .close)]))
        steps.append(TourStep(symbol: "rectangle.on.rectangle", tint: .pink, title: "Pop-ups",
                              detail: "Volume, brightness, AirPods, charging, timers and more appear here instead of the macOS pop-ups. Choose which in Settings → Pop-ups.",
                              script: [Beat(after: 0, action: .close),
                                       Beat(after: 0.45, action: .popup(.volume(level: 0.6, muted: false))),
                                       Beat(after: 2.6, action: .popup(.bluetoothConnected(name: "AirPods Pro", symbol: "airpods.pro", batteryPercent: 85)))]))
        steps.append(TourStep(symbol: "cursorarrow.click.2", tint: .gray, title: "Right-click for Settings",
                              detail: "Right-click the island any time for Settings or to take this tour again.",
                              script: [Beat(after: 0, action: .close)]))
        return steps
    }
}

/// What the callout shows; the panel and the real island follow it.
@MainActor @Observable final class TourModel {
    var steps: [TourStep] = []
    var index = 0
    /// The island's outline in the panel's own coordinates (top-left origin).
    var target: CGRect = .zero
    var targetRadius: CGFloat = 10
    var panelWidth: CGFloat = 380
    var step: TourStep? { steps.indices.contains(index) ? steps[index] : nil }
}

/// The live tour: a callout under the real island that points at it, says what it is and shows it working.
/// The island stays on screen as usual; while the tour runs its own pointer handling is paused so a click on the
/// callout doesn't close what is being shown.
@MainActor final class IslandTour {
    private let model = TourModel()
    private var panel: TourPanel?
    private weak var island: IslandController?
    private var beats: [DispatchWorkItem] = []
    private static let calloutGap: CGFloat = 12
    private static let calloutRoom: CGFloat = 250

    var isRunning: Bool { panel != nil }
    /// Debug renders step through the running tour.
    private(set) static weak var active: IslandTour?
    var debugPanel: NSPanel? { panel }
    var debugStepCount: Int { model.steps.count }
    var debugIndex: Int { model.index }
    func debugNext() { go(1) }

    func start(on island: IslandController?) {
        guard let island else { return }
        if isRunning { end() }
        self.island = island
        Self.active = self
        model.steps = TourStep.steps(for: island)
        model.index = 0
        island.tourHold = true
        island.onTourEscape = { [weak self] in self?.end() }
        let panel = TourPanel(level: NSWindow.Level(rawValue: IslandPanel.islandLevel.rawValue + 1))
        panel.contentView = FirstMouseHostingView(rootView: TourOverlay(model: model, back: { [weak self] in self?.go(-1) },
                                                                        next: { [weak self] in self?.go(1) },
                                                                        skip: { [weak self] in self?.end() }))
        self.panel = panel
        layout()
        panel.orderFrontRegardless()
        panel.makeKey()
        track()
        run(model.index)
    }

    func end() {
        beats.forEach { $0.cancel() }
        beats = []
        panel?.orderOut(nil)
        panel = nil
        if let island {
            island.tourHold = false
            island.onTourEscape = nil
            island.close()
        }
        island = nil
    }

    private func go(_ delta: Int) {
        let next = model.index + delta
        guard model.steps.indices.contains(next) else { if delta > 0 { end() }; return }
        model.index = next
        run(next)
    }

    private func run(_ index: Int) {
        beats.forEach { $0.cancel() }
        beats = model.steps[index].script.map { beat in
            let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.perform(beat.action) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + beat.after, execute: item)
            return item
        }
    }

    private func perform(_ action: TourStep.Action) {
        guard let island else { return }
        switch action {
        case .close: if island.presentation.isExpanded { island.close() }
        case let .open(tab): island.openTab(tab)
        case let .popup(event): island.tourPopup(event)
        }
    }

    /// The callout follows the island as it grows and shrinks.
    private func track() {
        guard let island, panel != nil else { return }
        withObservationTracking { _ = island.spec } onChange: { [weak self] in
            Task { @MainActor in self?.layout(); self?.track() }
        }
    }

    private func layout() {
        guard let island, let panel else { return }
        let spec = island.spec
        let target = spec.frame
        let screen = island.geometry.screenFrame
        let width = max(target.width + 48, 380)
        let x = min(max(target.midX - width / 2, screen.minX + 8), screen.maxX - width - 8)
        let top = screen.maxY
        let height = top - target.minY + Self.calloutGap + Self.calloutRoom
        let frame = CGRect(x: x, y: top - height, width: width, height: height)
        model.panelWidth = width
        model.targetRadius = spec.bottomRadius
        model.target = CGRect(x: target.minX - x, y: top - target.maxY, width: target.width, height: target.height)
        panel.setFrame(frame, display: true)
    }
}

/// Clicks reach the callout's buttons on the first try, without activating the app.
final class TourPanel: NSPanel {
    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { true }
    /// The ring sits over the notch, in the menu bar: macOS would otherwise push the window below it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A soft ring around the island and the callout hanging under it.
struct TourOverlay: View {
    let model: TourModel
    let back: () -> Void
    let next: () -> Void
    let skip: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ring
            if let step = model.step {
                TourCallout(step: step, index: model.index, count: model.steps.count,
                            arrowX: model.target.midX - calloutX, back: back, next: next, skip: skip)
                    .offset(x: calloutX, y: model.target.maxY + 12)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: model.target)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var calloutX: CGFloat {
        min(max(model.target.midX - TourCallout.width / 2, 0), model.panelWidth - TourCallout.width)
    }

    private var ring: some View {
        let r = model.targetRadius + 5
        return UnevenRoundedRectangle(bottomLeadingRadius: r, bottomTrailingRadius: r, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 2)
            .shadow(color: .accentColor.opacity(0.6), radius: 6)
            .frame(width: model.target.width + 10, height: model.target.height + 5)
            .offset(x: model.target.minX - 5, y: model.target.minY)
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: model.target)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct TourCallout: View {
    static let width: CGFloat = 340
    let step: TourStep
    let index: Int
    let count: Int
    let arrowX: CGFloat
    let back: () -> Void
    let next: () -> Void
    let skip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(step.tint.gradient)
                    .frame(width: 28, height: 28)
                    .overlay { Image(systemName: step.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white) }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(index + 1) of \(count)").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                    Text(step.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                }
            }
            Text(step.detail)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.74))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 9)
            HStack(spacing: 8) {
                Button("Skip Tour", action: skip)
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if index > 0 {
                    Button("Back", action: back).buttonStyle(TourButtonStyle(primary: false))
                }
                Button(index == count - 1 ? "Done" : "Next", action: next)
                    .buttonStyle(TourButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 14)
        }
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.1))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.1)))
                .overlay(alignment: .topLeading) {
                    Triangle().fill(Color(white: 0.1))
                        .frame(width: 18, height: 8)
                        .offset(x: min(max(arrowX - 9, 18), Self.width - 36), y: -7.5)
                }
                .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tour, step \(index + 1) of \(count): \(step.title)")
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

private struct TourButtonStyle: ButtonStyle {
    let primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(primary ? .black : .white)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(Capsule().fill(primary ? Color(white: configuration.isPressed ? 0.8 : 0.96)
                                               : Color.white.opacity(configuration.isPressed ? 0.2 : 0.12)))
            .contentShape(Capsule())
    }
}
