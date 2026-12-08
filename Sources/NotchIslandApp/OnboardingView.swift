import AppKit
import ApplicationServices
import Combine
import CoreBluetooth
import EventKit
import IslandPlatform
import SwiftUI

@MainActor
final class OnboardingWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var store: SettingsStore?
    var isVisible: Bool { window?.isVisible == true }

    func show(store: SettingsStore, hub: ActivityHub, page: OnboardingView.Page = .welcome, afterUpdate: Bool = false) {
        if let window { ForegroundWindows.show(window); return }
        self.store = store
        let w = Self.makeWindow(OnboardingView(store: store, hub: hub, page: page, afterUpdate: afterUpdate) { [weak self] in self?.finish() })
        w.delegate = self
        w.center()
        window = w
        ForegroundWindows.show(w)
    }

    /// The same chrome the real window uses; the debug bridge renders pages off-screen through it.
    static func makeWindow(_ view: OnboardingView) -> NSWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: OnboardingView.size),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Welcome to Notch Island"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = .black
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view)
        return w
    }

    private func finish() { window?.close() }
    func windowWillClose(_ notification: Notification) {
        store?.value.onboardingCompleted = true
        window = nil
    }
}

/// First-run guide. Follows the product page: black, one faint studio light from the top, colour only inside the product.
struct OnboardingView: View {
    enum Page: Int, CaseIterable {
        case welcome, features, gestures, permissions, ready
    }

    static let size = CGSize(width: 600, height: 660)
    /// Debug renders only: draw the pages as a brand-new Mac sees them (nothing allowed yet, Accessibility hint shown).
    static var renderFresh = false

    let store: SettingsStore
    let hub: ActivityHub
    let finish: () -> Void
    /// Opened by the first launch after a one-click update, which resets these permissions.
    let afterUpdate: Bool

    @State private var page: Page
    @State private var forward = true
    @State private var refresh = Date.now
    @State private var sampleOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sentToAccessibility = false
    @State private var wasTrusted = AXIsProcessTrusted()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(store: SettingsStore, hub: ActivityHub, page: Page = .welcome, afterUpdate: Bool = false, finish: @escaping () -> Void) {
        self.store = store
        self.hub = hub
        self.afterUpdate = afterUpdate
        self.finish = finish
        _page = State(initialValue: page)
    }

