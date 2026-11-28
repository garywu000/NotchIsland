import AppKit
import IslandCore
import UniformTypeIdentifiers
@preconcurrency import QuickLookThumbnailing
@preconcurrency import Quartz

/// The native receiver and test doubles report one callback per promised file.
@MainActor
protocol ShelfPromiseReceiver {
    var expectedCount: Int { get }
    func receive(at destination: URL, queue: OperationQueue,
                 completion: @escaping @Sendable (URL?) -> Void)
}

@MainActor
private struct NativeShelfPromiseReceiver: ShelfPromiseReceiver {
    let receiver: NSFilePromiseReceiver

    var expectedCount: Int {
        max(1, receiver.fileNames.isEmpty ? receiver.fileTypes.count : receiver.fileNames.count)
    }

    func receive(at destination: URL, queue: OperationQueue,
                 completion: @escaping @Sendable (URL?) -> Void) {
        receiver.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: queue) { url, error in
            completion(error == nil ? url : nil)
        }
    }
}

@MainActor @Observable
public final class ShelfService {
    public private(set) var shelf = FileShelf()
    public private(set) var thumbnails: [UUID: NSImage] = [:]
    public var removeAfterDragOut: Bool {
        didSet { defaults.set(removeAfterDragOut, forKey: "ShelfRemoveAfterDragOut") }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: ShelfStore
    @ObservationIgnored private var requests: [UUID: QLThumbnailGenerator.Request] = [:]
    @ObservationIgnored private var failedThumbnails: Set<UUID> = []
    @ObservationIgnored private var thumbnailOrder: [UUID] = []
    @ObservationIgnored private var icons: [UTType: NSImage] = [:]
    @ObservationIgnored private let previewSource = ShelfPreviewSource()
    @ObservationIgnored private var sharingPicker: NSSharingServicePicker?
    @ObservationIgnored private var airDropService: NSSharingService?

    public static let acceptedDragTypes: [NSPasteboard.PasteboardType] =
        [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        + [.png, .tiff, .string, .URL]

    public init(store: ShelfStore = ShelfStore(), defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        removeAfterDragOut = defaults.bool(forKey: "ShelfRemoveAfterDragOut")
        shelf.add(store.load())
    }

    public func flush() { store.flush() }

    public func thumbnail(for item: ShelfItem) -> NSImage {
        if let image = thumbnails[item.id] {
            touchThumbnail(item.id)
            return image
        }
        if !item.isMissing, requests[item.id] == nil, !failedThumbnails.contains(item.id) {
            let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: 96, height: 96),
                                                       scale: 2, representationTypes: .all)
            requests[item.id] = request
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
                let cgImage = representation?.cgImage
                Task { @MainActor [weak self] in
                    guard let self, self.requests[item.id] === request else { return }
                    self.requests[item.id] = nil
                    guard let cgImage else { self.failedThumbnails.insert(item.id); return }
                    let size = CGSize(width: CGFloat(cgImage.width) / 2, height: CGFloat(cgImage.height) / 2)
                    self.thumbnails[item.id] = NSImage(cgImage: cgImage, size: size)
                    self.touchThumbnail(item.id)
                    if self.thumbnailOrder.count > 64 {
                        self.thumbnails.removeValue(forKey: self.thumbnailOrder.removeFirst())
                    }
                }
            }
        }
        let type: UTType = switch item.kind {
        case .image: .image
        case .text: .plainText
        case .link: .url
        case .file, .promisedFile: UTType(filenameExtension: item.url.pathExtension) ?? .item
        }
        if let icon = icons[type] { return icon }
        let icon = NSWorkspace.shared.icon(for: type)
        icons[type] = icon
        return icon
    }

    private func touchThumbnail(_ id: UUID) {
        thumbnailOrder.removeAll { $0 == id }
        thumbnailOrder.append(id)
    }

    private func invalidateThumbnail(_ id: UUID) {
        if let request = requests.removeValue(forKey: id) { QLThumbnailGenerator.shared.cancel(request) }
        thumbnails[id] = nil
        thumbnailOrder.removeAll { $0 == id }
        failedThumbnails.remove(id)
    }

    private func fileURLs(in pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter(\.isFileURL)
    }

    private func promiseReceivers(in pasteboard: NSPasteboard) -> [NSFilePromiseReceiver] {
        pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
    }

    private func webURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }

    public func preview(of pasteboard: NSPasteboard) -> ShelfDropPreview? {
        let files = fileURLs(in: pasteboard)
        if !files.isEmpty { return .init(count: files.count, kind: .file) }
        let promises = promiseReceivers(in: pasteboard)
        if !promises.isEmpty {
            return .init(count: promises.reduce(0) { $0 + max(1, $1.fileTypes.count) }, kind: .promisedFile)
        }
        return preview(items: pasteboard.pasteboardItems ?? [])
    }

    func preview(items: [NSPasteboardItem]) -> ShelfDropPreview? {
        let imageCount = items.filter { $0.types.contains(.png) || $0.types.contains(.tiff) }.count
        if imageCount > 0 { return .init(count: imageCount, kind: .image) }
        let links = items.filter { webURL($0.string(forType: .URL)) != nil }.count
        if links > 0 { return .init(count: links, kind: .link) }
        let texts = items.filter { $0.types.contains(.string) }.count
        return texts > 0 ? .init(count: texts, kind: .text) : nil
    }

    @discardableResult
    public func accept(_ pasteboard: NSPasteboard) async -> Int {
        let files = fileURLs(in: pasteboard)
        if !files.isEmpty { return await accept(fileURLs: files, items: []) }
        let promises = promiseReceivers(in: pasteboard)
        if !promises.isEmpty { return await accept(promises: promises.map { NativeShelfPromiseReceiver(receiver: $0) }) }
        return await accept(fileURLs: [], items: pasteboard.pasteboardItems ?? [])
    }

    // Process the captured pasteboard representations separately from the pasteboard server.
    func accept(fileURLs: [URL], items: [NSPasteboardItem]) async -> Int {
        if !fileURLs.isEmpty {
            await Task.yield()
            return addItems(fileURLs.map(fileItem))
        }
        let images = items.filter { $0.types.contains(.png) || $0.types.contains(.tiff) }
        if !images.isEmpty {
            let data = images.compactMap { item -> Data? in
                item.data(forType: .png) ?? item.data(forType: .tiff)
            }
            await Task.yield()
            return addItems(data.compactMap { data in
                guard let bitmap = NSBitmapImageRep(data: data),
                      let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
                return saveOwned(png, kind: .image, name: "Image.png", displayName: "Image.png")
            })
        }
        let links = items.compactMap { webURL($0.string(forType: .URL)) }
        if !links.isEmpty {
            await Task.yield()
            return addItems(links.compactMap { url in
                guard let data = try? PropertyListSerialization.data(fromPropertyList: ["URL": url.absoluteString],
                                                                      format: .xml, options: 0) else { return nil }
                return saveOwned(data, kind: .link, name: "Link.webloc", displayName: (url.host ?? "") + url.path)
            })
        }
        let texts = items.compactMap { $0.string(forType: .string) }
        await Task.yield()
        return addItems(texts.compactMap { text in
            let bytes = text.utf8.prefix(1_000_000)
            // Avoid splitting a UTF-8 scalar at the byte cap.
            var data = Data(bytes)
            while String(data: data, encoding: .utf8) == nil { data.removeLast() }
            return saveOwned(data, kind: .text, name: "Text.txt", displayName: "“\(text.prefix(40))”")
        })
    }

    private func fileItem(_ url: URL) -> ShelfItem {
        let url = url.standardizedFileURL
        return ShelfItem(kind: .file, displayName: url.lastPathComponent, url: url,
                         isMissing: !FileManager.default.fileExists(atPath: url.path))
    }

    private func saveOwned(_ data: Data, kind: ShelfItem.Kind, name: String, displayName: String) -> ShelfItem? {
        let id = UUID()
        do {
            let url = try store.makeCacheFolder(for: id).appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            return ShelfItem(id: id, kind: kind, displayName: displayName, url: url)
        } catch {
            store.discardCacheFolder(for: id)
            return nil
        }
    }

    @discardableResult
    func accept(promises: [any ShelfPromiseReceiver], timeout: Duration = .seconds(30)) async -> Int {
        guard !promises.isEmpty else { return 0 }
        let stagingID = UUID()
        guard let staging = try? store.makeCacheFolder(for: stagingID) else { return 0 }
        let (stream, continuation) = AsyncStream<URL?>.makeStream()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let expected = promises.reduce(0) { $0 + max(1, $1.expectedCount) }
        let deadline = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            continuation.finish()
        }
        defer {
            deadline.cancel()
            continuation.finish()
            queue.cancelAllOperations()
            store.discardCacheFolder(for: stagingID)
        }
        for receiver in promises {
            receiver.receive(at: staging, queue: queue) { url in
                continuation.yield(url)
            }
        }
        var added: [ShelfItem] = []
        var completed = 0
        for await url in stream {
            if let url, let item = copyPromisedFile(url, from: staging) { added.append(item) }
            completed += 1
            if completed >= expected { break }
        }
        return addItems(added)
    }

    private func copyPromisedFile(_ url: URL, from staging: URL) -> ShelfItem? {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard url.isFileURL,
              resolved.deletingLastPathComponent().path == staging.resolvingSymlinksInPath().standardizedFileURL.path else {
            return nil
        }
        let id = UUID()
        do {
            let folder = try store.makeCacheFolder(for: id)
            let destination = folder.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.copyItem(at: resolved, to: destination)
            return ShelfItem(id: id, kind: .promisedFile, displayName: url.lastPathComponent, url: destination)
        } catch {
            store.discardCacheFolder(for: id)
            return nil
        }
    }

    private func addItems(_ items: [ShelfItem]) -> Int {
        let added = shelf.add(items)
        if !added.isEmpty { store.save(shelf.items) }
        return added.count
    }

    public func add(fileURLs: [URL]) {
        _ = addItems(fileURLs.filter(\.isFileURL).map(fileItem))
    }

    public func remove(_ ids: Set<UUID>) {
        let removed = shelf.remove(ids)
        for item in removed {
            invalidateThumbnail(item.id)
        }
        if !removed.isEmpty { store.deferDeletion(of: removed, remaining: shelf.items, immediately: true) }
    }

    public func clear() { remove(Set(shelf.items.map(\.id))) }
    public func select(_ id: UUID, gesture: ShelfSelectionGesture) { shelf.select(id, gesture: gesture) }
    public func selectAll() { shelf.selectAll() }
    public func deselectAll() { shelf.deselectAll() }

    private func available(_ ids: Set<UUID>) -> [ShelfItem] {
        shelf.items.filter { ids.contains($0.id) && !$0.isMissing }
    }

    public func open(_ ids: Set<UUID>) {
        for item in available(ids) { NSWorkspace.shared.open(item.url) }
    }

    public func reveal(_ ids: Set<UUID>) {
        NSWorkspace.shared.activateFileViewerSelecting(available(ids).map(\.url))
    }

    public func copy(_ ids: Set<UUID>) {
        let items = available(ids)
        guard !items.isEmpty else { return }
        let writers: [NSPasteboardItem] = items.map { item in
            let writer = NSPasteboardItem()
            writer.setString(item.url.absoluteString, forType: .fileURL)
            if item.kind == .text, let text = try? String(contentsOf: item.url, encoding: .utf8) {
                writer.setString(text, forType: .string)
            } else if item.kind == .link,
                      let data = try? Data(contentsOf: item.url),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String],
                      let link = plist["URL"] {
                writer.setString(link, forType: .string)
                writer.setString(link, forType: .URL)
            }
            return writer
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(writers)
    }

    public func share(_ ids: Set<UUID>, from view: NSView, rect: NSRect) {
        let urls = available(ids).map(\.url)
        guard !urls.isEmpty else { return }
        let picker = NSSharingServicePicker(items: urls)
        sharingPicker = picker
        picker.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }

    public func airDrop(_ ids: Set<UUID>) {
        let urls = available(ids).map(\.url)
        guard !urls.isEmpty else { return }
        airDropService = NSSharingService(named: .sendViaAirDrop)
        airDropService?.perform(withItems: urls)
    }

    public func quickLook(_ ids: Set<UUID>) {
        let urls = available(ids).map(\.url)
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        previewSource.urls = urls
        panel.dataSource = previewSource
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
        panel.makeKeyAndOrderFront(nil)
    }

    public func draggingItems(for id: UUID) -> [NSDraggingItem] {
        shelf.dragSet(for: id).filter { !$0.isMissing }.map { item in
            let dragging = NSDraggingItem(pasteboardWriter: item.url as NSURL)
            dragging.setDraggingFrame(NSRect(x: 0, y: 0, width: 64, height: 64), contents: thumbnail(for: item))
            return dragging
        }
    }

    public func dragEnded(ids: [UUID], operation: NSDragOperation) {
        guard removeAfterDragOut, !operation.isEmpty else { return }
        let removed = shelf.remove(Set(ids))
        guard !removed.isEmpty else { return }
        for item in removed { invalidateThumbnail(item.id) }
        store.deferDeletion(of: removed, remaining: shelf.items)
    }

    public func refreshMissing() {
        var changed = false
        for item in shelf.items {
            let (resolved, bookmarkChanged) = store.resolveForRefresh(item)
            changed = changed || bookmarkChanged
            if item != resolved {
                changed = true
                invalidateThumbnail(item.id)
                shelf.updateURL(item.id, resolved.url)
                shelf.markMissing(item.id, resolved.isMissing)
            }
        }
        // Persist renewed bookmarks even when the resolved path did not change.
        if changed { store.save(shelf.items) }
    }
}

@MainActor
private final class ShelfPreviewSource: NSObject, @preconcurrency QLPreviewPanelDataSource {
    var urls: [URL] = []
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        urls[index] as NSURL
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

    /// Keep the watcher and native drop target in sync.
    static let fileTypes = ShelfService.acceptedDragTypes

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
