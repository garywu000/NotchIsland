import AppKit
import IslandCore
import Testing
@testable import NotchIslandApp

@Test @MainActor func overflowListClaimsSwipesOnlyInsideTheSelectedTabsViewport() {
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 240),
                          styleMask: .borderless, backing: .buffered, defer: true)
    let regions = TabScrollRegions()
    let viewport = NSView(frame: CGRect(x: 10, y: 20, width: 300, height: 140))
    window.contentView?.addSubview(viewport)
    let inside = CGPoint(x: 60, y: 50)
    for tab in [ExpandedTab.now, .clipboard, .shelf] {
        let presentation = IslandPresentation.expanded(.pinned, tab)
        #expect(regions.axis(presentation, location: inside, window: window) == nil)
        regions.register(viewport, tab: tab, axis: .vertical)
        #expect(regions.axis(presentation, location: inside, window: window) == .vertical)
        #expect(regions.axis(presentation, location: CGPoint(x: 60, y: 200), window: window) == nil)
    }
    viewport.removeFromSuperview()
    #expect(regions.axis(.expanded(.pinned, .now), location: inside, window: window) == nil)
}

/// Menu Bar, Notes and Audio scroll up and down only, so sideways swipes there still change tabs
/// (swiping into Menu Bar used to leave no way back).
@Test @MainActor func wholeTabListsOnlyClaimVerticalSwipes() {
    let regions = TabScrollRegions()
    for tab in [ExpandedTab.menuBar, .notes, .audio] {
        #expect(regions.axis(.expanded(.pinned, tab), location: .zero, window: nil) == .vertical)
    }
}

/// A sideways strip (screenshots) inside the shelf keeps sideways swipes when it has more than fits; with nothing
/// to scroll it claims nothing.
@Test @MainActor func screenshotStripClaimsSidewaysSwipesOnlyWhenItOverflows() {
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 240),
                          styleMask: .borderless, backing: .buffered, defer: true)
    let regions = TabScrollRegions()
    let strip = NSView(frame: CGRect(x: 10, y: 100, width: 300, height: 58))
    window.contentView?.addSubview(strip)
    let onStrip = CGPoint(x: 100, y: 120)
    let shelf = IslandPresentation.expanded(.pinned, .shelf)
    regions.register(strip, tab: .shelf, id: "screenshots", axis: nil)
    #expect(regions.axis(shelf, location: onStrip, window: window) == nil)
    regions.register(strip, tab: .shelf, id: "screenshots", axis: .horizontal)
    #expect(regions.axis(shelf, location: onStrip, window: window) == .horizontal)
    #expect(regions.center(tab: .shelf, id: "screenshots") == CGPoint(x: 160, y: 129))
}
