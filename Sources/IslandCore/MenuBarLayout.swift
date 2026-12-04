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
        let visibility = classify(items, geometry: geometry)
        return items.filter { visibility[$0.id] == .visible && $0.frame.minX >= geometry.notchRect.maxX }
            .map(\.frame.minX).min()
    }
}
