import CoreGraphics
import Testing
@testable import IslandCore

private func item(_ id: String, x: CGFloat, width: CGFloat, y: CGFloat = 950,
                  height: CGFloat = 32, overflow: Bool = false, owner: String? = nil) -> MenuBarItemFrame {
    MenuBarItemFrame(id: id, owner: owner ?? id, frame: CGRect(x: x, y: y, width: width, height: height),
                     isOverflowButton: overflow)
}

@Test func partialScanRequiresSystemOverflowOnNotchedDisplay() throws {
    let g = try milestoneGeometry()
    let hidden = item("hidden", x: 869, width: 42)
    let system = item("overflow", x: 893, width: 17.5, overflow: true, owner: "MenuBarAgent")
    let other = item("fake", x: 880, width: 10, overflow: true, owner: "Other")
    let offscreen = item("offscreen", x: 893, width: 17.5, y: 600, overflow: true, owner: "MenuBarAgent")
    #expect(MenuBarLayout.overflowBoundary([hidden, other, offscreen], geometry: g) == nil)
    #expect(MenuBarLayout.overflowBoundary([hidden, other, offscreen, system], geometry: g) == 893)
}

@Test func recordedMenuBarFixture() throws {
    let g = try milestoneGeometry()
    let hidden = [
        item("Claude", x: 869, width: 42),
        item("WD Discovery", x: 870, width: 32),
        item("Antigravity", x: 871, width: 40),
        item("Codex Web GPT", x: 875, width: 36),
        item("Ollama", x: 876, width: 34.5),
        item("Creative Cloud", x: 877, width: 26),
        item("Google Drive", x: 877, width: 34),
        item("Macs Fan Control", x: 879, width: 24),
        item("Google Chrome", x: 879, width: 24),
        item("Muse", x: 879, width: 24),
        item("ChatGPT", x: 879, width: 24)
    ]
    let visible = [
        item("overflow", x: 893, width: 17.5, y: 954.5, height: 22, overflow: true),
        item("OneDrive", x: 917, width: 38),
        item("Grammarly", x: 953, width: 34),
        item("WeChat", x: 985, width: 40),
        item("MenuBarAgent", x: 1032, width: 17),
        item("Clock", x: 1385, width: 107, owner: "MenuBarAgent")
    ]
    let items = hidden + visible
    let classified = MenuBarLayout.classify(items, geometry: g)
    #expect(classified.count == items.count)
    for i in hidden { #expect(classified[i.id] == .hiddenBehindOverflow) }
    for i in visible { #expect(classified[i.id] == .visible) }
    #expect(MenuBarLayout.rightOccupancy(items, geometry: g) == 893)
}

@Test func classificationPrecedenceAndBoundaryCases() throws {
    let g = try milestoneGeometry()
    let items = [
        item("left", x: 600, width: 30),
        item("notch", x: 700, width: 30),
        item("straddles", x: 840, width: 30),
        item("edge", x: 848.5, width: 20),
        item("zeroWidth", x: 860, width: 0),
        item("zeroHeight", x: 865, width: 30, height: 0),
        item("overflow", x: 893, width: 17.5, overflow: true),
        item("sameX", x: 893, width: 20),
        item("right", x: 920, width: 20)
    ]
    let result = MenuBarLayout.classify(items, geometry: g)
    #expect(result == [
        "left": .visible, "notch": .hiddenByNotch, "straddles": .hiddenByNotch,
        "edge": .hiddenBehindOverflow, "zeroWidth": .visible, "zeroHeight": .visible,
        "overflow": .visible, "sameX": .visible, "right": .visible
    ])
    let overlappingOverflow = item("overflow", x: 840, width: 30, overflow: true)
    #expect(MenuBarLayout.classify([overlappingOverflow], geometry: g)["overflow"] == .visible)
}

@Test func occupancyWithoutOverflowAndWithoutVisibleRightItems() throws {
    let g = try milestoneGeometry()
    let left = item("left", x: 600, width: 30)
    let hidden = item("hidden", x: 840, width: 30)
    let edge = item("edge", x: 848.5, width: 20)
    let right = item("right", x: 920, width: 20)
    #expect(MenuBarLayout.classify([edge, right], geometry: g) == ["edge": .visible, "right": .visible])
    #expect(MenuBarLayout.rightOccupancy([right, hidden, edge, left], geometry: g) == 848.5)
    #expect(MenuBarLayout.rightOccupancy([left, hidden], geometry: g) == nil)
    #expect(MenuBarLayout.rightOccupancy([], geometry: g) == nil)
}
