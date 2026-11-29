import Foundation
import IslandCore
import Testing
@testable import IslandPlatform

@MainActor
private func withStore(_ body: (URL, ShelfStore) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try body(root, makeStore(root))
}

@MainActor
private func makeStore(_ root: URL) -> ShelfStore {
    ShelfStore(directory: root.appendingPathComponent("Support"), cacheDirectory: root.appendingPathComponent("Cache"))
}

private func makeFile(_ root: URL) throws -> ShelfItem {
    let url = root.appendingPathComponent("Sample.txt")
    try Data("sample".utf8).write(to: url)
    return ShelfItem(kind: .file, displayName: "Sample.txt", url: url)
}

private let markerName = ".notchisland-shelf-item"

private func ageMarker(_ folder: URL) throws {
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-8 * 24 * 60 * 60)],
                                          ofItemAtPath: folder.appendingPathComponent(markerName).path)
}

@Test @MainActor func shelfStoreRoundTripAndOrphanSweep() throws {
    try withStore { root, store in
        let file = try makeFile(root)
        let id = UUID()
        let url = try store.makeCacheFolder(for: id).appendingPathComponent("Text.txt")
        try Data("hello".utf8).write(to: url)
        let owned = ShelfItem(id: id, kind: .text, displayName: "“hello”", url: url)
        let orphan = try store.makeCacheFolder(for: UUID())
        try ageMarker(orphan)
        store.save([file, owned])
        store.flush()
        let loaded = makeStore(root).load()
        // Bookmark resolution can canonicalize /var to /private/var on macOS.
        #expect(loaded.count == 2)
        var expectedFile = file
        expectedFile.url = file.url.standardizedFileURL
        var loadedFile = try #require(loaded.first)
        loadedFile.url = loadedFile.url.standardizedFileURL
        #expect(loadedFile == expectedFile)
        #expect(loaded.last == owned)
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: url.path))
        store.deleteOwnedFiles(for: file)
        #expect(FileManager.default.fileExists(atPath: file.url.path))
        store.deleteOwnedFiles(for: owned)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

@Test @MainActor func shelfStoreFollowsRename() throws {
    try withStore { root, store in
        let item = try makeFile(root)
        store.save([item])
        store.flush()
        let renamed = root.appendingPathComponent("Renamed.txt")
        try FileManager.default.moveItem(at: item.url, to: renamed)
        let loaded = try #require(makeStore(root).load().first)
        #expect(loaded.id == item.id)
        #expect(loaded.url.standardizedFileURL == renamed.standardizedFileURL)
        #expect(!loaded.isMissing)
    }
}

@Test @MainActor func shelfStoreKeepsDeletedReferences() throws {
    try withStore { root, store in
        let item = try makeFile(root)
        store.save([item])
        store.flush()
        try FileManager.default.removeItem(at: item.url)
        let loaded = try #require(makeStore(root).load().first)
        #expect(loaded.id == item.id)
        #expect(loaded.isMissing)
    }
}

@Test @MainActor func shelfStoreQuarantinesCorruptJSON() throws {
    try withStore { root, store in
        let support = root.appendingPathComponent("Support")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let original = support.appendingPathComponent("Shelf.json")
        let data = Data("invalid json".utf8)
        try data.write(to: original)
        #expect(store.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: original.path))
        let quarantines = try FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)
        let quarantine = try #require(quarantines.first { $0.lastPathComponent.hasPrefix("Shelf.unreadable-") })
        #expect(try Data(contentsOf: quarantine) == data)
        #expect(!store.readOnly)
    }
}

@Test @MainActor func shelfStoreCoalescesWrites() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = makeStore(root)
    let item = try makeFile(root)
    store.save([item])
    let file = root.appendingPathComponent("Support/Shelf.json")
    let first = try Data(contentsOf: file)
    store.save([])
    store.save([item])
    store.save([])
    #expect(try Data(contentsOf: file) == first)
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(10))
    while clock.now < deadline, try Data(contentsOf: file) == first {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(makeStore(root).load().isEmpty)
}

