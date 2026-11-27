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
