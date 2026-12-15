import Foundation

// 0.10.0 "Make it yours": idle wings, motion feel, Shortcuts tiles and profiles. Pure values, tested in
// IslandCoreTests/PersonalizationTests.

/// What one wing beside the notch shows while nothing else is happening.
public enum WingItem: String, Codable, CaseIterable, Sendable, Identifiable {
    case none, time, date, battery

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .none: "Nothing"
        case .time: "Time"
        case .date: "Date"
        case .battery: "Battery"
        }
    }
    public var symbol: String {
        switch self {
        case .none: "circle.dashed"
        case .time: "clock"
        case .date: "calendar"
        case .battery: "battery.75percent"
        }
    }
}

/// The closed island's wings when no music, timer, meeting or agent is showing.
public struct IdleWings: Codable, Sendable, Equatable {
    public var leading: WingItem = .none
    public var trailing: WingItem = .none

    public init(leading: WingItem = .none, trailing: WingItem = .none) {
        self.leading = leading; self.trailing = trailing
    }

    public var hasItems: Bool { leading != .none || trailing != .none }

    private enum CodingKeys: String, CodingKey { case leading, trailing }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // try?: an item added by a newer version shows nothing instead of failing the settings file.
        leading = (try? c.decodeIfPresent(WingItem.self, forKey: .leading)) ?? .none
        trailing = (try? c.decodeIfPresent(WingItem.self, forKey: .trailing)) ?? .none
    }
}

/// What the idle wings show right now, decided once so the view, the layout and the tests agree. (Keep Awake
/// already shows its own cup and time left as a live activity, which outranks these.)
public enum IdleWingContent: Sendable, Equatable {
    case items(leading: WingItem, trailing: WingItem)

    /// Nil when the wings stay closed. Battery shows nothing on a Mac without one.
    public static func resolve(_ wings: IdleWings, batteryPercent: Int?) -> Self? {
        let leading = wings.leading == .battery && batteryPercent == nil ? .none : wings.leading
        let trailing = wings.trailing == .battery && batteryPercent == nil ? .none : wings.trailing
        return leading == .none && trailing == .none ? nil : .items(leading: leading, trailing: trailing)
    }

    /// Below this a wing gets the short forms: the day number alone, the battery as an icon.
    public static let narrowWing: Double = 40

    /// The text for an item ("9:41", "Mon 14", "84%"; narrow: "9:41", "14", "84"). Empty for `.none`.
    public static func text(_ item: WingItem, now: Date, batteryPercent: Int?, narrow: Bool = false,
                            calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch item {
        case .none: return ""
        case .time:
            var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                                         timeZone: calendar.timeZone)
            // "9:41", not "9:41 AM": the wing is about 40 pt wide.
            style = style.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits)
            return clockText(now.formatted(style), locale: locale)
        case .date:
            var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            style = narrow ? style.day(.defaultDigits) : style.weekday(.abbreviated).day(.defaultDigits)
            return now.formatted(style)
        case .battery:
            return batteryPercent.map { narrow ? "\($0)" : "\($0)%" } ?? ""
        }
    }

    /// macOS 26 writes "09:41" where macOS 27 writes "9:41". On a 12-hour clock the zero goes, so the time is the same
    /// (and as narrow) on both; 24-hour clocks keep what the system chose.
    static func clockText(_ text: String, locale: Locale) -> String {
        let twelveHour = [.oneToTwelve, .zeroToEleven].contains(locale.hourCycle)
        guard twelveHour, text.first?.wholeNumberValue == 0, text.dropFirst().first?.isWholeNumber == true else { return text }
        return String(text.dropFirst())
    }

    /// The battery icon for a narrow wing, by level.
    public static func batterySymbol(_ percent: Int) -> String {
        switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

/// How the island's springs feel. Natural is the original tuning.
public enum MotionFeel: String, Codable, CaseIterable, Sendable, Identifiable {
    case snappy, natural, playful

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .snappy: "Snappy"
        case .natural: "Natural"
        case .playful: "Playful"
        }
    }
    public var detail: String {
        switch self {
        case .snappy: "Quicker, with almost no bounce."
        case .natural: "The original feel, like the iPhone."
        case .playful: "A little slower, with more bounce and stretch."
        }
    }

    /// A spring's response and damping for this feel. Springs that were tuned not to bounce (damping 0.84 or more,
    /// e.g. tucking back into the bare notch, where a rebound would hide behind the bezel) keep their damping in
    /// Playful, so it only adds bounce where there already was some.
    public func tune(response: Double, damping: Double) -> (response: Double, damping: Double) {
        switch self {
        case .natural:
            return (response, damping)
        case .snappy:
            return (response * 0.8, min(1, damping + 0.1))
        case .playful:
            return (response * 1.12, damping >= 0.84 ? damping : max(0.55, damping - 0.1))
        }
    }
}

