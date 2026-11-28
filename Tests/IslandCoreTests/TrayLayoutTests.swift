import CoreGraphics
import Testing
@testable import IslandCore

@Suite struct TrayLayoutTests {
    private func item(_ id: String, x: CGFloat, width: CGFloat, y: CGFloat = 950,
                      height: CGFloat = 32, overflow: Bool = false, owner: String? = nil) -> MenuBarItemFrame {
        MenuBarItemFrame(id: id, owner: owner ?? id, frame: CGRect(x: x, y: y, width: width, height: height),
                         isOverflowButton: overflow)
    }

    private var fixture: [MenuBarItemFrame] {
        [
            item("Claude", x: 869, width: 42),
            item("WD Discovery", x: 870, width: 32),
            item("Antigravity", x: 871, width: 40),
            item("Codex Web GPT", x: 875, width: 36),
            item("Ollama", x: 876, width: 34.5),
            item("Creative Cloud", x: 877, width: 26, y: 954.5, height: 22),
            item("Google Drive", x: 877, width: 34),
            item("Macs Fan Control", x: 879, width: 24),
            item("Google Chrome", x: 879, width: 24),
            item("Muse", x: 879, width: 24),
            item("ChatGPT", x: 879, width: 24),
            item("overflow", x: 893, width: 17.5, y: 954.5, height: 22, overflow: true, owner: "MenuBarAgent"),
            item("OneDrive", x: 917, width: 38),
            item("Grammarly", x: 953, width: 34),
            item("WeChat", x: 985, width: 40),
            item("MenuBarAgent", x: 1032, width: 17),
            item("Clock", x: 1385, width: 107, owner: "MenuBarAgent")
        ]
    }

    @Test(arguments: [false, true]) func recordedFixtureWithoutDivider(tucking: Bool) throws {
        let result = MenuBarLayout.trayItems(fixture.reversed(), divider: nil, tucking: tucking,
                                             geometry: try milestoneGeometry(), titles: ["Google Drive": "Open menu"],
                                             bundleIDs: ["Google Drive": "com.google.drivefs", "Clock": nil])
        #expect(result.count == 16)
        #expect(result.prefix(11).allSatisfy { $0.placement == .hiddenByMacOS })
        #expect(Set(result.prefix(11).map(\.id)) == Set(fixture.prefix(11).map(\.id)))
        #expect(result.suffix(5).map(\.id) == ["OneDrive", "Grammarly", "WeChat", "MenuBarAgent", "Clock"])
        #expect(result.suffix(5).allSatisfy { $0.placement == .visible })
        #expect(result.map(\.frame.minX) == result.map(\.frame.minX).sorted())
        let drive = try #require(result.first { $0.id == "Google Drive" })
        #expect(drive == TrayItem(id: "Google Drive", owner: "Google Drive", bundleID: "com.google.drivefs",
                                  title: "Open menu", frame: fixture[6].frame, placement: .hiddenByMacOS))
        let clock = try #require(result.first { $0.id == "Clock" })
        #expect(clock.owner == "MenuBarAgent")
        #expect(clock.bundleID == nil)
        #expect(clock.title.isEmpty)
        #expect(result.first?.bundleID == nil)
    }

    @Test(arguments: [false, true]) func recordedFixtureWithDivider(tucking: Bool) throws {
        let divider = item("divider", x: 987, width: 8)
        let result = MenuBarLayout.trayItems((fixture + [divider]).reversed(), divider: divider.frame,
                                             tucking: tucking, geometry: try milestoneGeometry(), titles: [:], bundleIDs: [:])
        #expect(result.count == 16)
        #expect(!result.contains { $0.id == "overflow" || $0.id == "divider" })
        #expect(Set(result.prefix(11).map(\.id)) == Set(fixture.prefix(11).map(\.id)))
        #expect(result.prefix(11).allSatisfy { $0.placement == (tucking ? .tucked : .hiddenByMacOS) })
        #expect(result.suffix(5).map(\.id) == ["OneDrive", "Grammarly", "WeChat", "MenuBarAgent", "Clock"])
        #expect(result.dropFirst(11).prefix(2).allSatisfy { $0.placement == (tucking ? .tucked : .visible) })
        #expect(result.suffix(3).allSatisfy { $0.placement == .visible })
        #expect(result.map(\.frame.minX) == result.map(\.frame.minX).sorted())
    }

    @Test func tuckingPrecedenceAndPlacementGroupOrder() throws {
        let divider = item("divider", x: 903, width: 8)
        let items = fixture + [divider, item("left", x: 600, width: 30),
                               item("notch", x: 700, width: 30), item("straddlesNotch", x: 840, width: 30),
                               item("notchEdge", x: 848.5, width: 20)]
        let result = MenuBarLayout.trayItems(items.reversed(), divider: divider.frame, tucking: true,
                                             geometry: try milestoneGeometry(), titles: [:], bundleIDs: [:])
        let hidden = result.filter { $0.placement == .hiddenByMacOS }
        let tucked = result.filter { $0.placement == .tucked }
        let visible = result.filter { $0.placement == .visible }
        #expect(hidden.map(\.id) == ["notch", "straddlesNotch", "Claude", "Antigravity", "Codex Web GPT", "Ollama", "Google Drive"])
        #expect(Set(tucked.map(\.id)) == ["notchEdge", "WD Discovery", "Creative Cloud", "Macs Fan Control", "Google Chrome", "Muse", "ChatGPT"])
        #expect(visible.map(\.id) == ["left", "OneDrive", "Grammarly", "WeChat", "MenuBarAgent", "Clock"])
        #expect(result == hidden + tucked + visible)
        for group in [hidden, tucked, visible] {
            #expect(group.map(\.frame.minX) == group.map(\.frame.minX).sorted())
        }
    }

    @Test func tuckingWithoutOverflowAndEmptyInput() throws {
        let geometry = try milestoneGeometry()
        let divider = item("divider", x: 950, width: 8)
        let items = [divider, item("straddlesDivider", x: 940, width: 20), item("touchesDivider", x: 920, width: 30)]
        let result = MenuBarLayout.trayItems(items, divider: divider.frame, tucking: true,
                                             geometry: geometry, titles: [:], bundleIDs: [:])
        #expect(result.map(\.id) == ["touchesDivider", "straddlesDivider"])
        #expect(result.map(\.placement) == [.tucked, .visible])
        #expect(MenuBarLayout.trayItems([], divider: nil, tucking: false, geometry: geometry,
                                        titles: [:], bundleIDs: [:]).isEmpty)
    }
}
