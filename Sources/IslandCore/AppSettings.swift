import Foundation

/// The versioned, portable portion of preferences. System permissions and login
/// item registration are queried live rather than persisted as claims of access.
public struct AppSettings: Codable, Sendable, Equatable {
    public var version = 1
    public var hoverDelay: Double = 0.3
    public var disabledPopups: Set<String> = []
    public var alertThermal: Bool = true
    public var alertMemory: Bool = true
    public var alertStuckApp: Bool = true
    public var alertIgnoredApps: [String] = []
    public var alertSpaceSwitch: Bool = false
    public var spaceLabels: [String: String] = [:]
    public var hideNowPlayingDuringFocus: Bool = true
    public var nowPlayingEnabled = true
    public var onboardingCompleted = false
    public var externalPillEnabled = false
    public var dropActions: [DropAction] = DropAction.defaults
    public var dropGridEnabled = true
    public var trashOnDropGrid = true
    public private(set) var didAddTrashTile = true
    public var folderWatches: [FolderWatch] = []
    public var downloadsFolder: String?

    public var clipboardEnabled: Bool = true
    public var clipboardLimit: Int = 30
    /// Checks GitHub once a day for a newer release (the app's only network request; can be turned off).
    public var updateChecksEnabled = true
    /// Install found updates by itself at a quiet moment (away from the Mac, nothing playing), then reopen.
    public var autoInstallUpdates = true
    /// 0.5.2 puts screenshots back to macOS's own behaviour (Desktop, corner preview) once for anyone who had
    /// picked the separate Screenshots folder, which turned the preview off (user and a friend were confused).
    public var screenshotsDesktopRestored = false
    /// Whether the user chose to let the Screenshot Inbox request Desktop access.
    public var screenshotDesktopAccessRequested = false
    /// The newest version the island already announced, so each release pops up once.
    public var announcedUpdateVersion: String?
    public var clipboardPersistHistory: Bool = false
    public var clipboardPasteDirectly: Bool = true
    public var clipboardExcludedBundleIDs: Set<String> = ["com.agilebits.onepassword7", "com.agilebits.onepassword-osx", "com.1password.1password", "com.bitwarden.desktop", "com.bitwarden.desktop.app", "com.apple.keychainaccess", "com.apple.Passwords"]
    public var agentsEnabled = true
    public var systemStatsEnabled = true
    public var siriGlowEnabled: Bool = true
    public var siriWakeAppearance: SiriWakeAppearance = .siriAI
    public var activityAPIEnabled: Bool = true
    public var screenshotsEnabled: Bool = true
    public var screenshotTidyDays: Int = 7
    /// Tidying only ever trashes screenshots taken after this (set the first time it runs), never ones that
    /// were already in the folder (0.9.0, Codex sweep #1).
    public var screenshotTidySince: Date?
    public var screenshotsManaged: Bool = false
    public struct ScreenshotDefaults: Codable, Sendable, Equatable {
        public var location: String?
        public var showThumbnail: Bool?
        public init(location: String?, showThumbnail: Bool?) {
            self.location = location
            self.showThumbnail = showThumbnail
        }
    }
    public var screenshotPreviousDefaults: ScreenshotDefaults?
    public var meetingAlertMinutes: Int = 2
    public var watchedCalendarIDs: Set<String>? = nil

    public var privacyIndicatorEnabled = true
    public var quickControls: [QuickControl] = [.focus, .keepAwake, .muteMicrophone, .darkMode]
    public var focusShortcutName: String? = nil
    public var keepAwakeDefaultMinutes = 60

