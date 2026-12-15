import AppKit
import ApplicationServices
import AVFoundation
import CoreBluetooth
import Intents
import IslandCore
import IslandPlatform
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, Hashable, Sendable {
    case layout
    case interaction
    case media
    case popups
    case notifications
    case privacy
    case quickControls
    case clipboard
    case screenshots
    case dropActions
    case meetings
    case activityAPI
    case cameraMirror
    case menuBar
    case profiles
    case permissions
    case about

    /// The Settings page that holds this section.
    var page: SettingsPage {
        switch self {
        case .layout, .menuBar: .layout
        case .profiles: .profiles
        case .interaction: .general
        case .media: .media
        case .popups: .popups
        case .notifications: .notifications
        case .privacy, .cameraMirror: .privacy
        case .quickControls: .quickControls
        case .clipboard, .dropActions: .clipboard
        case .screenshots: .screenshots
        case .meetings: .calendar
        case .activityAPI: .agents
        case .permissions: .permissions
        case .about: .about
        }
    }
}

/// The pages in the Settings sidebar, in order. Search matches the title and the keywords.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general, layout, profiles, popups, notifications, media, quickControls, clipboard, screenshots, calendar, privacy, agents
    case permissions, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .layout: "Layout"
        case .profiles: "Profiles"
        case .popups: "Pop-ups"
        case .notifications: "Notifications"
        case .media: "Now Playing & Sound"
        case .quickControls: "Quick Controls"
        case .clipboard: "Clipboard & Shelf"
        case .screenshots: "Screenshots"
        case .calendar: "Calendar"
        case .privacy: "Camera & Privacy"
        case .agents: "Agents & Scripts"
        case .permissions: "Permissions"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .layout: "rectangle.topthird.inset.filled"
        case .profiles: "person.crop.square.fill"
        case .popups: "rectangle.on.rectangle"
        case .notifications: "bell.badge.fill"
        case .media: "music.note"
        case .quickControls: "switch.2"
        case .clipboard: "doc.on.clipboard.fill"
        case .screenshots: "camera.viewfinder"
        case .calendar: "calendar"
        case .privacy: "video.fill"
        case .agents: "terminal.fill"
        case .permissions: "hand.raised.fill"
        case .about: "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general, .about: .gray
        case .layout: .blue
        case .profiles: .mint
        case .popups: .orange
        case .notifications, .calendar: .red
        case .media: .pink
        case .quickControls: .indigo
        case .clipboard: .teal
        case .screenshots: .purple
        case .privacy: .green
        case .agents: Color(white: 0.25)
        case .permissions: .blue
        }
    }

    private var keywords: String {
        switch self {
        case .general: "mode simple standard hover delay shortcut keyboard login startup external display pill menu bar"
        case .layout: "tabs simple standard widgets menu bar tuck divider icons battery airpods devices keyboard mouse trackpad order rearrange reorder drag accent color colour tint wallpaper highlight theme wings idle clock time date battery motion snappy natural playful bounce spring animation haptics trackpad"
        case .profiles: "profiles profile focus work personal evening look theme switch shortcuts"
        case .popups: "volume brightness battery charging airpods bluetooth caps lock copy input source timer desktop space hud alerts hot memory cpu"
        case .notifications: "messages wechat banner hide duplicate group calls facetime accept decline"
        case .media: "music waveform focus siri app volume audio purple dot recording"
        case .quickControls: "focus dark mode mute keep awake shortcuts tiles buttons run automation"
        case .clipboard: "history paste pin exclude shelf drop actions folders watch files"
        case .screenshots: "inbox tidy desktop folder"
        case .calendar: "meetings join zoom calendars alert"
        case .privacy: "camera microphone indicator mirror notes teleprompter screen sharing purple dot audio recording waveform top right"
        case .agents: "claude codex hooks api command line cli scripts"
        case .permissions: "accessibility calendar bluetooth desktop camera focus audio allow"
        case .about: "version update uninstall quit welcome tour diagnostics bug report"
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || title.lowercased().contains(q) || keywords.contains(q)
    }
}

extension Notification.Name {
    static let notchIslandOpenSettings = Notification.Name("dev.notchisland.openSettings")
    static let notchIslandOpenGuide = Notification.Name("dev.notchisland.openGuide")
}

@MainActor @Observable
final class SettingsRouter {
    var targetSection: SettingsSection?
    var navigationToken = 0

    func navigate(to section: SettingsSection?) {
        guard let section else { return }
        targetSection = section
        navigationToken += 1
    }
}

@MainActor
final class SettingsWindow {
    static let size = CGSize(width: 820, height: 620)
    private var window: NSWindow?
    private let router = SettingsRouter()

    func show(store: SettingsStore, hub: ActivityHub, section: SettingsSection? = nil) {
        router.navigate(to: section)
        if let window { ForegroundWindows.show(window); return }
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size),
                         styleMask: [.titled, .closable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "NotchIsland Settings"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SettingsView(store: store, hub: hub, router: router))
        w.center()
        window = w
        ForegroundWindows.show(w)
    }
}

