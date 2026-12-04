import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance Drop Actions: DropGridLayout & IslandLayout")
struct DropGridLayoutAcceptanceTests {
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

    // MARK: - Constants, Rows & Height

    @Test func dropGridLayoutConstantsMatchContract() {
        expectApprox(DropGridLayout.width, 480)
        expectApprox(DropGridLayout.tile.width, 84)
        expectApprox(DropGridLayout.tile.height, 72)
        expectApprox(DropGridLayout.spacing, 8)
        #expect(DropGridLayout.columns == 5)
        expectApprox(DropGridLayout.topBand, 32)
        expectApprox(DropGridLayout.padding, 14)
    }

    @Test func dropGridLayoutRowsAndHeightAcrossBoundaries() {
        // 1 row: 32 + 14 + 1*72 + 0*8 + 14 + 18 = 150
        for count in 1...5 {
            let layout = DropGridLayout(count: count)
            #expect(layout.rows == 1)
            expectApprox(layout.height, 150)
        }

        // 2 rows: 32 + 14 + 2*72 + 1*8 + 14 + 18 = 230
        for count in 6...10 {
            let layout = DropGridLayout(count: count)
            #expect(layout.rows == 2)
            expectApprox(layout.height, 230)
        }

        // Excess above 10 tiles is capped at 2 rows
        for count in [11, 15, 100] {
            let layout = DropGridLayout(count: count)
            #expect(layout.rows == 2)
            expectApprox(layout.height, 230)
        }
    }

    // MARK: - Tile Frames & Row Centring

    @Test func dropGridLayoutSingleRowCentringAndExactFrames() {
        let expectedRowY: CGFloat = 46
        let stepX: CGFloat = 92

        // Expected start X for 1...5 tiles centred in 480 pt
        let expectedStartX: [Int: CGFloat] = [
            1: 198,
            2: 152,
            3: 106,
            4: 60,
            5: 14,
        ]

        for count in 1...5 {
            let layout = DropGridLayout(count: count)
            let startX = expectedStartX[count]!
            for index in 0..<count {
                let expected = CGRect(
                    x: startX + CGFloat(index) * stepX,
                    y: expectedRowY,
                    width: 84,
                    height: 72
                )
                expectRectApprox(layout.frame(ofTile: index), expected)
            }

            let first = layout.frame(ofTile: 0)
            let last = layout.frame(ofTile: count - 1)
            let leftMargin = first.minX
            let rightMargin = DropGridLayout.width - last.maxX
            expectApprox(leftMargin, rightMargin)
            expectApprox((first.minX + last.maxX) / 2, DropGridLayout.width / 2)
        }
    }

    @Test func dropGridLayoutTwoRowCentringSpacingAndNonOverlap() {
        let row0Y: CGFloat = 46
        let row1Y: CGFloat = 126
        let stepX: CGFloat = 92

        for count in 6...10 {
            let layout = DropGridLayout(count: count)
            var frames: [CGRect] = []

            // Row 0 has 5 tiles starting at x = 14
            for col in 0..<5 {
                let frame = layout.frame(ofTile: col)
                let expected = CGRect(x: 14 + CGFloat(col) * stepX, y: row0Y, width: 84, height: 72)
                expectRectApprox(frame, expected)
                frames.append(frame)
            }

            // Row 1 has (count - 5) tiles centred horizontally
            let row1Count = count - 5
            let row1Width = CGFloat(row1Count) * 84 + CGFloat(row1Count - 1) * 8
            let row1StartX = (DropGridLayout.width - row1Width) / 2
            for col in 0..<row1Count {
                let frame = layout.frame(ofTile: 5 + col)
                let expected = CGRect(x: row1StartX + CGFloat(col) * stepX, y: row1Y, width: 84, height: 72)
                expectRectApprox(frame, expected)
                frames.append(frame)
            }

            // No two tiles overlap and all tiles stay within island bounds above caption band
            for i in 0..<frames.count {
                #expect(frames[i].minX >= 14 - 0.001)
                #expect(frames[i].maxX <= DropGridLayout.width - 14 + 0.001)
                #expect(frames[i].minY >= DropGridLayout.topBand + DropGridLayout.padding - 0.001)
                #expect(frames[i].maxY <= layout.height - DropGridLayout.padding - 18 + 0.001)
                for j in (i + 1)..<frames.count {
                    #expect(!frames[i].intersects(frames[j]))
                }
            }
        }
    }

    // MARK: - Hit Testing & Edge / Invalid Cases

