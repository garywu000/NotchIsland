import AppKit
import IslandCore
import IslandPlatform
import SwiftUI

/// The island's rendering panel lives on a private sticky Space. Keep drag
/// routing on an ordinary AppKit panel that is ordered in only during a drag.
final class ShelfDropPanel: NSPanel, NSDraggingDestination {
    weak var controller: IslandController?
    private var sequence: Int?
    private var payload: ShelfService.DropPayload?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(controller: IslandController) {
        self.controller = controller
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: controller.panel.level.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        backgroundColor = .black
        // Keep a real drag hit surface over transparent bezel and card pixels.
        alphaValue = 0.08
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        registerForDraggedTypes(ShelfService.acceptedDragTypes)
    }

    func show(covering region: CGRect) {
        if frame != region { setFrame(region, display: true) }
        if !isVisible { orderFrontRegardless() }
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sequence = nil
        return draggingUpdated(sender)
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        controller?.recordNativeShelfDrag()
        guard canAccept(sender), let controller else {
            controller?.cancelDrop(allowReentry: true)
            return []
        }
        if sequence != sender.draggingSequenceNumber {
            sequence = sender.draggingSequenceNumber
            payload = controller.hub.shelf.dropPayload(of: sender.draggingPasteboard)
        }
        guard let payload else { return [] }
        let point = convertPoint(toScreen: sender.draggingLocation)
        controller.enterShelfDrop(preview: payload.preview, kinds: payload.kinds, at: point)
        controller.updateDropHover(at: point)
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        sequence = nil
        payload = nil
        controller?.cancelDrop(allowReentry: true)
    }

    func draggingEnded(_ sender: NSDraggingInfo) {
        sequence = nil
        payload = nil
        controller?.cancelDrop()
    }

    func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { canAccept(sender) }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard canAccept(sender), let controller,
              let payload = payload ?? controller.hub.shelf.dropPayload(of: sender.draggingPasteboard) else { return false }
        defer { self.payload = nil }
        let point = convertPoint(toScreen: sender.draggingLocation)
        return controller.acceptShelfDrop(payload, action: controller.actionAtDropPoint(point))
    }

    private func canAccept(_ sender: NSDraggingInfo) -> Bool {
        guard let controller, sender.draggingSource == nil,
              !sender.draggingSourceOperationMask.intersection([.copy, .generic]).isEmpty else { return false }
        return controller.isShelfDropPoint(convertPoint(toScreen: sender.draggingLocation))
            && sender.draggingPasteboard.availableType(from: ShelfService.acceptedDragTypes) != nil
    }
}