@Test @MainActor func shelfStoreOnlySweepsDirectUUIDDirectories() throws {
    try withStore { root, store in
        let fm = FileManager.default
        let unrelated = store.cacheDirectory.appendingPathComponent("Personal")
        let orphan = try store.makeCacheFolder(for: UUID())
        try ageMarker(orphan)
        try fm.createDirectory(at: unrelated, withIntermediateDirectories: true)
        let outside = root.appendingPathComponent("Outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        let sentinel = outside.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: sentinel)
        let link = orphan.appendingPathComponent("outside")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        let linkedUUID = store.cacheDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createSymbolicLink(at: linkedUUID, withDestinationURL: outside)
        store.save([])
        store.flush()
        #expect(makeStore(root).load().isEmpty)
        #expect(!fm.fileExists(atPath: orphan.path))
        #expect(fm.fileExists(atPath: unrelated.path))
        #expect(fm.fileExists(atPath: linkedUUID.path))
        #expect(try Data(contentsOf: sentinel) == Data("keep".utf8))
    }
}

@Test @MainActor func shelfStoreSkipsSymlinkedCacheRoot() throws {
    try withStore { root, store in
        let fm = FileManager.default
        let outside = root.appendingPathComponent("Outside")
        let id = UUID()
        let folder = outside.appendingPathComponent(id.uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(id.uuidString.utf8).write(to: folder.appendingPathComponent(markerName))
        try ageMarker(folder)
        try fm.createSymbolicLink(at: store.cacheDirectory, withDestinationURL: outside)
        store.save([])
        store.flush()
        #expect(makeStore(root).load().isEmpty)
        let item = ShelfItem(id: id, kind: .text, displayName: "Text",
                             url: store.cacheDirectory.appendingPathComponent(id.uuidString).appendingPathComponent("Text.txt"))
        store.deleteOwnedFiles(for: item)
        #expect(fm.fileExists(atPath: folder.path))
    }
}

@Test @MainActor func shelfStorePreservesCacheOnUnreadableOrCorruptInventory() throws {
    try withStore { root, store in
        let fm = FileManager.default
        let owned = try store.makeCacheFolder(for: UUID())
        let support = root.appendingPathComponent("Support")
        let inventory = support.appendingPathComponent("Shelf.json")
        // A directory at the inventory path deterministically fails Data(contentsOf:).
        try fm.createDirectory(at: inventory, withIntermediateDirectories: true)
        #expect(store.load().isEmpty)
        #expect(fm.fileExists(atPath: owned.path))
        #expect(!store.readOnly)
        #expect(!fm.fileExists(atPath: inventory.path))
        #expect(makeStore(root).load().isEmpty)
        #expect(fm.fileExists(atPath: owned.path))
        store.save([])
        store.flush()
        #expect(makeStore(root).load().isEmpty)
        #expect(fm.fileExists(atPath: owned.path))
    }
}

@Test @MainActor func shelfStoreMissingInventorySweepsUUIDsOnly() throws {
    try withStore { root, store in
        let orphan = try store.makeCacheFolder(for: UUID())
        try ageMarker(orphan)
        let unrelated = store.cacheDirectory.appendingPathComponent("Personal")
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        #expect(makeStore(root).load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
    }
}

@Test @MainActor func shelfStoreDeferredDeletionExpires() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = ShelfStore(directory: root, deletionDelay: 0.05)
    defer { try? FileManager.default.removeItem(at: root) }
    let id = UUID()
    let url = try store.makeCacheFolder(for: id).appendingPathComponent("Text.txt")
    try Data("export".utf8).write(to: url)
    let item = ShelfItem(id: id, kind: .text, displayName: "Text", url: url)
    store.save([item])
    store.deferDeletion(of: [item], remaining: [])
    #expect(FileManager.default.fileExists(atPath: url.path))
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while FileManager.default.fileExists(atPath: url.path), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!FileManager.default.fileExists(atPath: url.path))
    store.flush()
}

