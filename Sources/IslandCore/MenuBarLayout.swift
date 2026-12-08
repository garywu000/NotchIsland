import CoreGraphics

public struct MenuBarItemFrame: Sendable, Equatable {
    public var id: String
    public var owner: String
    public var frame: CGRect
    public var isOverflowButton: Bool

    public init(id: String, owner: String, frame: CGRect, isOverflowButton: Bool) {
        self.id = id
        self.owner = owner
        self.frame = frame
        self.isOverflowButton = isOverflowButton
    }
}

public enum MenuBarVisibility: Sendable, Equatable {
    case visible, hiddenBehindOverflow, hiddenByNotch
}

public enum MenuBarLayout {
    /// The macOS overflow control marks the start of the visible right-hand status items.
    /// Hidden items are stacked to its left. A partial AX scan can establish this boundary
    /// only when the actual system overflow control is present on the notched display.
    public static func overflowBoundary(_ items: [MenuBarItemFrame], geometry: NotchGeometry) -> CGFloat? {
        items.filter { item in
            item.isOverflowButton && item.owner == "MenuBarAgent" && !item.frame.isEmpty
                && geometry.rightAuxRect.contains(item.frame)
        }.map(\.frame.minX).min()
    }

    public static func classify(_ items: [MenuBarItemFrame], geometry: NotchGeometry) -> [String: MenuBarVisibility] {
        let overflowMinX = items.filter(\.isOverflowButton).map(\.frame.minX).min()
        var visibility: [String: MenuBarVisibility] = [:]
        for item in items {
            let frame = item.frame
            if item.isOverflowButton || frame.isEmpty {
                visibility[item.id] = .visible
            } else if geometry.isHiddenByNotch(frame) {
                visibility[item.id] = .hiddenByNotch
            } else if let overflowMinX, frame.minX < overflowMinX,
                      frame.minX >= geometry.notchRect.maxX {
                visibility[item.id] = .hiddenBehindOverflow
            } else {
                visibility[item.id] = .visible
            }
        }
        return visibility
    }

    public static func trayItems(_ items: [MenuBarItemFrame], divider: CGRect?, tucking: Bool,
                                 geometry: NotchGeometry, titles: [String: String],
                                 bundleIDs: [String: String?]) -> [TrayItem] {
        let visibility = classify(items, geometry: geometry)
        var groups: [TrayPlacement: [TrayItem]] = [:]
        for item in items.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            guard !item.isOverflowButton, item.frame != divider else { continue }
            let placement: TrayPlacement
            // Deliberate tucking takes precedence over macOS overflow.
            if tucking, let divider, item.frame.maxX <= divider.minX,
               item.frame.minX >= geometry.notchRect.maxX {
                placement = .tucked
            } else if visibility[item.id] == .hiddenBehindOverflow || visibility[item.id] == .hiddenByNotch {
                placement = .hiddenByMacOS
            } else {
                placement = .visible
            }
            groups[placement, default: []].append(TrayItem(
                id: item.id, owner: item.owner, bundleID: bundleIDs[item.id] ?? nil,
                title: titles[item.id] ?? "", frame: item.frame, placement: placement))
        }
        return [TrayPlacement.hiddenByMacOS, .tucked, .visible].flatMap { groups[$0] ?? [] }
    }

    /// Left edge of the left-most visible item right of the notch.
    /// The narrowest wing that can stand alone (an icon and a label like "12:34").
    public static let singleWingMinimum: CGFloat = 56

    /// The right boundary to use when the scan couldn't read every status item: the nearest item it did read,
    /// but never more than `uncertainRoom` of wing, so an icon it missed next to the notch stays clear. Icons only
    /// reach the notch on a full menu bar, so this keeps the island in the menu bar instead of hanging below it.
    public static func uncertainRightBoundary(readable items: [MenuBarItemFrame], geometry: NotchGeometry,
                                              uncertainRoom: CGFloat = singleWingMinimum, padding: CGFloat = 12) -> CGFloat {
        let cap = geometry.notchRect.maxX + padding + uncertainRoom
        return min(cap, rightOccupancy(items, geometry: geometry) ?? cap)
    }

    public static func rightOccupancy(_ items: [MenuBarItemFrame], geometry: NotchGeometry) -> CGFloat? {
        // Only this display's menu bar: a status item on another display says nothing about the room here.
        let band = geometry.rightAuxRect
        let local = items.filter { $0.frame.minX < band.maxX && $0.frame.maxY > band.minY && $0.frame.minY < band.maxY }
        let visibility = classify(local, geometry: geometry)
        return local.filter { visibility[$0.id] == .visible && $0.frame.minX >= geometry.notchRect.maxX }
            .map(\.frame.minX).min()
    }

    /// The narrowest pair of wings each activity still reads in. Now Playing and agents show only a glyph
    /// on each side; timers, meetings and other activities show a short label like "12:34" on the right.
    /// A trailing accessory (the privacy dot) needs a little more.
    public static func narrowestWing(for kind: LiveActivityKind?, hasAccessory: Bool) -> CGFloat {
        let base: CGFloat = switch kind {
        case .nowPlaying: 19
        case .agent: 26
        case .timer: 36
        default: 32
        }
        return hasAccessory ? base + 9 : base
    }

    /// Fit the countdown and privacy dots on separate wings. A lone wing needs room for both.
    public static func timerWithPrivacyStyle(leftRoom: CGFloat, rightRoom: CGFloat, dotCount: Int) -> CompactStyle {
        let dotWidth = CGFloat(dotCount) * 9 - 3
        let left = min(67.5, leftRoom)
        let right = min(67.5, rightRoom)
        if left >= 36 && right >= dotWidth + 8 { return .wings(leading: left, trailing: right) }
        let singleMinimum = singleWingMinimum + dotWidth + 4
        if left >= singleMinimum { return .wings(leading: left, trailing: 0) }
        if right >= singleMinimum { return .wings(leading: 0, trailing: right) }
        return .chin
    }

    /// The user's order of preference: content split across both sides of the notch; failing that, all of it on
    /// one side; below the menu bar (the chin) only when neither fits. `measured` is the roomiest layout the menu
    /// bar allows (possibly one wing), `narrow` the symmetric split that still fits, if any.
    public static func preferSplit(measured: CompactStyle, narrow: CompactStyle?) -> CompactStyle {
        if case let .wings(l, t) = measured, l > 0, t > 0 { return measured }
        return narrow ?? measured
    }

    /// Symmetric narrow wings for a crowded menu bar, tried before the island drops below the menu bar.
    /// The app menus on the left keep a 12 pt gap; status items on the right already carry about 8 pt of
    /// their own padding, so 2 pt is enough there. Nil when even these don't fit.
    public static func narrowWings(geometry g: NotchGeometry, leftMaxX: CGFloat, rightMinX: CGFloat?,
                                   minimum: CGFloat, maximum: CGFloat = 36) -> CompactStyle? {
        let leftRoom = g.notchRect.minX - leftMaxX - 12
        let rightRoom = rightMinX.map { $0 - g.notchRect.maxX - 2 } ?? maximum
        let width = min(maximum, leftRoom, rightRoom)
        return width >= minimum ? .wings(leading: width, trailing: width) : nil
    }
}
