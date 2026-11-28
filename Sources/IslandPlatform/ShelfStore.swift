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

    private struct PendingDeletion: Codable {
        var id: UUID
        var deadline: Date
    }

    private struct Inventory: Codable {
        var items: [Record]
        var pendingDelete: [PendingDeletion]
    }

    private let directory: URL
    public let cacheDirectory: URL
    private var bookmarks: [UUID: Data] = [:]
    private var pending: [ShelfItem]?
    private var lastItems: [ShelfItem] = []
    private var writeTask: Task<Void, Never>?
    private var lastWrite: ContinuousClock.Instant?
    private var pendingDelete: [PendingDeletion] = []
    private var deletionTask: Task<Void, Never>?
    private let deletionDelay: TimeInterval

    public convenience init(directory: URL? = nil, cacheDirectory: URL? = nil) {
        self.init(directory: directory, cacheDirectory: cacheDirectory, deletionDelay: 600)
    }

    init(directory: URL? = nil, cacheDirectory: URL? = nil, deletionDelay: TimeInterval) {
        self.deletionDelay = deletionDelay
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
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            // Only a confirmed absent inventory permits first-launch cleanup.
            if (error as? CocoaError)?.code == .fileReadNoSuchFile,
               (try? fm.attributesOfItem(atPath: fileURL.path)) == nil,
               !fm.fileExists(atPath: directory.appendingPathComponent("Shelf.corrupt.json").path) {
                // Check the parent listing too: a dangling link or unreadable directory
                // must not be mistaken for a genuinely absent inventory.
                let names = try? fm.contentsOfDirectory(atPath: directory.path)
                if let names, !names.contains("Shelf.json") {
                    sweep(keeping: [])
                } else if names == nil,
                          (try? fm.attributesOfItem(atPath: directory.path)) == nil {
                    // A fresh support directory may not have been created yet.
                    let parent = try? fm.contentsOfDirectory(atPath: directory.deletingLastPathComponent().path)
                    if let parent, !parent.contains(directory.lastPathComponent) { sweep(keeping: []) }
                }
            }
            return []
        }
        do {
            let decoder = JSONDecoder()
            let inventory: Inventory
            if let legacy = try? decoder.decode([Record].self, from: data) {
                inventory = Inventory(items: legacy, pendingDelete: [])
            } else {
                inventory = try decoder.decode(Inventory.self, from: data)
            }
            let records = inventory.items
            guard Set(records.map(\.id)).count == records.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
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
            pendingDelete = []
            lastItems = items
            if changed || !inventory.pendingDelete.isEmpty { save(items) }
            return items
        } catch {
            let corrupt = directory.appendingPathComponent("Shelf.corrupt.json")
            try? fm.moveItem(at: fileURL, to: corrupt)
            bookmarks.removeAll()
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
            try JSONEncoder().encode(Inventory(items: records, pendingDelete: pendingDelete)).write(to: fileURL, options: .atomic)
            pending = nil
            lastItems = items
            let ids = Set(items.map(\.id))
            bookmarks = bookmarks.filter { ids.contains($0.key) }
        } catch {
            // Keep the pending snapshot for the next mutation or termination.
        }
    }

    public func makeCacheFolder(for id: UUID) throws -> URL {
        let folder = cacheDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        guard isRealDirectory(cacheDirectory) else { throw CocoaError(.fileWriteInvalidFileName) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        guard isRealDirectory(folder) else { throw CocoaError(.fileWriteInvalidFileName) }
        return folder
    }

    public func deleteOwnedFiles(for item: ShelfItem) {
        guard item.isOwnedByShelf else { return }
        discardCacheFolder(for: item.id)
    }

    /// Keep the original exported URL readable while the receiving app consumes it.
    func deferDeletion(of items: [ShelfItem], remaining: [ShelfItem]) {
        let deadline = Date().addingTimeInterval(deletionDelay)
        pendingDelete.append(contentsOf: items.filter(\.isOwnedByShelf).map {
            PendingDeletion(id: $0.id, deadline: deadline)
        })
        save(remaining)
        // Persist the removal and its pending deletion in the same atomic snapshot.
        flush()
        scheduleDeletion()
    }

    private func scheduleDeletion() {
        deletionTask?.cancel()
        guard let deadline = pendingDelete.map(\.deadline).min() else { return }
        deletionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
            catch { return }
            guard let self else { return }
            let now = Date()
            for entry in self.pendingDelete where entry.deadline <= now {
                self.discardCacheFolder(for: entry.id)
            }
            self.pendingDelete.removeAll { $0.deadline <= now }
            // A previous snapshot may still be pending; persist the updated list with it.
            self.save(self.pending ?? self.lastItems)
            self.scheduleDeletion()
        }
    }

    func discardCacheFolder(for id: UUID) {
        deleteCacheFolder(cacheDirectory.appendingPathComponent(id.uuidString, isDirectory: true))
    }

    private func deleteCacheFolder(_ folder: URL) {
        guard UUID(uuidString: folder.lastPathComponent) != nil,
              isRealDirectory(cacheDirectory), isRealDirectory(folder) else { return }
        let root = cacheDirectory.resolvingSymlinksInPath().standardizedFileURL
        let resolved = folder.resolvingSymlinksInPath().standardizedFileURL
        guard folder.deletingLastPathComponent().standardizedFileURL.path == cacheDirectory.standardizedFileURL.path,
              resolved.deletingLastPathComponent().path == root.path,
              resolved.lastPathComponent == folder.lastPathComponent else { return }
        // FileManager removes nested symbolic links themselves, without traversing their targets.
        try? FileManager.default.removeItem(at: resolved)
    }

    private func isRealDirectory(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory
    }

    private func cacheURL(path: String, id: UUID) -> URL? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2, components[0] == id.uuidString,
              !components[1].isEmpty, components[1] != ".", components[1] != ".." else { return nil }
        return cacheDirectory.appendingPathComponent(path)
    }

    private func sweep(keeping ids: Set<UUID>) {
        guard isRealDirectory(cacheDirectory) else { return }
        let folders = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent), !ids.contains(id) else { continue }
            deleteCacheFolder(folder)
        }
    }
}