@Test @MainActor func shelfStoreFailedQuarantinePreservesCache() throws {
    try withStore { root, _ in
        let fm = FileManager.default
        let support = root.appendingPathComponent("Support")
        let timestamp = Date()
        let store = ShelfStore(directory: support, cacheDirectory: root.appendingPathComponent("Cache"),
                               deletionDelay: 0, now: { timestamp })
        let id = UUID()
        let owned = try store.makeCacheFolder(for: id)
        try ageMarker(owned)
        let quarantine = support.appendingPathComponent("Shelf.unreadable-\(ISO8601DateFormatter().string(from: timestamp)).json")
        try fm.createDirectory(at: quarantine, withIntermediateDirectories: true)
        let original = support.appendingPathComponent("Shelf.json")
        let data = Data("invalid JSON".utf8)
        try data.write(to: original)
        #expect(store.load().isEmpty)
        #expect(store.readOnly)
        let service = ShelfService(store: store)
        let item = try makeFile(root)
        service.add(fileURLs: [item.url])
        #expect(service.shelf.items.count == 1)
        service.refreshMissing()
        service.clear()
        service.flush()
        store.discardCacheFolder(for: id)
        #expect(throws: CocoaError.self) { try store.makeCacheFolder(for: UUID()) }
        #expect(try Data(contentsOf: original) == data)
        #expect(fm.fileExists(atPath: owned.path))
        #expect(fm.fileExists(atPath: quarantine.path))
        let reopened = ShelfStore(directory: support, cacheDirectory: store.cacheDirectory,
                                  deletionDelay: 0, now: { timestamp })
        #expect(reopened.load().isEmpty)
        #expect(reopened.readOnly)
        #expect(try Data(contentsOf: original) == data)
        #expect(fm.fileExists(atPath: owned.path))
    }
}

@Test @MainActor func shelfStoreLoadsLegacyArrayInventory() throws {
    try withStore { root, store in
        let id = UUID()
        let url = try store.makeCacheFolder(for: id).appendingPathComponent("Text.txt")
        try Data("legacy".utf8).write(to: url)
        let item = ShelfItem(id: id, kind: .text, displayName: "Text", url: url)
        store.save([item])
        store.flush()
        let inventoryURL = root.appendingPathComponent("Support/Shelf.json")
        let data = try Data(contentsOf: inventoryURL)
        let inventory = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let records = try #require(inventory["items"])
        try JSONSerialization.data(withJSONObject: records).write(to: inventoryURL, options: .atomic)
        #expect(makeStore(root).load() == [item])
        #expect(try Data(contentsOf: url) == Data("legacy".utf8))
    }
}

@Test @MainActor func shelfStoreNeverDeletesUnmarkedOrInvalidlyMarkedUUIDs() throws {
    try withStore { root, store in
        let fm = FileManager.default
        let legacyID = UUID()
        let legacy = store.cacheDirectory.appendingPathComponent(legacyID.uuidString)
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        #expect(throws: CocoaError.self) { try store.makeCacheFolder(for: legacyID) }
        let wrongID = UUID()
        let wrong = try store.makeCacheFolder(for: wrongID)
        try Data(UUID().uuidString.utf8).write(to: wrong.appendingPathComponent(markerName))
        try ageMarker(wrong)
        let linkedMarkerID = UUID()
        let linkedMarker = try store.makeCacheFolder(for: linkedMarkerID)
        let marker = linkedMarker.appendingPathComponent(markerName)
        let outside = root.appendingPathComponent("Marker")
        try Data(linkedMarkerID.uuidString.utf8).write(to: outside)
        try fm.removeItem(at: marker)
        try fm.createSymbolicLink(at: marker, withDestinationURL: outside)
        let symlinkID = UUID()
        let target = root.appendingPathComponent(symlinkID.uuidString)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try Data(symlinkID.uuidString.utf8).write(to: target.appendingPathComponent(markerName))
        try ageMarker(target)
        let linked = store.cacheDirectory.appendingPathComponent(symlinkID.uuidString)
        try fm.createSymbolicLink(at: linked, withDestinationURL: target)
        #expect(makeStore(root).load().isEmpty)
        for id in [legacyID, wrongID, linkedMarkerID, symlinkID] {
            store.discardCacheFolder(for: id)
            #expect(fm.fileExists(atPath: store.cacheDirectory.appendingPathComponent(id.uuidString).path))
        }
        #expect(fm.fileExists(atPath: target.path))
    }
}

@Test @MainActor func shelfStoreSkipsSymlinkedCacheAncestor() throws {
    try withStore { root, _ in
        let fm = FileManager.default
        let outside = root.appendingPathComponent("Outside")
        let actual = ShelfStore(directory: root, cacheDirectory: outside.appendingPathComponent("Shelf"))
        let id = UUID()
        let folder = try actual.makeCacheFolder(for: id)
        try ageMarker(folder)
        let alias = root.appendingPathComponent("dev.notchisland.app")
        try fm.createSymbolicLink(at: alias, withDestinationURL: outside)
        let store = ShelfStore(directory: root, cacheDirectory: alias.appendingPathComponent("Shelf"))
        #expect(store.load().isEmpty)
        store.discardCacheFolder(for: id)
        #expect(throws: CocoaError.self) { try store.makeCacheFolder(for: UUID()) }
        #expect(fm.fileExists(atPath: folder.path))
    }
}

