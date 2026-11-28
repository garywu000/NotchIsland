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
///
/// Every click and text selection starts a press, so the watcher stays cheap until a real file
/// drag begins: it checks the drag pasteboard at 10 Hz and only follows the pointer at 60 Hz once
/// that pasteboard has changed since the press and carries files.
@MainActor
public final class FileDragWatcher {
    private var timer: Timer?
    private var pendingEnd: Task<Void, Never>?
    private var pressPoint = CGPoint.zero
    private var lastDragPoint: CGPoint?
    private var pressChangeCount = 0
    private var fileDragActive = false
    private let dragPasteboard = NSPasteboard(name: .drag)
    private let update: @MainActor (CGPoint?) -> Void

    /// What the drop panel accepts today. File promises (Mail, Photos, Safari images) come with the shelf redesign.
    static let fileTypes: [NSPasteboard.PasteboardType] = [.fileURL]

    public init(update: @escaping @MainActor (CGPoint?) -> Void) { self.update = update }

    public func begin() {
        guard timer == nil else { return }
        pendingEnd?.cancel()
        pendingEnd = nil
        pressPoint = NSEvent.mouseLocation
        lastDragPoint = nil
        pressChangeCount = dragPasteboard.changeCount
        fileDragActive = false
        schedule(interval: 1.0 / 10)
    }

    private func schedule(interval: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = interval / 4
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func poll() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            timer?.invalidate()
            timer = nil
            guard fileDragActive else { return }   // an ordinary click or drag: nothing was shown
            fileDragActive = false
            // Finder's mouse-up can precede AppKit's performDragOperation.
            pendingEnd = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                self?.pendingEnd = nil
                self?.update(nil)
            }
            return
        }
        if !fileDragActive {
            guard dragPasteboard.changeCount != pressChangeCount,
                  dragPasteboard.availableType(from: Self.fileTypes) != nil else { return }
            fileDragActive = true
            schedule(interval: 1.0 / 60)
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
        fileDragActive = false
        pendingEnd?.cancel()
        pendingEnd = nil
    }
}
