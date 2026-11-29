import AppKit
import SwiftUI
import Testing
import IslandCore
@testable import NotchIslandApp

@Test @MainActor func finishedAgentOffersSeparateOpenAndDismissButtonsWithoutHover() throws {
    let date = Date(timeIntervalSince1970: 100)
    let sample = AgentSession(id: "sample", kind: .codex, project: "Sample", state: .done,
                              startedAt: date, updatedAt: date, finishedAt: date)
    var opens = 0, dismissals = 0
    let view = NSHostingView(rootView: AgentRow(session: sample, onOpen: { opens += 1 },
                                                onDismiss: { dismissals += 1 }).frame(width: 320).environment(\.accessibilityEnabled, true))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 36),
                          styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let children = (view.accessibilityChildren() ?? []).map { $0 as AnyObject }
    let buttons = children.filter { $0.accessibilityRole?() == .button }
    #expect(buttons.count == 2)
    let dismiss = try #require(buttons.first { $0.accessibilityLabel?() == "Dismiss Sample" })
    #expect((dismiss.accessibilityFrame?().height ?? 0) >= 24)
    let pressed = dismiss.accessibilityPerformPress?()
    #expect(pressed == true)
    #expect(dismissals == 1 && opens == 0)
}
