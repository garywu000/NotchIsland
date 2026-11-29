import AppKit
import Foundation
import IslandCore
import Testing
@testable import IslandPlatform

@MainActor
private func withService(_ body: (URL, ShelfService) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let suite = "ShelfServiceTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let store = ShelfStore(directory: root)
    let service = ShelfService(store: store, defaults: defaults)
    defer {
        service.flush()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    try await body(root, service)
}

@Test @MainActor func shelfServiceFileActionsAndMissingRefresh() async throws {
    try await withService { root, service in
        let first = root.appendingPathComponent("first.txt")
        let second = root.appendingPathComponent("second.txt")
        try Data("first".utf8).write(to: first)
        try Data("second".utf8).write(to: second)
        service.add(fileURLs: [first, second, first])
        let ids = service.shelf.items.map(\.id)
        #expect(ids.count == 2)
        #expect(service.shelf.selection.isEmpty)
        service.selectAll()
        #expect(service.shelf.dragSet(for: ids[0]).count == 2)
        service.removeAfterDragOut = true
        service.dragEnded(ids: ids, operation: [])
        #expect(service.shelf.items.count == 2)
        service.dragEnded(ids: [ids[0]], operation: .copy)
        #expect(service.shelf.items.map(\.id) == [ids[1]])
        #expect(FileManager.default.fileExists(atPath: first.path))
        let renamed = root.appendingPathComponent("renamed.txt")
        try FileManager.default.moveItem(at: second, to: renamed)
        service.refreshMissing()
        #expect(service.shelf.items.first?.url.standardizedFileURL == renamed.standardizedFileURL)
        #expect(service.shelf.items.first?.isMissing == false)
        try FileManager.default.removeItem(at: renamed)
        service.refreshMissing()
        #expect(service.shelf.items.first?.isMissing == true)
    }
}

@Test @MainActor func shelfServiceAcceptsTextLinksImagesAndFilePriority() async throws {
    try await withService { root, service in
        let text = String(repeating: "é", count: 500_001)
        let textItem = NSPasteboardItem()
        #expect(textItem.setString(text, forType: .string))
        #expect(service.preview(items: [textItem]) == .init(count: 1, kind: .text))
        #expect(await service.accept(fileURLs: [], items: [textItem]) == 1)
        let savedText = try #require(service.shelf.items.last)
        #expect(savedText.kind == .text)
        #expect(savedText.displayName == "“\(text.prefix(40))”")
        #expect(try Data(contentsOf: savedText.url).count == 1_000_000)

        let linkItem = NSPasteboardItem()
        #expect(linkItem.setString("https://example.com/a", forType: .URL))
        #expect(linkItem.setString("example", forType: .string))
        #expect(service.preview(items: [linkItem]) == .init(count: 1, kind: .link))
        #expect(await service.accept(fileURLs: [], items: [linkItem]) == 1)
        let link = try #require(service.shelf.items.last)
        #expect(link.kind == .link)
        #expect(link.displayName == "example.com/a")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: link.url), format: nil) as? [String: String]
        #expect(plist?["URL"] == "https://example.com/a")

        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
                                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32))
        bitmap.setColor(.red, atX: 0, y: 0)
        let tiff = try #require(bitmap.tiffRepresentation)
        let imageItem = NSPasteboardItem()
        #expect(imageItem.setData(tiff, forType: .tiff))
        #expect(service.preview(items: [imageItem]) == .init(count: 1, kind: .image))
        #expect(await service.accept(fileURLs: [], items: [imageItem]) == 1)
        let image = try #require(service.shelf.items.last)
        #expect(image.kind == .image)
        #expect(image.url.pathExtension == "png")
        #expect(NSBitmapImageRep(data: try Data(contentsOf: image.url)) != nil)

        let file = root.appendingPathComponent("source.txt")
        try Data("source".utf8).write(to: file)
        let fileItem = NSPasteboardItem()
        #expect(fileItem.setString(file.absoluteString, forType: .fileURL))
        #expect(fileItem.setString("ignored", forType: .string))
        #expect(await service.accept(fileURLs: [file], items: [fileItem]) == 1)
        #expect(await service.accept(fileURLs: [file], items: [fileItem]) == 0)
        #expect(service.shelf.items.last?.kind == .file)
        service.clear()
        #expect(service.shelf.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: savedText.url.path))
        #expect(!FileManager.default.fileExists(atPath: link.url.path))
        #expect(!FileManager.default.fileExists(atPath: image.url.path))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }
}

@MainActor
private struct FakeShelfPromiseReceiver: ShelfPromiseReceiver {
    let expectedCount: Int
    let deliveredNames: [String]

    func receive(at destination: URL, queue: OperationQueue,
                 completion: @escaping @Sendable (URL?) -> Void) {
        for name in deliveredNames {
            let url = destination.appendingPathComponent(name)
            do {
                try Data(name.utf8).write(to: url)
                completion(url)
            } catch {
                completion(nil)
            }
        }
    }
}

@Test @MainActor func shelfServicePromiseTimeoutPublishesPartialDeliveryAndCleansStaging() async throws {
    try await withService { root, service in
        let receiver = FakeShelfPromiseReceiver(expectedCount: 3, deliveredNames: ["one.txt", "two.txt"])
        #expect(await service.accept(promises: [receiver], timeout: .milliseconds(50)) == 2)
        #expect(service.shelf.items.map(\.displayName) == ["one.txt", "two.txt"])
        let folders = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Cache").path)
        #expect(Set(folders) == Set(service.shelf.items.map { $0.id.uuidString }))
        for item in service.shelf.items {
            #expect(try Data(contentsOf: item.url) == Data(item.displayName.utf8))
        }
    }
}

