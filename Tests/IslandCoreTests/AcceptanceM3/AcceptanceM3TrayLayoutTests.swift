import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M3 Menu Bar Tray Layout")
struct AcceptanceM3TrayLayoutTests {
    private static let refGeometry = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
        rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32),
        safeAreaTop: 32
    )!

    private static func item(
        _ id: String,
        owner: String? = nil,
        x: CGFloat,
        width: CGFloat,
        y: CGFloat = 950,
        height: CGFloat = 32,
        isOverflowButton: Bool = false
    ) -> MenuBarItemFrame {
        MenuBarItemFrame(
            id: id,
            owner: owner ?? id,
            frame: CGRect(x: x, y: y, width: width, height: height),
            isOverflowButton: isOverflowButton
        )
    }

    /// Real fixture from M1 contract §4 (overflow at 893, 11 hidden items, 5 visible items).
    private static func realFixtureItems() -> [MenuBarItemFrame] {
        [
            item("claude", owner: "Claude", x: 869, width: 42),
            item("wd", owner: "WD Discovery", x: 870, width: 32),
            item("antigravity", owner: "Antigravity", x: 871, width: 40),
            item("codex", owner: "Codex Web GPT", x: 875, width: 36),
            item("ollama", owner: "Ollama", x: 876, width: 34.5),
            item("cc", owner: "Creative Cloud", x: 877, width: 26, y: 954.5, height: 22),
            item("gdrive", owner: "Google Drive", x: 877, width: 34),
            item("fan", owner: "Macs Fan Control", x: 879, width: 24),
            item("chrome", owner: "Google Chrome", x: 879, width: 24),
            item("muse", owner: "Muse", x: 879, width: 24),
            item("chatgpt", owner: "ChatGPT", x: 879, width: 24),
            item("overflow", owner: "MenuBarAgent", x: 893, width: 17.5, y: 954.5, height: 22, isOverflowButton: true),
            item("onedrive", owner: "OneDrive", x: 917, width: 38),
            item("grammarly", owner: "Grammarly", x: 953, width: 34),
            item("wechat", owner: "WeChat", x: 985, width: 40),
            item("mba", owner: "MenuBarAgent", x: 1032, width: 17),
            item("clock", owner: "MenuBarAgent", x: 1385, width: 107),
        ]
    }

    private static let realFixtureHiddenIDs: Set<String> = [
        "claude", "wd", "antigravity", "codex", "ollama",
        "cc", "gdrive", "fan", "chrome", "muse", "chatgpt",
    ]

    private static func assertGroupedAndSorted(
        _ items: [TrayItem],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let groupRank: (TrayPlacement) -> Int = {
            switch $0 {
            case .hiddenByMacOS: 0
            case .tucked: 1
            case .visible: 2
            }
        }
        for (a, b) in zip(items, items.dropFirst()) {
            let ra = groupRank(a.placement)
            let rb = groupRank(b.placement)
            #expect(ra <= rb, "Expected hidden -> tucked -> visible grouping, got \(a.placement) before \(b.placement)", sourceLocation: sourceLocation)
            if ra == rb {
                #expect(a.frame.minX <= b.frame.minX, "Expected ascending minX within \(a.placement), got \(a.frame.minX) before \(b.frame.minX)", sourceLocation: sourceLocation)
            }
        }
    }

    // MARK: - Empty & Excluded-Only Inputs

    @Test func acceptanceM3TrayEmptyAndExcludedOnlyInputs() {
        let g = Self.refGeometry
        let dividerRect = CGRect(x: 987, y: 950, width: 8, height: 32)
        let overflow = Self.item("overflow", owner: "MenuBarAgent", x: 893, width: 17.5, isOverflowButton: true)
        let dividerItem = Self.item("divider", owner: "NotchIsland", x: 987, width: 8)

        #expect(MenuBarLayout.trayItems([], divider: nil, tucking: false, geometry: g, titles: [:], bundleIDs: [:]).isEmpty)
        #expect(MenuBarLayout.trayItems([], divider: dividerRect, tucking: true, geometry: g, titles: [:], bundleIDs: [:]).isEmpty)

        #expect(MenuBarLayout.trayItems([overflow], divider: nil, tucking: false, geometry: g, titles: [:], bundleIDs: [:]).isEmpty)
        #expect(MenuBarLayout.trayItems([overflow], divider: dividerRect, tucking: true, geometry: g, titles: [:], bundleIDs: [:]).isEmpty)

        #expect(MenuBarLayout.trayItems([dividerItem], divider: dividerRect, tucking: false, geometry: g, titles: [:], bundleIDs: [:]).isEmpty)
        #expect(MenuBarLayout.trayItems([dividerItem], divider: dividerRect, tucking: true, geometry: g, titles: [:], bundleIDs: [:]).isEmpty)

        #expect(MenuBarLayout.trayItems([overflow, dividerItem], divider: dividerRect, tucking: false, geometry: g, titles: [:], bundleIDs: [:]).isEmpty)
        #expect(MenuBarLayout.trayItems([overflow, dividerItem], divider: dividerRect, tucking: true, geometry: g, titles: [:], bundleIDs: [:]).isEmpty)
    }

    // MARK: - Real Fixture (With & Without Divider)

    @Test func acceptanceM3TrayRealFixtureWithoutDivider() throws {
        let g = Self.refGeometry
        let items = Self.realFixtureItems()
        let titles: [String: String] = [
            "gdrive": "Google Drive",
            "onedrive": "OneDrive",
            "clock": "Fri Nov 27 8:24 PM",
        ]
        let bundleIDs: [String: String?] = [
            "gdrive": "com.google.drivefs",
            "onedrive": "com.microsoft.OneDrive",
            "clock": "com.apple.controlcenter",
        ]

        let resultOff = MenuBarLayout.trayItems(items, divider: nil, tucking: false, geometry: g, titles: titles, bundleIDs: bundleIDs)
        // Tucking without a divider cannot tuck anything and must produce the same result
        let resultOnNoDivider = MenuBarLayout.trayItems(items, divider: nil, tucking: true, geometry: g, titles: titles, bundleIDs: bundleIDs)

        for result in [resultOff, resultOnNoDivider] {
            #expect(result.count == 16)
            #expect(!result.contains(where: { $0.id == "overflow" }))
            Self.assertGroupedAndSorted(result)

            let hidden = result.filter { $0.placement == .hiddenByMacOS }
            let tucked = result.filter { $0.placement == .tucked }
            let visible = result.filter { $0.placement == .visible }

            #expect(hidden.count == 11)
            #expect(Set(hidden.map(\.id)) == Self.realFixtureHiddenIDs)
            #expect(tucked.isEmpty)
            #expect(visible.map(\.id) == ["onedrive", "grammarly", "wechat", "mba", "clock"])

            let gdrive = try #require(hidden.first(where: { $0.id == "gdrive" }))
            #expect(gdrive.owner == "Google Drive")
            #expect(gdrive.title == "Google Drive")
            #expect(gdrive.bundleID == "com.google.drivefs")
            #expect(gdrive.frame == CGRect(x: 877, y: 950, width: 34, height: 32))
        }
    }

    @Test func acceptanceM3TrayRealFixtureWithDividerTuckingOffAndOn() {
        let g = Self.refGeometry
        // Divider right of OneDrive (maxX 955) and Grammarly (maxX 987), left of WeChat's right edge (985..1025)
        let dividerRect = CGRect(x: 987, y: 950, width: 8, height: 32)
        let dividerItem = Self.item("divider", owner: "NotchIsland", x: 987, width: 8)
        let items = Self.realFixtureItems() + [dividerItem]

        // Tucking OFF: divider & overflow still excluded; nothing tucked; 11 hidden + 5 visible
        let off = MenuBarLayout.trayItems(items, divider: dividerRect, tucking: false, geometry: g, titles: [:], bundleIDs: [:])
        #expect(off.count == 16)
        #expect(!off.contains(where: { $0.id == "overflow" || $0.id == "divider" }))
        Self.assertGroupedAndSorted(off)
        #expect(Set(off.filter { $0.placement == .hiddenByMacOS }.map(\.id)) == Self.realFixtureHiddenIDs)
        #expect(off.filter { $0.placement == .tucked }.isEmpty)
        #expect(off.filter { $0.placement == .visible }.map(\.id) == ["onedrive", "grammarly", "wechat", "mba", "clock"])

        // Tucking ON: all 11 overflow-hidden items (maxX 902..911 <= 987) + OneDrive (955) + Grammarly (987) are tucked (tucking wins over hidden)
        let on = MenuBarLayout.trayItems(items, divider: dividerRect, tucking: true, geometry: g, titles: [:], bundleIDs: [:])
        #expect(on.count == 16)
        #expect(!on.contains(where: { $0.id == "overflow" || $0.id == "divider" }))
        Self.assertGroupedAndSorted(on)
        #expect(on.filter { $0.placement == .hiddenByMacOS }.isEmpty)

        let tucked = on.filter { $0.placement == .tucked }
        #expect(tucked.count == 13)
        #expect(Set(tucked.map(\.id)) == Self.realFixtureHiddenIDs.union(["onedrive", "grammarly"]))
        #expect(tucked.suffix(2).map(\.id) == ["onedrive", "grammarly"])

        #expect(on.filter { $0.placement == .visible }.map(\.id) == ["wechat", "mba", "clock"])
    }

    @Test func acceptanceM3TrayRealFixtureTuckingWinsOverHiddenBehindOverflow() {
        let g = Self.refGeometry
        // Simulate macOS having pushed OneDrive and Grammarly behind « while tucking,
        // with divider at x = 910 so items with maxX <= 910 are tucked and items with maxX > 910
        // (plus a notch-hidden item) remain .hiddenByMacOS.
        let dividerRect = CGRect(x: 910, y: 950, width: 8, height: 32)
        let items: [MenuBarItemFrame] = [
            Self.item("notchItem", owner: "NotchApp", x: 720, width: 30),                   // hiddenByNotch -> .hiddenByMacOS
            Self.item("claude", owner: "Claude", x: 869, width: 42),                        // maxX 911 > 910 -> .hiddenByMacOS
            Self.item("wd", owner: "WD Discovery", x: 870, width: 32),                      // maxX 902 <= 910 -> .tucked
            Self.item("antigravity", owner: "Antigravity", x: 871, width: 40),              // maxX 911 > 910 -> .hiddenByMacOS
            Self.item("codex", owner: "Codex Web GPT", x: 875, width: 36),                  // maxX 911 > 910 -> .hiddenByMacOS
            Self.item("ollama", owner: "Ollama", x: 876, width: 34.5),                      // maxX 910.5 > 910 -> .hiddenByMacOS
            Self.item("cc", owner: "Creative Cloud", x: 877, width: 26, y: 954.5, height: 22), // maxX 903 <= 910 -> .tucked
            Self.item("gdrive", owner: "Google Drive", x: 877, width: 34),                  // maxX 911 > 910 -> .hiddenByMacOS
            Self.item("fan", owner: "Macs Fan Control", x: 879, width: 24),                 // maxX 903 <= 910 -> .tucked
            Self.item("chrome", owner: "Google Chrome", x: 879, width: 24),                 // maxX 903 <= 910 -> .tucked
            Self.item("muse", owner: "Muse", x: 879, width: 24),                            // maxX 903 <= 910 -> .tucked
            Self.item("chatgpt", owner: "ChatGPT", x: 879, width: 24),                      // maxX 903 <= 910 -> .tucked
            Self.item("onedrive", owner: "OneDrive", x: 880, width: 30),                    // pushed behind «, maxX 910 <= 910 -> .tucked
            Self.item("grammarly", owner: "Grammarly", x: 882, width: 28),                  // pushed behind «, maxX 910 <= 910 -> .tucked
            Self.item("overflow", owner: "MenuBarAgent", x: 893, width: 17.5, isOverflowButton: true),
            Self.item("divider", owner: "NotchIsland", x: 910, width: 8),
            Self.item("wechat", owner: "WeChat", x: 985, width: 40),
            Self.item("mba", owner: "MenuBarAgent", x: 1032, width: 17),
            Self.item("clock", owner: "MenuBarAgent", x: 1385, width: 107),
        ]

        let result = MenuBarLayout.trayItems(items, divider: dividerRect, tucking: true, geometry: g, titles: [:], bundleIDs: [:])
        #expect(result.count == 17)
        #expect(!result.contains(where: { $0.id == "overflow" || $0.id == "divider" }))
        Self.assertGroupedAndSorted(result)

        let hidden = result.filter { $0.placement == .hiddenByMacOS }
        let tucked = result.filter { $0.placement == .tucked }
        let visible = result.filter { $0.placement == .visible }

        #expect(hidden.map(\.id) == ["notchItem", "claude", "antigravity", "codex", "ollama", "gdrive"])
        #expect(Set(tucked.map(\.id)) == ["wd", "cc", "fan", "chrome", "muse", "chatgpt", "onedrive", "grammarly"])
        #expect(tucked.first?.id == "wd")
        #expect(tucked.suffix(2).map(\.id) == ["onedrive", "grammarly"])
        #expect(visible.map(\.id) == ["wechat", "mba", "clock"])
    }

    // MARK: - Geometric Boundaries

    @Test func acceptanceM3TrayBoundariesDividerEdgeNotchEdgeAndLeftOfNotch() {
        let g = Self.refGeometry // notchRect = [663.5, 848.5]
        let dividerRect = CGRect(x: 960, y: 950, width: 8, height: 32)
        let items: [MenuBarItemFrame] = [
            // Left of notch: maxX <= divider.minX is true, but minX < notchRect.maxX -> must stay .visible
            Self.item("leftApp", x: 100, width: 50),
            // Touches left edge of notch without overlapping -> .visible
            Self.item("touchLeftNotch", x: 613.5, width: 50),
            // Fully under notch -> .hiddenByMacOS (never tucked)
            Self.item("underNotch", x: 720, width: 30),
            // Straddles right edge of notch (minX = 840 < 848.5) -> .hiddenByMacOS (never tucked)
            Self.item("straddleNotchRight", x: 840, width: 24),
            // Exact notchRect.maxX (minX == 848.5) -> right of notch -> .tucked when tucking is on
            Self.item("exactNotchRightEdge", x: 848.5, width: 24),
            // Exact divider.minX boundary (maxX == 960.0 <= 960.0) -> .tucked when tucking is on
            Self.item("touchDividerLeft", x: 930, width: 30),
            // Exceeds divider.minX by 0.5 pt (maxX == 960.5 > 960.0) -> .visible
            Self.item("exceedDividerLeft", x: 930.5, width: 30),
            // Straddles divider (minX 956 < 960, maxX 976 > 960) -> .visible
            Self.item("straddleDivider", x: 956, width: 20),
            // The divider item itself -> excluded
            Self.item("divider", owner: "NotchIsland", x: 960, width: 8),
            // Touches divider right edge (minX == 968) -> .visible
            Self.item("touchDividerRight", x: 968, width: 24),
        ]

        let on = MenuBarLayout.trayItems(items, divider: dividerRect, tucking: true, geometry: g, titles: [:], bundleIDs: [:])
        #expect(on.count == 9)
        #expect(!on.contains(where: { $0.id == "divider" }))
        Self.assertGroupedAndSorted(on)

        let byIDOn = Dictionary(uniqueKeysWithValues: on.map { ($0.id, $0.placement) })
        #expect(byIDOn["underNotch"] == .hiddenByMacOS)
        #expect(byIDOn["straddleNotchRight"] == .hiddenByMacOS)
        #expect(byIDOn["exactNotchRightEdge"] == .tucked)
        #expect(byIDOn["touchDividerLeft"] == .tucked)
        #expect(byIDOn["leftApp"] == .visible)
        #expect(byIDOn["touchLeftNotch"] == .visible)
        #expect(byIDOn["exceedDividerLeft"] == .visible)
        #expect(byIDOn["straddleDivider"] == .visible)
        #expect(byIDOn["touchDividerRight"] == .visible)

        // With tucking OFF, previously tucked items return to .visible while notch-hidden stay .hiddenByMacOS
        let off = MenuBarLayout.trayItems(items, divider: dividerRect, tucking: false, geometry: g, titles: [:], bundleIDs: [:])
        #expect(off.count == 9)
        #expect(!off.contains(where: { $0.id == "divider" }))
        Self.assertGroupedAndSorted(off)

        let byIDOff = Dictionary(uniqueKeysWithValues: off.map { ($0.id, $0.placement) })
        #expect(byIDOff["underNotch"] == .hiddenByMacOS)
        #expect(byIDOff["straddleNotchRight"] == .hiddenByMacOS)
        #expect(byIDOff["exactNotchRightEdge"] == .visible)
        #expect(byIDOff["touchDividerLeft"] == .visible)
        #expect(byIDOff["leftApp"] == .visible)
    }

    // MARK: - Grouping & Sorting Order

    @Test func acceptanceM3TraySortingAndGroupingFromUnsortedInput() {
        let g = Self.refGeometry
        let dividerRect = CGRect(x: 980, y: 950, width: 8, height: 32)

        // Scrambled input spanning all three groups + overflow + divider
        let scrambled: [MenuBarItemFrame] = [
            Self.item("vis1200", x: 1200, width: 24),
            Self.item("tuck940", x: 940, width: 20),
            Self.item("hid840", x: 840, width: 24),
            Self.item("overflow", owner: "MenuBarAgent", x: 990, width: 18, isOverflowButton: true),
            Self.item("vis1000", x: 1000, width: 24),
            Self.item("divider", owner: "NotchIsland", x: 980, width: 8),
            Self.item("tuck860", x: 860, width: 20),
            Self.item("hid700", x: 700, width: 24),
            Self.item("vis1100", x: 1100, width: 24),
            Self.item("tuck900", x: 900, width: 20),
            Self.item("hid740", x: 740, width: 24),
        ]

        let result = MenuBarLayout.trayItems(scrambled, divider: dividerRect, tucking: true, geometry: g, titles: [:], bundleIDs: [:])
        #expect(result.map(\.id) == [
            "hid700", "hid740", "hid840",
            "tuck860", "tuck900", "tuck940",
            "vis1000", "vis1100", "vis1200",
        ])
        #expect(result.map(\.placement) == [
            .hiddenByMacOS, .hiddenByMacOS, .hiddenByMacOS,
            .tucked, .tucked, .tucked,
            .visible, .visible, .visible,
        ])
    }

    // MARK: - Metadata Mapping & Invalid / Edge Inputs

    @Test func acceptanceM3TrayMetadataTitlesBundleIDsAndInvalidEdgeFrames() throws {
        let g = Self.refGeometry
        let items: [MenuBarItemFrame] = [
            Self.item("full", owner: "App Full", x: 1000, width: 24),
            Self.item("explicitNilBundle", owner: "System Item", x: 1030, width: 24),
            Self.item("missingMeta", owner: "Unknown App", x: 1060, width: 24),
            Self.item("zeroFrame", owner: "Zero", x: 0, width: 0, y: 0, height: 0),
            Self.item("zeroWidthBetween", owner: "ZeroW", x: 870, width: 0, y: 950, height: 32),
            Self.item("overflow1", owner: "MenuBarAgent", x: 893, width: 17.5, isOverflowButton: true),
            Self.item("overflow2", owner: "MenuBarAgent", x: 920, width: 17.5, isOverflowButton: true),
        ]
        let titles: [String: String] = [
            "full": "Full Status",
            "explicitNilBundle": "Wi-Fi",
            "orphanTitleKey": "Ignored",
        ]
        let bundleIDs: [String: String?] = [
            "full": "com.example.full",
            "explicitNilBundle": nil,
            "orphanBundleKey": "com.example.ignored",
        ]

        // Zero-area frames classify as .visible when tucking is off; multiple overflow buttons are all excluded
        let resultOff = MenuBarLayout.trayItems(items, divider: nil, tucking: false, geometry: g, titles: titles, bundleIDs: bundleIDs)
        #expect(resultOff.count == 5)
        #expect(!resultOff.contains(where: { $0.id == "overflow1" || $0.id == "overflow2" }))

        let full = try #require(resultOff.first(where: { $0.id == "full" }))
        #expect(full.owner == "App Full")
        #expect(full.title == "Full Status")
        #expect(full.bundleID == "com.example.full")
        #expect(full.placement == .visible)

        let explicitNil = try #require(resultOff.first(where: { $0.id == "explicitNilBundle" }))
        #expect(explicitNil.title == "Wi-Fi")
        #expect(explicitNil.bundleID == nil)

        let missing = try #require(resultOff.first(where: { $0.id == "missingMeta" }))
        #expect(missing.title == "")
        #expect(missing.bundleID == nil)

        let zeroFrame = try #require(resultOff.first(where: { $0.id == "zeroFrame" }))
        #expect(zeroFrame.placement == .visible)

        let zeroWidthBetween = try #require(resultOff.first(where: { $0.id == "zeroWidthBetween" }))
        #expect(zeroWidthBetween.placement == .visible)

        // A .zero divider with tucking == true cannot tuck any item right of the notch (maxX > 0),
        // and overflow buttons left of a normal divider are still excluded.
        let withZeroDivider = MenuBarLayout.trayItems(
            [Self.item("rightApp", x: 920, width: 24), Self.item("zeroFrame", x: 0, width: 0, y: 0, height: 0)],
            divider: .zero,
            tucking: true,
            geometry: g,
            titles: [:],
            bundleIDs: [:]
        )
        #expect(withZeroDivider.allSatisfy { $0.placement == .visible })

        let overflowLeftOfDivider = MenuBarLayout.trayItems(
            [
                Self.item("overflow", owner: "MenuBarAgent", x: 893, width: 17.5, isOverflowButton: true),
                Self.item("rightApp", x: 920, width: 24),
            ],
            divider: CGRect(x: 980, y: 950, width: 8, height: 32),
            tucking: true,
            geometry: g,
            titles: [:],
            bundleIDs: [:]
        )
        #expect(overflowLeftOfDivider.map(\.id) == ["rightApp"])
        #expect(overflowLeftOfDivider.first?.placement == .tucked)
    }

    // MARK: - Idempotency & Concurrency

    @Test func acceptanceM3TrayIdempotencyAndConcurrentDeterminism() async {
        let g = Self.refGeometry
        let dividerRect = CGRect(x: 987, y: 950, width: 8, height: 32)
        let items = Self.realFixtureItems() + [Self.item("divider", owner: "NotchIsland", x: 987, width: 8)]
        let titles = ["gdrive": "Google Drive", "onedrive": "OneDrive"]
        let bundleIDs: [String: String?] = ["gdrive": "com.google.drivefs", "onedrive": "com.microsoft.OneDrive"]

        let expected = MenuBarLayout.trayItems(items, divider: dividerRect, tucking: true, geometry: g, titles: titles, bundleIDs: bundleIDs)
        let secondCall = MenuBarLayout.trayItems(items, divider: dividerRect, tucking: true, geometry: g, titles: titles, bundleIDs: bundleIDs)
        #expect(secondCall == expected)

        let results = await withTaskGroup(of: [TrayItem].self) { group in
            for _ in 0..<16 {
                group.addTask {
                    MenuBarLayout.trayItems(items, divider: dividerRect, tucking: true, geometry: g, titles: titles, bundleIDs: bundleIDs)
                }
            }
            var collected: [[TrayItem]] = []
            for await res in group {
                collected.append(res)
            }
            return collected
        }

        #expect(results.count == 16)
        for res in results {
            #expect(res == expected)
        }
    }
}
