import AppKit
import IslandCore
@preconcurrency import QuickLookThumbnailing

@MainActor @Observable
public final class ShelfService {
    public private(set) var shelf = FileShelf()
    public private(set) var thumbnails: [URL: NSImage] = [:]
    @ObservationIgnored private var requests: [URL: QLThumbnailGenerator.Request] = [:]

    public init() {}

    public func add(_ urls: [URL]) {
        let previous = Set(shelf.files)
        shelf.add(urls)
        for url in shelf.files where !previous.contains(url) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 96, height: 96),
                                                       scale: 2, representationTypes: .all)
            requests[url] = request
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
                guard let cgImage = representation?.cgImage else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.requests[url] === request else { return }
                    self.requests[url] = nil
                    self.thumbnails[url] = NSImage(cgImage: cgImage, size: .zero)
                }
            }
        }
    }

    public func remove(_ url: URL) {
        if let request = requests.removeValue(forKey: url) {
            QLThumbnailGenerator.shared.cancel(request)
        }
        thumbnails[url] = nil
        shelf.remove(url)
    }

    public func clear() {
        for url in shelf.files { remove(url) }
    }

    public func airDrop(_ url: URL) {
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: [url])
    }
}

/// Observes only the drag pasteboard, only during a mouse press that began outside the island.
@MainActor
public final class FileDragWatcher {
    private var timer: Timer?
    private var initialChangeCount = 0
    private let update: @MainActor (CGPoint?) -> Void

    public init(update: @escaping @MainActor (CGPoint?) -> Void) { self.update = update }

    public func begin() {
        guard timer == nil, NSEvent.pressedMouseButtons != 0 else { return }
        initialChangeCount = NSPasteboard(name: .drag).changeCount
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func poll() {
        guard NSEvent.pressedMouseButtons != 0 else {
            stop()
            // Let the destination receive performDragOperation before cancelling the presentation.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.timer == nil else { return }
                self.update(nil)
            }
            return
        }
        let drag = NSPasteboard(name: .drag)
        let isFileDrag = drag.changeCount != initialChangeCount && drag.types?.contains(.fileURL) == true
        update(isFileDrag ? NSEvent.mouseLocation : nil)
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }
}
