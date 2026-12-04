import CoreGraphics
import Testing
@testable import IslandCore

/// The island hangs below the menu bar (the chin, over window tabs) only when both sides are full (user request).
private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let left = CGRect(x: 0, y: 950, width: 661, height: 32)
private let right = CGRect(x: 851, y: 950, width: 661, height: 32)

private func item(_ x: CGFloat, _ w: CGFloat = 24) -> MenuBarItemFrame {
    MenuBarItemFrame(id: "i\(x)", owner: "App", frame: CGRect(x: x, y: 954, width: w, height: 24), isOverflowButton: false)
}

@Test func unmeasuredMenuBarGetsModestWingsNotTheChin() throws {
    let g = try #require(NotchGeometry(screenFrame: screen, leftAuxRect: left, rightAuxRect: right, safeAreaTop: 32))
    let boundary = MenuBarLayout.uncertainRightBoundary(readable: [], geometry: g)
    #expect(boundary == g.notchRect.maxX + 12 + 56)
    #expect(g.compactStyle(leftMaxX: nil, rightMinX: boundary) == .wings(leading: 67.5, trailing: 56))
    #expect(g.compactStyle(leftMaxX: g.notchRect.minX, rightMinX: boundary) == .wings(leading: 0, trailing: 56))
}

@Test func partlyReadMenuBarUsesTheNearestReadIcon() throws {
    let g = try #require(NotchGeometry(screenFrame: screen, leftAuxRect: left, rightAuxRect: right, safeAreaTop: 32))
    let near = item(g.notchRect.maxX + 40)
    #expect(MenuBarLayout.uncertainRightBoundary(readable: [near, item(1300)], geometry: g) == near.frame.minX)
    // A far icon doesn't widen the wing past the cap.
    #expect(MenuBarLayout.uncertainRightBoundary(readable: [item(1300)], geometry: g) == g.notchRect.maxX + 68)
}

@Test func chinOnlyWhenBothSidesAreFull() throws {
    let g = try #require(NotchGeometry(screenFrame: screen, leftAuxRect: left, rightAuxRect: right, safeAreaTop: 32))
    #expect(g.compactStyle(leftMaxX: g.notchRect.minX - 4, rightMinX: g.notchRect.maxX + 4) == .chin)
    #expect(g.compactStyle(leftMaxX: g.notchRect.minX - 4, rightMinX: g.notchRect.maxX + 60) != .chin)
}
