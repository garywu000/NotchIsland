import CoreGraphics
import IslandCore
import SwiftUI
import Testing
@testable import NotchIslandApp

@Suite("Drag to rearrange")
struct ReorderTests {
    // Three pills, 60 / 40 / 80 pt wide, 6 pt apart, starting at x = 10.
    let items = ["clipboard", "shelf", "menuBar"]
    let spans: [String: (CGFloat, CGFloat)] = ["clipboard": (10, 60), "shelf": (76, 40), "menuBar": (122, 80)]
    var centers: [String: CGFloat] { spans.mapValues { $0.0 + $0.1 / 2 } }

    @Test func passingACentreSwapsPlaces() {
        // Clipboard (centre 40) dragged just past Shelf's centre (96).
        #expect(ReorderMath.order(moving: "clipboard", to: 97, in: items, centers: centers) == ["shelf", "clipboard", "menuBar"])
        #expect(ReorderMath.order(moving: "clipboard", to: 95, in: items, centers: centers) == items)
        #expect(ReorderMath.order(moving: "clipboard", to: 500, in: items, centers: centers) == ["shelf", "menuBar", "clipboard"])
        #expect(ReorderMath.order(moving: "menuBar", to: -50, in: items, centers: centers) == ["menuBar", "clipboard", "shelf"])
    }

    @Test func restingCentreFollowsTheNewOrder() {
        #expect(ReorderMath.restingCenter(of: "shelf", in: items, spans: spans, spacing: 6) == 96)
        // Menu Bar moved first: it starts at 10, so its centre is 50; Clipboard then starts at 96.
        let moved = ["menuBar", "clipboard", "shelf"]
        #expect(ReorderMath.restingCenter(of: "menuBar", in: moved, spans: spans, spacing: 6) == 50)
        #expect(ReorderMath.restingCenter(of: "clipboard", in: moved, spans: spans, spacing: 6) == 126)
        #expect(ReorderMath.restingCenter(of: "nothing", in: moved, spans: spans, spacing: 6) == nil)
    }

    @Test func accentStyleKeepsTheOriginalLookWithoutAColour() {
        let classic = IslandAccentStyle(rgb: nil)
        #expect(classic.isClassic)
        #expect(classic.fill == .white)
        #expect(classic.selection == .accentColor)
        let blue = IslandAccentStyle(rgb: IslandAccent.blue.rgb)
        #expect(!blue.isClassic && blue.fill != .white)
        // Artwork colour wins over the accent; grey artwork falls back to it.
        #expect(blue.media(for: RGB(r: 0.5, g: 0.5, b: 0.5)) == blue.media)
        #expect(blue.media(for: RGB(r: 0.9, g: 0.2, b: 0.2)) != blue.media)
    }
}
