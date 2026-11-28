import AppKit
import IslandPlatform
import SwiftUI

/// AppKit drag source shared by the screenshot strip and its transient thumbnail.
struct ScreenshotDragSource: NSViewRepresentable {
    let urls: Set<URL>
    let service: ScreenshotService
    var onDragBegan: () -> Void = {}
    var onClick: (NSEvent.ModifierFlags) -> Void = { _ in }

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.configuration = self
        return view
    }
    func updateNSView(_ view: DragView, context: Context) { view.configuration = self }

    final class DragView: NSView, NSDraggingSource {
        var configuration: ScreenshotDragSource?
        private var downPoint: NSPoint?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { downPoint = event.locationInWindow }
        override func mouseDragged(with event: NSEvent) {
            guard let downPoint, let configuration,
                  hypot(event.locationInWindow.x - downPoint.x, event.locationInWindow.y - downPoint.y) >= 3 else { return }
            self.downPoint = nil
            let items = configuration.service.dragItems(for: configuration.urls)
            guard !items.isEmpty else { return }
            let location = convert(event.locationInWindow, from: nil)
            for (index, item) in items.enumerated() {
                let offset = CGFloat(min(index, 4)) * 4
                item.draggingFrame = NSRect(x: location.x - 42 + offset, y: location.y - 26 - offset, width: 84, height: 52)
            }
            beginDraggingSession(with: items, event: event, source: self)
            configuration.onDragBegan()
        }
        override func mouseUp(with event: NSEvent) {
            guard downPoint != nil else { return }
            downPoint = nil
            configuration?.onClick(event.modifierFlags)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }
    }
}