struct SettingsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: SettingsStore
    let hub: ActivityHub
    let router: SettingsRouter?

    @State private var diagnosticsCopied = false
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var axTrusted = AXIsProcessTrusted()
    @State private var cameraAuth = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var showManagedScreenshotsSheet = false
    @State private var managedScreenshots = ManagedScreenshotConfirmation()
    @State private var cliStatusMessage: String?
    @State private var cliShowPathHint = false
    @State private var cliError: String?
    @State private var claudeHookStatus: HookStatus = .notInstalled
    @State private var codexHookStatus: HookStatus = .notInstalled
    private let hooks = AgentHookInstaller()
    @State private var availableShortcuts: [String] = []
    @State private var newProfileName = ""
    @State private var confirmingWaveformOff = false
    @State private var renamingProfile: UUID?
    @State private var renameText = ""
    @State private var showShortcutGuide = false
    @State private var focusAuth = INFocusStatusCenter.default.authorizationStatus
    @State private var mirrorAppsText: String?
    @State private var showSpaceLabels = false
    @State private var page: SettingsPage? = .general
    @State private var query = ""
    @State private var targetSection: SettingsSection?
    @State private var scrollToken = 0

    init(store: SettingsStore, hub: ActivityHub, router: SettingsRouter? = nil) {
        self.store = store
        self.hub = hub
        self.router = router
    }

    private var simpleLayoutPreview: some View {
        HStack(spacing: 12) {
            Label("Now Playing", systemImage: "music.note")
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 52)
            VStack(alignment: .leading, spacing: 10) {
                Label(store.value.simpleTopWidget.title, systemImage: store.value.simpleTopWidget.symbol)
                Label(store.value.simpleBottomWidget.title, systemImage: store.value.simpleBottomWidget.symbol)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(.white)
        .padding(12)
        .background(.black, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Simple layout preview")
        .accessibilityValue("Now Playing on the left, \(store.value.simpleTopWidget.title) and \(store.value.simpleBottomWidget.title) on the right")
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 210)
            Divider()
            ScrollViewReader { proxy in
                Form {
                    if let error = store.error { Text(error).foregroundStyle(.red) }
                    pageContent(page ?? .general)
                }
                .formStyle(.grouped)
                .id(page)
                .onAppear { scrollToTargetIfNeeded(proxy: proxy) }
                .onChange(of: scrollToken) { _, _ in scrollToTargetIfNeeded(proxy: proxy) }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(width: SettingsWindow.size.width, height: SettingsWindow.size.height)
        .sheet(isPresented: $showManagedScreenshotsSheet) {
            ManagedScreenshotsConfirmationSheet(
                onCancel: { showManagedScreenshotsSheet = false },
                onConfirm: {
                    Task { await managedScreenshots.enable(hub.screenshots) }
                    showManagedScreenshotsSheet = false
                }
            )
        }
        .onAppear {
            refreshSystemStatus()
            followRouter()
        }
        .onChange(of: router?.navigationToken ?? 0) { _, _ in followRouter() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemStatus()
        }
    }

    // MARK: Sidebar and pages

    private var sidebar: some View {
        let pages = SettingsPage.allCases.filter { $0.matches(query) }
        return VStack(spacing: 0) {
            TextField("Search", text: $query, prompt: Text("Search"))
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 6)
                .onSubmit { if let first = pages.first { page = first } }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(pages.filter { $0 != .permissions && $0 != .about }) { sidebarRow($0) }
                    let system = pages.filter { $0 == .permissions || $0 == .about }
                    if !system.isEmpty {
                        Spacer().frame(height: 12)
                        ForEach(system) { sidebarRow($0) }
                    }
                    if pages.isEmpty {
                        Text("No Results").font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 20)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .background(.background.secondary)
    }

    private func sidebarRow(_ item: SettingsPage) -> some View {
        let selected = page == item
        return Button {
            page = item
        } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(item.tint.gradient)
                    .frame(width: 20, height: 20)
                    .overlay(Image(systemName: item.symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white))
                Text(item.title)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func pageContent(_ page: SettingsPage) -> some View {
        switch page {
        case .general: modeSection; generalSection
        case .layout: layoutSection; menuBarSection
        case .profiles: profilesSection
        case .popups: popupsSection; alertsSection
        case .notifications: notificationsSection
        case .media: nowPlayingSection; appVolumeSection; siriSection
        case .quickControls: quickControlsSection; shortcutTilesSection
        case .clipboard: clipboardSection; shelfSections
        case .screenshots: screenshotsSection
        case .calendar: calendarSection
        case .privacy: privacySection; purpleDotSection; cameraMirrorSection; cameraNotesSection
        case .agents: agentsSection
        case .permissions: permissionsSection
        case .about: aboutSection.id(SettingsSection.about)
        }
    }

    /// Every permission in one place: what it's for, whether it's on, and one button to turn it on.
    @ViewBuilder private var permissionsSection: some View {
        Section {
            permissionRow("accessibility", .blue, PermissionNames.accessibility(),
                          "Volume, brightness, Caps Lock and ⌘C pop-ups, Escape to close, notifications, direct paste and the menu bar tray.",
                          granted: axTrusted, button: "Allow") { PermissionRequests.accessibility() }
            permissionRow("calendar", .red, "Calendar", "Your next meeting, a countdown and one-click Join.",
                          granted: hub.calendarAccess == .granted, button: "Connect") {
                if hub.calendarAccess == .denied { hub.reconnectCalendar() } else { hub.connectCalendar() }
            }
            permissionRow("headphones", .indigo, "Bluetooth", "AirPods and headphones as they connect, with battery levels.",
                          granted: CBManager.authorization == .allowedAlways, button: "Connect") { hub.requestBluetoothAccess() }
            permissionRow("folder.fill", .cyan, "Desktop folder", "Screenshots saved to your Desktop appear in the Screenshot inbox.",
                          granted: !hub.screenshots.desktopNotAsked && !hub.screenshots.needsDesktopAccess,
                          button: hub.screenshots.needsDesktopAccess ? "Open Settings" : "Allow") {
                if hub.screenshots.needsDesktopAccess { hub.openScreenshotFolderSettings() } else { hub.askForScreenshotFolder() }
            }
            permissionRow("moon.fill", .purple, "Focus status", "Hide Now Playing while a Focus is on.",
                          granted: focusAuth == .authorized, button: focusAuth == .notDetermined ? "Allow" : "Open Settings") {
                if focusAuth == .notDetermined {
                    INFocusStatusCenter.default.requestAuthorization { status in
                        Task { @MainActor in focusAuth = status; hub.quickControls.refreshFocusStatus() }
                    }
                } else { openPrivacyPane("Privacy_Focus") }
            }
            permissionRow("video.fill", .green, "Camera", "Camera mirror. Asked the first time you open it; video never leaves your Mac.",
                          granted: cameraAuth == .authorized,
                          button: cameraAuth == .denied || cameraAuth == .restricted ? "Open Settings" : nil) { openPrivacyPane("Privacy_Camera") }
            permissionRow("waveform", .pink, "System audio", "Live waveform and per-app volume. macOS asks the first time either listens.",
                          granted: false, button: nil) {}
        } header: {
            Text("Permissions")
        } footer: {
            Text("Each one is optional and only needed for the features listed. Nothing you allow leaves your Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .id(SettingsSection.permissions)
    }

    private func permissionRow(_ symbol: String, _ tint: Color, _ title: String, _ detail: String,
                               granted: Bool, button: String?, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.gradient)
                .frame(width: 28, height: 28)
                .overlay(Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.callout).foregroundStyle(.green)
            } else if let button {
                Button(button, action: action).controlSize(.small)
            } else {
                Text("Asked when used").font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var layoutSection: some View {
        Section {
            LabeledContent("Mode") {
                Button(store.value.simpleLayout ? "Simple" : "Standard") { page = .general }
                    .buttonStyle(.link)
                    .help("Choose Simple or Standard in General")
            }
            if store.value.simpleLayout {
                simpleLayoutPreview
                SimpleWidgetOrderEditor(store: store)
            } else {
                TabOrderEditor(store: store, accent: hub.accentRGB)
                ForEach(ExpandedTab.visibleTabs.filter { $0 != .now }, id: \.self) { tab in
                    Toggle("Show \(tab.title) tab", isOn: Binding(
                        get: { !store.value.hiddenStandardTabs.contains(tab.rawValue) },
                        set: { visible in
                            if visible { store.value.hiddenStandardTabs.remove(tab.rawValue) }
                            else { store.value.hiddenStandardTabs.insert(tab.rawValue) }
                        }))
                }
            }
            Toggle("Show device batteries", isOn: $store.value.deviceBatteries)
                .help("AirPods, keyboard, mouse and trackpad charge in the open island")
            Button("Reset Layout to Default") { store.value.resetLayout() }
        } header: {
            Text("Layout")
        }
        .id(SettingsSection.layout)
        Section {
            AccentPicker(store: store, sources: hub.accentSources(), sampleWallpaper: { hub.wallpaper.refresh(evenIfInactive: true) })
        } header: {
            Text("Accent Color")
        } footer: {
            Text("Used for the selected tab, volume and brightness bars, meters and selection outlines. The ones after the line change by themselves. Camera, microphone and battery warnings keep their own colors.")
        }
        Section {
            Picker("Left wing", selection: $store.value.idleWings.leading) {
                ForEach(WingItem.allCases) { item in Label(item.title, systemImage: item.symbol).tag(item) }
            }
            Picker("Right wing", selection: $store.value.idleWings.trailing) {
                ForEach(WingItem.allCases) { item in Label(item.title, systemImage: item.symbol).tag(item) }
            }
        } header: {
            Text("Idle Wings")
        } footer: {
            Text("What the closed island shows beside the notch when nothing is playing or counting down. Music, timers, meetings and Keep Awake still take the wings when they're on. Hidden in full screen.")
        }
        Section {
            Picker("Feel", selection: $store.value.motionFeel) {
                ForEach(MotionFeel.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(store.value.motionFeel.detail).font(.caption).foregroundStyle(.secondary)
            Toggle("Trackpad haptics", isOn: $store.value.haptics)
                .help("A light tap when you click the island open, swipe between tabs or hover a drop action")
        } header: {
            Text("Motion")
        } footer: {
            Text(reduceMotion ? "Reduce Motion is on in Accessibility settings, so the island fades instead of springing." : "How the island springs open and tucks away.")
        }
    }

    /// Simple or Standard: the first choice in General, since it decides what the open island looks like.
    @ViewBuilder private var modeSection: some View {
        Section {
            HStack(spacing: 12) {
                modeCard(simple: false, symbol: "rectangle.split.3x1", title: "Standard",
                         detail: "Tabs for Now, Clipboard, Shelf and Menu Bar. Swipe sideways to switch.")
                modeCard(simple: true, symbol: "rectangle.split.2x1", title: "Simple",
                         detail: "One page: what’s playing and two widgets you choose. No tabs.")
            }
            .padding(.vertical, 2)
        } header: {
            Text("Mode")
        } footer: {
            Text(store.value.simpleLayout ? "Pick the two widgets in Layout." : "Choose which tabs show in Layout.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func modeCard(simple: Bool, symbol: String, title: String, detail: String) -> some View {
        let selected = store.value.simpleLayout == simple
        return Button { store.value.simpleLayout = simple } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.6))
                }
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) mode")
        .accessibilityValue(selected ? "Selected" : "")
        .accessibilityHint(detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var generalSection: some View {
        Section("General") {
            LabeledContent("Hover to open") {
                Slider(value: $store.value.hoverDelay, in: 0.15...1, step: 0.05)
                Text("\(Int(store.value.hoverDelay * 1000)) ms").monospacedDigit()
                    .frame(width: 62, alignment: .trailing)
            }
            LabeledContent("Toggle island", value: hub.shortcutAvailable ? "⌥⌘N" : "Shortcut unavailable")
            LabeledContent("Camera mirror", value: "⌥⌘M")
            described("A small island at the top of displays without a notch.") {
                Toggle("Show the island pill in external displays’ menu bars", isOn: $store.value.externalPillEnabled)
            }
            described("Starts quietly in the background when you log in.") {
                Toggle("Launch at login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: { changeLogin($0) }))
            }
            if loginStatus == .requiresApproval {
                Button("Approve in System Settings") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let loginError { Text(loginError).foregroundStyle(.red).font(.caption) }
        }
        .id(SettingsSection.interaction)
    }

    @ViewBuilder private var nowPlayingSection: some View {
        Section("Now Playing") {
            described("Music and video from any app or browser, in the closed island and the Now tab.") {
                Toggle("Show Now Playing", isOn: $store.value.nowPlayingEnabled)
            }
            VStack(alignment: .leading, spacing: 4) {
                liveWaveformToggle
                Text("The bars follow the music, like on iPhone. Measured on your Mac with System Audio Recording, the permission App Volume uses; nothing is recorded or sent anywhere. While it listens, macOS shows a purple dot at the top right of the screen. Off, nothing listens and the bars use a built-in animation.")
                    .font(.caption).foregroundStyle(.secondary)
                waveformAccessButton
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Hide Now Playing during Focus", isOn: $store.value.hideNowPlayingDuringFocus)
                    .disabled(!store.value.nowPlayingEnabled)
                Text("Keeps the closed island quiet while any Focus is on. Media controls stay available when you open the island.")
                    .font(.caption).foregroundStyle(.secondary)
                if store.value.hideNowPlayingDuringFocus {
                    switch focusAuth {
                    case .authorized: EmptyView()
                    case .notDetermined:
                        HStack {
                            Text("Allow NotchIsland to read Focus status.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Allow") {
                                INFocusStatusCenter.default.requestAuthorization { status in
                                    Task { @MainActor in focusAuth = status; hub.quickControls.refreshFocusStatus() }
                                }
                            }.controlSize(.small)
                        }
                    default:
                        HStack {
                            Text("Focus status access is off in System Settings.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Open System Settings") { openPrivacyPane("Privacy_Focus") }.controlSize(.small)
                        }
                    }
                }
            }
        }
        .id(SettingsSection.media)
    }

    /// Turning it off asks first (user request): the bars stop following the music, and the purple dot goes away.
    private var liveWaveformToggle: some View {
        Toggle("Live waveform", isOn: Binding(
            get: { store.value.liveWaveform },
            set: { if $0 { store.value.liveWaveform = true } else { confirmingWaveformOff = true } }))
            .disabled(!store.value.nowPlayingEnabled)
            .alert("Turn off Live waveform?", isPresented: $confirmingWaveformOff) {
                Button("Turn Off") { store.value.liveWaveform = false }
                Button("Keep On", role: .cancel) {}
            } message: {
                Text("The bars will stop following your music and use a simple animation instead. They no longer listen to your Mac's sound, so they won't cause the purple dot in the menu bar. Nothing is recorded either way.")
            }
    }

    /// Live waveform is on but macOS hasn't been asked yet.
    @ViewBuilder private var waveformAccessButton: some View {
        if store.value.liveWaveform && !LiveWaveform.shared.permitted {
            // macOS asks the moment the waveform first listens, so the button waits for music to be playing:
            // the system prompt then follows the click, never a later launch (Codex 0.9.0 sweep #6).
            let playing = hub.liveNowPlaying?.isPlaying == true
            HStack {
                Button("Allow Audio Access…") {
                    UserDefaults.standard.set(true, forKey: LiveWaveform.consentKey)
                    LiveWaveform.shared.enabled = store.value.liveWaveform
                    NotificationCenter.default.post(name: LiveWaveform.enabledChanged, object: nil)
                }
                .controlSize(.small)
                .disabled(!playing)
                if !playing { Text("Play some music first.").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var cameraNotesSection: some View {
        Section("Camera Notes") {
            Toggle("Promote Notes during meetings", isOn: $store.value.cameraNotesAutoPromoteInMeetings)
            Toggle("Keep pinned Notes open on outside clicks", isOn: $store.value.cameraNotesStayOpen)
            Toggle("Hide Notes from screen sharing", isOn: $store.value.cameraNotesConfig.hideFromScreenShare)
            Toggle("Pause scrolling on hover", isOn: $store.value.cameraNotesConfig.pauseOnHover)
        }
    }

    @ViewBuilder private var appVolumeSection: some View {
        Section("App Volume") {
            described("A volume slider for each app that's playing sound. macOS asks for System Audio Recording the first time, and shows its purple dot while an app plays at a level you changed.") {
                Toggle("Enable per-app volume", isOn: $store.value.perAppVolumeEnabled)
            }
            described("Each app goes back to the level you set last time.") {
                Toggle("Remember app levels", isOn: $store.value.rememberAppLevels)
            }
            if let reason = hub.appVolume.liveAvailabilityError {
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
            Button("Reset App Volumes") { hub.appVolume.resetAll() }
        }
    }

    @ViewBuilder private var popupsSection: some View {
        Section("Pop-ups") {
            // Health alerts have their own section; the desktop switch is opt-in below.
            ForEach(TransientKind.allCases.filter { ![.systemAlert, .spaceSwitch, .capsLock, .copied, .volume, .brightness, .notification].contains($0) }, id: \.self) { kind in
                described(detail(kind)) {
                    Toggle(label(kind), isOn: Binding(
                        get: { store.value.shows(kind) },
                        set: { store.value.setPopup(kind, enabled: $0) }))
                }
            }
            // Shown off until Accessibility is granted, so the switch never claims to work (design review #4).
            ForEach([TransientKind.volume, .brightness, .capsLock, .copied], id: \.self) { kind in
                described(detail(kind)) {
                    Toggle(kind == .copied ? "Copy confirmation (⌘C)" : label(kind), isOn: Binding(
                        get: { axTrusted && store.value.shows(kind) },
                        set: { store.value.setPopup(kind, enabled: $0) }))
                        .disabled(!axTrusted)
                }
            }
            if !axTrusted {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Volume, brightness, Caps Lock, ⌘C and notifications need permission. In System Settings, open \(PermissionNames.accessibilityPath()) and turn on NotchIsland.")
                        Text("Already on there? After an update macOS can keep a switch that no longer works: select NotchIsland, remove it with −, then add it again with +.")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Open System Settings") { openPrivacyPane("Privacy_Accessibility") }.controlSize(.small)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Toggle("Desktop switch", isOn: $store.value.alertSpaceSwitch)
                        .disabled(!hub.spaces.isAvailable)
                    Spacer()
                    Button("Labels…") { showSpaceLabels = true }
                        .controlSize(.small)
                        .disabled(!hub.spaces.isAvailable || !store.value.alertSpaceSwitch)
                }
                Text(hub.spaces.isAvailable ? "Shows which desktop you moved to." : "Unavailable on this version of macOS.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .sheet(isPresented: $showSpaceLabels) { SpaceLabelsSheet(store: store, desktops: hub.spaces.desktops()) }
        }
        .id(SettingsSection.popups)
    }

    @ViewBuilder private var notificationsSection: some View {
        // Its own section: one switch, a short explanation, then the optional app list on its own row.
        Section {
            Toggle(isOn: Binding(
                get: { axTrusted && store.value.shows(.notification) },
                set: { store.value.setPopup(.notification, enabled: $0) })) {
                HStack(spacing: 6) {
                    Text("Show notifications in the island")
                    Text("Preview")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 1.5)
                        .background(Capsule().fill(.quaternary))
                }
            }
            .disabled(!axTrusted)
            if store.value.shows(.notification) {
                LabeledContent("Apps") {
                    TextField("Apps", text: Binding(
                        get: { mirrorAppsText ?? store.value.mirrorNotificationApps.joined(separator: ", ") },
                        set: {
                            mirrorAppsText = $0   // keep what's typed, commas included
                            store.value.mirrorNotificationApps = $0.split(separator: ",")
                                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        }), prompt: Text("All apps"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 240)
                }
                Toggle("Hide the macOS banner", isOn: $store.value.hideSystemBanners)
            }
        } header: {
            Text("Notifications and Calls")
        } footer: {
            Text(store.value.shows(.notification)
                 ? "Leave Apps empty for every app, or list a few separated by commas, like WeChat, Messages. Several from the same app share one row with a count. Incoming calls always show, with Accept and Decline. "
                    + (store.value.hideSystemBanners
                       ? "The macOS banner closes once the island shows it; you'll still find it in Notification Center. Calls keep their banner."
                       : "The macOS banner still appears too.")
                 : "New notification banners and incoming calls also show in the island, with Accept and Decline for calls. The macOS banner still appears too.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .id(SettingsSection.notifications)
    }

    @ViewBuilder private var alertsSection: some View {
        Section {
            Toggle("Mac running hot", isOn: $store.value.alertThermal)
            Toggle("Low memory", isOn: $store.value.alertMemory)
            Toggle("App using high CPU", isOn: $store.value.alertStuckApp)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Ignored apps")
                    Spacer()
                    Button("Add App…") { addIgnoredApp() }.controlSize(.small)
                }
                if store.value.alertIgnoredApps.isEmpty {
                    Text("Apps you ignore never get a CPU alert.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(store.value.alertIgnoredApps, id: \.self) { bundleID in
                        HStack(spacing: 8) {
                            Text(displayName(for: bundleID)).lineLimit(1)
                            Spacer()
                            Button {
                                store.value.alertIgnoredApps.removeAll { $0 == bundleID }
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Stop ignoring \(displayName(for: bundleID))")
                        }
                        .font(.callout)
                    }
                }
            }
        } header: {
            Text("Alerts")
        } footer: {
            Text("Alerts appear only when your Mac needs attention, and won't repeat for 30 minutes unless things get worse.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var privacySection: some View {
        Section("Privacy Indicator") {
            Toggle("Show microphone and camera indicator", isOn: $store.value.privacyIndicatorEnabled)
            Toggle("Show pop-up when capture starts", isOn: Binding(
                get: { store.value.shows(.privacy) },
                set: { store.value.setPopup(.privacy, enabled: $0) }))
                .disabled(!store.value.privacyIndicatorEnabled)
            if hub.privacy.monitoringDegraded {
                Text("Some devices can't be monitored").font(.caption).foregroundStyle(.orange)
            }
            Text("Shows a compact orange (microphone) or green (camera) dot in the island and lists active apps in the Now tab. Camera app names are marked as likely because macOS does not report them.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .id(SettingsSection.privacy)
    }

    /// "What is that dot and how do I turn it off?" (a user's question): macOS's own system-audio indicator, which the
    /// live waveform and changed app volumes set off. No app can hide it, so the switch is to stop listening.
    @ViewBuilder private var purpleDotSection: some View {
        Section("Purple Dot in the Menu Bar") {
            described("macOS shows this dot at the top right while any app listens to your Mac's sound. With Live waveform on, Notch Island listens so the bars follow your music; nothing is recorded. Off, it doesn't listen and the bars use a built-in animation.") {
                liveWaveformToggle
            }
            waveformAccessButton
            if hub.appVolume.hasAdjustedLevels {
                HStack {
                    Text("You changed an app's volume. That shows the dot too, while that app plays.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset App Volumes") { hub.appVolume.resetAll() }.controlSize(.small)
                }
            }
            Text("Still there? Another app is listening. Open Control Center to see which one.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var siriSection: some View {
        Section("Siri") {
            Toggle("Glow while Siri is listening", isOn: $store.value.siriGlowEnabled)
            Picker("Wake appearance", selection: $store.value.siriWakeAppearance) {
                ForEach(SiriWakeAppearance.allCases, id: \.self) { style in
                    Text(style.title).tag(style)
                }
            }
            .disabled(!store.value.siriGlowEnabled)
            Text("Choose the look that matches your Mac’s Siri setting. You can start timers in the island or use Start Timer in Shortcuts.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var quickControlsSection: some View {
        Section("Quick Controls") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Show in Now tab")
                    .font(.callout.weight(.medium))
                ForEach(orderedQuickControls, id: \.self) { control in
                    quickControlRow(control)
                }
                Text("Drag enabled controls or use the arrows to change their order in the island.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            LabeledContent("Focus shortcut") {
                HStack(spacing: 6) {
                    Picker("Focus shortcut", selection: $store.value.focusShortcutName) {
                        Text("None").tag(String?.none)
                        if let current = store.value.focusShortcutName,
                           !current.isEmpty,
                           !availableShortcuts.contains(current) {
                            Text("\(current) (Not Found)").tag(String?.some(current))
                        }
                        ForEach(availableShortcuts, id: \.self) { name in
                            Text(name).tag(String?.some(name))
                        }
                    }
                    .labelsHidden()

                    Button {
                        refreshShortcuts()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh shortcuts list")
                    .accessibilityLabel("Refresh shortcuts list")
                }
            }

            DisclosureGroup("How to create it", isExpanded: $showShortcutGuide) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Open the Shortcuts app and click + to create a new shortcut.")
                    Text("2. Add the Set Focus action and set it to Toggle Do Not Disturb (or any Focus you prefer).")
                    Text("3. Name the shortcut (for example, “Toggle Focus”), then choose it in the picker above.")
                    Button("Open Shortcuts") {
                        openShortcutsApp()
                    }
                    .controlSize(.small)
                    .padding(.top, 2)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            }

            Picker("Keep Awake default duration", selection: $store.value.keepAwakeDefaultMinutes) {
                Text("30 minutes").tag(30)
                Text("1 hour").tag(60)
                Text("2 hours").tag(120)
                Text("Until turned off").tag(0)
            }
            Text("Right-click or press and hold Keep Awake in the island to pick a different duration.")
                .font(.caption).foregroundStyle(.secondary)

            ForEach(hub.quickControls.states.filter { if case .needsPermission = $0.availability { return true }; return false }, id: \.control) { state in
                if case let .needsPermission(permissionNote) = state.availability {
                HStack {
                    Text(permissionNote)
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open System Settings") {
                        let destination = state.control == .focus
                            ? "x-apple.systempreferences:com.apple.Focus-Settings.extension"
                            : "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
                        if let url = URL(string: destination) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
                }
            }
        }
        .id(SettingsSection.quickControls)
    }

    /// 0.10.0: named looks — layout, accent, wings, motion and pop-ups — switched here, from the island's
    /// right-click menu, from Shortcuts, or by a macOS Focus.
    @ViewBuilder private var profilesSection: some View {
        Section {
            profileRow(id: nil, name: "Default")
            ForEach(store.value.profiles) { profile in profileRow(id: profile.id, name: profile.name) }
            HStack {
                TextField("New profile name", text: $newProfileName, prompt: Text("Work, Evening, Presenting…"))
                    .onSubmit(addProfile)
                Button("Save Current Look", action: addProfile)
                    .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty
                              || store.value.isProfileNameTaken(newProfileName)
                              || store.value.profiles.count >= LookProfile.limit)
            }
            if store.value.isProfileNameTaken(newProfileName) && !newProfileName.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("There's already a profile with that name.").font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text("Profiles")
        } footer: {
            Text("A profile remembers the layout, tabs, accent color, idle wings, motion and which pop-ups show. Changes you make while a profile is on are kept in that profile. Everything else, like clipboard and screenshots, is shared.")
        }
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("1. Open System Settings → Focus and choose a Focus, like Work.")
                Text("2. Under Focus Filters, click Add Filter and choose Notch Island.")
                Text("3. Pick a profile. When the Focus ends, the island goes back to Default.")
                Button("Open Focus Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") { NSWorkspace.shared.open(url) }
                }
                .controlSize(.small).padding(.top, 2)
            }
            .font(.callout)
        } header: {
            Text("Switch with a Focus")
        } footer: {
            Text("You can also switch from the island's right-click menu, the menu bar icon, or Shortcuts (“Set Notch Island Profile”).")
        }
    }

    private func profileRow(id: UUID?, name: String) -> some View {
        let active = store.value.activeProfileID == id
        return HStack(spacing: 10) {
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(active ? Color.accentColor : Color.secondary.opacity(0.6))
            if let id, renamingProfile == id {
                TextField("Name", text: $renameText)
                    .onSubmit { store.value.renameProfile(id, to: renameText); renamingProfile = nil }
                    .onExitCommand { renamingProfile = nil }
            } else {
                Text(name)
                if id == nil { Text("your look with no profile on").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if !active {
                Button("Switch") { hub.switchProfile(to: id, announce: false) }.controlSize(.small)
            } else {
                Text("On").font(.callout).foregroundStyle(.secondary)
            }
            if let id {
                Menu {
                    Button("Rename…") { renameText = name; renamingProfile = id }
                    Button("Delete", role: .destructive) { store.value.deleteProfile(id) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("More for \(name)")
            }
        }
        .contentShape(Rectangle())
    }

    private func addProfile() {
        if store.value.addProfile(named: newProfileName) != nil { newProfileName = "" }
    }

    /// 0.10.0: Apple Shortcuts pinned to the Now tab, one click each.
    @ViewBuilder private var shortcutTilesSection: some View {
        Section {
            ForEach(store.value.shortcutTiles) { tile in
                HStack(spacing: 10) {
                    Menu {
                        ForEach(ShortcutTile.symbols, id: \.self) { symbol in
                            Button { updateTile(tile.id) { $0.symbol = symbol } } label: { Label(symbol, systemImage: symbol) }
                        }
                    } label: {
                        Image(systemName: tile.symbol).frame(width: 20)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Choose an icon")
                    .accessibilityLabel("Icon for \(tile.name)")
                    Text(tile.name)
                    if !availableShortcuts.isEmpty && !availableShortcuts.contains(tile.name) {
                        Text("Not found").font(.caption).foregroundStyle(.orange)
                    }
                    Spacer()
                    Button { moveTile(tile.id, by: -1) } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless).disabled(store.value.shortcutTiles.first?.id == tile.id)
                        .accessibilityLabel("Move \(tile.name) left")
                    Button { moveTile(tile.id, by: 1) } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless).disabled(store.value.shortcutTiles.last?.id == tile.id)
                        .accessibilityLabel("Move \(tile.name) right")
                    Button { store.value.shortcutTiles.removeAll { $0.id == tile.id } } label: { Image(systemName: "minus.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .accessibilityLabel("Remove \(tile.name)")
                }
            }
            HStack {
                Menu("Add Shortcut") {
                    let pinned = Set(store.value.shortcutTiles.map(\.name))
                    let choices = availableShortcuts.filter { !pinned.contains($0) }
                    if choices.isEmpty { Text(availableShortcuts.isEmpty ? "No shortcuts found" : "All shortcuts are pinned") }
                    ForEach(choices, id: \.self) { name in
                        Button(name) { store.value.addShortcutTile(name) }
                    }
                }
                .disabled(store.value.shortcutTiles.count >= ShortcutTile.limit)
                .fixedSize()
                Button { refreshShortcuts() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Refresh shortcuts list")
                    .accessibilityLabel("Refresh shortcuts list")
                Spacer()
                Button("Open Shortcuts") { openShortcutsApp() }.controlSize(.small)
            }
        } header: {
            Text("Shortcuts")
        } footer: {
            Text("Up to \(ShortcutTile.limit) of your shortcuts as buttons in the Now tab. In the Shortcuts app, the “Show on Notch Island” action puts a message on the island, and “Set Notch Island Profile” switches profiles.")
        }
        .onAppear { if availableShortcuts.isEmpty { refreshShortcuts() } }
    }

    private func updateTile(_ id: UUID, _ change: (inout ShortcutTile) -> Void) {
        guard let index = store.value.shortcutTiles.firstIndex(where: { $0.id == id }) else { return }
        change(&store.value.shortcutTiles[index])
    }

    private func moveTile(_ id: UUID, by offset: Int) {
        guard let from = store.value.shortcutTiles.firstIndex(where: { $0.id == id }) else { return }
        let to = from + offset
        guard store.value.shortcutTiles.indices.contains(to) else { return }
        store.value.shortcutTiles.swapAt(from, to)
    }

    @ViewBuilder private var clipboardSection: some View {
        Section("Clipboard") {
            Toggle("Enable clipboard history", isOn: $store.value.clipboardEnabled)
            Stepper(
                "Keep up to \(store.value.clipboardLimit) unpinned items",
                value: $store.value.clipboardLimit,
                in: 10...100,
                step: 5
            )
            .disabled(!store.value.clipboardEnabled)

            Toggle("Keep history across launches", isOn: $store.value.clipboardPersistHistory)
                .disabled(!store.value.clipboardEnabled)
            Text("Pinned items always persist. Turn off to clear unpinned history when NotchIsland quits.")
                .font(.caption).foregroundStyle(.secondary)

            if let error = hub.clipboard.cleanupError {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.red)
                    Spacer()
                    Button("Retry") { hub.clipboard.retryCleanup() }
                }
            }

            Toggle("Paste directly into frontmost app", isOn: $store.value.clipboardPasteDirectly)
                .disabled(!store.value.clipboardEnabled)
            if store.value.clipboardPasteDirectly && !axTrusted {
                Text("Direct paste needs permission in \(PermissionNames.accessibilityPath()); clicking currently copies to the clipboard.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Excluded apps")
                    Spacer()
                    Button("Add App…") { addExcludedApp() }
                        .controlSize(.small)
                }
                let excluded = store.value.clipboardExcludedBundleIDs.sorted()
                if excluded.isEmpty {
                    Text("No excluded apps. Password manager concealed items are always skipped.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(excluded, id: \.self) { bundleID in
                        HStack(spacing: 8) {
                            Text(displayName(for: bundleID))
                                .lineLimit(1)
                            Spacer()
                            Button {
                                store.value.clipboardExcludedBundleIDs.remove(bundleID)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(displayName(for: bundleID)) from excluded apps")
                        }
                        .font(.callout)
                    }
                }
            }
        }
        .id(SettingsSection.clipboard)
    }

    @ViewBuilder private var shelfSections: some View {
        DropActionsSettings(store: store, shortcuts: hub.quickControls)
            .id(SettingsSection.dropActions)

        FolderMonitoringSettings(store: store, downloads: hub.downloads)
    }

    @ViewBuilder private var screenshotsSection: some View {
        Section("Screenshots") {
            Toggle("Enable Screenshot Inbox", isOn: $store.value.screenshotsEnabled)

            Button("Open Screenshot Folder") {
                NSWorkspace.shared.open(hub.screenshots.folder)
            }

            Picker("Tidy unkept screenshots", selection: $store.value.screenshotTidyDays) {
                Text("Never").tag(0)
                Text("After 1 day").tag(1)
                Text("After 3 days").tag(3)
                Text("After 7 days").tag(7)
                Text("After 14 days").tag(14)
                Text("After 30 days").tag(30)
            }
            .disabled(!store.value.screenshotsEnabled)

            Text("Unkept screenshots older than this move to the Trash. Kept screenshots are never removed.")
                .font(.caption).foregroundStyle(.secondary)

            if hub.screenshots.managedRecoveryNeeded {
                Text("Screenshot settings could not be restored.").font(.caption).foregroundStyle(.red)
                Button("Restore Screenshot Settings") { managedScreenshots.restore(hub.screenshots) }
            } else if store.value.screenshotsManaged {
                LabeledContent("Location") {
                    HStack(spacing: 8) {
                        Text("~/Screenshots")
                            .foregroundStyle(.secondary)
                        Button("Restore macOS Defaults") {
                            managedScreenshots.restore(hub.screenshots)
                        }
                    }
                }
                Text("Managed mode is active: new screenshots save to ~/Screenshots with the floating thumbnail turned off.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                LabeledContent("Clean Desktop") {
                    Button("Use ~/Screenshots…") {
                        showManagedScreenshotsSheet = true
                    }
                }
                if store.value.screenshotsEnabled && (hub.screenshots.desktopNotAsked || hub.screenshots.needsDesktopAccess) {
                    HStack {
                        Text("Show screenshots saved to your \(hub.screenshots.folderName) folder.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if hub.screenshots.needsDesktopAccess {
                            Button("Open Settings") { hub.openScreenshotFolderSettings() }
                                .controlSize(.small)
                        } else {
                            Button("Allow \(hub.screenshots.folderName) Access") { hub.askForScreenshotFolder() }
                                .controlSize(.small)
                        }
                    }
                }
            }
            if let error = managedScreenshots.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .id(SettingsSection.screenshots)
    }

    @ViewBuilder private var calendarSection: some View {
        Section("Meetings & Calendar") {
            Picker("Meeting alert", selection: $store.value.meetingAlertMinutes) {
                Text("Off").tag(0)
                Text("1 minute before").tag(1)
                Text("2 minutes before").tag(2)
                Text("5 minutes before").tag(5)
                Text("10 minutes before").tag(10)
            }

            if hub.calendarAccess == .granted {
                let calendars = hub.availableCalendars()
                Toggle("Watch all calendars", isOn: Binding(
                    get: { store.value.watchedCalendarIDs == nil },
                    set: { watchAll in
                        if watchAll {
                            store.value.watchedCalendarIDs = nil
                        } else {
                            store.value.watchedCalendarIDs = Set(calendars.map(\.id))
                        }
                    }
                ))

                if store.value.watchedCalendarIDs != nil {
                    ForEach(calendars, id: \.id) { calendar in
                        Toggle(isOn: Binding(
                            get: { store.value.watchedCalendarIDs?.contains(calendar.id) ?? true },
                            set: { enabled in
                                var ids = store.value.watchedCalendarIDs ?? Set(calendars.map(\.id))
                                if enabled { ids.insert(calendar.id) } else { ids.remove(calendar.id) }
                                store.value.watchedCalendarIDs = ids
                            }
                        )) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(calendarDotColor(calendar.color))
                                    .frame(width: 8, height: 8)
                                Text(calendar.title)
                                if !calendar.sourceTitle.isEmpty {
                                    Text(calendar.sourceTitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else {
                HStack {
                    Text("Connect Calendar to show upcoming meetings and join links.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Connect") {
                        if hub.calendarAccess == .denied { hub.reconnectCalendar() }
                        else { hub.connectCalendar() }
                    }
                    .controlSize(.small)
                }
            }
        }
        .id(SettingsSection.meetings)
    }

    @ViewBuilder private var agentsSection: some View {
        Section("Activity API") {
            Toggle("Allow scripts and agents to post activities", isOn: $store.value.activityAPIEnabled)

            Toggle("Show agent activities", isOn: $store.value.agentsEnabled)
            Toggle("Show system stats", isOn: $store.value.systemStatsEnabled)
            hookRow("Claude Code", status: claudeHookStatus) {
                claudeHookStatus = claudeHookStatus == .installed ? hooks.uninstallClaude() : hooks.installClaude()
            }
            hookRow("Codex", status: codexHookStatus) {
                codexHookStatus = codexHookStatus == .installed ? hooks.uninstallCodex() : hooks.installCodex()
            }
            Text("Connecting installs local hooks and backs up your configuration. The island receives session metadata and status. Review and trust new or repaired hooks in Codex Settings → Hooks or with /hooks in the CLI.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Command-line tool") {
                Button("Install Command-Line Tool…") {
                    installCLI()
                }
            }

            if let cliStatusMessage {
                Text(cliStatusMessage)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if cliShowPathHint {
                HStack(spacing: 6) {
                    Text("export PATH=\"$HOME/.local/bin:$PATH\"")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("export PATH=\"$HOME/.local/bin:$PATH\"", forType: .string)
                    }
                    .controlSize(.mini)
                }
            }
            if let cliError {
                Text(cliError).font(.caption).foregroundStyle(.red)
            }
        }
        .id(SettingsSection.activityAPI)
    }

    @ViewBuilder private var cameraMirrorSection: some View {
        Section("Camera Mirror") {
            LabeledContent("Camera access") {
                HStack(spacing: 8) {
                    Text(cameraStatusText)
                        .foregroundStyle(.secondary)
                    if cameraAuth == .denied || cameraAuth == .restricted {
                        Button("Open System Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }
            Text("Camera access is requested only when you open the mirror. Video never leaves your Mac and is never recorded.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .id(SettingsSection.cameraMirror)
    }

    @ViewBuilder private var menuBarSection: some View {
        Section("Menu Bar") {
            if let tray = hub.notchedIsland?.tray {
                Toggle("Tuck menu bar icons", isOn: Binding(get: { tray.tucking }, set: { tray.setTucking($0) }))
                    .disabled(!tray.dividerPlaced)
                HStack {
                    Button("Place Divider") { tray.placeDivider(); NSApp.keyWindow?.orderOut(nil) }
                    Button("Confirm Placement") { tray.confirmDividerPlaced() }
                    Button("Reset Divider") { tray.resetDivider() }
                }
                Text("Command-drag the divider in the menu bar to choose which icons to tuck.")
                    .font(.caption).foregroundStyle(.secondary)
            } else { Text("Available on a notched display.").foregroundStyle(.secondary) }
        }
        .id(SettingsSection.menuBar)
    }


    private var aboutSection: some View {
        let bundle = Bundle.main
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Notch Island"
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return Section("About") {
            LabeledContent(name, value: "Version \(version) (build \(build))")
            UpdateRow(updates: hub.updates, installsItself: store.value.autoInstallUpdates)
            Toggle("Check for updates automatically", isOn: $store.value.updateChecksEnabled)
            Toggle("Install updates automatically", isOn: $store.value.autoInstallUpdates)
                .disabled(!store.value.updateChecksEnabled)
            Text(store.value.updateChecksEnabled && store.value.autoInstallUpdates
                 ? "Every few hours Notch Island asks GitHub for the latest release, its only network request. A new version installs itself a couple of minutes after you step away (never during a call), then reopens with your settings and permissions."
                 : "Once a day, Notch Island asks GitHub for the latest release. That's its only network request.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Take the Tour") { NotificationCenter.default.post(name: .notchIslandStartTour, object: nil) }
            Button("Setup Guide") { NotificationCenter.default.post(name: .notchIslandOpenGuide, object: nil) }
            Button(diagnosticsCopied ? "Copied" : "Copy Diagnostics") {
                DiagnosticsReport.copy(hub: hub, settings: store.value)
                diagnosticsCopied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { diagnosticsCopied = false }
            }
            Text("Copies versions, displays, permissions and settings to paste into a bug report. Never your notifications, music, clipboard, calendar or files.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Quit Notch Island") { NSApp.terminate(nil) }
            Button("Uninstall…", role: .destructive, action: confirmUninstall)
        }
    }

    private func confirmUninstall() {
        let confirmation = NSAlert()
        confirmation.alertStyle = .warning
        confirmation.messageText = "Uninstall Notch Island?"
        confirmation.informativeText = "Notch Island will disconnect from Claude Code and Codex, stop opening at login, quit, and move to the Trash. Your settings stay on this Mac."
        let uninstall = confirmation.addButton(withTitle: "Uninstall")
        uninstall.hasDestructiveAction = true
        uninstall.keyEquivalent = ""
        confirmation.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        guard confirmation.runModal() == .alertFirstButtonReturn else { return }

        let bundleURL = Bundle.main.bundleURL
        do {
            // Nothing is disconnected unless the app can really go to the Trash afterwards.
            try AppUninstaller.checkMovable(bundleURL: bundleURL)
            // Give back the screenshot location and thumbnail settings the inbox changed.
            if store.value.screenshotPreviousDefaults != nil, !hub.screenshots.restoreDefaults() {
                throw uninstallFailure("macOS’s screenshot settings couldn’t be restored. Turn off the Screenshot Inbox in Settings, then try again.")
            }
            // Only hooks this app added are removed; anything else in those settings stays.
            let results: [(String, HookStatus, () -> HookStatus)] = [
                ("Claude Code", hooks.uninstallClaude(), hooks.claudeStatus),
                ("Codex", hooks.uninstallCodex(), hooks.codexStatus),
            ]
            for (name, status, current) in results {
                switch status {
                case .notInstalled: continue
                case .installed, .needsUpdate: throw uninstallFailure("The \(name) connection couldn’t be removed.")
                case .conflict(let detail), .error(let detail):
                    // A symlinked settings file is never edited, so it can't hold a hook this app added.
                    if case .conflict = current() { continue }
                    throw uninstallFailure("The \(name) connection couldn’t be removed: \(detail)")
                }
            }
            do { try SMAppService.mainApp.unregister() } catch {
                // Already not a login item is fine; anything else would leave it opening at login.
                let status = SMAppService.mainApp.status
                if status != .notRegistered, status != .notFound { throw error }
            }
            try AppUninstaller.moveToTrash(bundleURL: bundleURL)
            NSApp.terminate(nil)
        } catch {
            loginStatus = SMAppService.mainApp.status
            let failure = NSAlert()
            failure.alertStyle = .warning
            failure.messageText = "Couldn’t uninstall Notch Island"
            failure.informativeText = error.localizedDescription + "\n\nNotch Island is still installed and keeps running. Anything that was already disconnected can be turned on again in Settings."
            failure.addButton(withTitle: "OK")
            failure.runModal()
            NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
        }
    }

    private func uninstallFailure(_ message: String) -> Error {
        CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: message])
    }

    // MARK: Quick Controls Helpers

    private var orderedQuickControls: [QuickControl] {
        let enabled = store.value.quickControls
        let remaining = QuickControl.allCases.filter { !enabled.contains($0) }
        return enabled + remaining
    }

    @ViewBuilder
    private func quickControlRow(_ control: QuickControl) -> some View {
        let enabledIndex = store.value.quickControls.firstIndex(of: control)
        let isEnabled = enabledIndex != nil
        let enabledCount = store.value.quickControls.count

        let row = HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { store.value.quickControls.contains(control) },
                set: { checked in
                    if checked {
                        if !store.value.quickControls.contains(control) {
                            store.value.quickControls.append(control)
                        }
                    } else {
                        store.value.quickControls.removeAll { $0 == control }
                    }
                }
            )) {
                HStack(spacing: 7) {
                    Image(systemName: control.symbol(isOn: false))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isEnabled ? .primary : .secondary)
                        .frame(width: 16)
                    Text(control.displayName)
                        .foregroundStyle(isEnabled ? .primary : .secondary)
                }
            }
            .toggleStyle(.checkbox)

            Spacer()

            if let index = enabledIndex {
                HStack(spacing: 4) {
                    Button {
                        moveQuickControl(at: index, by: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .disabled(index == 0)
                    .accessibilityLabel("Move \(control.displayName) up")

                    Button {
                        moveQuickControl(at: index, by: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .disabled(index >= enabledCount - 1)
                    .accessibilityLabel("Move \(control.displayName) down")

                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 2)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, 1)

        if isEnabled {
            row
                .draggable(control.rawValue)
                .dropDestination(for: String.self) { items, _ in
                    guard let raw = items.first,
                          let dragged = QuickControl(rawValue: raw),
                          dragged != control else { return false }
                    return reorderQuickControl(dragged, to: control)
                }
        } else {
            row
        }
    }

    private func moveQuickControl(at index: Int, by delta: Int) {
        let target = index + delta
        var list = store.value.quickControls
        guard list.indices.contains(index), list.indices.contains(target) else { return }
        let item = list.remove(at: index)
        list.insert(item, at: target)
        store.value.quickControls = list
    }

    @discardableResult
    private func reorderQuickControl(_ dragged: QuickControl, to destination: QuickControl) -> Bool {
        var list = store.value.quickControls
        guard let from = list.firstIndex(of: dragged),
              let to = list.firstIndex(of: destination),
              from != to else { return false }
        let item = list.remove(at: from)
        list.insert(item, at: to)
        store.value.quickControls = list
        return true
    }

    private func refreshShortcuts() {
        Task { availableShortcuts = await hub.quickControls.availableShortcuts() }
    }

    private func openShortcutsApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else if let url = URL(string: "shortcuts://") {
            NSWorkspace.shared.open(url)
        }
    }

    private func scrollToTargetIfNeeded(proxy: ScrollViewProxy) {
        guard let section = targetSection, section.page == page else { return }
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                proxy.scrollTo(section, anchor: .top)
            }
        }
    }

    /// Opens the page that holds the requested section, then scrolls to it.
    private func followRouter() {
        guard let section = router?.targetSection else { return }
        query = ""
        page = section.page
        targetSection = section
        scrollToken += 1
    }

    // MARK: System Status & Existing Helpers

    private func hookRow(_ title: String, status: HookStatus, action: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            switch status {
            case .conflict(let message):
                Text(message).font(.caption)
            case .error(let message):
                Text(message).font(.caption).foregroundStyle(.red)
                Button("Retry", action: action)
            case .needsUpdate:
                Button("Repair Connection", action: action)
            case .installed, .notInstalled:
                Button(status == .installed ? "Disconnect" : "Connect", action: action)
            }
        }
    }

    private func refreshSystemStatus() {
        claudeHookStatus = hooks.claudeStatus()
        codexHookStatus = hooks.codexStatus()
        loginStatus = SMAppService.mainApp.status
        axTrusted = AXIsProcessTrusted()
        cameraAuth = AVCaptureDevice.authorizationStatus(for: .video)
        focusAuth = INFocusStatusCenter.default.authorizationStatus   // after Open System Settings (Codex review r1 #10)
        refreshShortcuts()
        hub.quickControls.refresh()
    }

    private var cameraStatusText: String {
        switch cameraAuth {
        case .authorized: "Allowed"
        case .notDetermined: "Asked on first use"
        case .denied, .restricted: "Denied"
        @unknown default: "Unknown"
        }
    }

    private func calendarDotColor(_ color: RGB) -> Color { color.swiftUIColor }
    private func calendarDotColor(_ color: NSColor) -> Color { Color(nsColor: color) }

    private func displayName(for bundleID: String) -> String {
        ArtworkView.appName(for: bundleID) ?? bundleID
    }

    private func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier,
              !bundleID.isEmpty else {
            return
        }
        store.value.clipboardExcludedBundleIDs.insert(bundleID)
    }

    private func addIgnoredApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Ignore"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier, !bundleID.isEmpty,
              !store.value.alertIgnoredApps.contains(bundleID) else { return }
        store.value.alertIgnoredApps.append(bundleID)
    }

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(url) }
    }

    private func installCLI() {
        cliError = nil
        do {
            let destination = try hub.activityAPI.installCommandLineTool()
            let binDir = destination.deletingLastPathComponent()
            cliStatusMessage = "Installed to ~/.local/bin/notchisland."
            let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
            let entries = pathEnv.split(separator: ":").map(String.init)
            cliShowPathHint = !entries.contains(binDir.path) && !entries.contains("~/.local/bin")
        } catch {
            cliError = error.localizedDescription
        }
    }

    /// A switch with a plain one-line explanation under it.
    private func described<Content: View>(_ detail: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            content()
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detail(_ kind: TransientKind) -> String {
        switch kind {
        case .volume: "Replaces the macOS volume pop-up. Turn off to keep the original."
        case .brightness: "Replaces the macOS brightness pop-up. Turn off to keep the original."
        case .charging: "When you plug in or unplug, with the battery level."
        case .lowBattery: "A reminder at 20%, 10% and 5%."
        case .bluetooth: "When AirPods or other Bluetooth devices connect or disconnect."
        case .systemAlert: "When your Mac needs attention."
        case .capsLock: "A small light while Caps Lock is on."
        case .copied: "A quick check each time ⌘C copies something."
        case .spaceSwitch: "Which desktop you moved to."
        case .inputSource: "When you switch keyboard language or input method."
        case .timerFinished: "When a timer you started in the island ends."
        case .screenshot: "A thumbnail of each new screenshot, ready to drag."
        case .meeting: "A heads-up with a Join button before a meeting starts."
        case .activity: "When Claude Code, Codex or a script posts an update."
        case .privacy: "When an app starts using the microphone or camera."
        case .notification: "New notification banners and incoming calls."
        }
    }

    private func label(_ kind: TransientKind) -> String {
        switch kind {
        case .volume: "Volume"
        case .brightness: "Brightness"
        case .charging: "Charging and power"
        case .lowBattery: "Low battery"
        case .bluetooth: "Bluetooth and AirPods"
        case .systemAlert: "System alerts"
        case .capsLock: "Caps Lock"
        case .copied: "Copy confirmation"
        case .spaceSwitch: "Desktop switch"
        case .inputSource: "Input source"
        case .timerFinished: "Timer finished"
        case .screenshot: "Screenshots"
        case .meeting: "Meeting starting"
        case .activity: "Script and agent activity"
        case .privacy: "Microphone and camera"
        case .notification: "Notifications and calls"
        }
    }

    private func changeLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        loginStatus = SMAppService.mainApp.status
    }
}

struct ManagedScreenshotsConfirmationSheet: View {
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.primary)
                Text("Use ~/Screenshots?")
                    .font(.title3.bold())
            }

            Text("NotchIsland will save new screenshots to the Screenshots folder in your home folder and turn off the macOS floating thumbnail, since the island shows it instead. You can restore the macOS defaults at any time.")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Use ~/Screenshots", action: onConfirm)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 420)
    }
}

/// Names for the desktops on the island's display ("Coding", "Mail"…), shown in the desktop-switch pill.
private struct SpaceLabelsSheet: View {
    @Bindable var store: SettingsStore
    let desktops: (displayUUID: String, count: Int)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Desktop Labels").font(.headline)
            if let desktops, desktops.count > 1 {
                Form {
                    ForEach(1...desktops.count, id: \.self) { index in
                        let key = "\(desktops.displayUUID):\(index)"
                        TextField("Desktop \(index)", text: Binding(
                            get: { store.value.spaceLabels[key] ?? "" },
                            set: { value in
                                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                                store.value.spaceLabels[key] = trimmed.isEmpty ? nil : String(trimmed.prefix(SystemAlertCopy.spaceLabelMaxLength))
                            }), prompt: Text("Desktop \(index)"))
                    }
                }
                .formStyle(.grouped)
                Text("Up to \(SystemAlertCopy.spaceLabelMaxLength) characters, like “Coding” or “Mail”.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Add another desktop in Mission Control to label desktops.")
                    .foregroundStyle(.secondary)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 360)
    }
}


/// Settings → About: the update status and a one-click Update Now.
private struct UpdateRow: View {
    let updates: UpdateService
    let installsItself: Bool

    var body: some View {
        switch updates.state {
        case .idle:
            Button("Check for Updates") { updates.check(userInitiated: true) }
        case .checking:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Checking for updates…").foregroundStyle(.secondary) }
        case .upToDate:
            HStack {
                Label("Notch Island is up to date", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Check Again") { updates.check(userInitiated: true) }.controlSize(.small)
            }
        case let .available(release):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Version \(release.version) is available", systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(.tint)
                    Spacer()
                    Link("What’s New", destination: release.pageURL).controlSize(.small)
                    Button("Update Now") { updates.install() }
                        .buttonStyle(.borderedProminent)
                }
                Text(installsItself
                     ? "Installs itself the next time you step away from your Mac for a couple of minutes, or click Update Now (takes a few seconds)."
                     : "Downloads the new version, replaces this one and reopens. Takes a few seconds.")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.caption).foregroundStyle(.secondary)
            }
        case let .downloading(release, fraction):
            VStack(alignment: .leading, spacing: 4) {
                Text("Downloading \(release.version)…").foregroundStyle(.secondary)
                ProgressView(value: fraction)
            }
        case let .installing(release):
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Installing \(release.version)…").foregroundStyle(.secondary) }
        case let .failed(message, release):
            VStack(alignment: .leading, spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if release != nil { Button("Try Again") { updates.install() } }
                    Button("Check Again") { updates.check(userInitiated: true) }
                    Button("Open Releases Page") { NSWorkspace.shared.open(release?.pageURL ?? AppUpdateRules.releasesPage) }
                }
                .controlSize(.small)
            }
        }
    }
}

@MainActor enum ForegroundWindows {
    private static var windows: [NSWindow] = []
    private static var observers: [NSObjectProtocol] = []

    /// A menu-bar-only app isn't allowed to put itself in front, so Settings used to open behind other windows
    /// (user report). While Settings or the Permission Guide is open the app becomes a regular app (Dock icon, ⌘Tab, a menu bar with
    /// Edit for copy and paste), which macOS lets come forward; closing the last of them turns that off again.
    static func show(_ w: NSWindow) {
        if !windows.contains(where: { $0 === w }) {
            windows.append(w)
            let id = ObjectIdentifier(w)
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated {
                    windows.removeAll { ObjectIdentifier($0) == id }
                    // Back to a menu-bar-only app: the Dock icon goes away with the last window.
                    if windows.isEmpty { _ = NSApp.setActivationPolicy(.accessory) }
                }
            })
        }
        if NSApp.activationPolicy() != .regular {
            _ = NSApp.setActivationPolicy(.regular)
            Self.installMainMenu()
        }
        // After the status menu has closed, or the activation can be lost to the app that was in front.
        DispatchQueue.main.async {
            NSApp.activate()
            w.makeKeyAndOrderFront(nil)
            w.orderFrontRegardless()
        }
    }

    private static func installMainMenu() {
        guard NSApp.mainMenu == nil else { return }
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        submenu("NotchIsland", [
            NSMenuItem(title: "Quit NotchIsland", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        submenu("Edit", [
            NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"),
            .separator(),
            NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ])
        submenu("Window", [
            NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
            NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
        ])
        NSApp.mainMenu = main
    }
}
