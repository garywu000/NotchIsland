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
