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
