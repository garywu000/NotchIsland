import IslandCore
import SwiftUI

/// Everything drawn inside the fixed panel: the menu bar blur, the black silhouette and its content.
struct IslandRootView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let controller: IslandController
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let d = controller.spec   // target; the springs below carry the shape there, width and height separately
        let geometry = controller.geometry
        let presentation = controller.presentation
        let shape = IslandSilhouette(bottomRadius: d.bottomRadius, earRadius: d.earRadius,
                                     minBodyWidth: geometry.notchRect.width, minHeight: geometry.notchRect.height,
                                     isFloating: geometry.isFloating, hardwareTolerance: 0.5 / displayScale)
        // The glow always traces the outline, even when the shell is hidden behind the hardware notch.
        // On the bare notch it follows the hardware's own curves, so the rim sits exactly on the glass edge.
        let bare = presentation == .idle
        let outset = geometry.isFloating ? 0 : controller.hub.hardwareNotchOutset
        let hub = controller.hub
        let notchSize = CGSize(width: geometry.notchRect.width + 2 * outset, height: geometry.notchRect.height + outset)
        let glowShape = bare && !geometry.isFloating && hub.hardwareNotchContinuous
            ? AnyShape(ContinuousNotchOutline(size: notchSize, bottomRadius: hub.hardwareNotchRadius))
            : AnyShape(IslandSilhouette(bottomRadius: bare ? hub.hardwareNotchRadius : d.bottomRadius,
                                        earRadius: bare ? hub.hardwareNotchFlare : d.earRadius,
                                        minBodyWidth: bare ? notchSize.width : geometry.notchRect.width,
                                        minHeight: bare ? notchSize.height : geometry.notchRect.height,
                                        isFloating: geometry.isFloating, hardwareEdge: true))
        // Only on the closed island: an open card or a pop-up would carry the ring down towards Siri's orb.
        let closed = presentation == .idle || presentation == .compact
        let siriListening = controller.hub.siriListening
        let siriMuted = controller.hub.privacy.usage.microphoneMuted
        // A rim along a wing at camera height draws a grey ledge against the black hardware.
        let lifted = geometry.isFloating || d.frame.height > geometry.notchRect.height
        let offsetX = d.frame.midX - geometry.notchRect.midX           // panel is centred on the notch
        let bodyInPanel = CGRect(x: IslandPanel.size.width / 2 + offsetX - d.frame.width / 2, y: 0,
                                 width: d.frame.width, height: d.frame.height)
        // Pressing a collapsed island: from idle it bulges out of the bezel (squeezing would hide behind it);
        // from compact it squeezes in.
        let idle = presentation == .idle
        let pressing = controller.pressed && !controller.reduceMotion && presentation != .dropTarget
        let width = d.frame.width * (idle && pressing ? 1.04 : 1)
        let height = d.frame.height * (idle && pressing ? 1.14 : 1)
        let squeeze = pressing && !idle

        ZStack(alignment: .topLeading) {
            // Untinted, system-appearance blur over the real menu bar icons beside the island.
            if !reduceTransparency && !geometry.isFloating {
                NeighbourVeil(islandFrameInPanel: bodyInPanel, menuBarHeight: geometry.menuBarHeight,
                              panelWidth: IslandPanel.size.width, reach: controller.veilReach,
                              intensity: controller.veilIntensity)
                    .animation(controller.motion.horizontal, value: bodyInPanel)
                    .animation(controller.motion.veil, value: controller.veilReach)
                    .animation(controller.motion.veil, value: controller.veilIntensity)
            }

            shape
                .fill(.black)
                // Cast from the opaque outline so media updates do not invalidate the shadow.
                .shadow(color: .black.opacity(presentation.isExpanded ? 0.45 : 0), radius: 18, y: 8)
                // Siri listening: a halo behind the shell (traced around the hardware notch too, where the
                // shell itself is hidden) and a rim on top of it.
                .background { SiriGlowLayer(part: .halo, shape: glowShape, active: siriListening, muted: siriMuted, hidden: !closed, edgeAnchored: !geometry.isFloating, reduceMotion: controller.reduceMotion) }
                .overlay(alignment: .top) {
                    ZStack(alignment: .top) {
                        // Keep the rim below the camera glass. A flat stroke avoids
                        // shading the entire outline again as the shell changes size.
                        shape.stroke(.white.opacity(0.12), lineWidth: 2)
                            .mask {
                                Rectangle().padding(.top, geometry.isFloating ? 1 : geometry.menuBarHeight)
                            }
                            .opacity(lifted ? 1 : 0)
                        IslandContent(controller: controller)
                    }
                    // Min AND max: the frame then takes exactly the black fill's (animating) size. With only a
                    // maximum, content wider than the fill (a 340 pt pop-up arriving while the shape still springs
                    // open) made this layer — and so its clip — wider than the black, and the content spilled out
                    // past the island's edges until the pop-up ended (user report; Codex bug scan #1).
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .clipShape(shape)
                }
                .overlay { SiriGlowLayer(part: .rim, shape: glowShape, active: siriListening, muted: siriMuted, hidden: !closed, edgeAnchored: !geometry.isFloating, reduceMotion: controller.reduceMotion) }
                // Height (and corner radii) on the vertical spring…
                .frame(height: height)
                .animation(controller.motion.vertical, value: d.frame.height)
                // …width and position on the horizontal one, so the aspect ratio flexes like liquid.
                .frame(width: width + 2 * d.earRadius)
                .scaleEffect(x: squeeze ? 0.95 : 1, y: squeeze && lifted ? 0.92 : 1, anchor: .top)
                .frame(width: IslandPanel.size.width, alignment: .top)
                .offset(x: offsetX)
                .animation(controller.motion.horizontal, value: d.frame.width)
                .animation(controller.motion.horizontal, value: offsetX)
                .environment(\.colorScheme, .dark)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Notch Island")
        }
        .frame(width: IslandPanel.size.width, height: IslandPanel.size.height, alignment: .topLeading)
    }
}