/// One of your Apple Shortcuts pinned to the open island.
public struct ShortcutTile: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// The shortcut's name in the Shortcuts app.
    public var name: String
    /// An SF Symbol for the tile.
    public var symbol: String

    public init(id: UUID = UUID(), name: String, symbol: String = "bolt.fill") {
        self.id = id; self.name = name; self.symbol = symbol
    }

    public static let limit = 6
    /// The symbols offered for a tile, in the picker's order.
    public static let symbols = ["bolt.fill", "play.fill", "house.fill", "lightbulb.fill", "moon.fill", "sun.max.fill",
                                 "music.note", "message.fill", "envelope.fill", "doc.fill", "folder.fill", "camera.fill",
                                 "timer", "cup.and.saucer.fill", "car.fill", "figure.walk", "heart.fill", "star.fill",
                                 "wand.and.stars", "gearshape.fill"]
}

/// The look-and-feel settings a profile switches together: layout, accent, wings, motion and which pop-ups show.
public struct LookSnapshot: Codable, Sendable, Equatable {
    public var simpleLayout: Bool
    public var simpleTopWidget: SimpleWidget
    public var simpleBottomWidget: SimpleWidget
    public var simpleWidgetRest: [String]
    public var hiddenStandardTabs: Set<String>
    public var tabOrder: [String]
    public var accent: IslandAccent
    public var customAccent: RGB
    public var idleWings: IdleWings
    public var motionFeel: MotionFeel
    public var haptics: Bool
    public var disabledPopups: Set<String>
    public var mirrorNotifications: Bool
    public var hideNowPlayingDuringFocus: Bool

    public init(simpleLayout: Bool, simpleTopWidget: SimpleWidget, simpleBottomWidget: SimpleWidget,
                simpleWidgetRest: [String], hiddenStandardTabs: Set<String>, tabOrder: [String],
                accent: IslandAccent, customAccent: RGB, idleWings: IdleWings, motionFeel: MotionFeel, haptics: Bool,
                disabledPopups: Set<String>, mirrorNotifications: Bool, hideNowPlayingDuringFocus: Bool) {
        self.simpleLayout = simpleLayout; self.simpleTopWidget = simpleTopWidget; self.simpleBottomWidget = simpleBottomWidget
        self.simpleWidgetRest = simpleWidgetRest; self.hiddenStandardTabs = hiddenStandardTabs; self.tabOrder = tabOrder
        self.accent = accent; self.customAccent = customAccent; self.idleWings = idleWings; self.motionFeel = motionFeel
        self.haptics = haptics; self.disabledPopups = disabledPopups; self.mirrorNotifications = mirrorNotifications
        self.hideNowPlayingDuringFocus = hideNowPlayingDuringFocus
    }

    private enum CodingKeys: String, CodingKey {
        case simpleLayout, simpleTopWidget, simpleBottomWidget, simpleWidgetRest, hiddenStandardTabs, tabOrder
        case accent, customAccent, idleWings, motionFeel, haptics, disabledPopups, mirrorNotifications, hideNowPlayingDuringFocus
    }

    /// Anything missing or unknown (a value from a newer version) falls back to the default, never failing the file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings().look
        simpleLayout = (try? c.decodeIfPresent(Bool.self, forKey: .simpleLayout)) ?? d.simpleLayout
        simpleTopWidget = (try? c.decodeIfPresent(SimpleWidget.self, forKey: .simpleTopWidget)) ?? d.simpleTopWidget
        simpleBottomWidget = (try? c.decodeIfPresent(SimpleWidget.self, forKey: .simpleBottomWidget)) ?? d.simpleBottomWidget
        simpleWidgetRest = (try? c.decodeIfPresent([String].self, forKey: .simpleWidgetRest)) ?? d.simpleWidgetRest
        hiddenStandardTabs = (try? c.decodeIfPresent(Set<String>.self, forKey: .hiddenStandardTabs)) ?? d.hiddenStandardTabs
        tabOrder = (try? c.decodeIfPresent([String].self, forKey: .tabOrder)) ?? d.tabOrder
        accent = (try? c.decodeIfPresent(IslandAccent.self, forKey: .accent)) ?? d.accent
        customAccent = (try? c.decodeIfPresent(RGB.self, forKey: .customAccent)) ?? d.customAccent
        idleWings = (try? c.decodeIfPresent(IdleWings.self, forKey: .idleWings)) ?? d.idleWings
        motionFeel = (try? c.decodeIfPresent(MotionFeel.self, forKey: .motionFeel)) ?? d.motionFeel
        haptics = (try? c.decodeIfPresent(Bool.self, forKey: .haptics)) ?? d.haptics
        disabledPopups = (try? c.decodeIfPresent(Set<String>.self, forKey: .disabledPopups)) ?? d.disabledPopups
        mirrorNotifications = (try? c.decodeIfPresent(Bool.self, forKey: .mirrorNotifications)) ?? d.mirrorNotifications
        hideNowPlayingDuringFocus = (try? c.decodeIfPresent(Bool.self, forKey: .hideNowPlayingDuringFocus)) ?? d.hideNowPlayingDuringFocus
    }
}