@Test @MainActor func shelfServicePromiseTimeoutWithoutDelivery() async throws {
    try await withService { root, service in
        let receiver = FakeShelfPromiseReceiver(expectedCount: 1, deliveredNames: [])
        #expect(await service.accept(promises: [receiver], timeout: .milliseconds(30)) == 0)
        #expect(service.shelf.items.isEmpty)
        let folders = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Cache").path)
        #expect(folders.isEmpty)
    }
}

@Test @MainActor func shelfServiceDragOutRetainsExportAcrossLaunch() async throws {
    try await withService { root, service in
        let text = NSPasteboardItem()
        #expect(text.setString("attachment", forType: .string))
        #expect(await service.accept(fileURLs: [], items: [text]) == 1)
        let item = try #require(service.shelf.items.first)
        service.removeAfterDragOut = true
        service.dragEnded(ids: [item.id], operation: .copy)
        #expect(service.shelf.items.isEmpty)
        #expect(try Data(contentsOf: item.url) == Data("attachment".utf8))
        let data = try Data(contentsOf: root.appendingPathComponent("Shelf.json"))
        let inventory = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let pending = try #require(inventory["pendingDelete"] as? [[String: Any]])
        #expect(pending.first?["id"] as? String == item.id.uuidString)
        let reopened = ShelfStore(directory: root)
        #expect(reopened.load().isEmpty)
        #expect(try Data(contentsOf: item.url) == Data("attachment".utf8))
        #expect(try Data(contentsOf: root.appendingPathComponent("Shelf.json")) == data)
    }
}

@Test @MainActor func shelfServicePromiseFinishesWhenEveryCallbackArrives() async throws {
    try await withService { _, service in
        let receiver = FakeShelfPromiseReceiver(expectedCount: 2, deliveredNames: ["first.txt", "second.txt"])
        #expect(await service.accept(promises: [receiver]) == 2)
        #expect(service.shelf.items.map(\.displayName) == ["first.txt", "second.txt"])
    }
}

@Test @MainActor func shelfServiceUnchangedRefreshDoesNotWriteInventory() async throws {
    try await withService { root, service in
        service.refreshMissing()
        service.flush()
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Shelf.json").path))
    }
}

@Test @MainActor func shelfServiceRestoresPendingDeletionTimer() async throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ShelfStore(directory: root, deletionDelay: 1.5)
    let id = UUID()
    let url = try store.makeCacheFolder(for: id).appendingPathComponent("Text.txt")
    try Data("export".utf8).write(to: url)
    let item = ShelfItem(id: id, kind: .text, displayName: "Text", url: url)
    store.save([item])
    store.deferDeletion(of: [item], remaining: [])
    // Copy the inventory and cache to simulate a new process without the original timer.
    let relaunched = root.appendingPathComponent("Relaunched")
    try FileManager.default.createDirectory(at: relaunched, withIntermediateDirectories: false)
    try FileManager.default.copyItem(at: root.appendingPathComponent("Shelf.json"), to: relaunched.appendingPathComponent("Shelf.json"))
    try FileManager.default.copyItem(at: store.cacheDirectory, to: relaunched.appendingPathComponent("Cache"))
    let reopened = ShelfStore(directory: relaunched)
    let restoredFolder = reopened.cacheDirectory.appendingPathComponent(id.uuidString)
    let restoredURL = restoredFolder.appendingPathComponent("Text.txt")
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-8 * 24 * 60 * 60)],
                                          ofItemAtPath: restoredFolder.appendingPathComponent(".notchisland-shelf-item").path)
    #expect(reopened.load().isEmpty)
    #expect(FileManager.default.fileExists(atPath: restoredURL.path))
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while FileManager.default.fileExists(atPath: restoredURL.path), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!FileManager.default.fileExists(atPath: restoredURL.path))
    reopened.flush()
    store.flush()
}


@Test @MainActor func shelfServiceRemovalSurvivesFailedInventoryWriteAndRelaunch() async throws {
    try await withService { root, service in
        let fm = FileManager.default
        let text = NSPasteboardItem()
        #expect(text.setString("attachment", forType: .string))
        #expect(await service.accept(fileURLs: [], items: [text]) == 1)
        let item = try #require(service.shelf.items.first)
        service.flush()
        let inventory = root.appendingPathComponent("Shelf.json")
        let backup = root.appendingPathComponent("Backup.json")
        try fm.moveItem(at: inventory, to: backup)
        try fm.createDirectory(at: inventory, withIntermediateDirectories: false)
        service.remove([item.id])
        #expect(service.shelf.items.isEmpty)
        #expect(try Data(contentsOf: item.url) == Data("attachment".utf8))
        try fm.removeItem(at: inventory)
        try fm.moveItem(at: backup, to: inventory)
        let reopened = ShelfStore(directory: root)
        #expect(reopened.load() == [item])
        #expect(try Data(contentsOf: item.url) == Data("attachment".utf8))
        // A successful retry may now delete the attachment.
        service.flush()
        #expect(!fm.fileExists(atPath: item.url.path))
        #expect(ShelfStore(directory: root).load().isEmpty)
    }
}