private struct IslandContent: View {
    let controller: IslandController

    var body: some View {
        if let interface = controller.dropInterface {
            switch interface {
            case let .grid(actions, items):
                DropGridView(actions: actions, hover: controller.keyboardTile, count: items.count,
                             reduceMotion: controller.reduceMotion, keyboard: true)
                    .transition(.opacity)
            case let .rename(request):
                RenameDropSheet(controller: controller, request: request)
                    .transition(.opacity)
            }
        } else {
            presentationContent
        }
    }

    @ViewBuilder private var presentationContent: some View {
        let target = controller.machine.currentSpec.frame
        switch controller.presentation {
        case let .expanded(mode, tab):
            // Fixed size: content never reflows or gets squeezed while the shape animates around it.
            ExpandedView(controller: controller, mode: mode, tab: tab)
                .frame(width: 480, height: controller.machine.expandedHeight)
                .transition(controller.reduceMotion
                    ? AnyTransition.opacity.animation(.easeOut(duration: 0.18))   // opacity only (Codex review M1 #13)
                    : AnyTransition.asymmetric(
                        insertion: AnyTransition.opacity.combined(with: .scale(scale: 0.84, anchor: .top))
                            .combined(with: .offset(y: -8))
                            .animation(.easeOut(duration: 0.24).delay(0.06)),
                        removal: AnyTransition.opacity.combined(with: .scale(scale: 0.90, anchor: .top))
                            .animation(.easeOut(duration: 0.08))))
        case .compact, .transient(.bluetooth):
            CompactConnectionContent(controller: controller)
                .transition(AnyTransition.opacity.animation(.easeOut(duration: 0.15).delay(0.08)))
        case .transient(.copied):
            if case let .copied(sequence) = controller.machine.currentTransient {
                CopiedView(sequence: sequence, notchWidth: controller.geometry.notchRect.width, width: target.width)
                    .frame(width: target.width, height: target.height)
                    .transition(AnyTransition.opacity.animation(.easeOut(duration: 0.15)))
            }
        case .transient:
            if let event = controller.machine.currentTransient {
                TransientView(event: event, controller: event.kind.acceptsClicks || event.kind == .volume ? controller : nil)
                    .frame(width: target.width, height: target.height)
                    .id(event.presentationID)   // same kind updates in place; a new kind (or alert subtype) cross-fades
                    .transition(controller.reduceMotion ? AnyTransition.opacity
                        : AnyTransition.opacity.combined(with: AnyTransition(.blurReplace))
                            .animation(.easeOut(duration: 0.2).delay(0.06)))
            }
        case .dropTarget:
            if controller.dropActions.count > 1 {
                DropGridView(actions: controller.dropActions, hover: controller.dropHover,
                             count: controller.dropPreview?.count ?? 0, reduceMotion: controller.reduceMotion)
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.08))))
            } else {
                ShelfDropTargetView(preview: controller.dropPreview, accepting: controller.shelfDropAccepting,
                                    reduceMotion: controller.reduceMotion)
                    .frame(width: target.width, height: target.height - controller.geometry.notchRect.height)
                    .padding(.top, controller.geometry.notchRect.height)
            }
        case .idle, .anticipation:
            Color.clear.frame(width: 1, height: 1)
        }
    }
}

