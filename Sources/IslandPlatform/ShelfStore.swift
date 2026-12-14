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
    private let now: () -> Date
    private static let markerName = ".notchisland-shelf-item"
    private static let orphanGrace: TimeInterval = 7 * 24 * 60 * 60
    public private(set) var readOnly = false
    public private(set) var lastSaveFailed = false

    public convenience init(directory: URL? = nil, cacheDirectory: URL? = nil) {
        self.init(directory: directory, cacheDirectory: cacheDirectory, deletionDelay: 600)
    }

    init(directory: URL? = nil, cacheDirectory: URL? = nil, deletionDelay: TimeInterval,
         now: @escaping () -> Date = Date.init) {
        self.deletionDelay = deletionDelay
        self.now = now
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchIsland", isDirectory: true)
        // A caller injecting a support directory must not accidentally sweep the live application's cache.
        self.cacheDirectory = cacheDirectory ?? directory?.appendingPathComponent("Cache", isDirectory: true)
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("dev.notchisland.app/Shelf", isDirectory: true)
    }

    var fileURL: URL { directory.appendingPathComponent("Shelf.json") }

    /// `resolveFiles: false` lists saved files at their last known paths at once; the caller resolves them off the main
    /// thread afterwards (`ShelfService.refreshMissingInBackground`), so a stalled network share can't hold up launch
    /// (Codex 0.9.0 sweep #10).
    public func load(resolveFiles: Bool = true) -> [ShelfItem] {
        guard !readOnly else { return [] }
        let fm = FileManager.default
        bookmarks.removeAll()
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            if isConfirmedAbsent(fileURL) {
                sweep(keeping: [])
            } else {
                quarantineInventory()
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
                if item.kind == .file, !resolveFiles {
                    // Shown as saved; checked in the background.
                } else if item.kind == .file {
                    let previousBookmark = bookmarks[item.id]
                    item = resolve(item)
                    changed = changed || previousBookmark != bookmarks[item.id] || item.url != url
                } else {
                    item.isMissing = !fm.fileExists(atPath: url.path)
                }
                items.append(item)
            }
            let ownedIDs = Set(items.filter(\.isOwnedByShelf).map(\.id))
            // A deletion record must never identify a live attachment.
            guard ownedIDs.isDisjoint(with: inventory.pendingDelete.map(\.id)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            pendingDelete = inventory.pendingDelete
            lastItems = items
            sweep(keeping: ownedIDs.union(pendingDelete.map(\.id)))
            if changed { save(items) }
            processPendingDeletions()
            return items
        } catch {
            quarantineInventory()
            bookmarks.removeAll()
            return []
        }
    }

    func isConfirmedAbsent(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard (try? fm.attributesOfItem(atPath: url.path)) == nil else { return false }
        let parent = url.deletingLastPathComponent()
        guard parent.path != url.path else { return false }
        do {
            return try !fm.contentsOfDirectory(atPath: parent.path).contains(url.lastPathComponent)
        } catch {
            let code = (error as? CocoaError)?.code
            guard code == .fileReadNoSuchFile || code == .fileNoSuchFile else { return false }
            return isConfirmedAbsent(parent)
        }
    }

    private func quarantineInventory() {
        let timestamp = ISO8601DateFormatter().string(from: now())
        let quarantine = directory.appendingPathComponent("Shelf.unreadable-\(timestamp).json")
        do {
            try FileManager.default.moveItem(at: fileURL, to: quarantine)
        } catch {
            readOnly = true
            writeTask?.cancel()
            deletionTask?.cancel()
        }
    }

    /// Retain the original bookmark even while its target is unavailable.
    public func resolve(_ item: ShelfItem) -> ShelfItem {
        let (result, bookmark) = Self.resolved(item, bookmark: bookmarks[item.id])
        if item.kind == .file { bookmarks[item.id] = bookmark }
        return result
    }

    /// The same check without touching the store, so it can run on any thread: the item as found now, and the
    /// bookmark to keep for it.
    nonisolated public static func resolved(_ item: ShelfItem, bookmark: Data?) -> (item: ShelfItem, bookmark: Data?) {
        var result = item
        if item.kind == .file, let data = bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                result.url = url
                result.isMissing = false
                return (result, stale ? ((try? url.bookmarkData(options: [])) ?? data) : data)
            }
            result.isMissing = true
            return (result, data)
        }
        result.isMissing = !FileManager.default.fileExists(atPath: item.url.path)
        if item.kind == .file, !result.isMissing { return (result, try? item.url.bookmarkData(options: [])) }
        return (result, bookmark)
    }

    func bookmark(for id: UUID) -> Data? { bookmarks[id] }
    func setBookmark(_ data: Data?, for id: UUID) { bookmarks[id] = data }

    func resolveForRefresh(_ item: ShelfItem) -> (item: ShelfItem, bookmarkChanged: Bool) {
        let previous = bookmarks[item.id]
        let resolved = resolve(item)
        return (resolved, previous != bookmarks[item.id])
    }

    /// Coalesce mutations into one atomic write per half second.
    public func save(_ items: [ShelfItem]) {
        guard !readOnly else { return }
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
        guard !readOnly, let items = pending else { return }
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
            lastSaveFailed = false
            lastItems = items
            let ids = Set(items.map(\.id))
            bookmarks = bookmarks.filter { ids.contains($0.key) }
            processPendingDeletions()
        } catch {
            // Keep the pending snapshot for the next mutation or termination.
            lastSaveFailed = true
            deletionTask?.cancel()
        }
    }

    public func makeCacheFolder(for id: UUID) throws -> URL {
        guard !readOnly else { throw CocoaError(.fileWriteNoPermission) }
        let folder = cacheDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        let fm = FileManager.default
        try createRealDirectory(cacheDirectory)
        guard isConfirmedAbsent(folder) else { throw CocoaError(.fileWriteFileExists) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        guard isRealDirectory(folder) else { throw CocoaError(.fileWriteInvalidFileName) }
        // A newly created directory is owned only after its marker is written.
        try Data(id.uuidString.utf8).write(to: folder.appendingPathComponent(Self.markerName), options: .withoutOverwriting)
        return folder
    }

    public func deleteOwnedFiles(for item: ShelfItem) {
        guard item.isOwnedByShelf else { return }
        discardCacheFolder(for: item.id)
    }

    /// Commit the removal before deleting the original attachment. A drag-out
    /// keeps the exported URL readable until the receiving app has had time to consume it.
    func deferDeletion(of items: [ShelfItem], remaining: [ShelfItem], immediately: Bool = false) {
        guard !readOnly else { return }
        let deadline = now().addingTimeInterval(immediately ? 0 : deletionDelay)
        pendingDelete.append(contentsOf: items.filter(\.isOwnedByShelf).map {
            PendingDeletion(id: $0.id, deadline: deadline)
        })
        save(remaining)
        // Persist the removal and its pending deletion in the same atomic snapshot.
        if writeTask != nil { flush() }
    }

    private func processPendingDeletions() {
        deletionTask?.cancel()
        deletionTask = nil
        // A pending snapshot may contain a removal that has not been committed.
        guard !readOnly, !lastSaveFailed, pending == nil else { return }
        let current = now()
        let expired = pendingDelete.filter { $0.deadline <= current }
        for entry in expired { discardCacheFolder(for: entry.id) }
        pendingDelete.removeAll { $0.deadline <= current }
        if !expired.isEmpty {
            save(lastItems)
            return
        }
        guard let deadline = pendingDelete.map(\.deadline).min() else { return }
        deletionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSince(current)))) }
            catch { return }
            self?.processPendingDeletions()
        }
    }

    func hasOwnedCacheFolder(_ id: UUID) -> Bool {
        ownershipMarker(for: cacheDirectory.appendingPathComponent(id.uuidString, isDirectory: true)) != nil
    }

    var removeCacheItem: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }

    @discardableResult func discardCacheFolder(for id: UUID) -> Bool {
        let folder = cacheDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        if isConfirmedAbsent(folder) { return true }
        return deleteCacheFolder(folder)
    }

    @discardableResult private func deleteCacheFolder(_ folder: URL, olderThan cutoff: Date? = nil) -> Bool {
        guard !readOnly, !lastSaveFailed,
              let marker = ownershipMarker(for: folder) else { return false }
        if let cutoff {
            guard let modified = marker[.modificationDate] as? Date, modified < cutoff else { return false }
        }
        // FileManager removes nested symbolic links themselves, without traversing their targets.
        do { try removeCacheItem(folder) } catch { return false }
        return isConfirmedAbsent(folder)
    }

    private func ownershipMarker(for folder: URL) -> [FileAttributeKey: Any]? {
        let fm = FileManager.default
        guard let id = UUID(uuidString: folder.lastPathComponent),
              folder.deletingLastPathComponent().path == cacheDirectory.path,
              isRealDirectoryPath(cacheDirectory), isRealDirectory(folder) else { return nil }
        let marker = folder.appendingPathComponent(Self.markerName)
        guard let attributes = try? fm.attributesOfItem(atPath: marker.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let content = try? String(contentsOf: marker, encoding: .utf8),
              UUID(uuidString: content) == id else { return nil }
        return attributes
    }

    private func isRealDirectory(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory
    }

    private func isRealDirectoryPath(_ url: URL) -> Bool {
        guard isRealDirectory(url) else { return false }
        if url.path == "/" { return true }
        let parent = url.deletingLastPathComponent()
        // macOS exposes its temporary directories through these system aliases.
        // Permit only their expected targets, and only as ancestors.
        if parent.path == "/var" || parent.path == "/tmp" {
            let target = "/private" + parent.path
            let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: parent.path)
            if destination == target || destination == String(target.dropFirst()) {
                return isRealDirectoryPath(URL(fileURLWithPath: target, isDirectory: true))
            }
        }
        return parent.path == url.path || isRealDirectoryPath(parent)
    }

    private func createRealDirectory(_ url: URL) throws {
        if isRealDirectoryPath(url) { return }
        guard isConfirmedAbsent(url) else { throw CocoaError(.fileWriteInvalidFileName) }
        try createRealDirectory(url.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        guard isRealDirectoryPath(url) else { throw CocoaError(.fileWriteInvalidFileName) }
    }

    private func cacheURL(path: String, id: UUID) -> URL? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2, components[0] == id.uuidString,
              !components[1].isEmpty, components[1] != ".", components[1] != ".." else { return nil }
        return cacheDirectory.appendingPathComponent(path)
    }

    private func sweep(keeping ids: Set<UUID>) {
        guard !readOnly, !lastSaveFailed, isRealDirectoryPath(cacheDirectory) else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path)) ?? []
        let cutoff = now().addingTimeInterval(-Self.orphanGrace)
        for name in names {
            guard let id = UUID(uuidString: name), !ids.contains(id) else { continue }
            deleteCacheFolder(cacheDirectory.appendingPathComponent(name, isDirectory: true), olderThan: cutoff)
        }
    }
}
