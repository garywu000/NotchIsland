import CoreGraphics

/// Where the hardware notch is on a screen, in AppKit screen coordinates (origin bottom-left).
///
/// Built from `NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea`: the notch is the gap
/// between them. Kept free of AppKit so it can be unit tested with recorded values.
public struct NotchGeometry: Equatable, Sendable {
    public let screenFrame: CGRect
    public let leftAuxRect: CGRect
    public let rightAuxRect: CGRect
    /// The hardware notch (camera housing) bounds.
    public let notchRect: CGRect
    /// Menu bar / notch height (`safeAreaInsets.top`).
    public let menuBarHeight: CGFloat

    public let isFloating: Bool
    /// A floating pill inside the menu bar (true) or just below it, when the bar's icons or menus would reach it.
    public let isInMenuBar: Bool

    /// A rounded pill centred on a display without a camera housing. In the menu bar (0.8.1) it sits 1 pt in from
    /// the bar's top and bottom edges, sized to the bar's real height (`menuBarInset`); when the bar is too crowded
    /// it floats 6 pt below the bar instead (the 0.8.0 place), so it never covers an icon. It opens downward.
    public init(floatingOn screen: CGRect, menuBarInset: CGFloat, inMenuBar: Bool = true) {
        screenFrame = screen
        isFloating = true
        isInMenuBar = inMenuBar
        menuBarHeight = inMenuBar ? max(18, menuBarInset - 2) : 28
        let width = min(96, screen.width)
        let top = inMenuBar ? screen.maxY - 1 : screen.maxY - menuBarInset - 6
        notchRect = CGRect(x: screen.midX - width / 2, y: top - menuBarHeight,
                           width: width, height: menuBarHeight)
        leftAuxRect = .zero
        rightAuxRect = .zero
    }

    public var tabs: [ExpandedTab] { isFloating ? [.now, .clipboard, .shelf] : ExpandedTab.visibleTabs }

    /// Returns nil when the screen has no notch (no auxiliary areas, or no gap between them).
    public init?(screenFrame: CGRect, leftAuxRect: CGRect?, rightAuxRect: CGRect?, safeAreaTop: CGFloat) {
        guard let left = leftAuxRect, let right = rightAuxRect, safeAreaTop > 0 else { return nil }
        let gap = right.minX - left.maxX
        guard gap > 0 else { return nil }
        isFloating = false
        isInMenuBar = false
        self.screenFrame = screenFrame
        self.leftAuxRect = left
        self.rightAuxRect = right
        self.menuBarHeight = safeAreaTop
        self.notchRect = CGRect(x: left.maxX, y: screenFrame.maxY - safeAreaTop, width: gap, height: safeAreaTop)
    }

    /// True if a menu bar item frame (AppKit screen coordinates) overlaps the notch with positive area.
    public func isHiddenByNotch(_ itemFrame: CGRect) -> Bool {
        let overlap = itemFrame.standardized.intersection(notchRect)
        return !overlap.isNull && overlap.width > 0 && overlap.height > 0
    }

    /// Converts an Accessibility frame (origin top-left of the primary screen, y down)
    /// to AppKit screen coordinates (origin bottom-left, y up).
    public static func appKitFrame(fromAX origin: CGPoint, size: CGSize, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: origin.x, y: primaryScreenHeight - origin.y - size.height, width: size.width, height: size.height)
    }
}