/// Keep the activity mounted under the connection alert, at its own natural size.
/// The silhouette morphs around the two layers while their contents cross-fade.
private struct CompactConnectionContent: View {
    let controller: IslandController

    var body: some View {
        let geometry = controller.geometry
        let target = controller.spec.frame
        let compact = IslandLayout.spec(for: .compact, geometry: geometry,
                                        compactStyle: controller.machine.compactStyle).frame
        let bluetooth = IslandLayout.spec(for: .transient(.bluetooth), geometry: geometry,
                                          compactStyle: controller.machine.compactStyle).frame
        let connecting = controller.presentation == .transient(.bluetooth)
        let fade = Animation.easeInOut(duration: controller.reduceMotion ? 0.18 : 0.30)

        // Now Playing in two wings: a true morph (cover → AirPods, waveform → ring) whose slots ride the
        // island's own spring. Other activities keep the layered cross-fade below.
        // The floating pill and one-wing activities keep their own compact layout underneath the alert.
        if case let .nowPlaying(info)? = controller.hub.primary, !geometry.isFloating,
           case let .wings(l, t) = controller.machine.compactStyle, l > 0, t > 0 {
            let device: ConnectionMorphView.Device? = {
                guard connecting, case let .bluetoothConnected(name, symbol, battery) = controller.machine.currentTransient
                else { return nil }
                return .init(name: name, symbol: symbol, battery: battery)
            }()
            ConnectionMorphView(info: info, device: device, compactLeading: l, compactTrailing: t,
                                bluetoothWing: IslandLayout.bluetoothWingWidth(for: geometry),
                                notchWidth: geometry.notchRect.width, privacy: controller.hub.compactPrivacyUsage)
                .frame(width: target.width, height: target.height)
                .allowsHitTesting(!connecting)
        } else {
            layered(connecting: connecting, fade: fade, compact: compact, bluetooth: bluetooth, target: target)
        }
    }

    @ViewBuilder
    private func layered(connecting: Bool, fade: Animation, compact: CGRect, bluetooth: CGRect, target: CGRect) -> some View {
        let geometry = controller.geometry
        ZStack(alignment: .top) {
            // Not connecting: fill the animating silhouette so the content rides its edges (chin stays
            // anchored to the bottom mid-spring — Gemini visual QA M3 #5). Connecting: keep the activity at its
            // own size underneath the AirPods layer.
            CompactActivity(controller: controller)
                .frame(width: connecting ? compact.width : target.width, height: connecting ? compact.height : target.height)
                .offset(x: connecting ? compact.midX - target.midX : 0)
                .opacity(connecting ? 0 : 1)
                .accessibilityHidden(connecting)
                .allowsHitTesting(!connecting)
                .animation(fade, value: connecting)

            if connecting,
               case let .bluetoothConnected(name, symbol, battery) = controller.machine.currentTransient {
                DeviceConnectedView(name: name, symbol: symbol, batteryPercent: battery,
                                    notchWidth: geometry.notchRect.width,
                                    wingWidth: IslandLayout.bluetoothWingWidth(for: geometry))
                    .frame(width: bluetooth.width, height: bluetooth.height)
                    .offset(x: bluetooth.midX - target.midX)
                    .transition(.opacity.animation(fade))
            }
        }
        .frame(width: target.width, height: target.height, alignment: .top)
        .allowsHitTesting(!connecting)
    }
}

// MARK: Expanded

private struct ExpandedView: View {
    let controller: IslandController
    let mode: OpenMode
    let tab: ExpandedTab
    @State private var showTimerPresets = false

    private var hasTimer: Bool { controller.hub.center.activities[.timer] != nil }
    private var bluetoothShowing: Bool { controller.machine.currentTransient?.kind == .bluetooth }
    /// The Simple layout replaces the tabbed Now view (other tabs, opened by a drag or a shortcut, stay as they are).
    private var simple: Bool { controller.hub.settings.simpleLayout && tab == .now }

