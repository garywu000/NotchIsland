import Foundation
import IslandPlatform
import Testing
@testable import NotchIslandApp

@Test @MainActor func downloadsPublishActivityAndPutOneFinishedFileOnShelf() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let folder = root.appendingPathComponent("Test Downloads", isDirectory: true)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let shelf = ShelfService(store: ShelfStore(directory: root.appendingPathComponent("Store"),
                                                cacheDirectory: root.appendingPathComponent("Cache")))
    let activities = ActivityAPIService()
    activities.enabled = false
    let downloads = DownloadsController(shelf: shelf, activities: activities)
    defer {
        downloads.configure(folder: nil)
        shelf.flush()
    }

    downloads.configure(folder: folder.path)
    try #require(await waitForDownloads { downloads.status == .available(active: 0) })

    let partial = folder.appendingPathComponent("sample.txt.crdownload")
    let final = folder.appendingPathComponent("sample.txt")
    let contents = Data("synthetic download".utf8)
    try contents.write(to: partial)
    try #require(await waitForDownloads { activities.activities.first?.id == "notchisland.downloads" })
    #expect(activities.activities.first?.progress == nil)
    #expect(shelf.shelf.items.isEmpty)

    try files.moveItem(at: partial, to: final)
    try #require(await waitForDownloads { shelf.shelf.items.count == 1 && activities.activities.isEmpty })
    #expect(shelf.shelf.items.map(\.displayName) == ["sample.txt"])
    #expect(try Data(contentsOf: final) == contents)

    try contents.write(to: partial)
    try #require(await waitForDownloads { downloads.status == .available(active: 1) })
    downloads.configure(folder: nil)
    #expect(activities.activities.isEmpty)
    try files.moveItem(at: partial, to: folder.appendingPathComponent("while-off.txt"))
    downloads.configure(folder: folder.path)
    try #require(await waitForDownloads { downloads.status == .available(active: 0) })
    #expect(shelf.shelf.items.map(\.displayName) == ["sample.txt"])

    // Losing a selected folder stops watching and clears its activity.
    try contents.write(to: partial)
    try #require(await waitForDownloads { downloads.status == .available(active: 1) })
    try files.moveItem(at: folder, to: root.appendingPathComponent("Moved"))
    try #require(await waitForDownloads { downloads.status == .unavailable })
    #expect(activities.activities.isEmpty)
}

@MainActor
private func waitForDownloads(_ condition: () -> Bool) async throws -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(8)
    while !condition() && clock.now < deadline {
        try await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}
