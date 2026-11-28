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

@Test @MainActor func shelfStoreRoundTripAndOrphanSweep() throws {
    try withStore { root, store in
        let file = try makeFile(root)
        let id = UUID()
        let url = try store.makeCacheFolder(for: id).appendingPathComponent("Text.txt")
        try Data("hello".utf8).write(to: url)
        let owned = ShelfItem(id: id, kind: .text, displayName: "“hello”", url: url)
        let orphan = try store.makeCacheFolder(for: UUID())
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
        #expect(try Data(contentsOf: support.appendingPathComponent("Shelf.corrupt.json")) == data)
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
    let deadline = clock.now.advanced(by: .seconds(2))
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
        try fm.removeItem(at: inventory)
        try Data("invalid JSON".utf8).write(to: inventory)
        #expect(store.load().isEmpty)
        #expect(fm.fileExists(atPath: owned.path))
        #expect(makeStore(root).load().isEmpty)
        #expect(fm.fileExists(atPath: owned.path))
    }
}

@Test @MainActor func shelfStoreMissingInventorySweepsUUIDsOnly() throws {
    try withStore { root, store in
        let orphan = try store.makeCacheFolder(for: UUID())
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
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while FileManager.default.fileExists(atPath: url.path), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!FileManager.default.fileExists(atPath: url.path))
    store.flush()
}

@Test @MainActor func shelfStoreFailedQuarantinePreservesCache() throws {
    try withStore { root, store in
        let fm = FileManager.default
        let owned = try store.makeCacheFolder(for: UUID())
        let support = root.appendingPathComponent("Support")
        let quarantine = support.appendingPathComponent("Shelf.corrupt.json")
        try fm.createDirectory(at: quarantine, withIntermediateDirectories: true)
        let original = support.appendingPathComponent("Shelf.json")
        let data = Data("invalid JSON".utf8)
        try data.write(to: original)
        #expect(store.load().isEmpty)
        #expect(try Data(contentsOf: original) == data)
        #expect(fm.fileExists(atPath: owned.path))
        #expect(fm.fileExists(atPath: quarantine.path))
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