    var body: some View {
        let notchWidth = controller.geometry.notchRect.width
        VStack(spacing: 8) {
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
            .opacity(bluetoothShowing || (simple && controller.machine.currentTransient != nil) ? 0 : 1)
            .overlay {
                if simple, let event = controller.machine.currentTransient, event.kind != .bluetooth {
                    TransientBanner(event: event, controller: event.kind.acceptsClicks || event.kind == .volume ? controller : nil)
                        .id(event.presentationID).transition(.opacity)
                }
            }
            .overlay {
                if case let .bluetoothConnected(name, symbol, battery) = controller.machine.currentTransient {
                    DeviceConnectedView(name: name, symbol: symbol, batteryPercent: battery, notchWidth: notchWidth,
                                        wingWidth: IslandLayout.bluetoothWingWidth(for: controller.geometry))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: bluetoothShowing)

            // Simple layout: no tab row; pop-ups while open show over the header instead.
            if !simple {
            HStack(spacing: 6) {
                ForEach(controller.machine.standardTabs, id: \.self) { t in
                    Button { controller.send(.selectTab(t)) } label: {
                        Text(t.title)
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background(Capsule().fill(.white.opacity(t == tab ? 0.16 : 0)))
                            .foregroundStyle(.white.opacity(t == tab ? 1 : 0.6))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(t == tab ? [.isSelected] : [])
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, IslandLayout.tabRowSideReservation)
            .overlay(alignment: .leading) {
                HStack(spacing: IslandLayout.tabUtilitySpacing) {
                    if tab == .now {
                        Button {
                            controller.send(.backgroundTapped)
                            controller.openTab(.mirror)
                        } label: {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.65))
                                .frame(width: IslandLayout.tabUtilityWidth, height: IslandLayout.tabUtilityHeight)
                                .background(Capsule().fill(.white.opacity(0.06)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandPressButtonStyle())
                        .help("Mirror (⌥⌘M)")
                        .accessibilityLabel("Open camera mirror")
                    }
                    Button { controller.openTab(.notes) } label: {
                        // Same size as its neighbours so the tab row stays symmetric; during a meeting it
                        // turns orange instead of growing a label (the label truncated to "Not…").
                        let promoted = controller.hub.notesPromoted
                        Image(systemName: "note.text")
                            .font(.system(size: 13, weight: promoted ? .semibold : .medium))
                            .foregroundStyle(promoted ? Color.orange : .white.opacity(tab == .notes ? 1 : 0.55))
                            .frame(width: IslandLayout.tabUtilityWidth, height: IslandLayout.tabUtilityHeight)
                            .background(Capsule().fill(promoted ? Color.orange.opacity(tab == .notes ? 0.34 : 0.18)
                                                                : .white.opacity(tab == .notes ? 0.16 : 0.06)))
                            .contentShape(Rectangle())
                            .help("Camera Notes")
                    }
                    .buttonStyle(IslandPressButtonStyle())
                    .accessibilityLabel("Camera Notes")
                    .accessibilityAddTraits(tab == .notes ? [.isSelected] : [])
                }
                .padding(.leading, IslandLayout.tabUtilityInset)
            }
            .overlay(alignment: .trailing) {
                HStack(spacing: IslandLayout.tabUtilitySpacing) {
                    if controller.hub.settings.perAppVolumeEnabled {
                        Button { controller.openTab(.audio) } label: {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(tab == .audio ? 1 : 0.55))
                                .overlay(alignment: .topTrailing) {
                                    if controller.hub.appVolume.hasAdjustedLevels {
                                        Circle().fill(.orange).frame(width: 5, height: 5).offset(x: 4, y: -3)
                                    }
                                }
                                .frame(width: IslandLayout.tabUtilityWidth, height: IslandLayout.tabUtilityHeight)
                                .background(Capsule().fill(.white.opacity(tab == .audio ? 0.16 : 0.06)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandPressButtonStyle())
                        .accessibilityLabel("App Volume")
                        .accessibilityAddTraits(tab == .audio ? [.isSelected] : [])
                    }
                    if tab == .now && !hasTimer {
                        Button {
                            controller.send(.backgroundTapped)
                            showTimerPresets.toggle()
                        } label: {
                            Image(systemName: MediaSymbols.timer)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(showTimerPresets ? Color.orange : Color.white.opacity(0.65))
                                .frame(width: IslandLayout.tabUtilityWidth, height: IslandLayout.tabUtilityHeight)
                                .background(Capsule().fill(.white.opacity(showTimerPresets ? 0.12 : 0.06)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandPressButtonStyle())
                        .help(showTimerPresets ? "Hide timer presets" : "Start a timer")
                        .accessibilityLabel(showTimerPresets ? "Hide timer presets" : "Show timer presets")
                    }
                }
                .padding(.trailing, IslandLayout.tabUtilityInset)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sections")
            // Pop-ups while expanded: a banner over the tab row, so nothing below moves (design review #7).
            .opacity(controller.machine.currentTransient == nil || bluetoothShowing ? 1 : 0)
            .overlay {
                if let event = controller.machine.currentTransient, event.kind != .bluetooth {
                    TransientBanner(event: event, controller: event.kind.acceptsClicks || event.kind == .volume ? controller : nil)
                        .id(event.presentationID).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: controller.machine.currentTransient)
            }

            tabContent
                .id(tab)
                .transition(controller.reduceMotion ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .offset(y: 4)))
                .padding(.top, 2)
                // Measure the content's natural height; the card grows/shrinks to fit (no clipping, no guessing).
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear.onAppear { controller.contentHeightChanged(g.size.height, tab: tab) }
                        .onChange(of: g.size.height) { _, h in controller.contentHeightChanged(h, tab: tab) }
                })
                .frame(maxHeight: .infinity, alignment: .top)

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
        .onChange(of: tab) { _, _ in showTimerPresets = false }
        .onChange(of: hasTimer) { _, running in
            if running { showTimerPresets = false }
        }
    }
}

extension ExpandedView {
    @ViewBuilder var tabContent: some View {
        if simple {
            SimpleLayoutView(controller: controller)
        } else if tab == .now {
            let hub = controller.hub
            NowTabView(activities: hub.ordered, showCalendarConnect: hub.showCalendarConnect,
                       showTimerPresets: showTimerPresets, actions: NowTabActions(
                send: { hub.send($0) },
                openApp: { hub.openApp($0) },
                startTimer: { duration in
                    showTimerPresets = false
                    hub.startTimer(duration)
                },
                pauseResumeTimer: { hub.pauseResumeTimer() },
                cancelTimer: { hub.cancelTimer() },
                join: { hub.join($0) },
                openCalendar: { hub.openCalendar() },
                connectCalendar: { hub.connectCalendar() },
                dismissCalendarConnect: { hub.dismissCalendarPrompt() },
                interacted: { controller.send(.backgroundTapped) },   // using a control pins a hover-opened island
                togglePrivacyMute: { hub.privacy.setMicrophoneMuted(!hub.privacy.usage.microphoneMuted) },
                toggleQuickControl: { control in
                    if control == .cameraNotes { controller.openTab(.notes) } else { Task { await hub.quickControls.toggle(control) } }
                },
                setKeepAwakeDuration: { minutes in
                    if minutes < 0 { hub.quickControls.stopKeepAwake() } else { hub.quickControls.startKeepAwake(minutes: minutes) }
                }),
                controller: controller,
                privacyUsage: hub.privacyUsage,
                canMutePrivacy: hub.meetingSample != true && hub.privacy.canMuteMicrophone,
                quickControlStates: hub.quickControls.states)
            .padding(.horizontal, 22)   // one grid with the header (QA #2)
            .modifier(BoundedScroll(budget: IslandController.expandedContentBudget, regions: controller.scrollRegions))
        } else {
            if tab == .menuBar {
                let tray = controller.tray
                MenuBarTabView(state: tray.state, actions: MenuBarTabActions(
                    open: { tray.open($0) },
                    setTucking: { tray.setTucking($0) },
                    placeDivider: { tray.placeDivider() },
                    openAccessibilitySettings: { tray.openAccessibilitySettings() },
                    dividerPlaced: { tray.confirmDividerPlaced() },
                    interacted: { controller.send(.backgroundTapped) }))
                .padding(.horizontal, 22)
                .onAppear { tray.refresh() }
                .overlay(alignment: .bottomTrailing) {
                    // Whatever the tab is showing (scanning, no access…), tucked icons are one click away.
                    if tray.tucking {
                        Button { tray.showTuckedIcons() } label: {
                            Text("Show Tucked Icons").font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(.white.opacity(0.14)))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 26).padding(.bottom, 4)
                    }
                }
            } else if tab == .clipboard {
                ClipboardTabView(controller: controller)
            } else if tab == .notes {
                CameraNotesView(controller: controller)
            } else if tab == .audio {
                AppVolumeView(controller: controller)
            } else if tab == .mirror {
                CameraMirrorView(controller: controller)
            } else {
                ShelfView(controller: controller)
            }
        }
    }
}

/// The compact island shows the highest-priority live activity (ActivityCenter rules).
private struct CompactActivity: View {
    let controller: IslandController

    var body: some View {
        let style = controller.machine.compactStyle
        let notchWidth = controller.geometry.notchRect.width
        let usage = controller.hub.compactPrivacyUsage
        switch controller.hub.primary {
        case let .nowPlaying(info)?: NowPlayingCompactView(info: info, style: style, notchWidth: notchWidth) { dots(usage) }
        case let .timer(info)?: TimerCompactView(info: info, style: style, notchWidth: notchWidth) { dots(usage) }
        case let .upcomingEvent(info)?:
            EventCompactView(info: info, style: style, notchWidth: notchWidth) { dots(usage) }
                .contextMenu {
                    Button("Hide Meeting Until It Ends") { controller.hub.dismissMeeting(info) }
                }
        case let .agent(session)?: AgentCompactView(session: session, style: style, notchWidth: notchWidth) { dots(usage) }
        case let .external(info)?: ExternalActivityCompactView(info: info, style: style, notchWidth: notchWidth) { dots(usage) }
        case nil:
            if usage.isEmpty { Color.clear } else { PrivacyCompactView(usage: usage, style: style, notchWidth: notchWidth) }
        }
    }

    @ViewBuilder private func dots(_ usage: PrivacyUsage) -> some View {
        if !usage.isEmpty { PrivacyDotsView(usage: usage) }
    }
}

private struct EmptyStateView: View {
    let tab: ExpandedTab

    var body: some View {
        let (symbol, title, body) = tab.emptyState
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 30)
                .padding(.top, 2)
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
        switch self { case .now: "Now"; case .menuBar: "Menu Bar"; case .shelf: "Shelf"; case .clipboard: "Clipboard"; case .mirror: "Mirror"; case .notes: "Notes"; case .audio: "Audio" }
    }
    /// Milestone 1 placeholders: honest about what isn't built yet (design review #5).
    var emptyState: (symbol: String, title: String, body: String) {
        switch self {
        case .now: ("music.note", "Now Playing", "Media controls and live activities arrive in the next update.")
        case .menuBar: ("menubar.rectangle", "Menu Bar", "Icons macOS hides beside the notch will appear here in a later update.")
        case .clipboard: ("clipboard", "Clipboard", "")
        case .mirror: ("camera", "Mirror", "")
        case .notes: ("note.text", "Notes", "")
        case .audio: ("speaker.wave.2", "App Volume", "")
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

/// The Now tab grows with its content up to the card's cap; beyond that (player + agents + controls +
/// stats) it scrolls instead of clipping, with a soft fade hinting at more below.
private struct BoundedScroll: ViewModifier {
    let budget: CGFloat
    let regions: TabScrollRegions
    @State private var natural: CGFloat = 0
    @State private var atBottom = false

    func body(content: Content) -> some View {
        let overflow = natural > budget + 0.5
        ScrollView(.vertical) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { natural = g.size.height }
                        .onChange(of: g.size.height) { _, h in natural = h }
                })
        }
        .scrollIndicators(.never)
        .scrollDisabled(!overflow)
        .onScrollGeometryChange(for: Bool.self) { g in
            g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 2
        } action: { _, value in atBottom = value }
        .frame(height: natural > 0 ? min(natural, budget) : nil)
        .background { if overflow { TabScrollRegion(regions: regions, tab: .now) } }
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0),
                                   .init(color: .black, location: overflow && !atBottom ? 0.9 : 1),
                                   .init(color: overflow && !atBottom ? .clear : .black, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

extension TransientEvent {
    /// SwiftUI identity for a pop-up: its kind, plus the alert subtype, so a thermal alert followed by a queued
    /// memory alert cross-fades instead of reusing the row (Codex review r1 #11).
    var presentationID: String {
        guard case let .systemAlert(alert) = self else { return kind.rawValue }
        return switch alert {
        case .thermal: "systemAlert.thermal"
        case .memory: "systemAlert.memory"
        case let .stuckApp(app, _): "systemAlert.stuck.\(app.pid)"
        }
    }
}