    public var cameraNotesConfig = TeleprompterConfig()
    public var cameraNotesAutoPromoteInMeetings = true
    public var cameraNotesStayOpen = true
    public var perAppVolumeEnabled = true
    public var rememberAppLevels = false
    /// Simple layout: opening the island shows one card, the player on the left and two chosen widgets on the right,
    /// instead of the tabbed Now view.
    public var simpleLayout = false
    /// The Now Playing waveform follows the real audio (needs System Audio Recording, as per-app volume does).
    /// Off by default since 0.10.0: listening makes macOS show its purple dot. Stored under a new key, so the old
    /// default saved by earlier versions doesn't keep it on.
    public var liveWaveform = false
    public var simpleTopWidget: SimpleWidget = .calendar
    public var simpleBottomWidget: SimpleWidget = .agents
    public var hiddenStandardTabs: Set<String> = []
    /// Standard layout tab order (raw values, Now excluded: it always comes first). Empty means the default.
    public var tabOrder: [String] = []
    /// Colour for highlights and progress in the island.
    public var accent: IslandAccent = .white
    /// Simple layout: the widgets not shown, in the order they were last arranged.
    public var simpleWidgetRest: [String] = []
    /// The colour for the Custom accent.
    public var customAccent = RGB(r: 1, g: 0.42, b: 0.3)
    /// Prototype: repeat macOS notification banners (and incoming calls) in the island. Off by default.
    public var mirrorNotifications = false
    /// Apps whose notifications are repeated (names or bundle IDs); empty means all. Calls always come through.
    public var mirrorNotificationApps: [String] = []
    /// Close the macOS banner once the island shows it, so a notification doesn't appear twice. It stays in
    /// Notification Center. Calls are never touched.
    public var hideSystemBanners = false
    /// Battery levels of connected AirPods, keyboards, mice and trackpads in the open island.
    public var deviceBatteries = true
    /// 0.10.0: what the closed island's wings show when nothing else is on (off by default).
    public var idleWings = IdleWings()
    /// 0.10.0: how the island's springs feel.
    public var motionFeel: MotionFeel = .natural
    /// Trackpad taps when the island opens by click and when a swipe lands on a tab.
    public var haptics = true
    /// 0.10.0: Apple Shortcuts pinned to the Now tab.
    public var shortcutTiles: [ShortcutTile] = []
    /// 0.10.0: named looks, and which one is on (nil = Default, kept in `defaultLook` while another is on).
    public var profiles: [LookProfile] = []
    public var activeProfileID: UUID?
    public var defaultLook: LookSnapshot?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case alertThermal, alertMemory, alertStuckApp, alertIgnoredApps, alertSpaceSwitch, spaceLabels, hideNowPlayingDuringFocus
        case agentsEnabled, systemStatsEnabled, siriGlowEnabled, siriWakeAppearance
        case updateChecksEnabled, announcedUpdateVersion, autoInstallUpdates, screenshotsDesktopRestored, screenshotDesktopAccessRequested
        case dropActions, dropGridEnabled, trashOnDropGrid, didAddTrashTile, folderWatches, downloadsFolder
        case cameraNotesConfig, cameraNotesAutoPromoteInMeetings, cameraNotesStayOpen, perAppVolumeEnabled, rememberAppLevels
        case simpleLayout, simpleTopWidget, simpleBottomWidget, hiddenStandardTabs, mirrorNotifications, mirrorNotificationApps
        case liveWaveform = "liveWaveformOptIn"
        case idleWings, motionFeel, haptics, shortcutTiles, profiles, activeProfileID, defaultLook
        case hideSystemBanners, deviceBatteries, tabOrder, accent, customAccent, simpleWidgetRest
        case privacyIndicatorEnabled, quickControls, focusShortcutName, keepAwakeDefaultMinutes
        case version, hoverDelay, disabledPopups, nowPlayingEnabled, onboardingCompleted, externalPillEnabled
        case clipboardEnabled, clipboardLimit, clipboardPersistHistory, clipboardPasteDirectly, clipboardExcludedBundleIDs, activityAPIEnabled, screenshotsEnabled, screenshotTidyDays, screenshotTidySince, screenshotsManaged, screenshotPreviousDefaults, meetingAlertMinutes, watchedCalendarIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? version
        hoverDelay = try c.decodeIfPresent(Double.self, forKey: .hoverDelay) ?? hoverDelay
        disabledPopups = try c.decodeIfPresent(Set<String>.self, forKey: .disabledPopups) ?? disabledPopups
        alertThermal = try c.decodeIfPresent(Bool.self, forKey: .alertThermal) ?? alertThermal
        alertMemory = try c.decodeIfPresent(Bool.self, forKey: .alertMemory) ?? alertMemory
        alertStuckApp = try c.decodeIfPresent(Bool.self, forKey: .alertStuckApp) ?? alertStuckApp
        alertIgnoredApps = try c.decodeIfPresent([String].self, forKey: .alertIgnoredApps) ?? alertIgnoredApps
        alertSpaceSwitch = try c.decodeIfPresent(Bool.self, forKey: .alertSpaceSwitch) ?? alertSpaceSwitch
        spaceLabels = try c.decodeIfPresent([String: String].self, forKey: .spaceLabels) ?? spaceLabels
        hideNowPlayingDuringFocus = try c.decodeIfPresent(Bool.self, forKey: .hideNowPlayingDuringFocus) ?? hideNowPlayingDuringFocus
        nowPlayingEnabled = try c.decodeIfPresent(Bool.self, forKey: .nowPlayingEnabled) ?? nowPlayingEnabled
        onboardingCompleted = try c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted) ?? onboardingCompleted
        externalPillEnabled = try c.decodeIfPresent(Bool.self, forKey: .externalPillEnabled) ?? externalPillEnabled
        dropActions = try c.decodeIfPresent([DropAction].self, forKey: .dropActions) ?? dropActions
        dropGridEnabled = try c.decodeIfPresent(Bool.self, forKey: .dropGridEnabled) ?? dropGridEnabled
        folderWatches = try c.decodeIfPresent([FolderWatch].self, forKey: .folderWatches) ?? folderWatches
        downloadsFolder = try c.decodeIfPresent(String.self, forKey: .downloadsFolder)
        let savedTrashOnGrid = try c.decodeIfPresent(Bool.self, forKey: .trashOnDropGrid)
        // Older files with a Trash action and no flag kept Trash off the drag grid; keep it that way.
        trashOnDropGrid = savedTrashOnGrid ?? !dropActions.contains(where: { $0.kind == .trash })
        didAddTrashTile = try c.decodeIfPresent(Bool.self, forKey: .didAddTrashTile) ?? false
        if !didAddTrashTile {
            if !dropActions.contains(where: { $0.kind == .trash }) {
                addDropAction(.init(.trash))
                trashOnDropGrid = true   // older builds saved false by default; the new tile is meant to show
            }
            didAddTrashTile = true
        }
        clipboardEnabled = try c.decodeIfPresent(Bool.self, forKey: .clipboardEnabled) ?? clipboardEnabled
        clipboardLimit = try c.decodeIfPresent(Int.self, forKey: .clipboardLimit) ?? clipboardLimit
        updateChecksEnabled = try c.decodeIfPresent(Bool.self, forKey: .updateChecksEnabled) ?? updateChecksEnabled
        autoInstallUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoInstallUpdates) ?? autoInstallUpdates
        screenshotsDesktopRestored = try c.decodeIfPresent(Bool.self, forKey: .screenshotsDesktopRestored) ?? screenshotsDesktopRestored
        // Older installations started watching the Desktop as soon as setup finished.
        screenshotDesktopAccessRequested = try c.decodeIfPresent(Bool.self, forKey: .screenshotDesktopAccessRequested) ?? onboardingCompleted
        announcedUpdateVersion = try c.decodeIfPresent(String.self, forKey: .announcedUpdateVersion)
        clipboardPersistHistory = try c.decodeIfPresent(Bool.self, forKey: .clipboardPersistHistory) ?? clipboardPersistHistory
        clipboardPasteDirectly = try c.decodeIfPresent(Bool.self, forKey: .clipboardPasteDirectly) ?? clipboardPasteDirectly
        clipboardExcludedBundleIDs = try c.decodeIfPresent(Set<String>.self, forKey: .clipboardExcludedBundleIDs) ?? clipboardExcludedBundleIDs
        agentsEnabled = try c.decodeIfPresent(Bool.self, forKey: .agentsEnabled) ?? agentsEnabled
        systemStatsEnabled = try c.decodeIfPresent(Bool.self, forKey: .systemStatsEnabled) ?? systemStatsEnabled
        siriGlowEnabled = try c.decodeIfPresent(Bool.self, forKey: .siriGlowEnabled) ?? siriGlowEnabled
        siriWakeAppearance = (try? c.decodeIfPresent(SiriWakeAppearance.self, forKey: .siriWakeAppearance)) ?? siriWakeAppearance
        activityAPIEnabled = try c.decodeIfPresent(Bool.self, forKey: .activityAPIEnabled) ?? activityAPIEnabled
        screenshotsEnabled = try c.decodeIfPresent(Bool.self, forKey: .screenshotsEnabled) ?? screenshotsEnabled
        screenshotTidyDays = try c.decodeIfPresent(Int.self, forKey: .screenshotTidyDays) ?? screenshotTidyDays
        screenshotsManaged = try c.decodeIfPresent(Bool.self, forKey: .screenshotsManaged) ?? screenshotsManaged
        screenshotPreviousDefaults = try c.decodeIfPresent(ScreenshotDefaults.self, forKey: .screenshotPreviousDefaults)
        screenshotTidySince = try? c.decodeIfPresent(Date.self, forKey: .screenshotTidySince)
        meetingAlertMinutes = try c.decodeIfPresent(Int.self, forKey: .meetingAlertMinutes) ?? meetingAlertMinutes
        watchedCalendarIDs = try c.decodeIfPresent(Set<String>.self, forKey: .watchedCalendarIDs) ?? watchedCalendarIDs
        privacyIndicatorEnabled = try c.decodeIfPresent(Bool.self, forKey: .privacyIndicatorEnabled) ?? privacyIndicatorEnabled
        quickControls = try c.decodeIfPresent([QuickControl].self, forKey: .quickControls) ?? quickControls
        focusShortcutName = try c.decodeIfPresent(String.self, forKey: .focusShortcutName)
        keepAwakeDefaultMinutes = max(0, try c.decodeIfPresent(Int.self, forKey: .keepAwakeDefaultMinutes) ?? keepAwakeDefaultMinutes)
        cameraNotesConfig = try c.decodeIfPresent(TeleprompterConfig.self, forKey: .cameraNotesConfig) ?? cameraNotesConfig
        cameraNotesAutoPromoteInMeetings = try c.decodeIfPresent(Bool.self, forKey: .cameraNotesAutoPromoteInMeetings) ?? cameraNotesAutoPromoteInMeetings
        cameraNotesStayOpen = try c.decodeIfPresent(Bool.self, forKey: .cameraNotesStayOpen) ?? cameraNotesStayOpen
        perAppVolumeEnabled = try c.decodeIfPresent(Bool.self, forKey: .perAppVolumeEnabled) ?? perAppVolumeEnabled
        rememberAppLevels = try c.decodeIfPresent(Bool.self, forKey: .rememberAppLevels) ?? rememberAppLevels
        simpleLayout = try c.decodeIfPresent(Bool.self, forKey: .simpleLayout) ?? simpleLayout
        hiddenStandardTabs = (try? c.decodeIfPresent(Set<String>.self, forKey: .hiddenStandardTabs)) ?? []
        liveWaveform = try c.decodeIfPresent(Bool.self, forKey: .liveWaveform) ?? liveWaveform
        mirrorNotifications = try c.decodeIfPresent(Bool.self, forKey: .mirrorNotifications) ?? mirrorNotifications
        mirrorNotificationApps = try c.decodeIfPresent([String].self, forKey: .mirrorNotificationApps) ?? mirrorNotificationApps
        hideSystemBanners = try c.decodeIfPresent(Bool.self, forKey: .hideSystemBanners) ?? hideSystemBanners
        deviceBatteries = try c.decodeIfPresent(Bool.self, forKey: .deviceBatteries) ?? deviceBatteries
        tabOrder = (try? c.decodeIfPresent([String].self, forKey: .tabOrder)) ?? []
        // try?: a colour added by a newer version falls back to White instead of failing the whole file.
        accent = (try? c.decodeIfPresent(IslandAccent.self, forKey: .accent)) ?? accent
        customAccent = (try? c.decodeIfPresent(RGB.self, forKey: .customAccent)) ?? customAccent
        // try?: a widget added by a newer version must not make an older one throw away every setting.
        simpleTopWidget = (try? c.decodeIfPresent(SimpleWidget.self, forKey: .simpleTopWidget)) ?? simpleTopWidget
        simpleBottomWidget = (try? c.decodeIfPresent(SimpleWidget.self, forKey: .simpleBottomWidget)) ?? simpleBottomWidget
        simpleWidgetRest = (try? c.decodeIfPresent([String].self, forKey: .simpleWidgetRest)) ?? []
        normalizeSimpleWidgets()
        // try?: everything 0.10.0 added falls back to its default rather than failing the file.
        idleWings = (try? c.decodeIfPresent(IdleWings.self, forKey: .idleWings)) ?? idleWings
        motionFeel = (try? c.decodeIfPresent(MotionFeel.self, forKey: .motionFeel)) ?? motionFeel
        haptics = (try? c.decodeIfPresent(Bool.self, forKey: .haptics)) ?? haptics
        shortcutTiles = Array(((try? c.decodeIfPresent([ShortcutTile].self, forKey: .shortcutTiles)) ?? []).prefix(ShortcutTile.limit))
        profiles = (try? c.decodeIfPresent([LookProfile].self, forKey: .profiles)) ?? []
        activeProfileID = try? c.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        if let id = activeProfileID, !profiles.contains(where: { $0.id == id }) { activeProfileID = nil }
        defaultLook = try? c.decodeIfPresent(LookSnapshot.self, forKey: .defaultLook)
        clipboardLimit = min(100, max(10, clipboardLimit))
    }

    public func shows(_ kind: TransientKind) -> Bool {
        (kind != .spaceSwitch || alertSpaceSwitch) && (kind != .notification || mirrorNotifications) && !disabledPopups.contains(kind.rawValue)
    }

    public mutating func setPopup(_ kind: TransientKind, enabled: Bool) {
        if kind == .notification {
            mirrorNotifications = enabled
            disabledPopups.remove(kind.rawValue)
            return
        }
        if kind == .spaceSwitch {
            alertSpaceSwitch = enabled
            disabledPopups.remove(kind.rawValue)
            return
        }
        if enabled { disabledPopups.remove(kind.rawValue) }
        else { disabledPopups.insert(kind.rawValue) }
    }

    public mutating func resetLayout() {
        let defaults = Self()
        simpleLayout = defaults.simpleLayout
        simpleTopWidget = defaults.simpleTopWidget
        simpleBottomWidget = defaults.simpleBottomWidget
        hiddenStandardTabs = defaults.hiddenStandardTabs
        tabOrder = defaults.tabOrder
        simpleWidgetRest = defaults.simpleWidgetRest
    }

    public var interaction: InteractionConfig {
        var config = InteractionConfig()
        config.hoverOpenDwell = min(1, max(0.15, hoverDelay))
        config.anticipationDelay = min(config.anticipationDelay, config.hoverOpenDwell / 2)
        config.simpleLayout = simpleLayout
        config.hiddenStandardTabs = hiddenStandardTabs
        config.tabOrder = tabOrder
        return config
    }

    /// Include the preview toggle so turning it off also dismisses any notification already on screen.
    public var interactionDisabledPopups: Set<String> {
        mirrorNotifications ? disabledPopups : disabledPopups.union([TransientKind.notification.rawValue])
    }

    public static func decode(_ data: Data) throws -> Self {
        try decodeWithMigration(data).settings
    }

    package static func decodeWithMigration(_ data: Data) throws -> (settings: Self, migrated: Bool) {
        let decoded = try JSONDecoder().decode(StoredSettings.self, from: data)
        guard decoded.settings.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return (decoded.settings, decoded.needsMigration)
    }

    private struct StoredSettings: Decodable {
        let settings: AppSettings
        let needsMigration: Bool

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            needsMigration = try container.decodeIfPresent(Bool.self, forKey: .didAddTrashTile) != true
            settings = try AppSettings(from: decoder)
        }
    }
}

extension AppSettings {
    /// Adds an action, or turns a listed one back on. A Trash action that comes back never brings an old
    /// folder watch back with it: those watches stay off until turned on again in Settings, so files landing
    /// in that folder aren't silently trashed.
    public mutating func addDropAction(_ action: DropAction) {
        if let index = dropActions.firstIndex(where: { $0.id == action.id }) {
            dropActions[index].enabled = true
            return
        }
        dropActions.append(action)
        guard action.kind == .trash else { return }
        for index in folderWatches.indices where folderWatches[index].actionID == action.id {
            folderWatches[index].enabled = false
        }
    }
}

/// What a slot on the right of the Simple layout shows.
public enum SimpleWidget: String, Codable, CaseIterable, Sendable, Identifiable {
    case calendar, agents, timer, battery, system
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .calendar: "Calendar"
        case .agents: "Claude & Codex"
        case .timer: "Timer"
        case .battery: "Battery"
        case .system: "CPU & Memory"
        }
    }
    public var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .agents: "sparkle"
        case .timer: "timer"
        case .battery: "battery.75percent"
        case .system: "cpu"
        }
    }
}
