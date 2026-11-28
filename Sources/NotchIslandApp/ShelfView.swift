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
                if !service.shelf.files.isEmpty {
                    Button("Clear") { service.clear() }.buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            if service.shelf.files.isEmpty {
                Label("Drag files onto the notch", systemImage: "tray.and.arrow.down")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 58)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(service.shelf.files, id: \.self) { url in
                            VStack(spacing: 5) {
                                ZStack(alignment: .topTrailing) {
                                    Image(nsImage: service.thumbnails[url] ?? NSWorkspace.shared.icon(forFile: url.path))
                                        .resizable().aspectRatio(contentMode: .fit)
                                        .frame(width: 52, height: 48)
                                    Button { service.remove(url) } label: {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    }.buttonStyle(.plain).accessibilityLabel("Remove file")
                                }
                                Text(url.lastPathComponent).font(.system(size: 10))
                                    .lineLimit(1).frame(width: 76)
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.08)))
                            .onDrag {
                                controller.send(.backgroundTapped)
                                return NSItemProvider(object: url as NSURL)
                            }
                            .contextMenu {
                                Button("AirDrop…") { service.airDrop(url) }
                                Button("Remove from Shelf") { service.remove(url) }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 22)
    }
}

/// Native drop destination: reads only file URLs at the moment the user drops them.
struct ShelfDropView: NSViewRepresentable {
    let controller: IslandController

    func makeNSView(context: Context) -> Destination {
        let view = Destination()
        view.controller = controller
        view.registerForDraggedTypes([.fileURL])
        return view
    }

    func updateNSView(_ nsView: Destination, context: Context) { nsView.controller = controller }

    final class Destination: NSView {
        weak var controller: IslandController?

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard let controller, controller.presentation == .dropTarget,
                  controller.isOnIsland(NSEvent.mouseLocation),
                  sender.draggingPasteboard.types?.contains(.fileURL) == true else { return [] }
            return .copy
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard draggingUpdated(sender) == .copy, let controller else { return false }
            let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            guard !urls.isEmpty else { return false }
            controller.hub.shelf.add(urls)
            controller.send(.filesDropped)
            return true
        }
    }
}
