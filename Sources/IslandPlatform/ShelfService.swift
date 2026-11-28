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
        for url in shelf.add(urls) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 96, height: 96),
                                                       scale: 2, representationTypes: .all)
            requests[url] = request
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
                let cgImage = representation?.cgImage
                Task { @MainActor [weak self] in
                    guard let self, self.requests[url] === request else { return }
                    self.requests[url] = nil
                    if let cgImage { self.thumbnails[url] = NSImage(cgImage: cgImage, size: .zero) }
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

/// Follows an external left-button press through AppKit's drag loop. AppKit
/// validates the actual pasteboard when its drag session reaches the destination.
@MainActor
public final class FileDragWatcher {
    private var timer: Timer?
    private var pendingEnd: Task<Void, Never>?
    private var pressPoint = CGPoint.zero
    private var lastDragPoint: CGPoint?
    private let update: @MainActor (CGPoint?) -> Void

    public init(update: @escaping @MainActor (CGPoint?) -> Void) { self.update = update }

    public func begin() {
        guard timer == nil else { return }
        pendingEnd?.cancel()
        pendingEnd = nil
        pressPoint = NSEvent.mouseLocation
        lastDragPoint = nil
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func poll() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            timer?.invalidate()
            timer = nil
            // Finder's mouse-up can precede AppKit's performDragOperation.
            pendingEnd = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                self?.pendingEnd = nil
                self?.update(nil)
            }
            return
        }
        let point = NSEvent.mouseLocation
        guard point != lastDragPoint else { return }
        guard lastDragPoint != nil || hypot(point.x - pressPoint.x, point.y - pressPoint.y) >= 4 else { return }
        lastDragPoint = point
        update(point)
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        pendingEnd?.cancel()
        pendingEnd = nil
    }
}
