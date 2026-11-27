import CoreGraphics
import Testing
@testable import IslandCore

func milestoneGeometry() throws -> NotchGeometry {
    try #require(NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
        rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
        safeAreaTop: 32
    ))
}

@Test func presentationSizeTable() throws {
    let g = try milestoneGeometry()
    let wings = CompactStyle.wings(leading: 67.5, trailing: 67.5)
    let cases: [(IslandPresentation, CompactStyle, CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (.idle, wings, 185, 32, 10, 0),
        (.anticipation(compactUnderneath: false), wings, 201, 39, 10, 8),
        (.compact, wings, 320, 32, 10, 8),
        (.anticipation(compactUnderneath: true), wings, 336, 39, 10, 8),
        (.compact, .chin, 185, 54, 16, 8),
        (.anticipation(compactUnderneath: true), .chin, 201, 61, 16, 8),
        (.expanded(.hover, .now), wings, 480, 170, 28, 8),
        (.expanded(.pinned, .shelf), .chin, 480, 170, 28, 8)
    ]
    for (presentation, style, width, height, bottom, ear) in cases {
        let spec = IslandLayout.spec(for: presentation, geometry: g, compactStyle: style)
        #expect(spec.frame == CGRect(x: 756 - width / 2, y: 982 - height, width: width, height: height))
        #expect(spec.bottomRadius == bottom)
        #expect(spec.earRadius == ear)
        let stretched = IslandLayout.spec(for: presentation, geometry: g, compactStyle: style, stretch: 24)
        #expect(stretched.frame == CGRect(x: spec.frame.minX, y: spec.frame.minY - 24, width: width, height: height + 24))
        #expect(stretched.bottomRadius == bottom)
        #expect(stretched.earRadius == ear)
    }
}

@Test func asymmetricWingsKeepNotchInPlace() throws {
    let g = try milestoneGeometry()
    let style = CompactStyle.wings(leading: 36, trailing: 0)
    let compact = IslandLayout.spec(for: .compact, geometry: g, compactStyle: style)
    #expect(compact.frame == CGRect(x: 627.5, y: 950, width: 221, height: 32))
    let anticipation = IslandLayout.spec(for: .anticipation(compactUnderneath: true), geometry: g, compactStyle: style)
    #expect(anticipation.frame == CGRect(x: 619.5, y: 943, width: 237, height: 39))
    let trailing = IslandLayout.spec(for: .compact, geometry: g, compactStyle: .wings(leading: 0, trailing: 67.5))
    #expect(trailing.frame == CGRect(x: 663.5, y: 950, width: 252.5, height: 32))
}

@Test func layoutCapsWidthOnNarrowOffsetScreen() throws {
    let g = try #require(NotchGeometry(
        screenFrame: CGRect(x: -400, y: 100, width: 400, height: 600),
        leftAuxRect: CGRect(x: -400, y: 668, width: 150, height: 32),
        rightAuxRect: CGRect(x: -150, y: 668, width: 150, height: 32),
        safeAreaTop: 32
    ))
    let expanded = IslandLayout.spec(for: .expanded(.pinned, .now), geometry: g, compactStyle: .chin)
    #expect(expanded.frame == CGRect(x: -400, y: 530, width: 400, height: 170))
    let oversized = CompactStyle.wings(leading: 200, trailing: 200)
    for p: IslandPresentation in [.compact, .anticipation(compactUnderneath: true)] {
        let frame = IslandLayout.spec(for: p, geometry: g, compactStyle: oversized).frame
        #expect(frame.width == 400)
        #expect(frame.maxY == 700)
    }
}

@Test func wingClearanceUsesEachNeighbourIndependently() throws {
    let g = try milestoneGeometry()
    #expect(g.compactStyle(leftMaxX: nil, rightMinX: nil, padding: 6) == .wings(leading: 67.5, trailing: 67.5))
    #expect(g.compactStyle(leftMaxX: 610, rightMinX: 893, padding: 6) == .wings(leading: 47.5, trailing: 38.5))
    #expect(g.compactStyle(leftMaxX: 621.5, rightMinX: 890, padding: 6) == .wings(leading: 36, trailing: 0))
    #expect(g.compactStyle(leftMaxX: 660, rightMinX: nil, padding: 6) == .wings(leading: 0, trailing: 67.5))
    #expect(g.compactStyle(leftMaxX: 660, rightMinX: 850, padding: 6) == .chin)
    #expect(g.compactStyle(leftMaxX: 620, rightMinX: 880, padding: 3, preferredWing: 40, minimumWing: 20)
            == .wings(leading: 40, trailing: 28.5))
}

// Contract amendment (visual QA r2): default padding is 12 = ear radius 8 + 4 pt, so the ears never touch an icon.
@Test func defaultPaddingKeepsEarsClearOfTheOverflowButton() {
    let g = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                          leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                          rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), safeAreaTop: 32)!
    // Real fixture: overflow button at 893 → 893 − 848.5 − 12 = 32.5 < 36 → no right wing.
    #expect(g.compactStyle(leftMaxX: nil, rightMinX: 893) == .wings(leading: 67.5, trailing: 0))
}
