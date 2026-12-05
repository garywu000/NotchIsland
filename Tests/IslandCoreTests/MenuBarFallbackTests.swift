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

/// The case seen on a real crowded menu bar: 40.5 pt left of the notch, 36 pt right of it. Every activity
/// used to drop below the menu bar here except Now Playing; now each gets narrow wings it fits in.
@Test func crowdedMenuBarUsesNarrowWingsBeforeTheChin() throws {
    let g = try #require(NotchGeometry(screenFrame: screen, leftAuxRect: left, rightAuxRect: right, safeAreaTop: 32))
    let leftMaxX = g.notchRect.minX - 40.5
    let rightMinX = g.notchRect.maxX + 36
    #expect(g.compactStyle(leftMaxX: leftMaxX, rightMinX: rightMinX) == .chin)   // the general rule alone
    let agent = MenuBarLayout.narrowestWing(for: .agent, hasAccessory: false)
    #expect(MenuBarLayout.narrowWings(geometry: g, leftMaxX: leftMaxX, rightMinX: rightMinX, minimum: agent)
            == .wings(leading: 28.5, trailing: 28.5))
    // A timer needs 36 pt for "12:34": not there, so it still goes below rather than covering anything.
    let timer = MenuBarLayout.narrowestWing(for: .timer, hasAccessory: false)
    #expect(MenuBarLayout.narrowWings(geometry: g, leftMaxX: leftMaxX, rightMinX: rightMinX, minimum: timer) == nil)
    // Both sides truly full: no wings at all.
    #expect(MenuBarLayout.narrowWings(geometry: g, leftMaxX: g.notchRect.minX - 4, rightMinX: g.notchRect.maxX + 4,
                                      minimum: MenuBarLayout.narrowestWing(for: .nowPlaying, hasAccessory: false)) == nil)
    // Never wider than the room on either side.
    if case let .wings(l, t)? = MenuBarLayout.narrowWings(geometry: g, leftMaxX: g.notchRect.minX - 300,
                                                         rightMinX: rightMinX, minimum: 19) {
        #expect(l == t && t <= 36 - 2)
    }
}

@Test func splitBeatsOneSideBeatsChin() {
    // Plenty of room on the left, a crowded right: still split, as long as the narrow split fits.
    #expect(MenuBarLayout.preferSplit(measured: .wings(leading: 67.5, trailing: 0), narrow: .wings(leading: 36, trailing: 36))
            == .wings(leading: 36, trailing: 36))
    // Roomy on both sides: keep the roomy wings.
    #expect(MenuBarLayout.preferSplit(measured: .wings(leading: 67.5, trailing: 50), narrow: .wings(leading: 36, trailing: 36))
            == .wings(leading: 67.5, trailing: 50))
    // No split fits: one side.
    #expect(MenuBarLayout.preferSplit(measured: .wings(leading: 0, trailing: 60), narrow: nil) == .wings(leading: 0, trailing: 60))
    // Nothing fits: below.
    #expect(MenuBarLayout.preferSplit(measured: .chin, narrow: nil) == .chin)
    #expect(MenuBarLayout.preferSplit(measured: .chin, narrow: .wings(leading: 26, trailing: 26)) == .wings(leading: 26, trailing: 26))
}
