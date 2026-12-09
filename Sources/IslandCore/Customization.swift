import Foundation

/// 0.8.0: the order of the Standard layout's tabs. Now always comes first, since it's where the island opens.
public enum TabOrder {
    /// `tabs` sorted by `order` (raw values). Tabs the order doesn't name keep their default place after the named
    /// ones, so a tab added by a later version still shows up.
    public static func ordered(_ tabs: [ExpandedTab], by order: [String]) -> [ExpandedTab] {
        let rest = tabs.filter { $0 != .now }
        let sorted = rest.enumerated().sorted { a, b in
            let ia = order.firstIndex(of: a.element.rawValue) ?? Int.max
            let ib = order.firstIndex(of: b.element.rawValue) ?? Int.max
            return ia != ib ? ia < ib : a.offset < b.offset
        }.map(\.element)
        return tabs.filter { $0 == .now } + sorted
    }

    /// The order after dragging `tab` to `index` among the movable tabs (every tab but Now).
    public static func moving(_ tab: ExpandedTab, to index: Int, in tabs: [ExpandedTab], order: [String]) -> [String] {
        var list = ordered(tabs, by: order).filter { $0 != .now }
        guard tab != .now, let from = list.firstIndex(of: tab) else { return list.map(\.rawValue) }
        list.remove(at: from)
        list.insert(tab, at: min(max(0, index), list.count))
        return list.map(\.rawValue)
    }
}

/// 0.8.0: the colour for highlights and progress in the island (never the black island itself). Semantic colours
/// stay as they are: green camera and orange microphone dots, red low battery, the orange timer.
public enum IslandAccent: String, Codable, CaseIterable, Sendable, Identifiable {
    case white, blue, purple, pink, orange, yellow, green, teal
    /// Dynamic: they change with something else.
    case wallpaper, music, system
    /// Any colour, from the colour panel.
    case custom

    public var id: String { rawValue }
    public static let fixed: [Self] = [.white, .blue, .purple, .pink, .orange, .yellow, .green, .teal]
    public static let dynamic: [Self] = [.wallpaper, .music, .system, .custom]

    public var title: String {
        switch self {
        case .white: "White"
        case .blue: "Blue"
        case .purple: "Purple"
        case .pink: "Pink"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .teal: "Teal"
        case .wallpaper: "Match Wallpaper"
        case .music: "Match Music"
        case .system: "macOS Accent"
        case .custom: "Custom"
        }
    }

    /// One line under the swatches about what the choice does.
    public var detail: String? {
        switch self {
        case .white: "The original look."
        case .wallpaper: "Takes the main color of your desktop picture and changes when it does. White if the picture is mostly grey."
        case .music: "Takes the color of the current song’s album art, playing or paused. White when no song is loaded."
        case .system: "Follows the accent color in System Settings → Appearance."
        case .custom: "Any color you like. Very dark colors are brightened so they show on black."
        default: nil
        }
    }

    /// The dark-mode system colours, which read well on black. Nil for White (the original look) and the others.
    public var rgb: RGB? {
        switch self {
        case .white, .wallpaper, .music, .system, .custom: nil
        case .blue: RGB(r: 10 / 255, g: 132 / 255, b: 1)
        case .purple: RGB(r: 191 / 255, g: 90 / 255, b: 242 / 255)
        case .pink: RGB(r: 1, g: 55 / 255, b: 95 / 255)
        case .orange: RGB(r: 1, g: 159 / 255, b: 10 / 255)
        case .yellow: RGB(r: 1, g: 214 / 255, b: 10 / 255)
        case .green: RGB(r: 48 / 255, g: 209 / 255, b: 88 / 255)
        case .teal: RGB(r: 100 / 255, g: 210 / 255, b: 1)
        }
    }

    /// The colour to use. Nil means the original white look.
    public func resolved(_ sources: AccentSources) -> RGB? {
        switch self {
        case .wallpaper: sources.wallpaper?.vibrant
        case .music: sources.music?.vibrant
        case .system: sources.system?.visibleOnBlack
        case .custom: sources.custom?.visibleOnBlack
        default: rgb
        }
    }
}

/// What the dynamic accents follow.
public struct AccentSources: Sendable, Equatable {
    public var wallpaper: RGB?
    public var music: RGB?
    public var system: RGB?
    public var custom: RGB?
    public init(wallpaper: RGB? = nil, music: RGB? = nil, system: RGB? = nil, custom: RGB? = nil) {
        self.wallpaper = wallpaper; self.music = music; self.system = system; self.custom = custom
    }
}