    @Test func dropGridLayoutHitTestMatchesTileInteriorsAndReturnsNilInGapsAndMargins() {
        let layout = DropGridLayout(count: 7)

        // Every visible tile hits at its centre and inset corners
        for i in 0..<7 {
            let f = layout.frame(ofTile: i)
            #expect(layout.hitTest(CGPoint(x: f.midX, y: f.midY)) == i)
            #expect(layout.hitTest(CGPoint(x: f.minX + 0.5, y: f.minY + 0.5)) == i)
            #expect(layout.hitTest(CGPoint(x: f.maxX - 0.5, y: f.minY + 0.5)) == i)
            #expect(layout.hitTest(CGPoint(x: f.minX + 0.5, y: f.maxY - 0.5)) == i)
            #expect(layout.hitTest(CGPoint(x: f.maxX - 0.5, y: f.maxY - 0.5)) == i)
        }

        // Horizontal gap between tile 0 and tile 1
        let t0 = layout.frame(ofTile: 0)
        let t1 = layout.frame(ofTile: 1)
        #expect(layout.hitTest(CGPoint(x: (t0.maxX + t1.minX) / 2, y: t0.midY)) == nil)

        // Horizontal gap between tile 5 and tile 6 in second row
        let t5 = layout.frame(ofTile: 5)
        let t6 = layout.frame(ofTile: 6)
        #expect(layout.hitTest(CGPoint(x: (t5.maxX + t6.minX) / 2, y: t5.midY)) == nil)

        // Vertical gap between row 0 and row 1
        #expect(layout.hitTest(CGPoint(x: t5.midX, y: (t0.maxY + t5.minY) / 2)) == nil)

        // Empty sides of the centred 2-tile second row
        #expect(layout.hitTest(CGPoint(x: t0.midX, y: t5.midY)) == nil)
        #expect(layout.hitTest(CGPoint(x: layout.frame(ofTile: 4).midX, y: t5.midY)) == nil)

        // Top band, top padding, caption area, side margins, and out-of-bounds points
        let missPoints: [CGPoint] = [
            CGPoint(x: 240, y: 16),
            CGPoint(x: 240, y: 39),
            CGPoint(x: 240, y: layout.height - 9),
            CGPoint(x: 5, y: 82),
            CGPoint(x: 475, y: 82),
            CGPoint(x: -10, y: 82),
            CGPoint(x: 500, y: 82),
            CGPoint(x: 240, y: -5),
            CGPoint(x: 240, y: layout.height + 20),
            CGPoint(x: CGFloat.nan, y: 82),
            CGPoint(x: 240, y: CGFloat.nan),
        ]
        for pt in missPoints {
            #expect(layout.hitTest(pt) == nil)
        }
    }

    @Test func dropGridLayoutZeroNegativeAndExcessCountBoundaries() {
        // Zero and negative counts must never hit-test any tile
        for count in [0, -1, -10] {
            let layout = DropGridLayout(count: count)
            #expect(layout.rows >= 0)
            #expect(layout.rows <= 1)
            #expect(layout.hitTest(CGPoint(x: 240, y: 82)) == nil)
            #expect(layout.hitTest(CGPoint(x: 56, y: 82)) == nil)
            #expect(layout.hitTest(CGPoint(x: 240, y: 162)) == nil)
        }

        // Excess count (> 10) caps visible tiles at 10; hitTest never returns >= 10
        let excess = DropGridLayout(count: 14)
        #expect(excess.rows == 2)
        expectApprox(excess.height, 230)
        for i in 0..<10 {
            let f = excess.frame(ofTile: i)
            #expect(excess.hitTest(CGPoint(x: f.midX, y: f.midY)) == i)
        }
        // Probe below row 1 and across the whole width to confirm no row 3 exists
        for x in stride(from: CGFloat(10), through: CGFloat(470), by: 20) {
            for y in stride(from: CGFloat(200), through: CGFloat(320), by: 15) {
                if let hit = excess.hitTest(CGPoint(x: x, y: y)) {
                    #expect(hit < 10)
                }
            }
        }
    }

    // MARK: - IslandLayout.spec(for: .dropTarget, ..., dropTileCount:)

    @Test func islandLayoutDropTargetKeepsClassicBloomForCountOneAndDefault() {
        let g = Self.refGeometry
        let expectedClassic = CGRect(x: 663.5, y: 862, width: 185, height: 120)

        let defaultSpec = IslandLayout.spec(for: .dropTarget, geometry: g, compactStyle: .chin)
        expectRectApprox(defaultSpec.frame, expectedClassic)
        expectApprox(defaultSpec.frame.maxY, g.notchRect.maxY)

        let explicitOne = IslandLayout.spec(for: .dropTarget, geometry: g, compactStyle: .chin, dropTileCount: 1)
        expectRectApprox(explicitOne.frame, expectedClassic)
        #expect(explicitOne == defaultSpec)

        let zeroCount = IslandLayout.spec(for: .dropTarget, geometry: g, compactStyle: .chin, dropTileCount: 0)
        expectRectApprox(zeroCount.frame, expectedClassic)
    }

