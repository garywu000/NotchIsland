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

    /// Left edge of the left-most visible item right of the notch.
    public static func rightOccupancy(_ items: [MenuBarItemFrame], geometry: NotchGeometry) -> CGFloat? {
        let visibility = classify(items, geometry: geometry)
        return items.filter { visibility[$0.id] == .visible && $0.frame.minX >= geometry.notchRect.maxX }
            .map(\.frame.minX).min()
    }
}