/// A named look, e.g. "Work" or "Evening". Switched by hand, from Shortcuts, or by a macOS Focus.
public struct LookProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var look: LookSnapshot

    public init(id: UUID = UUID(), name: String, look: LookSnapshot) {
        self.id = id; self.name = name; self.look = look
    }

    public static let limit = 8
}

public extension AppSettings {
    /// The settings a profile owns, read from or written to the live settings.
    var look: LookSnapshot {
        get {
            LookSnapshot(simpleLayout: simpleLayout, simpleTopWidget: simpleTopWidget, simpleBottomWidget: simpleBottomWidget,
                         simpleWidgetRest: simpleWidgetRest, hiddenStandardTabs: hiddenStandardTabs, tabOrder: tabOrder,
                         accent: accent, customAccent: customAccent, idleWings: idleWings, motionFeel: motionFeel,
                         haptics: haptics, disabledPopups: disabledPopups, mirrorNotifications: mirrorNotifications,
                         hideNowPlayingDuringFocus: hideNowPlayingDuringFocus)
        }
        set {
            simpleLayout = newValue.simpleLayout; simpleTopWidget = newValue.simpleTopWidget
            simpleBottomWidget = newValue.simpleBottomWidget; simpleWidgetRest = newValue.simpleWidgetRest
            hiddenStandardTabs = newValue.hiddenStandardTabs; tabOrder = newValue.tabOrder
            accent = newValue.accent; customAccent = newValue.customAccent; idleWings = newValue.idleWings
            motionFeel = newValue.motionFeel; haptics = newValue.haptics; disabledPopups = newValue.disabledPopups
            mirrorNotifications = newValue.mirrorNotifications; hideNowPlayingDuringFocus = newValue.hideNowPlayingDuringFocus
            normalizeSimpleWidgets()
        }
    }

    var activeProfile: LookProfile? { activeProfileID.flatMap { id in profiles.first { $0.id == id } } }
    /// "Default" when no profile is on.
    var activeProfileName: String { activeProfile?.name ?? "Default" }

    /// Switches to a profile (nil = Default). What you changed in the profile you leave is kept in it, so each
    /// profile remembers its own edits. Unknown ids are ignored.
    mutating func switchProfile(to id: UUID?) {
        guard id != activeProfileID else { return }
        if let id, !profiles.contains(where: { $0.id == id }) { return }
        if let current = activeProfileID, let index = profiles.firstIndex(where: { $0.id == current }) {
            profiles[index].look = look
        } else {
            defaultLook = look
        }
        activeProfileID = id
        if let profile = activeProfile { look = profile.look } else if let defaultLook { look = defaultLook }
    }

    /// Saves the current look as a new profile (without switching to it). Nil when the name is empty, taken
    /// ("Default" included) or the limit is reached.
    @discardableResult
    mutating func addProfile(named raw: String) -> LookProfile? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, profiles.count < LookProfile.limit, !isProfileNameTaken(name) else { return nil }
        let profile = LookProfile(name: name, look: look)
        profiles.append(profile)
        return profile
    }

    func isProfileNameTaken(_ name: String, except id: UUID? = nil) -> Bool {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return key == "default" || profiles.contains { $0.id != id && $0.name.lowercased() == key }
    }

    mutating func renameProfile(_ id: UUID, to raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isProfileNameTaken(name, except: id),
              let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = name
    }

    /// Deleting the profile that's on goes back to Default first.
    mutating func deleteProfile(_ id: UUID) {
        if activeProfileID == id { switchProfile(to: nil) }
        profiles.removeAll { $0.id == id }
    }

    /// Finds a profile by name, case-insensitively ("Default" → nil with found = true).
    func profile(named name: String) -> (found: Bool, id: UUID?) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key == "default" { return (true, nil) }
        if let p = profiles.first(where: { $0.name.lowercased() == key }) { return (true, p.id) }
        return (false, nil)
    }

    mutating func addShortcutTile(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, shortcutTiles.count < ShortcutTile.limit,
              !shortcutTiles.contains(where: { $0.name == trimmed }) else { return }
        shortcutTiles.append(ShortcutTile(name: trimmed))
    }
}
