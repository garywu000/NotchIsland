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

    public init(store: ShelfStore = ShelfStore(), defaults: UserDefaults = .standard, resolveInBackground: Bool = false) {
        self.store = store
        self.defaults = defaults
        removeAfterDragOut = defaults.bool(forKey: "ShelfRemoveAfterDragOut")
        shelf.add(store.load(resolveFiles: !resolveInBackground))
        if resolveInBackground { refreshMissingInBackground() }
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

    private func webURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }

    public func preview(of pasteboard: NSPasteboard) -> ShelfDropPreview? {
        actionPreview(of: pasteboard)?.preview
    }

    public func actionPreview(of pasteboard: NSPasteboard) -> (preview: ShelfDropPreview, kinds: Set<DropItemKind>)? {
        dropPayload(of: pasteboard).map { ($0.preview, $0.kinds) }
    }

    public func dropPayload(of pasteboard: NSPasteboard) -> DropPayload? {
        dropPayload(items: pasteboard.pasteboardItems ?? [])
    }

    public func actionKinds(for items: [ShelfItem], allowTextFile: Bool = true) -> Set<DropItemKind> {
        Set(items.map { item in
            switch item.kind {
            case .image: .image
            case .text: .text
            case .link: .link
            case .file, .promisedFile: Self.actionKind(of: item.url, allowTextFile: allowTextFile && items.count == 1)
            }
        })
    }

    private static let imageExtensions: Set<String> = [
        "png", "tif", "tiff", "jpg", "jpeg", "heic", "heif", "gif", "bmp", "webp", "avif", "jp2", "ico", "icns",
    ]

    private static func actionKind(of url: URL, allowTextFile: Bool) -> DropItemKind {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { return .folder }
        let ext = url.pathExtension.lowercased()
        if allowTextFile, ["txt", "md"].contains(ext) { return .text }
        if ext == "pdf" { return .pdf }
        if imageExtensions.contains(ext) { return .image }
        return actionKind(for: UTType(filenameExtension: ext), allowTextFile: false)
    }

    private static func actionKind(for type: UTType?, allowTextFile: Bool) -> DropItemKind {
        guard let type else { return .file }
        if type.conforms(to: .folder) { return .folder }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .pdf) { return .pdf }
        if allowTextFile, let ext = type.preferredFilenameExtension, ["txt", "md"].contains(ext) { return .text }
        return .file
    }

    @MainActor
    public struct DropPayload {
        public let preview: ShelfDropPreview
        public let kinds: Set<DropItemKind>
        fileprivate let items: [DropRepresentation]
    }

    fileprivate enum DropRepresentation {
        case file(URL)
        case promise(any ShelfPromiseReceiver, [UTType?])
        case raw(NSPasteboardItem, DropItemKind)
    }

    private func resolve(_ items: [NSPasteboardItem],
                         wrapPromise: @MainActor (NSFilePromiseReceiver) -> any ShelfPromiseReceiver) -> [DropRepresentation] {
        items.compactMap { item in
            if let value = item.string(forType: .fileURL), let url = URL(string: value), url.isFileURL {
                return .file(url)
            }
            for identifier in NSFilePromiseReceiver.readableDraggedTypes {
                let type = NSPasteboard.PasteboardType(identifier)
                if let propertyList = item.propertyList(forType: type),
                   let receiver = NSFilePromiseReceiver(pasteboardPropertyList: propertyList, ofType: type) {
                    let types = receiver.fileTypes.map { UTType($0) }
                    return .promise(wrapPromise(receiver), types.isEmpty ? [nil] : types)
                }
            }
            return rawKind(item).map { .raw(item, $0) }
        }
    }

    func preview(items: [NSPasteboardItem]) -> ShelfDropPreview? {
        dropPayload(items: items)?.preview
    }

    func dropPayload(items: [NSPasteboardItem],
                     wrapPromise: @MainActor (NSFilePromiseReceiver) -> any ShelfPromiseReceiver = NativeShelfPromiseReceiver.init) -> DropPayload? {
        let resolved = resolve(items, wrapPromise: wrapPromise)
        guard !resolved.isEmpty else { return nil }
        let count = resolved.reduce(0) { count, item in
            if case let .promise(_, types) = item { return count + types.count }
            return count + 1
        }
        var kinds: Set<DropItemKind> = []
        var representations: Set<ShelfItem.Kind> = []
        for item in resolved {
            switch item {
            case let .file(url):
                representations.insert(.file)
                kinds.insert(Self.actionKind(of: url, allowTextFile: count == 1))
            case let .promise(_, types):
                representations.insert(.promisedFile)
                kinds.formUnion(types.map { Self.actionKind(for: $0, allowTextFile: count == 1) })
            case let .raw(_, kind):
                kinds.insert(kind)
                switch kind {
                case .image: representations.insert(.image)
                case .link: representations.insert(.link)
                default: representations.insert(.text)
                }
            }
        }
        let dominant = [.file, .promisedFile, .image, .link, .text].first(where: representations.contains) ?? .file
        return DropPayload(preview: .init(count: count, kind: dominant), kinds: kinds, items: resolved)
    }

    private func rawKind(_ item: NSPasteboardItem) -> DropItemKind? {
        if item.types.contains(.png) || item.types.contains(.tiff) { return .image }
        if webURL(item.string(forType: .URL)) != nil { return .link }
        return item.types.contains(.string) ? .text : nil
    }

    private enum RawDrop: Sendable {
        case image(Data), link(URL), text(String)
    }

    @discardableResult
    public func accept(_ pasteboard: NSPasteboard) async -> Int {
        addItems(await materialize(pasteboard))
    }

    /// Read the drag's representations before suspending so they survive AppKit ending the drag.
    public func materialize(_ pasteboard: NSPasteboard) async -> [ShelfItem] {
        guard let payload = dropPayload(of: pasteboard) else { return [] }
        return await materialize(payload)
    }

    public func materialize(_ payload: DropPayload) async -> [ShelfItem] {
        await materialize(payload.items)
    }

    func accept(fileURLs: [URL], items: [NSPasteboardItem]) async -> Int {
        let resolved = resolve(items, wrapPromise: NativeShelfPromiseReceiver.init)
        let represented = Set(resolved.compactMap { item -> URL? in
            if case let .file(url) = item { return url.standardizedFileURL }
            return nil
        })
        let additional = fileURLs.filter { !represented.contains($0.standardizedFileURL) }.map(DropRepresentation.file)
        return addItems(await materialize(additional + resolved))
    }

    private func materialize(_ resolved: [DropRepresentation]) async -> [ShelfItem] {
        var materialized = Array(repeating: [ShelfItem](), count: resolved.count)
        var promises: [any ShelfPromiseReceiver] = []
        var promiseIndices: [Int] = []
        var raw: [Int: RawDrop] = [:]
        for (index, item) in resolved.enumerated() {
            switch item {
            case let .file(url):
                materialized[index] = [fileItem(url)]
            case let .promise(receiver, _):
                promises.append(receiver)
                promiseIndices.append(index)
            case let .raw(item, kind):
                raw[index] = switch kind {
                case .image: (item.data(forType: .png) ?? item.data(forType: .tiff)).map(RawDrop.image)
                case .link: webURL(item.string(forType: .URL)).map(RawDrop.link)
                case .text: item.string(forType: .string).map(RawDrop.text)
                default: nil
                }
            }
        }
        for (index, items) in zip(promiseIndices, await materialize(promises: promises)) {
            materialized[index] = items
        }
        guard !raw.isEmpty else { return materialized.flatMap { $0 } }
        let captured = raw
        let prepared = await Task.detached {
            captured.sorted(by: { $0.key < $1.key }).compactMap { index, item -> (index: Int, data: Data, kind: ShelfItem.Kind, name: String, title: String)? in
                switch item {
                case let .image(data):
                    guard let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return nil }
                    return (index, png, .image, "Image.png", "Image.png")
                case let .link(url):
                    guard let data = try? PropertyListSerialization.data(fromPropertyList: ["URL": url.absoluteString],
                                                                         format: .xml, options: 0) else { return nil }
                    return (index, data, .link, "Link.webloc", (url.host ?? "") + url.path)
                case let .text(text):
                    // Avoid splitting a UTF-8 scalar at the byte cap.
                    var data = Data(text.utf8.prefix(1_000_000))
                    while String(data: data, encoding: .utf8) == nil { data.removeLast() }
                    return (index, data, .text, "Text.txt", "“\(text.prefix(40))”")
                }
            }
        }.value
        for item in prepared {
            if let saved = await saveOwned(item.data, kind: item.kind, name: item.name, displayName: item.title) {
                materialized[item.index] = [saved]
            }
        }
        return materialized.flatMap { $0 }
    }

    private func fileItem(_ url: URL) -> ShelfItem {
        let url = url.standardizedFileURL
        return ShelfItem(kind: .file, displayName: url.lastPathComponent, url: url,
                         isMissing: !FileManager.default.fileExists(atPath: url.path))
    }

    private func saveOwned(_ data: Data, kind: ShelfItem.Kind, name: String, displayName: String) async -> ShelfItem? {
        let id = UUID()
        do {
            let url = try store.makeCacheFolder(for: id).appendingPathComponent(name)
            try await Task.detached { try data.write(to: url, options: .atomic) }.value
            return ShelfItem(id: id, kind: kind, displayName: displayName, url: url)
        } catch {
            store.discardCacheFolder(for: id)
            return nil
        }
    }

    @discardableResult
    func accept(promises: [any ShelfPromiseReceiver], timeout: Duration = .seconds(30)) async -> Int {
        addItems(await materialize(promises: promises, timeout: timeout).flatMap { $0 })
    }

    private func materialize(promises: [any ShelfPromiseReceiver], timeout: Duration = .seconds(30)) async -> [[ShelfItem]] {
        guard !promises.isEmpty else { return [] }
        let stagingID = UUID()
        guard let staging = try? store.makeCacheFolder(for: stagingID) else { return [] }
        let (stream, continuation) = AsyncStream<(Int, URL?)>.makeStream()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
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
        for (index, receiver) in promises.enumerated() {
            receiver.receive(at: staging, queue: queue) { url in
                continuation.yield((index, url))
            }
        }
        var remaining = promises.map { max(1, $0.expectedCount) }
        var added = Array(repeating: [ShelfItem](), count: promises.count)
        for await (index, url) in stream {
            if let url, let item = await copyPromisedFile(url, from: staging) { added[index].append(item) }
            remaining[index] -= 1
            if remaining.allSatisfy({ $0 <= 0 }) { break }
        }
        return added
    }

    private func copyPromisedFile(_ url: URL, from staging: URL) async -> ShelfItem? {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard url.isFileURL,
              resolved.deletingLastPathComponent().path == staging.resolvingSymlinksInPath().standardizedFileURL.path else {
            return nil
        }
        let id = UUID()
        do {
            let folder = try store.makeCacheFolder(for: id)
            let destination = folder.appendingPathComponent(url.lastPathComponent)
            try await Task.detached { try FileManager.default.copyItem(at: resolved, to: destination) }.value
            return ShelfItem(id: id, kind: .promisedFile, displayName: url.lastPathComponent, url: destination)
        } catch {
            store.discardCacheFolder(for: id)
            return nil
        }
    }

    @discardableResult
    public func addItems(_ items: [ShelfItem]) -> Int {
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

    public var cacheDirectory: URL { store.cacheDirectory }
    /// Inputs a drop action made from a raw drag (an image, link or text) live in their own cache folder; once the
    /// action is done, one that didn't end up on the Shelf is removed (Codex 0.9.0 sweep #12). Never touches the
    /// user's own files: only a file directly inside the cache folder named for that item.
    public func discardTemporaryInputs(_ inputs: [ShelfItem]) {
        let onShelf = Set(shelf.items.map(\.id))
        for item in inputs where !onShelf.contains(item.id) {
            let folder = cacheDirectory.appendingPathComponent(item.id.uuidString, isDirectory: true).standardizedFileURL.path
            guard item.url.deletingLastPathComponent().standardizedFileURL.path == folder else { continue }
            store.discardCacheFolder(for: item.id)
        }
    }
    public var dropActionCacheDirectory: URL { cacheDirectory.appendingPathComponent("Drop Actions", isDirectory: true) }
    package var inventoryURL: URL { store.fileURL }

    /// Returns the new paths of outputs moved into Shelf-managed folders.
    @discardableResult
    public func addActionOutputs(_ urls: [URL]) -> [URL] {
        let cache = dropActionCacheDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        var items: [ShelfItem] = []
        var adopted: [URL] = []
        for url in urls where url.isFileURL {
            guard url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == cache else {
                items.append(fileItem(url))
                continue
            }
            let id = UUID()
            do {
                let folder = try store.makeCacheFolder(for: id)
                let destination = folder.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: destination)
                adopted.append(destination)
                items.append(.init(id: id, kind: .promisedFile, displayName: url.lastPathComponent, url: destination))
            } catch {
                store.discardCacheFolder(for: id)
                // Keep a reachable tile if the inventory or cache is temporarily unwritable.
                items.append(fileItem(url))
            }
        }
        addItems(items)
        return adopted
    }

    /// Includes attachments materialized for an action before they were ever added to the Shelf.
    public func relocationSnapshot(for inputs: [ShelfItem]) -> [ShelfItem] {
        let paths = Set(inputs.map { $0.url.standardizedFileURL.path })
        let existing = shelf.items.filter { paths.contains($0.url.standardizedFileURL.path) }
        let known = Set(existing.map { $0.url.standardizedFileURL.path })
        return existing + inputs.filter { $0.isOwnedByShelf && !known.contains($0.url.standardizedFileURL.path) }
    }

    /// Moving a cached Shelf item must leave its parent directory available for Undo.
    public func detachReferences(to urls: [URL]) -> [ShelfItem] {
        replaceReferences(removing: referenceIDs(for: urls), with: [])
    }

    private func referenceIDs(for urls: [URL]) -> Set<UUID> {
        let paths = Set(urls.map { $0.standardizedFileURL.path })
        return Set(shelf.items.filter { paths.contains($0.url.standardizedFileURL.path) }.map(\.id))
    }

    private func replaceReferences(removing ids: Set<UUID>, with items: [ShelfItem]) -> [ShelfItem] {
        let removed = shelf.remove(ids)
        for item in removed { invalidateThumbnail(item.id) }
        let added = shelf.add(items)
        if !removed.isEmpty || !added.isEmpty { store.save(shelf.items) }
        return removed
    }

    /// An in-place rename of an owned attachment keeps the cache folder's ID and ownership.
    public func addRelocationOutputs(_ outputs: [URL], token: UndoToken, references: [ShelfItem]) -> Set<UUID> {
        let originals = token.originalURLs
        let current = token.currentURLs
        var ownedByDestination: [String: ShelfItem] = [:]
        for (source, destination) in zip(originals, current) {
            guard source.deletingLastPathComponent().resolvingSymlinksInPath().path
                    == destination.deletingLastPathComponent().resolvingSymlinksInPath().path,
                  var item = references.first(where: { $0.isOwnedByShelf && $0.url.standardizedFileURL.path == source.path }) else {
                continue
            }
            item.url = destination
            item.displayName = destination.lastPathComponent
            item.isMissing = false
            ownedByDestination[destination.standardizedFileURL.path] = item
        }
        let items = outputs.map { ownedByDestination[$0.standardizedFileURL.path] ?? fileItem($0) }
        _ = replaceReferences(removing: referenceIDs(for: originals + outputs), with: items)
        return Set(items.map(\.id))
    }

    public func restoreRelocationReferences(_ originals: [ShelfItem], replacing outputs: Set<UUID>) {
        _ = replaceReferences(removing: outputs, with: originals)
    }

    public func available(_ ids: Set<UUID>) -> [ShelfItem] {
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

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// Bookmark resolution and existence checks can block on a stalled network share, so the app runs them on a
    /// background queue, one pass at a time, and applies a result only to an entry that hasn't changed meanwhile
    /// (Codex 0.9.0 sweep #10).
    public func refreshMissingInBackground() {
        guard refreshTask == nil else { return }
        let jobs = shelf.items.map { (item: $0, bookmark: store.bookmark(for: $0.id)) }
        guard !jobs.isEmpty else { return }
        refreshTask = Task { [weak self] in
            let results = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: jobs.map { ShelfStore.resolved($0.item, bookmark: $0.bookmark) })
                }
            }
            guard let self else { return }
            self.refreshTask = nil
            var changed = false
            for (job, result) in zip(jobs, results) {
                guard let current = self.shelf.items.first(where: { $0.id == job.item.id }), current.url == job.item.url else { continue }
                if job.item.kind == .file, result.bookmark != job.bookmark, self.store.bookmark(for: job.item.id) == job.bookmark {
                    self.store.setBookmark(result.bookmark, for: job.item.id)
                    changed = true
                }
                if current.url != result.item.url || current.isMissing != result.item.isMissing {
                    changed = true
                    self.invalidateThumbnail(current.id)
                    self.shelf.updateURL(current.id, result.item.url)
                    self.shelf.markMissing(current.id, result.item.isMissing)
                }
            }
            if changed { self.store.save(self.shelf.items) }
        }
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
