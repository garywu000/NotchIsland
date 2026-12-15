import Foundation
import IslandCore
import Synchronization
import Testing
@testable import IslandPlatform

@Test func folderWatcherSeedsExistingFilesAndProcessesStableFilesOnce() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let seed = root.appendingPathComponent("existing.txt")
    try Data("existing".utf8).write(to: seed)

    let ready = Mutex<[FolderWatcher.Candidate]>([])
    let watcher = FolderWatcher { candidate in ready.withLock { $0.append(candidate) } }
    let watch = FolderWatch(folder: root.path, actionID: "shelf")
    await watcher.configure([watch])

    let new = root.appendingPathComponent("new.txt")
    try Data("1".utf8).write(to: new)
    try Data("temp".utf8).write(to: root.appendingPathComponent("temp.partial"))
    try Data("hidden".utf8).write(to: root.appendingPathComponent(".hidden"))
    let child = root.appendingPathComponent("Nested", isDirectory: true)
    try files.createDirectory(at: child, withIntermediateDirectories: false)
    try Data("nested".utf8).write(to: child.appendingPathComponent("nested.txt"))

    await watcher.poll()
    #expect(ready.withLock { $0.isEmpty })
    try Data("larger".utf8).write(to: new)
    await watcher.poll()
    #expect(ready.withLock { $0.isEmpty })
    await watcher.poll()
    await watcher.poll()
    let candidates = ready.withLock { $0 }
    #expect(candidates.map(\.url.lastPathComponent) == ["new.txt"])
    let first = try #require(candidates.first)
    #expect(await watcher.claim(first))

    try Data("replacement".utf8).write(to: new, options: .atomic)
    await watcher.poll()
    await watcher.poll()
    #expect(ready.withLock { $0.count } == 2)
    #expect(!(await watcher.claim(first)))
    await watcher.configure([])
}

@Test func folderWatcherSuppressesPublishedOutputsAcrossOverlappingWatches() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let child = root.appendingPathComponent("Nested", isDirectory: true)
    try files.createDirectory(at: child, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }

    let ready = Mutex<[FolderWatcher.Candidate]>([])
    let watcher = FolderWatcher { candidate in ready.withLock { $0.append(candidate) } }
    await watcher.configure([
        .init(folder: root.path, actionID: "zip", includeSubfolders: true),
        .init(folder: child.path, actionID: "shelf"),
        .init(folder: root.path, actionID: "shelf", enabled: false),
    ])
    let input = child.appendingPathComponent("input.txt")
    try Data("source".utf8).write(to: input)
    await watcher.poll()
    await watcher.poll()
    let inputs = ready.withLock { $0 }
    #expect(inputs.count == 2)
    #expect(Set(inputs.map(\.watch.actionID)) == ["zip", "shelf"])

    let result = try await DropActionRunner(cacheDirectory: root).run(.init(.zip), on: [input])
    let output = try #require(result.outputs.first)
    // Even a result already queued during a long action must be suppressed before it executes.
    await watcher.poll()
    await watcher.poll()
    let queuedOutputs = ready.withLock { $0.filter { $0.url.lastPathComponent == output.lastPathComponent } }
    #expect(queuedOutputs.count == 2)
    await watcher.ignoreOutputs(result.outputs)
    for candidate in queuedOutputs { #expect(!(await watcher.claim(candidate))) }
    await watcher.poll()
    await watcher.poll()
    #expect(ready.withLock { $0.count } == 4)
    await watcher.configure([])
}

@Test func folderWatcherTimerDeliversAFileAfterTwoPolls() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let events = AsyncStream<FolderWatcher.Candidate>.makeStream()
    let watcher = FolderWatcher { events.continuation.yield($0) }
    let watch = FolderWatch(folder: root.path, actionID: "shelf")
    await watcher.configure([watch])
    try Data("source".utf8).write(to: root.appendingPathComponent("new.txt"))
    let candidate = await withTaskGroup(of: FolderWatcher.Candidate?.self) { group in
        group.addTask {
            var iterator = events.stream.makeAsyncIterator()
            return await iterator.next()
        }
        group.addTask {
            try? await Task.sleep(for: .seconds(15))
            return nil
        }
        let result = await group.next()
        group.cancelAll()
        return result ?? nil
    }
    await watcher.configure([])
    #expect(candidate?.url.lastPathComponent == "new.txt")
    #expect(candidate?.watch == watch)
}

