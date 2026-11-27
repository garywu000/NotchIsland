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

    /// Returns nil when the screen has no notch (no auxiliary areas, or no gap between them).
    public init?(screenFrame: CGRect, leftAuxRect: CGRect?, rightAuxRect: CGRect?, safeAreaTop: CGFloat) {
        guard let left = leftAuxRect, let right = rightAuxRect, safeAreaTop > 0 else { return nil }
        let gap = right.minX - left.maxX
        guard gap > 0 else { return nil }
        self.screenFrame = screenFrame
        self.leftAuxRect = left
        self.rightAuxRect = right
        self.menuBarHeight = safeAreaTop
        self.notchRect = CGRect(x: left.maxX, y: screenFrame.maxY - safeAreaTop, width: gap, height: safeAreaTop)
    }

    /// True if a menu bar item frame (same coordinate space) is covered, even partly, by the notch.
    public func isHiddenByNotch(_ itemFrame: CGRect) -> Bool {
        itemFrame.maxX > notchRect.minX && itemFrame.minX < notchRect.maxX
    }
}