extension RGB {
    /// Hue, saturation and brightness, each 0…1.
    public var hsb: (h: Double, s: Double, b: Double) {
        let maxV = max(r, g, b), minV = min(r, g, b), delta = maxV - minV
        var h = 0.0
        if delta > 0 {
            if maxV == r { h = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maxV == g { h = (b - r) / delta + 2 }
            else { h = (r - g) / delta + 4 }
            h /= 6
            if h < 0 { h += 1 }
            if h >= 1 { h = 0 }   // a tiny negative hue plus 1 can round up to exactly 1
        }
        return (h, maxV == 0 ? 0 : delta / maxV, maxV)
    }

    public init(h: Double, s: Double, b: Double) {
        guard h.isFinite, s.isFinite, b.isFinite else { self.init(r: 1, g: 1, b: 1); return }
        let s = min(max(s, 0), 1), b = min(max(b, 0), 1)
        let h6 = (h - h.rounded(.down)) * 6, i = Int(h6) % 6, f = h6 - h6.rounded(.down)
        let p = b * (1 - s), q = b * (1 - s * f), t = b * (1 - s * (1 - f))
        switch i {
        case 0: self.init(r: b, g: t, b: p)
        case 1: self.init(r: q, g: b, b: p)
        case 2: self.init(r: p, g: b, b: t)
        case 3: self.init(r: p, g: q, b: b)
        case 4: self.init(r: t, g: p, b: b)
        default: self.init(r: b, g: p, b: q)
        }
    }

    /// The colour as chosen, but never darker than brightness 0.6, so a bar or ring still shows on black.
    public var visibleOnBlack: RGB {
        let (h, s, v) = hsb
        return v >= 0.6 ? self : RGB(h: h, s: s, b: 0.6)
    }

    /// The same hue at Dynamic Island levels (saturation 0.50…0.85, brightness 0.85…1), or nil for a grey or
    /// near-black colour, which has no hue worth showing.
    public var vibrant: RGB? {
        let (h, s, v) = hsb
        guard s >= 0.12, v >= 0.08 else { return nil }
        return RGB(h: h, s: min(max(s, 0.5), 0.85), b: min(max(v, 0.85), 1))
    }
}

extension RGB {
    /// Each channel finite and within 0…1.
    public var isValid: Bool { [r, g, b].allSatisfy { $0.isFinite && (0...1).contains($0) } }

    /// Saved colours must be valid; anything else fails, so that key falls back to its default (Codex 0.8.0 r1 #9).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let rgb = RGB(r: try c.decode(Double.self, forKey: .r), g: try c.decode(Double.self, forKey: .g),
                      b: try c.decode(Double.self, forKey: .b))
        guard rgb.isValid else { throw DecodingError.dataCorruptedError(forKey: .r, in: c, debugDescription: "colour out of range") }
        self = rgb
    }
    private enum Keys: String, CodingKey { case r, g, b }
}

extension AppSettings {
    /// The Simple layout's widgets in the order Settings lists them: the two shown (top, then bottom), then the
    /// rest in the order they were last arranged.
    public var simpleWidgetOrder: [SimpleWidget] {
        let shown = [simpleTopWidget, simpleBottomWidget]
        let rest = SimpleWidget.allCases.filter { !shown.contains($0) }.enumerated().sorted { a, b in
            let ia = simpleWidgetRest.firstIndex(of: a.element.rawValue) ?? Int.max
            let ib = simpleWidgetRest.firstIndex(of: b.element.rawValue) ?? Int.max
            return ia != ib ? ia < ib : a.offset < b.offset
        }.map(\.element)
        return shown + rest
    }

    /// Saves a whole arrangement at once: the first two are shown, the rest keep their order (Codex 0.8.0 r1 #1).
    public mutating func setSimpleWidgetOrder(_ order: [SimpleWidget]) {
        var unique: [SimpleWidget] = []
        for widget in order + SimpleWidget.allCases where !unique.contains(widget) { unique.append(widget) }
        simpleTopWidget = unique[0]
        simpleBottomWidget = unique[1]
        simpleWidgetRest = unique.dropFirst(2).map(\.rawValue)
    }

    /// Drops `widget` into the top or bottom slot of the Simple layout. If it was already in the other slot, the
    /// two swap, so the same widget never shows twice.
    public mutating func placeSimpleWidget(_ widget: SimpleWidget, top: Bool) {
        defer { normalizeSimpleWidgets(keepTop: top) }
        if top {
            if simpleBottomWidget == widget { simpleBottomWidget = simpleTopWidget }
            simpleTopWidget = widget
        } else {
            if simpleTopWidget == widget { simpleTopWidget = simpleBottomWidget }
            simpleBottomWidget = widget
        }
    }
}

extension AppSettings {
    /// Older versions let both slots hold the same widget; the second one then becomes the next free widget
    /// (Codex 0.8.0 r1 #2).
    /// `keepTop`: which slot holds the widget that was just placed; the other one moves (Codex 0.8.0 r2 #6).
    mutating func normalizeSimpleWidgets(keepTop: Bool = true) {
        guard simpleTopWidget == simpleBottomWidget else { return }
        let free = SimpleWidget.allCases.first { $0 != simpleTopWidget } ?? simpleBottomWidget
        if keepTop { simpleBottomWidget = free } else { simpleTopWidget = free }
    }
}