    var body: some View {
        let _ = refresh
        VStack(spacing: 0) {
            ZStack {
                content
                    .id(page)
                    .transition(.asymmetric(
                        insertion: .offset(x: forward ? 40 : -40).combined(with: .opacity),
                        removal: .offset(x: forward ? -40 : 40).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            ZStack {
                Color.black
                RadialGradient(colors: [.white.opacity(0.075), .clear], center: .top, startRadius: 0, endRadius: 420)
                    .scaleEffect(x: 1.5, y: 1, anchor: .top)
            }
            .ignoresSafeArea()
        }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .welcome: welcomePage
        case .features: featuresPage
        case .gestures: gesturesPage
        case .permissions: permissionsPage.onReceive(clock) { time in
            refresh = time
            let trusted = AXIsProcessTrusted()
            if trusted, !wasTrusted, sentToAccessibility { PermissionRequests.bringBack("Welcome to Notch Island") }
            wasTrusted = trusted
        }
        case .ready: readyPage
        }
    }

    private func go(_ next: Page) {
        forward = next.rawValue > page.rawValue
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { page = next }
    }

    // MARK: Welcome

    private var welcomePage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)
            NotchDemo()
            Text("Welcome to Notch Island")
                .font(.system(size: 34, weight: .semibold))
                .tracking(-0.8)
                .multilineTextAlignment(.center)
                .padding(.top, 30)
            Text("Point at the notch to open your music, timers, and Shelf.")
                .font(.system(size: 16))
                .foregroundStyle(Ink.dim)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .padding(.top, 12)
            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: What it does

    private var featuresPage: some View {
        let items: [(String, Color, String, String)] = [
            ("music.note", .pink, "Now Playing", "Artwork, a live waveform and controls for any music app or browser."),
            ("rectangle.on.rectangle", .orange, "Pop-ups", "Volume, brightness, charging, AirPods and more, in place of the macOS HUD."),
            ("calendar", .red, "Meetings and timers", "A countdown to your next meeting with one-click Join, and timers."),
            ("tray.full.fill", .teal, "Shelf and Clipboard", "Drop files on the notch to keep them close; your recent copies, one hover away."),
            ("camera.viewfinder", .purple, "Screenshots", "New screenshots wait in the island, ready to drag anywhere."),
            ("menubar.rectangle", .blue, "Menu bar tray", "Icons hidden behind the notch, back within reach."),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            PageHeader(eyebrow: "What it does",
                       title: "Out of the way until it’s useful.",
                       detail: "The island stays the size of the notch and grows when there’s something to show.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(items, id: \.2) { symbol, tint, title, detail in
                    HStack(alignment: .top, spacing: 11) {
                        SymbolTile(symbol: symbol, tint: tint, size: 26)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).font(.system(size: 13.5, weight: .semibold))
                            Text(detail).font(.system(size: 12)).foregroundStyle(Ink.mute)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.card))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Ink.line))
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 24)
        }
        .padding(.horizontal, 44)
        .padding(.top, 54)
    }

    // MARK: How to use it

    private var gesturesPage: some View {
        let rows: [(String, String, String)] = [
            ("cursorarrow.motionlines", "Point at the notch", "It opens after a moment. Move away and it closes."),
            ("hand.draw", "Swipe with two fingers", "Down on the notch to open, sideways to change tabs, up to close."),
            ("arrow.down.doc", "Drag files to the notch", "Drop them on the Shelf, or on an action like AirDrop, Zip or Resize."),
            ("keyboard", "⌥⌘N from anywhere", "Opens or closes the island. Escape closes it too."),
            ("cursorarrow.click.2", "Right-click the island", "For Settings and this tour. Opening Notch Island again from Applications shows Settings too."),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            PageHeader(eyebrow: "How to use it",
                       title: "A few moves to know.",
                       detail: "No new habits needed: it works with the pointer, trackpad and keyboard you already use.")
            Card {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider().overlay(Ink.line).padding(.leading, 56) }
                    HStack(spacing: 14) {
                        Image(systemName: row.0)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.1)))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.1).font(.system(size: 14, weight: .semibold))
                            Text(row.2).font(.system(size: 12)).foregroundStyle(Ink.mute)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 24)
        }
        .padding(.horizontal, 44)
        .padding(.top, 54)
    }

    // MARK: Permissions

    private var permissionsPage: some View {
        let rows: [PermissionRow] = [
            // Accessibility alone covers the keys too (volume, brightness, Escape, ⌘C): Input Monitoring is no longer
            // asked for. Tested with it reset — keys still caught — and it was the step people got stuck on.
            PermissionRow(symbol: "accessibility", tint: .blue, title: PermissionNames.accessibility(),
                          detail: "Use system key pop-ups, Escape to close, and menu bar controls.",
                          granted: !Self.renderFresh && AXIsProcessTrusted(), action: "Allow", prominent: true,
                          hint: Self.renderFresh || sentToAccessibility && !AXIsProcessTrusted()
                              ? "In System Settings, turn on Notch Island. Already on? Switch it off and on again." : nil) {
                PermissionRequests.accessibility()
                sentToAccessibility = true
            },
            PermissionRow(symbol: "calendar", tint: .red, title: "Calendar",
                          detail: "Count down to your next meeting and join it in one click.",
                          granted: !Self.renderFresh && EKEventStore.authorizationStatus(for: .event) == .fullAccess, action: "Connect") {
                if EKEventStore.authorizationStatus(for: .event) == .denied { hub.reconnectCalendar() } else { hub.connectCalendar() }
            },
            PermissionRow(symbol: "headphones", tint: .indigo, title: "Bluetooth",
                          detail: "Show your AirPods and headphones as they connect, with battery levels.",
                          granted: !Self.renderFresh && CBManager.authorization == .allowedAlways, action: "Connect") { hub.requestBluetoothAccess() },
        ]
        let allowed = rows.filter(\.granted).count
        return VStack(alignment: .leading, spacing: 0) {
            if afterUpdate {
                PageHeader(eyebrow: "Updated to \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "the latest version")",
                           title: "Allow these once more.",
                           detail: "Turn on \(PermissionNames.accessibility()) for this copy. If it already looks enabled in System Settings, turn it off and back on.")
            } else {
                PageHeader(eyebrow: "Permissions",
                           title: "Turn on what you’ll use.",
                           detail: "Start with \(PermissionNames.accessibility()): it powers most of the island. The other two are optional, and you can change any of them later.")
            }
            HStack {
                Text("\(allowed) of \(rows.count) allowed")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(allowed == rows.count ? Ink.green : Ink.mute)
                    .contentTransition(.numericText())
                Spacer()
            }
            .padding(.top, 22)
            .padding(.bottom, 8)
            Card {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider().overlay(Ink.line).padding(.leading, 56) }
                    row
                }
            }
            Label("Now Playing needs no permission. Nothing you allow here leaves your Mac.", systemImage: "lock.fill")
                .font(.system(size: 12))
                .foregroundStyle(Ink.mute)
                .padding(.top, 14)
        }
        .padding(.horizontal, 44)
        .padding(.top, 54)
    }

    // MARK: Practice

    private var readyPage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 35)
            Text("Try the island")
                .font(.system(size: 34, weight: .semibold))
                .tracking(-0.8)
            Text("Click the sample notch to open the player.")
                .font(.system(size: 16))
                .foregroundStyle(Ink.dim)
                .padding(.top, 10)
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) { sampleOpen.toggle() }
            } label: {
                NotchDemo(fixed: sampleOpen ? .playing : .idle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(sampleOpen ? "Close sample island" : "Open sample island")
            .padding(.top, 24)
            Text("Everything can be changed in Settings, and this tour is in About whenever you want it again.")
                .font(.system(size: 14))
                .foregroundStyle(Ink.dim)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .padding(.top, 20)
            Button("Open Settings") {
                finish()
                NotificationCenter.default.post(name: .notchIslandOpenSettings, object: SettingsSection.layout)
            }
            .buttonStyle(.bordered)
            .padding(.top, 10)
            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            HStack(spacing: 14) {
                if !afterUpdate, let previous = Page(rawValue: page.rawValue - 1) {
                    Button("Back") { go(previous) }
                }
                if !afterUpdate, page != .ready {
                    Button("Skip Tour", action: finish)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Ink.dim)
            .frame(minWidth: 150, alignment: .leading)
            Spacer()
            Group {
                switch page {
                case .welcome: Button("Get Started") { go(.permissions) }
                case .ready: Button("Done", action: finish)
                case .permissions where afterUpdate: Button("Done", action: finish)
                default: Button("Continue") { if let next = Page(rawValue: page.rawValue + 1) { go(next) } }
                }
            }
            .buttonStyle(PillButtonStyle())
            .keyboardShortcut(.defaultAction)
            .frame(minWidth: 150, alignment: .trailing)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .overlay {
            HStack(spacing: 6) {
                ForEach(afterUpdate ? [] : Page.allCases, id: \.self) { p in
                    Capsule()
                        .fill(p == page ? Color.white : Color.white.opacity(0.22))
                        .frame(width: p == page ? 18 : 6, height: 6)
                }
            }
            .animation(.smooth(duration: 0.35), value: page)
            .accessibilityElement()
            .accessibilityLabel("Page \(page.rawValue + 1) of \(Page.allCases.count)")
        }
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

// MARK: - Palette (the product page's tokens)

private enum Ink {
    static let dim = Color(red: 0.631, green: 0.631, blue: 0.651)      // #a1a1a6
    static let mute = Color(red: 0.525, green: 0.525, blue: 0.545)     // #86868b
    static let line = Color.white.opacity(0.08)
    static let card = Color.white.opacity(0.045)
    static let green = Color(red: 0.188, green: 0.82, blue: 0.345)     // #30d158
}

// MARK: - Building blocks

private struct PageHeader: View {
    let eyebrow: String
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(eyebrow).font(.system(size: 14, weight: .medium)).foregroundStyle(Ink.mute)
            Text(title)
                .font(.system(size: 32, weight: .semibold))
                .tracking(-0.8)
                .padding(.top, 8)
            Text(detail)
                .font(.system(size: 15))
                .foregroundStyle(Ink.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Ink.line))
    }
}

/// A System Settings–style symbol tile.
private struct SymbolTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 30
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

private struct PermissionRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    let granted: Bool
    let action: String
    var prominent = false
    var hint: String? = nil
    let request: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            SymbolTile(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Ink.mute).fixedSize(horizontal: false, vertical: true)
                if let hint {
                    Label(hint, systemImage: "arrow.turn.down.right")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.blue)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 3)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 12)
            if granted {
                Label("Allowed", systemImage: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Ink.green)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(Ink.green.opacity(0.14)))
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else if prominent {
                Button(action, action: request).controlSize(.regular).buttonStyle(.borderedProminent)
            } else {
                Button(action, action: request).controlSize(.regular)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .animation(.smooth(duration: 0.3), value: granted)
        .accessibilityElement(children: .combine)
        .accessibilityValue(granted ? "Allowed" : "Not allowed")
    }
}

