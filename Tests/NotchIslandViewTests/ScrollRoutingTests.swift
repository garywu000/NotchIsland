import AppKit
import IslandCore
import Testing
@testable import NotchIslandApp

@Test @MainActor func overflowListOwnsSwipesOnlyInsideTheSelectedTabsViewport() {
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 240),
                          styleMask: .borderless, backing: .buffered, defer: true)
    let regions = TabScrollRegions()
    let viewport = NSView(frame: CGRect(x: 10, y: 20, width: 300, height: 140))
    window.contentView?.addSubview(viewport)
    let inside = CGPoint(x: 60, y: 50)
    for tab in [ExpandedTab.now, .clipboard, .shelf] {
        let presentation = IslandPresentation.expanded(.pinned, tab)
        #expect(!regions.handles(presentation, location: inside, window: window))
        regions.register(viewport, tab: tab)
        #expect(regions.handles(presentation, location: inside, window: window))
        #expect(!regions.handles(presentation, location: CGPoint(x: 60, y: 200), window: window))
    }
    viewport.removeFromSuperview()
    #expect(!regions.handles(.expanded(.pinned, .now), location: inside, window: window))
}