    @Test func islandLayoutDropTargetUsesDropGridDimensionsWhenCountExceedsOne() {
        let g = Self.refGeometry

        // 1-row grid (2...5 tiles): 480 x 150 centred on notch midX (756), top at 982
        for count in 2...5 {
            let spec = IslandLayout.spec(for: .dropTarget, geometry: g, compactStyle: .chin, dropTileCount: count)
            let grid = DropGridLayout(count: count)
            expectRectApprox(
                spec.frame,
                CGRect(x: 756 - 240, y: 982 - grid.height, width: DropGridLayout.width, height: grid.height)
            )
            expectApprox(spec.frame.maxY, g.notchRect.maxY)
            expectApprox(spec.frame.midX, g.notchRect.midX)
        }

        // 2-row grid (6...10 and excess 12): 480 x 230
        for count in [6, 8, 10, 12] {
            let spec = IslandLayout.spec(for: .dropTarget, geometry: g, compactStyle: .chin, dropTileCount: count)
            let grid = DropGridLayout(count: count)
            expectRectApprox(
                spec.frame,
                CGRect(x: 756 - 240, y: 982 - grid.height, width: DropGridLayout.width, height: grid.height)
            )
            expectApprox(spec.frame.maxY, g.notchRect.maxY)
            expectApprox(spec.frame.midX, g.notchRect.midX)
        }
    }

    @Test func islandLayoutDropTargetStretchNarrowScreenOffsetOriginAndFloating() throws {
        let g = Self.refGeometry

        // Stretch adds height only while keeping top pinned
        let base = IslandLayout.spec(for: .dropTarget, geometry: g, compactStyle: .chin, dropTileCount: 4)
        let stretched = IslandLayout.spec(
            for: .dropTarget,
            geometry: g,
            compactStyle: .chin,
            stretch: 12,
            dropTileCount: 4
        )
        expectApprox(stretched.frame.width, base.frame.width)
        expectApprox(stretched.frame.height, base.frame.height + 12)
        expectApprox(stretched.frame.maxY, g.notchRect.maxY)
        expectApprox(stretched.frame.minX, base.frame.minX)

        // Narrow screen clamps width to screen width
        let narrow = try #require(NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 400, height: 600),
            leftAuxRect: CGRect(x: 0, y: 568, width: 120, height: 32),
            rightAuxRect: CGRect(x: 280, y: 568, width: 120, height: 32),
            safeAreaTop: 32
        ))
        let narrowDrop = IslandLayout.spec(for: .dropTarget, geometry: narrow, compactStyle: .chin, dropTileCount: 6)
        #expect(narrowDrop.frame.width <= narrow.screenFrame.width + 0.001)
        expectApprox(narrowDrop.frame.minX, narrow.screenFrame.minX)
        expectApprox(narrowDrop.frame.maxY, narrow.notchRect.maxY)

        // Non-zero screen origin stays centred on shifted notch
        let shifted = try #require(NotchGeometry(
            screenFrame: CGRect(x: 1000, y: 200, width: 1512, height: 982),
            leftAuxRect: CGRect(x: 1000, y: 1150, width: 663.5, height: 32),
            rightAuxRect: CGRect(x: 1848.5, y: 1150, width: 663.5, height: 32),
            safeAreaTop: 32
        ))
        let shiftedDrop = IslandLayout.spec(for: .dropTarget, geometry: shifted, compactStyle: .chin, dropTileCount: 6)
        expectRectApprox(shiftedDrop.frame, CGRect(x: 1516, y: 952, width: 480, height: 230))

        // Floating display: count 1 stays 180 wide; count > 1 expands to grid width (480)
        let floating = NotchGeometry(floatingOn: CGRect(x: 0, y: 0, width: 1440, height: 900), menuBarInset: 25)
        let floatingSingle = IslandLayout.spec(for: .dropTarget, geometry: floating, compactStyle: .chin, dropTileCount: 1)
        expectApprox(floatingSingle.frame.width, 180)
        expectApprox(floatingSingle.earRadius, 0)

        let floatingGrid = IslandLayout.spec(for: .dropTarget, geometry: floating, compactStyle: .chin, dropTileCount: 4)
        expectApprox(floatingGrid.frame.width, DropGridLayout.width)
        expectApprox(floatingGrid.frame.height, DropGridLayout(count: 4).height)
        expectApprox(floatingGrid.frame.maxY, floating.notchRect.maxY)
        expectApprox(floatingGrid.earRadius, 0)
    }

    @Test func dropGridLayoutConcurrentSendableDeterminism() async {
        let layout = DropGridLayout(count: 8)
        let expectedFrame = layout.frame(ofTile: 6)
        let expectedHit = layout.hitTest(CGPoint(x: expectedFrame.midX, y: expectedFrame.midY))

        let results = await withTaskGroup(of: (CGRect, Int?).self) { group in
            for _ in 0..<16 {
                group.addTask {
                    let local = DropGridLayout(count: 8)
                    let f = local.frame(ofTile: 6)
                    let h = local.hitTest(CGPoint(x: f.midX, y: f.midY))
                    return (f, h)
                }
            }
            var collected: [(CGRect, Int?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        #expect(results.count == 16)
        for (frame, hit) in results {
            expectRectApprox(frame, expectedFrame)
            #expect(hit == expectedHit)
        }
    }
}