/// The site's primary button: a light pill on black.
private struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .fixedSize()
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.black)
            .padding(.horizontal, 20)
            .frame(height: 34)
            .background(Capsule().fill(configuration.isPressed ? Color(white: 0.82) : Color(white: 0.96)))
            .contentShape(Capsule())
    }
}

// MARK: - Animated notch

/// A small MacBook screen whose notch cycles through what the island does. Holds still with Reduce Motion.
struct NotchDemo: View {
    enum Scene { case idle, music, playing, timer }

    var fixed: Scene? = nil
    @State private var scene: Scene = .idle
    @State private var beat = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let screen = CGSize(width: 400, height: 150)
    private let notch = CGSize(width: 84, height: 20)

    var body: some View {
        let shown = fixed ?? (reduceMotion ? .playing : scene)
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.12, green: 0.13, blue: 0.2), Color(red: 0.05, green: 0.05, blue: 0.08)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay {
                    RadialGradient(colors: [Color(red: 0.25, green: 0.35, blue: 0.9).opacity(0.32), .clear],
                                   center: .bottom, startRadius: 0, endRadius: 190)
                        .scaleEffect(x: 1.6, y: 1, anchor: .bottom)
                }
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            menuBar
            island(shown)
        }
        .frame(width: screen.width, height: screen.height)
        .accessibilityElement()
        .accessibilityLabel("The notch turning into an island that shows music and a timer")
        .task(id: fixed == nil && !reduceMotion) {
            guard fixed == nil, !reduceMotion else { return }
            let order: [Scene] = [.idle, .music, .playing, .music, .timer]
            var i = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(order[i] == .playing ? 2.6 : 1.8))
                i = (i + 1) % order.count
                withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) { scene = order[i] }
            }
        }
        .task(id: !reduceMotion && (fixed == nil || shown == .music || shown == .playing)) {
            guard !reduceMotion, fixed == nil || shown == .music || shown == .playing else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(0.45)) } catch { return }
                withAnimation(.easeInOut(duration: 0.4)) { beat.toggle() }
            }
        }
    }

    private var menuBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "applelogo").font(.system(size: 8))
            ForEach([22, 16, 26], id: \.self) { w in Capsule().fill(Color.white.opacity(0.35)).frame(width: CGFloat(w), height: 3) }
            Spacer()
            ForEach([10, 10, 14, 24], id: \.self) { w in Capsule().fill(Color.white.opacity(0.35)).frame(width: CGFloat(w), height: 3) }
        }
        .foregroundStyle(.white.opacity(0.7))
        .padding(.horizontal, 12)
        .frame(height: notch.height)
    }

    private func frame(for scene: Scene) -> (CGSize, CGFloat) {
        switch scene {
        case .idle: (notch, 6)
        case .music, .timer: (CGSize(width: notch.width + 64, height: notch.height), 8)
        case .playing: (CGSize(width: 236, height: 84), 20)
        }
    }

    private func island(_ scene: Scene) -> some View {
        let (size, radius) = frame(for: scene)
        return UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
            .fill(.black)
            .frame(width: size.width, height: size.height)
            .overlay { islandContent(scene).transition(.opacity.animation(.easeOut(duration: 0.2))) }
            .shadow(color: .black.opacity(scene == .playing ? 0.5 : 0), radius: 14, y: 6)
    }

    @ViewBuilder private func islandContent(_ scene: Scene) -> some View {
        switch scene {
        case .idle:
            EmptyView()
        case .music:
            HStack {
                artwork(13, corner: 3)
                Spacer()
                bars(height: 9)
            }
            .padding(.horizontal, 9)
        case .timer:
            HStack {
                Image(systemName: "timer").font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange)
                Spacer()
                Text("12:34").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundStyle(.orange)
            }
            .padding(.horizontal, 9)
        case .playing:
            HStack(spacing: 10) {
                artwork(48, corner: 10)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Midnight Drive").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    Text("Island FM").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    Capsule().fill(.white.opacity(0.2)).frame(height: 3)
                        .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 52) }
                        .padding(.top, 5)
                }
                bars(height: 14)
            }
            .padding(.horizontal, 14)
            .padding(.top, 22)
            .padding(.bottom, 10)
        }
    }

    private func artwork(_ side: CGFloat, corner: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 1, green: 0.42, blue: 0.3), Color(red: 0.55, green: 0.2, blue: 0.85)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: side, height: side)
    }

    private func bars(height: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                let tall = (i % 2 == 0) == beat
                Capsule().fill(Color(red: 1, green: 0.55, blue: 0.4))
                    .frame(width: 2.2, height: height * (tall ? 1 : 0.45))
            }
        }
        .frame(height: height)
    }
}
