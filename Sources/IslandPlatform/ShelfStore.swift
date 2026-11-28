import Foundation
import IslandCore

/// Persists references and owns only files underneath the shelf cache directory.
@MainActor
public final class ShelfStore {
    private struct Record: Codable {
        var id: UUID
        var kind: ShelfItem.Kind
        var displayName: String
        var dateAdded: Date
        var bookmark: Data?
        var lastKnownURL: URL?
        var cachePath: String?
    }

    private let directory: URL
    public let cacheDirectory: URL
    private var bookmarks: [UUID: Data] = [:]
    private var pending: [ShelfItem]?
    private var writeTask: Task<Void, Never>?
    private var lastWrite: ContinuousClock.Instant?

    public init(directory: URL? = nil, cacheDirectory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchIsland", isDirectory: true)
        // A caller injecting a support directory must not accidentally sweep the live application's cache.
        self.cacheDirectory = cacheDirectory ?? directory?.appendingPathComponent("Cache", isDirectory: true)
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("dev.notchisland.app/Shelf", isDirectory: true)
    }

    private var fileURL: URL { directory.appendingPathComponent("Shelf.json") }

    public func load() -> [ShelfItem] {
        let fm = FileManager.default
        bookmarks.removeAll()
        guard fm.fileExists(atPath: fileURL.path) else {
            sweep(keeping: [])
            return []
        }
        do {
            let records = try JSONDecoder().decode([Record].self, from: Data(contentsOf: fileURL))
            var items: [ShelfItem] = []
            var changed = false
            for record in records {
                let url: URL
                if record.kind == .file {
                    if let bookmark = record.bookmark { bookmarks[record.id] = bookmark }
                    guard let lastKnownURL = record.lastKnownURL, lastKnownURL.isFileURL else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    url = lastKnownURL
                } else {
                    guard let path = record.cachePath,
                          let owned = cacheURL(path: path, id: record.id) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    url = owned
                }
                var item = ShelfItem(id: record.id, kind: record.kind, displayName: record.displayName,
                                     url: url, dateAdded: record.dateAdded)
                if item.kind == .file {
                    let previousBookmark = bookmarks[item.id]
                    item = resolve(item)
                    changed = changed || previousBookmark != bookmarks[item.id] || item.url != url
                } else {
                    item.isMissing = !fm.fileExists(atPath: url.path)
                }
                items.append(item)
            }
            sweep(keeping: Set(items.filter(\.isOwnedByShelf).map(\.id)))
            if changed { save(items) }
            return items
        } catch {
            let corrupt = directory.appendingPathComponent("Shelf.corrupt.json")
            try? fm.removeItem(at: corrupt)
            try? fm.moveItem(at: fileURL, to: corrupt)
            bookmarks.removeAll()
            sweep(keeping: [])
            return []
        }
    }

    /// Retain the original bookmark even while its target is unavailable.
    public func resolve(_ item: ShelfItem) -> ShelfItem {
        var result = item
        if item.kind == .file, let data = bookmarks[item.id] {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                result.url = url
                result.isMissing = false
                if stale { bookmarks[item.id] = (try? url.bookmarkData(options: [])) ?? data }
                return result
            }
            result.isMissing = true
            return result
        }
        result.isMissing = !FileManager.default.fileExists(atPath: item.url.path)
        if item.kind == .file, !result.isMissing {
            bookmarks[item.id] = try? item.url.bookmarkData(options: [])
        }
        return result
    }

    /// Coalesce mutations into one atomic write per half second.
    public func save(_ items: [ShelfItem]) {
        pending = items
        // Capture bookmarks immediately so a rename before the scheduled write is recoverable.
        for item in items where item.kind == .file && bookmarks[item.id] == nil {
            bookmarks[item.id] = try? item.url.bookmarkData(options: [])
        }
        guard writeTask == nil else { return }
        let now = ContinuousClock.now
        if let lastWrite, now < lastWrite.advanced(by: .milliseconds(500)) {
            let deadline = lastWrite.advanced(by: .milliseconds(500))
            writeTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                self?.writeTask = nil
                self?.writePending()
            }
        } else {
            writePending()
        }
    }

    /// Flush the latest snapshot on normal application termination.
    public func flush() {
        writeTask?.cancel()
        writeTask = nil
        writePending()
    }

    private func writePending() {
        guard let items = pending else { return }
        lastWrite = .now
        let records = items.map { item in
            Record(id: item.id, kind: item.kind, displayName: item.displayName, dateAdded: item.dateAdded,
                   bookmark: item.kind == .file ? bookmarks[item.id] : nil,
                   lastKnownURL: item.kind == .file ? item.url : nil,
                   cachePath: item.isOwnedByShelf ? "\(item.id.uuidString)/\(item.url.lastPathComponent)" : nil)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: fileURL, options: .atomic)
            pending = nil
            let ids = Set(items.map(\.id))
            bookmarks = bookmarks.filter { ids.contains($0.key) }
        } catch {
            // Keep the pending snapshot for the next mutation or termination.
        }
    }

    public func makeCacheFolder(for id: UUID) throws -> URL {
        let folder = cacheDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    public func deleteOwnedFiles(for item: ShelfItem) {
        guard item.isOwnedByShelf else { return }
        discardCacheFolder(for: item.id)
    }

    func discardCacheFolder(for id: UUID) {
        try? FileManager.default.removeItem(at: cacheDirectory.appendingPathComponent(id.uuidString, isDirectory: true))
    }

    private func cacheURL(path: String, id: UUID) -> URL? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2, components[0] == id.uuidString,
              !components[1].isEmpty, components[1] != ".", components[1] != ".." else { return nil }
        return cacheDirectory.appendingPathComponent(path)
    }

    private func sweep(keeping ids: Set<UUID>) {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if let id = UUID(uuidString: folder.lastPathComponent), ids.contains(id) { continue }
            try? fm.removeItem(at: folder)
        }
    }
}
