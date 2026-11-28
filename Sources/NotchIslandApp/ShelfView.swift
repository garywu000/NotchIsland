import AppKit
import IslandCore
import IslandPlatform
import SwiftUI

struct ShelfView: View {
    let controller: IslandController
    var service: ShelfService { controller.hub.shelf }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("File Shelf").font(.system(size: 13, weight: .semibold))
                Spacer()
                if !service.shelf.items.isEmpty {
                    Button("Clear") { service.clear() }.buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            if service.shelf.items.isEmpty {
                Label("Drag files onto the notch", systemImage: "tray.and.arrow.down")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 58)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(service.shelf.items) { item in
                            VStack(spacing: 5) {
                                ZStack(alignment: .topTrailing) {
                                    Image(nsImage: service.thumbnail(for: item))
                                        .resizable().aspectRatio(contentMode: .fit)
                                        .frame(width: 52, height: 48)
                                    Button { service.remove([item.id]) } label: {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    }.buttonStyle(.plain).accessibilityLabel("Remove file")
                                }
                                Text(item.displayName).font(.system(size: 10))
                                    .lineLimit(1).frame(width: 76)
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.08)))
                            .onDrag {
                                controller.send(.backgroundTapped)
                                return NSItemProvider(object: item.url as NSURL)
                            }
                            .contextMenu {
                                Button("AirDrop…") { service.airDrop([item.id]) }
                                Button("Remove from Shelf") { service.remove([item.id]) }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 22)
    }
}

/// The island's rendering panel lives on a private sticky Space. Keep drag
/// routing on an ordinary AppKit panel that is ordered in only during a drag.
final class ShelfDropPanel: NSPanel, NSDraggingDestination {
    weak var controller: IslandController?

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

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        controller?.recordNativeShelfDrag()
        guard canAccept(sender), let controller else {
            controller?.leaveShelfDrop()
            return []
        }
        controller.dropPreview = controller.hub.shelf.preview(of: sender.draggingPasteboard)
        controller.enterShelfDrop()
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) { controller?.leaveShelfDrop() }

    func draggingEnded(_ sender: NSDraggingInfo) { controller?.leaveShelfDrop() }

    func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { canAccept(sender) }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard canAccept(sender), let controller else { return false }
        return controller.acceptShelfDrop(pasteboard: sender.draggingPasteboard)
    }

    private func canAccept(_ sender: NSDraggingInfo) -> Bool {
        guard let controller, sender.draggingSource == nil,
              !sender.draggingSourceOperationMask.intersection([.copy, .generic]).isEmpty else { return false }
        return controller.isShelfDropPoint(convertPoint(toScreen: sender.draggingLocation))
            && sender.draggingPasteboard.availableType(from: ShelfService.acceptedDragTypes) != nil
    }
}
