import CoreGraphics
import Testing
@testable import IslandCore

/// Values recorded on a 14" MacBook Pro (Mac17,2), default "Looks like 1512 × 982", macOS 27.0.1.
private let screen14 = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let left14 = CGRect(x: 0, y: 950, width: 663.5, height: 32)
private let right14 = CGRect(x: 848.5, y: 950, width: 663.5, height: 32)

@Test func notchRectOn14InchMacBookPro() throws {
    let g = try #require(NotchGeometry(screenFrame: screen14, leftAuxRect: left14, rightAuxRect: right14, safeAreaTop: 32))
    #expect(g.notchRect == CGRect(x: 663.5, y: 950, width: 185, height: 32))
    #expect(g.notchRect.midX == screen14.midX)
}

@Test func nonNotchedScreenHasNoGeometry() {
    #expect(NotchGeometry(screenFrame: screen14, leftAuxRect: nil, rightAuxRect: nil, safeAreaTop: 0) == nil)
    let touching = CGRect(x: 663.5, y: 950, width: 848.5, height: 32)
    #expect(NotchGeometry(screenFrame: screen14, leftAuxRect: left14, rightAuxRect: touching, safeAreaTop: 32) == nil)
}

@Test func itemsUnderTheNotchAreDetected() throws {
    let g = try #require(NotchGeometry(screenFrame: screen14, leftAuxRect: left14, rightAuxRect: right14, safeAreaTop: 32))
    #expect(g.isHiddenByNotch(CGRect(x: 700, y: 950, width: 24, height: 32)))   // fully under
    #expect(g.isHiddenByNotch(CGRect(x: 840, y: 950, width: 24, height: 32)))   // straddles right edge
    #expect(!g.isHiddenByNotch(CGRect(x: 848.5, y: 950, width: 24, height: 32))) // first visible slot
    #expect(!g.isHiddenByNotch(CGRect(x: 600, y: 950, width: 24, height: 32)))   // left side
}

@Test func hiddenDetectionNeedsAreaAndVerticalOverlap() throws {
    let g = try #require(NotchGeometry(screenFrame: screen14, leftAuxRect: left14, rightAuxRect: right14, safeAreaTop: 32))
    #expect(!g.isHiddenByNotch(CGRect(x: 700, y: 950, width: 0, height: 32)))   // zero width
    #expect(!g.isHiddenByNotch(CGRect(x: 700, y: 500, width: 24, height: 32)))  // same x, not in the menu bar
    #expect(!g.isHiddenByNotch(CGRect(x: 700, y: 1100, width: 24, height: 32))) // another display above
}

@Test func accessibilityFramesConvertToAppKit() {
    // AX: menu bar item at the very top, 24 x 32, on a 982 pt tall primary screen.
    let f = NotchGeometry.appKitFrame(fromAX: CGPoint(x: 700, y: 0), size: CGSize(width: 24, height: 32), primaryScreenHeight: 982)
    #expect(f == CGRect(x: 700, y: 950, width: 24, height: 32))
}

@Test func floatingPillSitsInsideTheExternalMenuBar() {
    let screen = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
    let g = NotchGeometry(floatingOn: screen, menuBarInset: 24)
    #expect(g.notchRect == CGRect(x: -960 - 48, y: screen.maxY - 23, width: 96, height: 22))
    #expect(g.menuBarHeight == 22)
    let compact = IslandLayout.spec(for: .compact, geometry: g, compactStyle: .wings(leading: 50, trailing: 50))
    #expect(compact.frame.minY >= screen.maxY - 24 && compact.frame.maxY == screen.maxY - 1)   // within the bar
    #expect(compact.bottomRadius == compact.frame.height / 2)                                     // still a pill
    #expect(NotchGeometry(floatingOn: screen, menuBarInset: 0).menuBarHeight == 18)
}

@Test func floatingIslandHangsFromItsMenuBarSlotAcrossPresentations() {
    let screen = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
    let geometry = NotchGeometry(floatingOn: screen, menuBarInset: 24)
    for state: IslandPresentation in [.idle, .compact, .anticipation(compactUnderneath: true), .expanded(.pinned, .now),
                                       .dropTarget, .transient(.brightness)] {
        let shape = IslandLayout.spec(for: state, geometry: geometry, compactStyle: .wings(leading: 50, trailing: 50))
        #expect(shape.frame.maxY == screen.maxY - 1)
        #expect(shape.frame.midX == screen.midX)
        #expect(shape.earRadius == 0)
        #expect(shape.bottomRadius > 0)
        #expect(screen.contains(shape.frame))
    }
    #expect(geometry.tabs == [.now, .clipboard, .shelf, .menuBar])   // 0.8.1: the pill has the Menu Bar tab
}