@Test(arguments: [true, false])
func watchExecutionRejectsFilesReplacedOrResizedAfterClaim(replace: Bool) async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let destination = root.appendingPathComponent("Out", isDirectory: true)
    try files.createDirectory(at: destination, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let ready = Mutex<[FolderWatcher.Candidate]>([])
    let watcher = FolderWatcher { candidate in ready.withLock { $0.append(candidate) } }
    await watcher.configure([.init(folder: root.path, actionID: "test")])
    let input = root.appendingPathComponent("report.pdf")
    let original = Data("original".utf8)
    try original.write(to: input)
    await watcher.poll()
    await watcher.poll()
    let candidate = try #require(ready.withLock { $0.first })
    try #require(await watcher.claim(candidate))
    let changed = Data((replace ? "replaced" : "longer content").utf8)
    try changed.write(to: input, options: replace ? .atomic : [])
    let runner = DropActionRunner(cacheDirectory: root)
    let actions: [DropAction.Kind] = [.copyTo(folder: destination.path), .zip,
                                     .moveTo(folder: destination.path), .trash, .rename(pattern: "Renamed", folder: nil)]
    for kind in actions {
        await #expect(throws: DropActionError.self) {
            try await runner.run(.init(kind), on: [candidate.url], shareFrom: nil, watched: candidate)
        }
        #expect(try Data(contentsOf: input) == changed)
    }
    #expect(try files.contentsOfDirectory(atPath: destination.path).isEmpty)
    #expect(try Set(files.contentsOfDirectory(atPath: root.path)) == ["Out", "report.pdf"])
    await watcher.configure([])
}

@Test @MainActor func shelfAdoptionReportsFinalPathsForOverlappingWatches() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let cache = root.appendingPathComponent("Cache", isDirectory: true)
    let shelf = ShelfService(store: ShelfStore(directory: root.appendingPathComponent("Store"), cacheDirectory: cache))
    try files.createDirectory(at: shelf.dropActionCacheDirectory, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let ready = Mutex<[FolderWatcher.Candidate]>([])
    let watcher = FolderWatcher(ignoring: [shelf.inventoryURL]) { candidate in ready.withLock { $0.append(candidate) } }
    await watcher.configure([.init(folder: root.path, actionID: "zip", includeSubfolders: true)])
    let output = shelf.dropActionCacheDirectory.appendingPathComponent("report.zip")
    try Data("archive".utf8).write(to: output)
    let published = shelf.addActionOutputs([output])
    let adopted = try #require(shelf.shelf.items.first?.url)
    #expect(published == [adopted])
    #expect(adopted.path != output.path)
    shelf.flush()
    await watcher.poll()
    await watcher.poll()
    let candidates = ready.withLock { $0 }
    #expect(candidates.count == 1)
    let queued = try #require(candidates.first)
    #expect(queued.url.lastPathComponent == adopted.lastPathComponent)
    await watcher.ignoreOutputs([output] + published)
    #expect(!(await watcher.claim(queued)))
    await watcher.configure([])
}

@Test func folderMonitoringRejectsShortcutAndInteractiveRenameConfigurations() {
    let shortcut = DropAction(.runShortcut(name: "Save a file to this folder"))
    let open = DropAction(.openWith(bundleID: "dev.example.app", appName: "External Editor"))
    let rename = DropAction(.rename(pattern: " \t ", folder: nil))
    #expect(shortcut.folderWatchIssue?.contains("effects can’t be tracked") == true)
    #expect(open.folderWatchIssue != nil)
    #expect(rename.folderWatchIssue?.contains("Rename preset with a pattern") == true)
    #expect(DropAction(.rename(pattern: "{name} {n}", folder: nil)).folderWatchIssue == nil)
}

