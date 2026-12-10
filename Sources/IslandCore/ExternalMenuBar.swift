import CoreGraphics

/// Room in the menu bar of a display without a notch, so the island's pill never covers menu bar icons or menus.
///
/// Accessibility reports menu bar positions only for the active menu bar (usually the MacBook's). The icons sit at
/// the same distance from the right edge on every display, but a notched MacBook squeezes the ones that don't fit
/// into a stack beside the notch, while a wide external display shows them all, further left. So the external
/// layout is rebuilt from the icons' widths and their usual spacing, right to left.
public enum ExternalMenuBar {
    /// The pill and its compact wings: 96 pt plus 50 pt each side.
    public static let compactHalfWidth: CGFloat = 98
    /// Space kept between the pill and the nearest icon or menu.
    public static let clearance: CGFloat = 10

    /// Estimated left edge of the status icons on `target`. `items` are Accessibility frames (AppKit coordinates)
    /// from any display; frames already on `target`'s menu bar are used as they are.
    public static func statusItemsMinX(_ items: [MenuBarItemFrame], target: CGRect, screens: [CGRect]) -> CGFloat? {
        let visible = items.filter { !$0.frame.isEmpty && !$0.frame.isNull && $0.frame.width < 400 }
        let direct = visible.filter { inBar($0.frame, of: target) }
        if let minX = direct.map(\.frame.minX).min() { return minX }
        // The menu bar Accessibility reported: the one holding the most icons.
        guard let activeScreen = screens.filter({ $0 != target }).max(by: { a, b in
            visible.filter { inBar($0.frame, of: a) }.count < visible.filter { inBar($0.frame, of: b) }.count
        }) else { return nil }
        let source = visible.filter { inBar($0.frame, of: activeScreen) }
        guard let rightmost = source.map(\.frame.maxX).max() else { return nil }
        let sorted = source.sorted { $0.frame.minX < $1.frame.minX }
        // The usual spacing between icons that aren't stacked on each other.
        var gaps: [CGFloat] = []
        for (a, b) in zip(sorted, sorted.dropFirst()) where b.frame.minX - a.frame.maxX > 0 {
            gaps.append(b.frame.minX - a.frame.maxX)
        }
        let gap = gaps.isEmpty ? 8 : min(16, max(4, gaps.reduce(0, +) / CGFloat(gaps.count)))
        let width = source.map(\.frame.width).reduce(0, +) + gap * CGFloat(source.count - 1)
        let rightMargin = max(0, activeScreen.maxX - rightmost)
        return target.maxX - rightMargin - width
    }

    /// The frontmost app's menus end at the same distance from the left edge on every display.
    public static func menusMaxX(_ maxX: CGFloat?, target: CGRect, screens: [CGRect]) -> CGFloat? {
        guard let maxX else { return nil }
        if maxX > target.minX && maxX <= target.maxX { return maxX }
        guard let source = screens.first(where: { maxX > $0.minX && maxX <= $0.maxX }) else { return nil }
        return target.minX + (maxX - source.minX)
    }

    /// True when the pill with its wings fits in the middle of the bar with room on both sides.
    /// Unknown sides (no Accessibility) count as free.
    public static func fitsInBar(statusMinX: CGFloat?, menusMaxX: CGFloat?, screen: CGRect) -> Bool {
        let half = compactHalfWidth + clearance
        let leftOK = menusMaxX.map { screen.midX - $0 >= half } ?? true
        let rightOK = statusMinX.map { $0 - screen.midX >= half } ?? true
        return leftOK && rightOK
    }

    private static func inBar(_ frame: CGRect, of screen: CGRect) -> Bool {
        frame.midX >= screen.minX && frame.midX <= screen.maxX && frame.midY >= screen.maxY - 44 && frame.midY <= screen.maxY
    }
}