@Test @MainActor func shelfStoreSaveFailureProtectsCacheUntilSuccessfulRetry() throws {
    try withStore { root, store in
        let fm = FileManager.default
        let support = root.appendingPathComponent("Support")
        let inventory = support.appendingPathComponent("Shelf.json")
        let id = UUID()
        let folder = try store.makeCacheFolder(for: id)
        let url = folder.appendingPathComponent("Text.txt")
        try Data("attachment".utf8).write(to: url)
        let item = ShelfItem(id: id, kind: .text, displayName: "Text", url: url)
        store.save([item])
        store.flush()
        let original = try Data(contentsOf: inventory)
        // Replace the inventory with a directory to force atomic-write failure.
        try fm.removeItem(at: inventory)
        try fm.createDirectory(at: inventory, withIntermediateDirectories: false)
        let newID = UUID()
        let newFolder = try store.makeCacheFolder(for: newID)
        let newURL = newFolder.appendingPathComponent("Text.txt")
        try Data("new attachment".utf8).write(to: newURL)
        let newItem = ShelfItem(id: newID, kind: .text, displayName: "New", url: newURL)
        store.save([item, newItem])
        store.flush()
        #expect(store.lastSaveFailed)
        store.deferDeletion(of: [item], remaining: [newItem], immediately: true)
        store.discardCacheFolder(for: newID)
        #expect(store.lastSaveFailed)
        #expect(fm.fileExists(atPath: url.path))
        #expect(fm.fileExists(atPath: newURL.path))
        try fm.removeItem(at: inventory)
        try original.write(to: inventory)
        let reopened = makeStore(root)
        #expect(reopened.load() == [item])
        #expect(fm.fileExists(atPath: newURL.path))
        // A later successful save commits the removal before deleting its file.
        store.save([newItem])
        store.flush()
        #expect(!store.lastSaveFailed)
        #expect(!fm.fileExists(atPath: url.path))
        #expect(fm.fileExists(atPath: newURL.path))
        #expect(makeStore(root).load() == [newItem])
    }
}

@Test @MainActor func shelfStoreExpiredPendingDeletionIsRemovedOnLaunch() throws {
    try withStore { root, store in
        let id = UUID()
        let folder = try store.makeCacheFolder(for: id)
        let url = folder.appendingPathComponent("Text.txt")
        try Data("export".utf8).write(to: url)
        let item = ShelfItem(id: id, kind: .text, displayName: "Text", url: url)
        store.save([item])
        store.deferDeletion(of: [item], remaining: [])
        let reopened = ShelfStore(directory: root.appendingPathComponent("Support"),
                                  cacheDirectory: store.cacheDirectory, deletionDelay: 600,
                                  now: { Date().addingTimeInterval(601) })
        #expect(reopened.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}


@Test @MainActor func shelfStoreFailedSavePausesPendingDeletionUntilRetry() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = ShelfStore(directory: root, deletionDelay: 0.4)
    let fm = FileManager.default
    defer { try? fm.removeItem(at: root) }
    let id = UUID()
    let url = try store.makeCacheFolder(for: id).appendingPathComponent("Text.txt")
    try Data("export".utf8).write(to: url)
    let item = ShelfItem(id: id, kind: .text, displayName: "Text", url: url)
    store.save([item])
    store.deferDeletion(of: [item], remaining: [])
    let inventory = root.appendingPathComponent("Shelf.json")
    let original = try Data(contentsOf: inventory)
    try fm.removeItem(at: inventory)
    try fm.createDirectory(at: inventory, withIntermediateDirectories: false)
    let next = try makeFile(root)
    store.save([next])
    store.flush()
    #expect(store.lastSaveFailed)
    try await Task.sleep(for: .milliseconds(600))
    #expect(fm.fileExists(atPath: url.path))
    try fm.removeItem(at: inventory)
    try original.write(to: inventory)
    store.save([next])
    store.flush()
    #expect(!store.lastSaveFailed)
    #expect(!fm.fileExists(atPath: url.path))
    store.flush()
}