@Test func stableWatchedFileUsesCrossVolumeMoveAndUndoRestoresItsOriginalPath() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let destination = root.appendingPathComponent("Out", isDirectory: true)
    try files.createDirectory(at: destination, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let ready = Mutex<[FolderWatcher.Candidate]>([])
    let watcher = FolderWatcher { candidate in ready.withLock { $0.append(candidate) } }
    let action = DropAction(.moveTo(folder: destination.path))
    await watcher.configure([.init(folder: root.path, actionID: action.id)])
    let input = root.appendingPathComponent("report.pdf")
    let content = Data("original".utf8)
    try content.write(to: input)
    await watcher.poll()
    await watcher.poll()
    let candidate = try #require(ready.withLock { $0.first })
    try #require(await watcher.claim(candidate))

    let runner = DropActionRunner(forceCrossVolume: true) { _ in }
    for invalid in [DropAction(.runShortcut(name: "Write into the watched folder")),
                    DropAction(.rename(pattern: "", folder: nil))] {
        do {
            _ = try await runner.run(invalid, on: [candidate.url], shareFrom: nil, watched: candidate)
            Issue.record("Expected the watch to reject \(invalid.id)")
        } catch {
            #expect(error.localizedDescription == invalid.folderWatchIssue)
        }
    }
    let result = try await runner.run(action, on: [candidate.url], shareFrom: nil, watched: candidate)
    let output = try #require(result.outputs.first)
    #expect(output.lastPathComponent == input.lastPathComponent)
    #expect(try Data(contentsOf: output) == content)
    #expect(!files.fileExists(atPath: input.path))
    try await runner.undo(try #require(result.undo))
    #expect(try Data(contentsOf: input) == content)
    #expect(try Set(files.contentsOfDirectory(atPath: root.path)) == ["Out", "report.pdf"])
    await watcher.configure([])
}

@Test func downloadsWatcherHandlesPartialPackagesPlaceholdersAndCanceledFiles() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let sample = Data("synthetic download".utf8)
    let placeholder = root.appendingPathComponent("report.pdf")
    let part = root.appendingPathComponent("report.pdf.part")
    let package = root.appendingPathComponent("installer.dmg.download", isDirectory: true)
    let canceled = root.appendingPathComponent("Unconfirmed 1.crdownload")
    try sample.write(to: root.appendingPathComponent("already-there.txt"))
    try Data().write(to: placeholder)
    try sample.write(to: part)
    try files.createDirectory(at: package, withIntermediateDirectories: false)
    try sample.write(to: canceled)
    try files.createSymbolicLink(at: root.appendingPathComponent("symlink.crdownload"), withDestinationURL: canceled)

    let statuses = Mutex<[FolderWatcher.DownloadsStatus]>([])
    let ready = Mutex<[FolderWatcher.Candidate]>([])
    let watcher = FolderWatcher(onDownloadsStatus: { _, status in statuses.withLock { $0.append(status) } },
                                onReady: { candidate in ready.withLock { $0.append(candidate) } })
    let watch = FolderWatch(folder: root.path, actionID: "shelf")
    await watcher.configureDownloads(watch)
    #expect(statuses.withLock { $0 } == [.available(active: 3)])

    try sample.write(to: placeholder)
    try sample.write(to: root.appendingPathComponent("ignored.tmp"))
    await watcher.poll()
    await watcher.poll()
    #expect(ready.withLock { $0.isEmpty })

    try files.removeItem(at: canceled)
    try files.removeItem(at: package)
    await watcher.poll()
    #expect(statuses.withLock { $0.last } == .available(active: 1))
    try files.removeItem(at: part)
    await watcher.poll()
    #expect(statuses.withLock { $0.last } == .available(active: 0))
    await watcher.poll()
    await watcher.poll()
    let candidates = ready.withLock { $0 }
    #expect(candidates.map(\.url.lastPathComponent) == ["report.pdf"])
    let candidate = try #require(candidates.first)
    #expect(await watcher.claim(candidate))

    await watcher.configureDownloads(nil)
    #expect(!(await watcher.claim(candidate)))
    try sample.write(to: root.appendingPathComponent("downloaded-while-off.txt"))
    await watcher.configureDownloads(.init(folder: root.path, actionID: "shelf"))
    await watcher.poll()
    await watcher.poll()
    #expect(ready.withLock { $0.count } == 1)
    await watcher.configureDownloads(nil)
}

/// FSEvents runs its callback on another thread: one that was already running when the watch changed used to read a
/// freed box and crash (found by repeating the suite, December 2026).
@Test func changingWatchesWhileFilesChangeNeverTouchesAFreedWatcher() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("watch-race-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = Task.detached {
        var n = 0
        while !Task.isCancelled {
            try? Data("x".utf8).write(to: root.appendingPathComponent("f\(n % 20)"))
            n += 1
            try? await Task.sleep(for: .microseconds(200))
        }
    }
    defer { writer.cancel() }
    let watch = FolderWatch(folder: root.path, actionID: "shelf")
    await withTaskGroup(of: Void.self) { group in
        for lane in 0..<16 {
            group.addTask {
                for n in 0..<40 {
                    let watcher = FolderWatcher { _ in }
                    await watcher.configure([watch])
                    try? await Task.sleep(for: .milliseconds((n + lane) % 30))
                    await watcher.configure([watch])
                    await watcher.configure([])
                }
            }
        }
    }
}
