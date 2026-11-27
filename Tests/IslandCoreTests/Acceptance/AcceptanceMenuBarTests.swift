import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance Menu Bar Classification")
struct AcceptanceMenuBarTests {
    private static let refGeometry = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
        rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
        safeAreaTop: 32
    )!

    private func expectApprox(
        _ actual: CGFloat?,
        _ expected: CGFloat,
        tolerance: CGFloat = 0.001,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let value = try #require(actual, sourceLocation: sourceLocation)
        #expect(abs(value - expected) <= tolerance, sourceLocation: sourceLocation)
    }

    private static func realFixtureItems() -> [MenuBarItemFrame] {
        [
            MenuBarItemFrame(id: "claude", owner: "Claude", frame: CGRect(x: 869, y: 950, width: 42, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "wd", owner: "WD Discovery", frame: CGRect(x: 870, y: 950, width: 32, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "antigravity", owner: "Antigravity", frame: CGRect(x: 871, y: 950, width: 40, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "codex", owner: "Codex Web GPT", frame: CGRect(x: 875, y: 950, width: 36, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "ollama", owner: "Ollama", frame: CGRect(x: 876, y: 950, width: 34.5, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "cc", owner: "Creative Cloud", frame: CGRect(x: 877, y: 954.5, width: 26, height: 22), isOverflowButton: false),
            MenuBarItemFrame(id: "gdrive", owner: "Google Drive", frame: CGRect(x: 877, y: 950, width: 34, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "fan", owner: "Macs Fan Control", frame: CGRect(x: 879, y: 950, width: 24, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "chrome", owner: "Google Chrome", frame: CGRect(x: 879, y: 950, width: 24, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "muse", owner: "Muse", frame: CGRect(x: 879, y: 950, width: 24, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "chatgpt", owner: "ChatGPT", frame: CGRect(x: 879, y: 950, width: 24, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "overflow", owner: "SystemUIServer", frame: CGRect(x: 893, y: 950, width: 17.5, height: 32), isOverflowButton: true),
            MenuBarItemFrame(id: "onedrive", owner: "OneDrive", frame: CGRect(x: 917, y: 950, width: 38, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "grammarly", owner: "Grammarly", frame: CGRect(x: 953, y: 950, width: 34, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "wechat", owner: "WeChat", frame: CGRect(x: 985, y: 950, width: 40, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "mba", owner: "MenuBarAgent", frame: CGRect(x: 1032, y: 950, width: 17, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "clock", owner: "MenuBarAgent", frame: CGRect(x: 1385, y: 950, width: 107, height: 32), isOverflowButton: false),
        ]
    }

    @Test func acceptanceMenuBarRealFixtureClassificationAndOccupancy() throws {
        let g = Self.refGeometry
        let items = Self.realFixtureItems()
        let result = MenuBarLayout.classify(items, geometry: g)

        #expect(result.count == items.count)

        let expectedHidden = ["claude", "wd", "antigravity", "codex", "ollama", "cc", "gdrive", "fan", "chrome", "muse", "chatgpt"]
        for id in expectedHidden {
            #expect(result[id] == .hiddenBehindOverflow)
        }

        let expectedVisible = ["overflow", "onedrive", "grammarly", "wechat", "mba", "clock"]
        for id in expectedVisible {
            #expect(result[id] == .visible)
        }

        let occupancy = MenuBarLayout.rightOccupancy(items, geometry: g)
        try expectApprox(occupancy, 893)

        // End-to-end integration with NotchGeometry.compactStyle:
        // right room = 893 - 848.5 - 6 = 38.5
        let style = g.compactStyle(leftMaxX: nil, rightMinX: occupancy, padding: 6)
        guard case .wings(let leading, let trailing) = style else {
            Issue.record("Expected .wings for real fixture, got \(style)")
            return
        }
        #expect(abs(leading - 67.5) <= 0.001)
        #expect(abs(trailing - 38.5) <= 0.001)
    }

    @Test func acceptanceMenuBarEmptyInput() {
        let g = Self.refGeometry
        #expect(MenuBarLayout.classify([], geometry: g).isEmpty)
        #expect(MenuBarLayout.rightOccupancy([], geometry: g) == nil)
    }

    @Test func acceptanceMenuBarWithoutOverflowButtonAllRightItemsVisible() throws {
        let g = Self.refGeometry
        // Intentionally unsorted order to ensure rightOccupancy finds the minimum, not the first
        let items = [
            MenuBarItemFrame(id: "clock", owner: "Clock", frame: CGRect(x: 1385, y: 950, width: 107, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "appA", owner: "AppA", frame: CGRect(x: 869, y: 950, width: 32, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "appB", owner: "AppB", frame: CGRect(x: 917, y: 950, width: 38, height: 32), isOverflowButton: false),
        ]

        let classified = MenuBarLayout.classify(items, geometry: g)
        #expect(classified["clock"] == .visible)
        #expect(classified["appA"] == .visible)
        #expect(classified["appB"] == .visible)

        try expectApprox(MenuBarLayout.rightOccupancy(items, geometry: g), 869)
    }

    @Test func acceptanceMenuBarRulePrecedenceNotchVsOverflow() throws {
        let g = Self.refGeometry
        let items = [
            // Fully under the notch
            MenuBarItemFrame(id: "under", owner: "Under", frame: CGRect(x: 720, y: 950, width: 24, height: 32), isOverflowButton: false),
            // Straddles right edge of notch (minX = 840 < 848.5, maxX = 864 > 848.5)
            MenuBarItemFrame(id: "straddle", owner: "Straddle", frame: CGRect(x: 840, y: 950, width: 24, height: 32), isOverflowButton: false),
            // Exactly at notchRect.maxX (848.5), between notch and overflow -> hiddenBehindOverflow (not notch)
            MenuBarItemFrame(id: "atNotchEdge", owner: "AtEdge", frame: CGRect(x: 848.5, y: 950, width: 24, height: 32), isOverflowButton: false),
            // Overflow button itself -> always visible
            MenuBarItemFrame(id: "overflow", owner: "Overflow", frame: CGRect(x: 893, y: 950, width: 17.5, height: 32), isOverflowButton: true),
            // Item starting at the exact same minX as overflow button -> NOT < overflow.minX -> visible
            MenuBarItemFrame(id: "atOverflowX", owner: "AtOverflow", frame: CGRect(x: 893, y: 950, width: 24, height: 32), isOverflowButton: false),
            // Left of notch (app menu side) -> visible even though minX < overflow.minX
            MenuBarItemFrame(id: "leftSide", owner: "Finder", frame: CGRect(x: 500, y: 950, width: 60, height: 32), isOverflowButton: false),
        ]

        let classified = MenuBarLayout.classify(items, geometry: g)
        #expect(classified["under"] == .hiddenByNotch)
        #expect(classified["straddle"] == .hiddenByNotch)
        #expect(classified["atNotchEdge"] == .hiddenBehindOverflow)
        #expect(classified["overflow"] == .visible)
        #expect(classified["atOverflowX"] == .visible)
        #expect(classified["leftSide"] == .visible)

        // Hidden-by-notch, hidden-behind-overflow, and left-of-notch items must not affect rightOccupancy
        try expectApprox(MenuBarLayout.rightOccupancy(items, geometry: g), 893)
    }

    @Test func acceptanceMenuBarOverflowButtonPrecedesNotchCheck() {
        let g = Self.refGeometry
        // Rule 1 comes before Rule 2: overflow button is always .visible
        let items = [
            MenuBarItemFrame(id: "overflow", owner: "System", frame: CGRect(x: 840, y: 950, width: 20, height: 32), isOverflowButton: true),
        ]
        let classified = MenuBarLayout.classify(items, geometry: g)
        #expect(classified["overflow"] == .visible)
    }

    @Test func acceptanceMenuBarZeroAreaFramesAlwaysClassifyVisible() {
        let g = Self.refGeometry
        let items = [
            // Zero width over notch
            MenuBarItemFrame(id: "zwNotch", owner: "A", frame: CGRect(x: 720, y: 950, width: 0, height: 32), isOverflowButton: false),
            // Zero height over notch
            MenuBarItemFrame(id: "zhNotch", owner: "B", frame: CGRect(x: 720, y: 960, width: 24, height: 0), isOverflowButton: false),
            // Zero width between notch and overflow button
            MenuBarItemFrame(id: "zwBetween", owner: "C", frame: CGRect(x: 870, y: 950, width: 0, height: 32), isOverflowButton: false),
            // Zero height between notch and overflow button
            MenuBarItemFrame(id: "zhBetween", owner: "D", frame: CGRect(x: 870, y: 960, width: 24, height: 0), isOverflowButton: false),
            // Completely zero frame
            MenuBarItemFrame(id: "zero", owner: "E", frame: .zero, isOverflowButton: false),
            MenuBarItemFrame(id: "overflow", owner: "Overflow", frame: CGRect(x: 893, y: 950, width: 17.5, height: 32), isOverflowButton: true),
        ]

        let classified = MenuBarLayout.classify(items, geometry: g)
        #expect(classified["zwNotch"] == .visible)
        #expect(classified["zhNotch"] == .visible)
        #expect(classified["zwBetween"] == .visible)
        #expect(classified["zhBetween"] == .visible)
        #expect(classified["zero"] == .visible)
        #expect(classified["overflow"] == .visible)
    }

    @Test func acceptanceMenuBarRightOccupancyReturnsNilWhenNoVisibleItemsRightOfNotch() {
        let g = Self.refGeometry

        let onlyLeft = [
            MenuBarItemFrame(id: "l1", owner: "App", frame: CGRect(x: 100, y: 950, width: 40, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "l2", owner: "App", frame: CGRect(x: 600, y: 950, width: 40, height: 32), isOverflowButton: false),
        ]
        #expect(MenuBarLayout.rightOccupancy(onlyLeft, geometry: g) == nil)

        let onlyUnderNotch = [
            MenuBarItemFrame(id: "u1", owner: "App", frame: CGRect(x: 700, y: 950, width: 24, height: 32), isOverflowButton: false),
            MenuBarItemFrame(id: "u2", owner: "App", frame: CGRect(x: 840, y: 950, width: 24, height: 32), isOverflowButton: false),
        ]
        #expect(MenuBarLayout.rightOccupancy(onlyUnderNotch, geometry: g) == nil)
    }

    @Test func acceptanceMenuBarRightOccupancyAtExactNotchMaxXWithoutOverflow() throws {
        let g = Self.refGeometry
        let items = [
            MenuBarItemFrame(id: "edge", owner: "Edge", frame: CGRect(x: 848.5, y: 950, width: 24, height: 32), isOverflowButton: false),
        ]
        #expect(MenuBarLayout.classify(items, geometry: g)["edge"] == .visible)
        try expectApprox(MenuBarLayout.rightOccupancy(items, geometry: g), 848.5)
    }

    @Test func acceptanceMenuBarConcurrentClassificationDeterminism() async {
        let g = Self.refGeometry
        let items = Self.realFixtureItems()
        let expected = MenuBarLayout.classify(items, geometry: g)

        let results = await withTaskGroup(of: [String: MenuBarVisibility].self) { group in
            for _ in 0..<16 {
                group.addTask {
                    MenuBarLayout.classify(items, geometry: g)
                }
            }
            var out: [[String: MenuBarVisibility]] = []
            for await res in group {
                out.append(res)
            }
            return out
        }

        #expect(results.count == 16)
        for res in results {
            #expect(res == expected)
        }
    }
}
