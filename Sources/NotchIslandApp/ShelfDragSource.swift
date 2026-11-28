import AppKit
import IslandPlatform
import SwiftUI

/// An overlay that distinguishes selection clicks from native multi-item drags.
struct ShelfDragSource: NSViewRepresentable {
    let itemID: UUID
    let service: ShelfService
    let onDragBegan: () -> Void
    let onClick: (NSEvent.ModifierFlags) -> Void

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.configuration = self
        return view
    }

    func updateNSView(_ nsView: DragView, context: Context) {
        nsView.configuration = self
    }

    final class DragView: NSView, NSDraggingSource {
        var configuration: ShelfDragSource?
        private var downPoint: NSPoint?
        private var draggedIDs: [UUID] = []
        private var dragService: ShelfService?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            downPoint = event.locationInWindow
        }

        override func mouseDragged(with event: NSEvent) {
            guard let downPoint, let configuration,
                  hypot(event.locationInWindow.x - downPoint.x, event.locationInWindow.y - downPoint.y) >= 3 else { return }
            self.downPoint = nil
            let service = configuration.service
            let items = service.draggingItems(for: configuration.itemID)
            guard !items.isEmpty else { return }
            draggedIDs = service.shelf.dragSet(for: configuration.itemID).filter { !$0.isMissing }.map(\.id)
            dragService = service
            let location = convert(event.locationInWindow, from: nil)
            for (index, item) in items.enumerated() {
                let offset = CGFloat(min(index, 4)) * 4
                let frame = NSRect(x: location.x - 32 + offset, y: location.y - 32 - offset, width: 64, height: 64)
                item.draggingFrame = frame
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

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragService?.dragEnded(ids: draggedIDs, operation: operation)
            draggedIDs = []
            dragService = nil
        }
    }
}
