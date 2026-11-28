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
