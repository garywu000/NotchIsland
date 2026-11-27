import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance Layout & Wing Clearance")
struct AcceptanceLayoutTests {
    private static let refGeometry = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
        rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
        safeAreaTop: 32
    )!

    private func expectApprox(
        _ actual: CGFloat,
        _ expected: CGFloat,
        tolerance: CGFloat = 0.001,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(abs(actual - expected) <= tolerance, sourceLocation: sourceLocation)
    }

    private func expectRectApprox(
        _ actual: CGRect,
        _ expected: CGRect,
        tolerance: CGFloat = 0.001,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        expectApprox(actual.origin.x, expected.origin.x, tolerance: tolerance, sourceLocation: sourceLocation)
        expectApprox(actual.origin.y, expected.origin.y, tolerance: tolerance, sourceLocation: sourceLocation)
        expectApprox(actual.size.width, expected.size.width, tolerance: tolerance, sourceLocation: sourceLocation)
        expectApprox(actual.size.height, expected.size.height, tolerance: tolerance, sourceLocation: sourceLocation)
    }

    // MARK: - Section 2: Layout size table & radii

    @Test func acceptanceExpandedTabCaseOrder() {
        #expect(ExpandedTab.allCases == [.now, .menuBar, .shelf])
    }

    @Test func acceptanceIdleSpecMatchesNotchAndIgnoresCompactStyle() {
        let g = Self.refGeometry
        let expectedFrame = CGRect(x: 663.5, y: 950, width: 185, height: 32)

        for style in [CompactStyle.wings(leading: 67.5, trailing: 67.5), .wings(leading: 40, trailing: 0), .chin] {
            let spec = IslandLayout.spec(for: .idle, geometry: g, compactStyle: style)
            expectRectApprox(spec.frame, expectedFrame)
            expectApprox(spec.frame.maxY, g.screenFrame.maxY)
            expectApprox(spec.frame.midX, g.notchRect.midX)
            expectApprox(spec.bottomRadius, 10)
            expectApprox(spec.earRadius, 0)
        }
    }

    @Test func acceptanceCompactSymmetricWingsSpec() {
        let g = Self.refGeometry
        let spec = IslandLayout.spec(
            for: .compact,
            geometry: g,
            compactStyle: .wings(leading: 67.5, trailing: 67.5)
        )
        expectRectApprox(spec.frame, CGRect(x: 596, y: 950, width: 320, height: 32))
        expectApprox(spec.frame.maxY, g.screenFrame.maxY)
        expectApprox(spec.frame.midX, g.notchRect.midX)
        expectApprox(spec.bottomRadius, 10)
        expectApprox(spec.earRadius, 8)
    }

    @Test func acceptanceCompactAsymmetricWingsKeepNotchAligned() {
        let g = Self.refGeometry

        // Single leading wing (trailing == 0)
        let leadingOnly = IslandLayout.spec(
            for: .compact,
            geometry: g,
            compactStyle: .wings(leading: 67.5, trailing: 0)
        )
        expectRectApprox(leadingOnly.frame, CGRect(x: 596, y: 950, width: 252.5, height: 32))
        expectApprox(leadingOnly.frame.minX, g.notchRect.minX - 67.5)
        expectApprox(leadingOnly.frame.maxX, g.notchRect.maxX)
        expectApprox(leadingOnly.bottomRadius, 10)
        expectApprox(leadingOnly.earRadius, 8)

        // Single trailing wing (leading == 0)
        let trailingOnly = IslandLayout.spec(
            for: .compact,
            geometry: g,
            compactStyle: .wings(leading: 0, trailing: 42)
        )
        expectRectApprox(trailingOnly.frame, CGRect(x: 663.5, y: 950, width: 227, height: 32))
        expectApprox(trailingOnly.frame.minX, g.notchRect.minX)
        expectApprox(trailingOnly.frame.maxX, g.notchRect.maxX + 42)
        expectApprox(trailingOnly.bottomRadius, 10)
        expectApprox(trailingOnly.earRadius, 8)

        // Unequal non-zero wings
        let asymmetric = IslandLayout.spec(
            for: .compact,
            geometry: g,
            compactStyle: .wings(leading: 60, trailing: 38.5)
        )
        expectRectApprox(asymmetric.frame, CGRect(x: 603.5, y: 950, width: 283.5, height: 32))
        expectApprox(asymmetric.frame.minX + 60, g.notchRect.minX)
        expectApprox(asymmetric.frame.maxX - 38.5, g.notchRect.maxX)
    }

    @Test func acceptanceCompactChinSpec() {
        let g = Self.refGeometry
        let spec = IslandLayout.spec(for: .compact, geometry: g, compactStyle: .chin)
        expectRectApprox(spec.frame, CGRect(x: 663.5, y: 928, width: 185, height: 54))
        expectApprox(spec.frame.maxY, g.screenFrame.maxY)
        expectApprox(spec.frame.midX, g.notchRect.midX)
        expectApprox(spec.bottomRadius, 16)
        expectApprox(spec.earRadius, 8)
    }

    @Test func acceptanceAnticipationOverIdleSpec() {
        let g = Self.refGeometry
        let spec = IslandLayout.spec(
            for: .anticipation(compactUnderneath: false),
            geometry: g,
            compactStyle: .chin // irrelevant when compactUnderneath is false
        )
        // Base is idle: 185 x 32 -> 201 x 39, centered on notch midX (756), top at 982
        expectRectApprox(spec.frame, CGRect(x: 655.5, y: 943, width: 201, height: 39))
        expectApprox(spec.frame.maxY, g.screenFrame.maxY)
        expectApprox(spec.frame.midX, g.notchRect.midX)
        expectApprox(spec.bottomRadius, 10)
        expectApprox(spec.earRadius, 8)
    }

    @Test func acceptanceAnticipationOverCompactWingsAndChinSpec() {
        let g = Self.refGeometry

        // Over symmetric wings (base 320 x 32, bottomRadius 10) -> 336 x 39
        let overWings = IslandLayout.spec(
            for: .anticipation(compactUnderneath: true),
            geometry: g,
            compactStyle: .wings(leading: 67.5, trailing: 67.5)
        )
        expectRectApprox(overWings.frame, CGRect(x: 588, y: 943, width: 336, height: 39))
        expectApprox(overWings.bottomRadius, 10)
        expectApprox(overWings.earRadius, 8)

        // Over asymmetric wings (base 252.5 x 32, bottomRadius 10) -> width 268.5, height 39
        let overAsymmetric = IslandLayout.spec(
            for: .anticipation(compactUnderneath: true),
            geometry: g,
            compactStyle: .wings(leading: 67.5, trailing: 0)
        )
        expectApprox(overAsymmetric.frame.width, 268.5)
        expectApprox(overAsymmetric.frame.height, 39)
        expectApprox(overAsymmetric.frame.maxY, g.screenFrame.maxY)
        expectApprox(overAsymmetric.bottomRadius, 10)
        expectApprox(overAsymmetric.earRadius, 8)

        // Over chin (base 185 x 54, bottomRadius 16) -> 201 x 61
        let overChin = IslandLayout.spec(
            for: .anticipation(compactUnderneath: true),
            geometry: g,
            compactStyle: .chin
        )
        expectRectApprox(overChin.frame, CGRect(x: 655.5, y: 921, width: 201, height: 61))
        expectApprox(overChin.frame.maxY, g.screenFrame.maxY)
        expectApprox(overChin.frame.midX, g.notchRect.midX)
        expectApprox(overChin.bottomRadius, 16)
        expectApprox(overChin.earRadius, 8)
    }

    @Test func acceptanceExpandedSpecAllModesAndTabs() {
        let g = Self.refGeometry
        let expectedFrame = CGRect(x: 516, y: 812, width: 480, height: 170)

        for mode in [OpenMode.hover, .pinned] {
            for tab in ExpandedTab.allCases {
                let spec = IslandLayout.spec(
                    for: .expanded(mode, tab),
                    geometry: g,
                    compactStyle: .wings(leading: 67.5, trailing: 67.5)
                )
                expectRectApprox(spec.frame, expectedFrame)
                expectApprox(spec.frame.maxY, g.screenFrame.maxY)
                expectApprox(spec.frame.midX, g.notchRect.midX)
                expectApprox(spec.bottomRadius, 28)
                expectApprox(spec.earRadius, 8)
            }
        }
    }

    @Test func acceptanceStretchAddsHeightOnlyKeepingTopEdgePinned() {
        let g = Self.refGeometry
        let style = CompactStyle.wings(leading: 50, trailing: 40)
        let presentations: [IslandPresentation] = [
            .idle,
            .compact,
            .anticipation(compactUnderneath: false),
            .anticipation(compactUnderneath: true),
            .expanded(.pinned, .now),
        ]

        for p in presentations {
            let base = IslandLayout.spec(for: p, geometry: g, compactStyle: style, stretch: 0)
            let stretched = IslandLayout.spec(for: p, geometry: g, compactStyle: style, stretch: 15.5)

            expectApprox(stretched.frame.minX, base.frame.minX)
            expectApprox(stretched.frame.width, base.frame.width)
            expectApprox(stretched.frame.height, base.frame.height + 15.5)
            expectApprox(stretched.frame.maxY, g.screenFrame.maxY)
            expectApprox(stretched.frame.minY, base.frame.minY - 15.5)
            expectApprox(stretched.bottomRadius, base.bottomRadius)
            expectApprox(stretched.earRadius, base.earRadius)
        }
    }

    @Test func acceptanceSpecNeverExceedsScreenWidth() throws {
        // Narrow 400 pt screen: narrower than expanded width (480) and wide wings
        let narrow = try #require(NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 400, height: 600),
            leftAuxRect: CGRect(x: 0, y: 568, width: 120, height: 32),
            rightAuxRect: CGRect(x: 280, y: 568, width: 120, height: 32),
            safeAreaTop: 32
        ))

        let expanded = IslandLayout.spec(for: .expanded(.pinned, .now), geometry: narrow, compactStyle: .chin)
        #expect(expanded.frame.width <= narrow.screenFrame.width + 0.001)
        expectApprox(expanded.frame.maxY, narrow.screenFrame.maxY)

        let hugeWings = IslandLayout.spec(
            for: .compact,
            geometry: narrow,
            compactStyle: .wings(leading: 300, trailing: 300)
        )
        #expect(hugeWings.frame.width <= narrow.screenFrame.width + 0.001)
        expectApprox(hugeWings.frame.maxY, narrow.screenFrame.maxY)
    }

    @Test func acceptanceSpecRespectsNonZeroScreenOrigin() throws {
        let shifted = try #require(NotchGeometry(
            screenFrame: CGRect(x: 1000, y: 200, width: 1512, height: 982),
            leftAuxRect: CGRect(x: 1000, y: 1150, width: 663.5, height: 32),
            rightAuxRect: CGRect(x: 1848.5, y: 1150, width: 663.5, height: 32),
            safeAreaTop: 32
        ))

        let expanded = IslandLayout.spec(for: .expanded(.hover, .shelf), geometry: shifted, compactStyle: .chin)
        expectRectApprox(expanded.frame, CGRect(x: 1516, y: 1012, width: 480, height: 170))
        expectApprox(expanded.frame.maxY, shifted.screenFrame.maxY)
        expectApprox(expanded.frame.midX, shifted.notchRect.midX)
    }

    // MARK: - Section 3: Wing clearance

    @Test func acceptanceCompactStyleNilNeighboursUsePreferredWing() {
        let style = Self.refGeometry.compactStyle(leftMaxX: nil, rightMinX: nil)
        #expect(style == .wings(leading: 67.5, trailing: 67.5))
    }

    @Test func acceptanceCompactStyleCapsAtPreferredWingWhenSpacious() {
        // Left room = 663.5 - 400 - 6 = 257.5; right room = 1100 - 848.5 - 6 = 245.5
        let style = Self.refGeometry.compactStyle(leftMaxX: 400, rightMinX: 1100)
        #expect(style == .wings(leading: 67.5, trailing: 67.5))

        // Exact preferredWing boundary
        let exact = Self.refGeometry.compactStyle(
            leftMaxX: 663.5 - 6 - 67.5,
            rightMinX: 848.5 + 6 + 67.5
        )
        #expect(exact == .wings(leading: 67.5, trailing: 67.5))
    }

    @Test func acceptanceCompactStylePartialRoomsAndRealFixtureClearance() {
        // Real fixture: overflow button at 893 -> right room = 893 - 848.5 - 6 = 38.5
        let realStyle = Self.refGeometry.compactStyle(leftMaxX: 500, rightMinX: 893)
        guard case .wings(let leading, let trailing) = realStyle else {
            Issue.record("Expected .wings, got \(realStyle)")
            return
        }
        expectApprox(leading, 67.5)
        expectApprox(trailing, 38.5)
    }

    @Test func acceptanceCompactStyleMinimumWingExactAndBelowBoundaries() {
        let g = Self.refGeometry

        // Exact minimumWing (36) on both sides -> still .wings
        let exactMin = g.compactStyle(
            leftMaxX: g.notchRect.minX - 6 - 36,
            rightMinX: g.notchRect.maxX + 6 + 36
        )
        guard case .wings(let lMin, let tMin) = exactMin else {
            Issue.record("Expected .wings at exact minimumWing, got \(exactMin)")
            return
        }
        expectApprox(lMin, 36)
        expectApprox(tMin, 36)

        // Only right below minimumWing -> single leading wing
        let leadingOnly = g.compactStyle(
            leftMaxX: nil,
            rightMinX: g.notchRect.maxX + 6 + 35.9
        )
        guard case .wings(let l1, let t1) = leadingOnly else {
            Issue.record("Expected single leading wing, got \(leadingOnly)")
            return
        }
        expectApprox(l1, 67.5)
        expectApprox(t1, 0)

        // Only left below minimumWing -> single trailing wing
        let trailingOnly = g.compactStyle(
            leftMaxX: g.notchRect.minX - 6 - 35.9,
            rightMinX: nil
        )
        guard case .wings(let l2, let t2) = trailingOnly else {
            Issue.record("Expected single trailing wing, got \(trailingOnly)")
            return
        }
        expectApprox(l2, 0)
        expectApprox(t2, 67.5)

        // Both below minimumWing -> .chin
        let chin = g.compactStyle(
            leftMaxX: g.notchRect.minX - 6 - 35.9,
            rightMinX: g.notchRect.maxX + 6 + 35.9
        )
        #expect(chin == .chin)
    }

    @Test func acceptanceCompactStyleNegativeRoomNeverProducesNegativeWing() {
        let g = Self.refGeometry

        // Neighbours overlapping the notch -> negative room -> .chin
        #expect(g.compactStyle(leftMaxX: 700, rightMinX: 800) == .chin)

        // One side negative, other spacious -> 0 on crowded side, preferred on free side
        let oneSideCrowded = g.compactStyle(leftMaxX: 700, rightMinX: 1000)
        #expect(oneSideCrowded == .wings(leading: 0, trailing: 67.5))
    }

    @Test func acceptanceCompactStyleRespectsCustomParameters() {
        let g = Self.refGeometry
        // Left room = 663.5 - 600 - 10 = 53.5; right room = 900 - 848.5 - 10 = 41.5
        let style = g.compactStyle(
            leftMaxX: 600,
            rightMinX: 900,
            padding: 10,
            preferredWing: 50,
            minimumWing: 45
        )
        // Left 53.5 -> capped at 50; Right 41.5 -> < 45 -> 0
        guard case .wings(let l, let t) = style else {
            Issue.record("Expected .wings, got \(style)")
            return
        }
        expectApprox(l, 50)
        expectApprox(t, 0)
    }

    @Test func acceptanceLayoutConcurrentSendableDeterminism() async {
        let g = Self.refGeometry
        let expected = IslandLayout.spec(
            for: .compact,
            geometry: g,
            compactStyle: g.compactStyle(leftMaxX: 500, rightMinX: 893),
            stretch: 10
        )

        let results = await withTaskGroup(of: IslandShapeSpec.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    let style = g.compactStyle(leftMaxX: 500, rightMinX: 893)
                    return IslandLayout.spec(for: .compact, geometry: g, compactStyle: style, stretch: 10)
                }
            }
            var collected: [IslandShapeSpec] = []
            for await spec in group {
                collected.append(spec)
            }
            return collected
        }

        #expect(results.count == 16)
        for spec in results {
            #expect(spec == expected)
        }
    }
}
