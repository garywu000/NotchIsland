import AppKit
import Foundation
import IslandCore
import Testing
@testable import IslandPlatform

@Test @MainActor func m5ActivityLimitsAndExpiry() {
    var now = Date(timeIntervalSince1970: 10000)
    var elapsed: TimeInterval = 0
    let service = ActivityAPIService(uptime: { elapsed }, now: { now })
    for i in 0..<21 {
        service.handle(URL(string: "notchisland://activity?id=a\(i)&title=Build")!)
    }
    #expect(service.activities.count == 8)
    #expect(service.activities.first?.id == "a19")
    #expect(service.activities.last?.id == "a12")
    now.addTimeInterval(-3600)
    elapsed += 1
    service.handle(URL(string: "notchisland://activity?id=a19&title=Build&state=succeeded")!)
    #expect(service.activities.first?.state == .succeeded)
    service.handle(URL(string: "notchisland://activity?id=a19&action=end")!)
    #expect(service.activities.count == 7)
    now.addTimeInterval(5400)
    service.expire()
    #expect(service.activities.isEmpty)
}

@Test @MainActor func m5ClipboardCaptureAndPersistence() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var settings = AppSettings()
    settings.clipboardLimit = 10
    let service = ClipboardHistoryService(directory: root)
    service.applySettings(settings)
    func capture(_ text: String, source: String? = nil, ignored: Bool = false, file: Bool = false) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if ignored { item.setString("1", forType: .init("org.nspasteboard.ConcealedType")) }
        if file { item.setString("file:///tmp/example", forType: .fileURL) }
        service.capture(items: [item], source: source)
    }
    capture("secret", ignored: true)
    capture("secret", source: "com.1password.1password")
    #expect(service.entries.isEmpty)
    capture("Café")
    let id = try #require(service.entries.first?.id)
    service.pin(id, true)
    capture("https://example.com")
    #expect(service.entries.first?.kind == .link)
    capture("https://example.com", file: true)
    #expect(service.entries.first?.kind == .files)
    capture("Café")
    #expect(service.entries.first?.id == id)
    #expect(service.entries.first?.isPinned == true)
    #expect(service.search("CAFE").map(\.id) == [id])
    for i in 0..<12 { capture("Entry \(i)") }
    #expect(service.entries.count == 11)
    service.stop()
    let reopened = ClipboardHistoryService(directory: root)
    reopened.start(settings: settings)
    #expect(reopened.entries.map(\.id) == [id])
    reopened.stop()
    settings.clipboardPersistHistory = true
    service.applySettings(settings)
    capture("Persistent")
    service.stop()
    let persisted = ClipboardHistoryService(directory: root)
    persisted.start(settings: settings)
    #expect(persisted.entries.contains { $0.preview == "Persistent" })
    persisted.stop()
}

@Test func m5MeetingLinksAndScreenshotTidy() {
    for link in ["https://teams.microsoft.com/l/meetup-join/abc", "https://teams.live.com/meet/abc", "https://meet.google.com/abc", "zoommtg://zoom.us/join?confno=123", "https://zoom.us/j/123?pwd=abc", "https://example.webex.com/meet/user", "https://app.slack.com/huddle/T/C", "https://meet.goto.com/123", "https://chime.aws/123"] {
        #expect(CalendarService.joinURL(url: nil, location: nil, notes: "Join \(link)")?.absoluteString == link)
    }
    let zoom = URL(string: "https://zoom.us/j/123?pwd=abc")!
    #expect(CalendarService.nativeJoinURL(for: zoom, installed: { _ in true }).absoluteString == "zoommtg://zoom.us/join?confno=123&pwd=abc")
    #expect(CalendarService.nativeJoinURL(for: zoom, installed: { _ in false }) == zoom)
    let folder = URL(fileURLWithPath: "/tmp/m5-screenshots", isDirectory: true)
    let now = Date(timeIntervalSince1970: 1000000)
    let old = now.addingTimeInterval(-8 * 86400)
    let expired = folder.appendingPathComponent("old.png")
    let items = [ScreenshotItem(url: expired, date: old), ScreenshotItem(url: folder.appendingPathComponent("kept.png"), date: old, isKept: true), ScreenshotItem(url: folder.appendingPathComponent("new.png"), date: now), ScreenshotItem(url: URL(fileURLWithPath: "/tmp/outside.png"), date: old), ScreenshotItem(url: folder.appendingPathComponent("other.png"), date: old)]
    #expect(ScreenshotService.tidyCandidates(items, folder: folder, days: 7, now: now, isCapture: { $0.lastPathComponent != "other.png" }) == [expired])
    #expect(ScreenshotService.tidyCandidates(items, folder: folder, days: 0, now: now, isCapture: { _ in true }).isEmpty)
    // Codex 0.9.0 sweep #1: screenshots older than the first tidy are never trashed.
    #expect(ScreenshotService.tidyCandidates(items, folder: folder, days: 7, now: now, since: now, isCapture: { $0.lastPathComponent != "other.png" }).isEmpty)
    #expect(ScreenshotService.location(nil).path == NSHomeDirectory() + "/Desktop")
    #expect(ScreenshotService.location("~/Screenshots").path == NSHomeDirectory() + "/Screenshots")
}

@MainActor private final class FakeScreenshotPreferences: ScreenshotPreferences {
    var value: AppSettings.ScreenshotDefaults
    var reloads = 0
    var rejectWrites = false
    var partialFailure = false
    init(_ value: AppSettings.ScreenshotDefaults) { self.value = value }
    func read() -> AppSettings.ScreenshotDefaults { value }
    func write(_ value: AppSettings.ScreenshotDefaults) -> Bool {
        if partialFailure {
            self.value = .init(location: "/tmp/partially-changed", showThumbnail: false)
            return false
        }
        guard !rejectWrites else { return false }
        self.value = value
        return true
    }
    func reloadSystemUI() { reloads += 1 }
}

@Test @MainActor func m5ManagedScreenshotDefaultsRoundTrip() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    for previous in [AppSettings.ScreenshotDefaults(location: nil, showThumbnail: nil), .init(location: "/tmp/previous", showThumbnail: true)] {
        let file = root.appendingPathComponent(UUID().uuidString).appendingPathComponent("settings.json")
        let store = SettingsStore(file: file)
        store.value.screenshotsEnabled = false
        let preferences = FakeScreenshotPreferences(previous)
        let service = ScreenshotService(directory: root, preferences: preferences, home: root)
        service.settingsStore = store
        service.applySettings(store.value)
        let confirmation = ManagedScreenshotConfirmation()
        preferences.rejectWrites = true
        await confirmation.enable(service)
        #expect(confirmation.error == "Couldn't change the screenshot settings.")
        #expect(!store.value.screenshotsManaged)
        preferences.rejectWrites = false
        await confirmation.enable(service)
        #expect(confirmation.error == nil)
        #expect(store.value.screenshotsManaged)
        #expect(preferences.value.location == root.appendingPathComponent("Screenshots").path)
        #expect(preferences.value.showThumbnail == false)
        #expect(SettingsStore(file: file).value.screenshotPreviousDefaults == previous)
        #expect(preferences.reloads == 0)
        preferences.rejectWrites = true
        confirmation.restore(service)
        #expect(confirmation.error == "Couldn't change the screenshot settings.")
        #expect(store.value.screenshotsManaged)
        #expect(store.value.screenshotPreviousDefaults == previous)
        preferences.rejectWrites = false
        confirmation.restore(service)
        #expect(confirmation.error == nil)
        #expect(preferences.value == previous)
        #expect(store.value.screenshotPreviousDefaults == nil)
        #expect(!store.value.screenshotsManaged)
    }
}

@Test @MainActor func m5ActivityCompletionEvent() async {
    let service = ActivityAPIService()
    service.handle(URL(string: "notchisland://activity?id=finish&title=Build&symbol=invalid-symbol-xyz")!)
    #expect(service.activities.first?.symbol == "bolt.fill")
    service.handle(URL(string: "notchisland://activity?id=finish&title=Build&state=failed")!)
    var iterator = service.events.makeAsyncIterator()
    let event = await iterator.next()
    if case let .activityFinished(activity) = event {
        #expect(activity.id == "finish")
        #expect(activity.state == .failed)
    } else { Issue.record("Expected activityFinished") }
}

@Test @MainActor func m5ClipboardRepresentationPriorityAndPrivacy() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let service = ClipboardHistoryService(directory: root)
    for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"] {
        let item = NSPasteboardItem()
        item.setString("secret", forType: .string)
        item.setString("1", forType: .init(marker))
        service.capture(items: [item], source: nil)
    }
    #expect(service.entries.isEmpty)
    let text = NSPasteboardItem()
    text.setString(String(repeating: "a", count: 150) + "needle", forType: .string)
    service.capture(items: [text], source: nil)
    #expect(service.search("needle").count == 1)
    let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    for y in 0..<2 { for x in 0..<2 { image.setColor(.red, atX: x, y: y) } }
    let png = try #require(image.representation(using: .png, properties: [:]))
    let item = NSPasteboardItem()
    item.setData(png, forType: .png)
    service.capture(items: [text, item], source: nil)
    #expect(service.entries.first?.kind == .image)
    let id = try #require(service.entries.first?.id)
    service.capture(items: [text, item], source: nil)
    #expect(service.entries.first?.id == id)
    item.setString("file:///tmp/sample.png", forType: .fileURL)
    service.capture(items: [text, item], source: nil)
    #expect(service.entries.first?.kind == .files)
}

@Test @MainActor func m5CameraPermissionAfterCollapse() async {
    var authorization = CameraMirrorService.Authorization.notDetermined
    var permission: CheckedContinuation<Void, Never>?
    let service = CameraMirrorService(authorizationStatus: { authorization }, accessRequest: {
        await withCheckedContinuation { permission = $0 }
    })
    service.setMirrorVisible(true)
    let task = Task { await service.requestAccess() }
    while permission == nil { await Task.yield() }
    service.setMirrorVisible(false)
    authorization = .authorized
    permission?.resume()
    await task.value
    #expect(service.authorization == .authorized)
    #expect(!service.mirrorVisible)
    #expect(!service.isRunning)
}

@Test @MainActor func m5SafeActivityOpening() {
    for name in ["test.app", "test.command", "test.sh", "test.pkg", "executable"] {
        let file = URL(fileURLWithPath: "/tmp/" + name)
        #expect(SafeURLOpener.activityAction(for: file) == .reveal(file))
    }
    for raw in ["zoommtg://zoom.us/join?confno=123", "msteams:/l/meetup-join/x", "custom://run", "javascript:alert(1)", "file://remote/tmp/a"] {
        let url = URL(string: raw)!
        #expect(SafeURLOpener.activityAction(for: url) == nil)
        var request = URLComponents(string: "notchisland://activity")!
        request.queryItems = [.init(name: "id", value: "x"), .init(name: "title", value: "X"), .init(name: "open", value: raw)]
        #expect(ExternalActivityRequest.parse(request.url!) == .failure(.invalidOpenURL))
    }
    let web = URL(string: "https://example.com")!
    #expect(SafeURLOpener.activityAction(for: web) == .browser(web))
    #expect(CalendarService.webJoinURL(for: URL(string: "zoommtg://zoom.us/join?confno=123&pwd=abc")!)?.absoluteString == "https://zoom.us/j/123?pwd=abc")
}

@Test @MainActor func m5ClipboardSourceSwitchRace() {
    let service = ClipboardHistoryService(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let excluded = ClipboardHistoryService.SourceApp(pid: 11, bundleID: "com.1password.1password")
    let first = ClipboardHistoryService.SourceApp(pid: 12, bundleID: "com.example.first")
    let second = ClipboardHistoryService.SourceApp(pid: 13, bundleID: "com.example.second")
    let item = NSPasteboardItem()
    item.setString("Secret", forType: .string)
    var app = first
    var count = 0
    service.frontmostSource = { app }
    service.pasteboardChangeCount = { count }
    service.readPasteboardItems = { [item] }
    func process(_ source: ClipboardHistoryService.SourceApp) {
        app = source
        count += 1
        service.poll()
    }
    service.resetSources(excluded)
    service.recordActivation(first)
    process(first)
    #expect(service.entries.isEmpty)
    // Copy in one allowed app, switch to another to paste before the next check: kept, credited to the first.
    service.recordActivation(second)
    process(second)
    #expect(service.entries.first?.sourceBundleID == first.bundleID)
    process(second)
    #expect(service.entries.first?.sourceBundleID == second.bundleID)
}

@Test @MainActor func m5ClipboardDiskConsentAndRepresentationLimits() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let service = ClipboardHistoryService(directory: root)
    let item = NSPasteboardItem()
    item.setString("small", forType: .string)
    item.setData(Data(count: 21_000_001), forType: .rtf)
    service.capture(items: [item], source: nil)
    let id = try #require(service.entries.first?.id)
    let payload = root.appendingPathComponent(id.uuidString).appendingPathComponent("payload.plist")
    #expect(!FileManager.default.fileExists(atPath: payload.path))
    service.pin(id, true)
    let stored = try PropertyListDecoder().decode([[String: Data]].self, from: Data(contentsOf: payload))
    #expect(stored == [[NSPasteboard.PasteboardType.string.rawValue: Data("small".utf8)]])
    service.pin(id, false)
    #expect(!FileManager.default.fileExists(atPath: payload.path))
    var settings = AppSettings()
    settings.clipboardPersistHistory = true
    service.applySettings(settings)
    #expect(FileManager.default.fileExists(atPath: payload.path))
    settings.clipboardPersistHistory = false
    service.applySettings(settings)
    #expect(!FileManager.default.fileExists(atPath: payload.path))
    #expect(service.entries.first?.id == id)
    let big = NSPasteboardItem()
    big.setData(Data(count: 20_000_001), forType: .png)
    service.capture(items: [big], source: nil)
    #expect(service.entries.count == 1)
    big.setString(String(repeating: "x", count: 1_000_001), forType: .string)
    service.capture(items: [big], source: nil)
    #expect(service.entries.count == 1)
}

@Test @MainActor func m5ClipboardPasteCancellation() async throws {
    let service = ClipboardHistoryService(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    var changeCount = 0
    service.pasteboardChangeCount = { changeCount }
    service.writePasteboardItems = { items in
        #expect(items.first?.string(forType: .string) == "example")
        changeCount += 1
        return true
    }
    service.axTrusted = { true }
    service.frontmostPID = { 123 }
    var collapsed = true
    service.isIslandCollapsed = { collapsed }
    var posts = 0
    service.postPaste = { _ in posts += 1; return true }
    let item = NSPasteboardItem()
    item.setString("example", forType: .string)
    service.capture(items: [item], source: nil)
    let id = try #require(service.entries.first?.id)
    service.collapse = { collapsed = false }
    #expect(await service.paste(id) == .copied)
    #expect(posts == 0)
    service.collapse = {
        collapsed = true
        var settings = AppSettings()
        settings.clipboardPasteDirectly = false
        service.applySettings(settings)
    }
    #expect(await service.paste(id) == .copied)
    #expect(posts == 0)
    service.applySettings(AppSettings())
    service.collapse = { collapsed = true; changeCount += 1 }
    #expect(await service.paste(id) == .copied)
    var pid: pid_t = 123
    service.frontmostPID = { pid }
    service.collapse = { pid = 456 }
    #expect(await service.paste(id) == .copied)
    var trusted = true
    service.axTrusted = { trusted }
    service.collapse = { trusted = false }
    #expect(await service.paste(id) == .copied)
    #expect(posts == 0)
    trusted = true
    service.collapse = { collapsed = true }
    #expect(await service.paste(id) == .pasted)
    #expect(posts == 1)
}

@Test @MainActor func m5KeptIdentitySurvivesRenameAndMoveBack() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("Screenshots")
    let keptFolder = folder.appendingPathComponent("Kept")
    try FileManager.default.createDirectory(at: keptFolder, withIntermediateDirectories: true)
    let original = keptFolder.appendingPathComponent("original.png")
    try Data("sample".utf8).write(to: original)
    let inode = try #require(try FileManager.default.attributesOfItem(atPath: original.path)[.systemFileNumber] as? NSNumber)
    let volume = try #require(try original.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
    // Seed the same persisted identity that keep() writes.
    let records: [[String: Any]] = [["url": original.absoluteString, "inode": inode, "volumeUUID": volume]]
    try JSONSerialization.data(withJSONObject: records).write(to: root.appendingPathComponent("Screenshots.json"))
    let moved = folder.appendingPathComponent("renamed.png")
    try FileManager.default.moveItem(at: original, to: moved)
    let service = ScreenshotService(directory: root, preferences: FakeScreenshotPreferences(.init(location: folder.path, showThumbnail: false)), home: root)
    #expect(service.isKept(moved))
    let other = folder.appendingPathComponent("tagged.png")
    try Data("sample".utf8).write(to: other)
    var tagged = other
    var tags = URLResourceValues()
    tags.tagNames = ["Kept"]
    try tagged.setResourceValues(tags)
    #expect(service.isKept(other))
}

@Test @MainActor func m5ClipboardCaptureRevalidatesGenerationAndSource() {
    let service = ClipboardHistoryService(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let allowed = ClipboardHistoryService.SourceApp(pid: 100, bundleID: "com.example.allowed")
    let excluded = ClipboardHistoryService.SourceApp(pid: 101, bundleID: "com.1password.1password")
    var app = allowed
    var count = 1
    service.frontmostSource = { app }
    service.pasteboardChangeCount = { count }
    service.resetSources(allowed)
    let item = NSPasteboardItem()
    item.setString("secret", forType: .string)
    service.readPasteboardItems = {
        // The app switches before its activation notification is delivered.
        app = excluded
        return [item]
    }
    service.poll()
    #expect(service.entries.isEmpty)
    service.recordActivation(excluded)

    app = allowed
    service.resetSources(allowed)
    count = 2
    service.readPasteboardItems = {
        count = 3
        return [item]
    }
    service.poll()
    #expect(service.entries.isEmpty)
    let safe = NSPasteboardItem()
    safe.setString("new generation", forType: .string)
    service.readPasteboardItems = { [safe] }
    service.poll()
    #expect(service.entries.map(\.preview) == ["new generation"])

    count = 4
    service.readPasteboardItems = {
        // An excluded app activates and leaves during the read, with the same final PID.
        service.recordActivation(excluded)
        service.recordActivation(allowed)
        return [item]
    }
    service.poll()
    #expect(service.entries.map(\.preview) == ["new generation"])
}

private final class FakeCameraSession: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false
    private var starts = 0
    private var stops = 0
    var snapshot: (running: Bool, starts: Int, stops: Int) {
        lock.withLock { (running, starts, stops) }
    }
    func start() { lock.withLock { running = true; starts += 1 } }
    func stop() { lock.withLock { running = false; stops += 1 } }
}

@Test @MainActor func m5CameraQueuedStartAfterCollapse() async {
    let queue = DispatchQueue(label: "test.camera.delayed")
    let session = FakeCameraSession()
    let worker = CameraSessionWorker(queue: queue, operations: .init(
        configure: { true }, isRunning: { session.snapshot.running },
        start: { session.start() }, stop: { session.stop() }
    ))
    let service = CameraMirrorService(authorizationStatus: { .authorized }, accessRequest: {}, worker: worker)
    queue.suspend()
    service.setMirrorVisible(true)
    service.setMirrorVisible(false)
    queue.resume()
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        queue.async { done.resume() }
    }
    #expect(session.snapshot.starts == 0)
    #expect(!session.snapshot.running)
    #expect(!service.isRunning)
}

@Test @MainActor func m5CameraStopsIfCollapseDuringStart() async {
    let queue = DispatchQueue(label: "test.camera.start")
    let session = FakeCameraSession()
    let started = DispatchSemaphore(value: 0)
    let finish = DispatchSemaphore(value: 0)
    let worker = CameraSessionWorker(queue: queue, operations: .init(
        configure: { true }, isRunning: { session.snapshot.running },
        start: {
            session.start()
            started.signal()
            finish.wait()
        }, stop: { session.stop() }
    ))
    let service = CameraMirrorService(authorizationStatus: { .authorized }, accessRequest: {}, worker: worker)
    service.setMirrorVisible(true)
    let didStart = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
        DispatchQueue.global().async { done.resume(returning: started.wait(timeout: .now() + 5) == .success) }
    }
    #expect(didStart)
    service.setMirrorVisible(false)
    finish.signal()
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        queue.async { done.resume() }
    }
    #expect(session.snapshot.starts == 1)
    #expect(session.snapshot.stops == 1)
    #expect(!session.snapshot.running)
}

@Test @MainActor func m5ClipboardCleanupFailureAndLaunchRetry() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let ownership = ShelfStore(directory: root, cacheDirectory: root)
    let service = ClipboardHistoryService(directory: root, ownership: ownership)
    var settings = AppSettings()
    settings.clipboardPersistHistory = true
    service.applySettings(settings)
    let item = NSPasteboardItem()
    item.setString("pinned", forType: .string)
    service.capture(items: [item], source: nil)
    let pinned = try #require(service.entries.first?.id)
    service.pin(pinned, true)
    let other = NSPasteboardItem()
    other.setString("unpinned", forType: .string)
    service.capture(items: [other], source: nil)
    let unpinned = try #require(service.entries.first?.id)
    let path = root.appendingPathComponent(unpinned.uuidString)
    ownership.removeCacheItem = { _ in throw CocoaError(.fileWriteNoPermission) }
    settings.clipboardPersistHistory = false
    service.applySettings(settings)
    #expect(service.cleanupError != nil)
    #expect(fm.fileExists(atPath: path.path))
    // A deletion operation that reports success without removing the folder must still fail verification.
    ownership.removeCacheItem = { _ in }
    service.retryCleanup()
    #expect(service.cleanupError != nil)
    service.stop()

    let reopened = ClipboardHistoryService(directory: root)
    reopened.start(settings: settings)
    defer { reopened.stop() }
    #expect(reopened.cleanupError == nil)
    #expect(!fm.fileExists(atPath: path.path))
    #expect(reopened.entries.map(\.id) == [pinned])
    #expect(fm.fileExists(atPath: root.appendingPathComponent(pinned.uuidString).path))
}

@Test @MainActor func m5ClipboardUnreadableIndexProtectsUnknownPins() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let service = ClipboardHistoryService(directory: root)
    var settings = AppSettings()
    settings.clipboardPersistHistory = true
    service.applySettings(settings)
    let first = NSPasteboardItem()
    first.setString("pinned", forType: .string)
    service.capture(items: [first], source: nil)
    let pin = try #require(service.entries.first?.id)
    service.pin(pin, true)
    let second = NSPasteboardItem()
    second.setString("unpinned", forType: .string)
    service.capture(items: [second], source: nil)
    let unpin = try #require(service.entries.first?.id)
    let index = root.appendingPathComponent("index.json")
    let original = try Data(contentsOf: index)
    try Data("corrupt".utf8).write(to: index)
    let unrelated = root.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: unrelated, withIntermediateDirectories: false)
    settings.clipboardPersistHistory = false

    let reopened = ClipboardHistoryService(directory: root)
    reopened.start(settings: settings)
    defer { reopened.stop() }
    #expect(reopened.cleanupError != nil)
    for id in [pin, unpin] {
        #expect(fm.fileExists(atPath: root.appendingPathComponent(id.uuidString).path))
    }
    try original.write(to: index)
    reopened.retryCleanup()
    #expect(reopened.cleanupError == nil)
    #expect(reopened.entries.map(\.id) == [pin])
    #expect(fm.fileExists(atPath: root.appendingPathComponent(pin.uuidString).path))
    #expect(!fm.fileExists(atPath: root.appendingPathComponent(unpin.uuidString).path))
    #expect(fm.fileExists(atPath: unrelated.path))
}

@Test @MainActor func m5ClipboardAggregateAndDownsampleLimits() throws {
    let service = ClipboardHistoryService(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let fileBytes = Data("file:///tmp/".utf8) + Data(repeating: 97, count: 14_000_000)
    let files = (0..<3).map { _ in
        let item = NSPasteboardItem()
        item.setData(fileBytes, forType: .fileURL)
        return item
    }
    service.capture(items: files, source: nil)
    let entry = try #require(service.entries.first)
    #expect(entry.kind == .files)
    service.writePasteboardItems = { items in
        #expect(items.count == 2)
        #expect(items.compactMap { $0.data(forType: .fileURL)?.count }.reduce(0, +) <= 40_000_000)
        return true
    }
    service.copy(entry.id)

    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 9000, pixelsHigh: 2,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.bitmapData?.initialize(repeating: 255, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    let image = NSPasteboardItem()
    image.setData(png, forType: .png)
    service.capture(items: [image], source: nil)
    let imageEntry = try #require(service.entries.first)
    #expect(imageEntry.kind == .image)
    service.writePasteboardItems = { items in
        let bytes = items.first?.data(forType: .png)
        let decoded = bytes.flatMap { NSBitmapImageRep(data: $0) }
        #expect(decoded?.pixelsWide == 8192)
        #expect((bytes?.count ?? Int.max) <= 20_000_000)
        return true
    }
    service.copy(imageEntry.id)
}

@Test @MainActor func m5ManagedSetupFailureRefreshesSnapshotAndRecovery() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SettingsStore(file: root.appendingPathComponent("settings.json"))
    store.value.screenshotsEnabled = false
    let old = AppSettings.ScreenshotDefaults(location: "/tmp/old", showThumbnail: true)
    let new = AppSettings.ScreenshotDefaults(location: "/tmp/new", showThumbnail: nil)
    let preferences = FakeScreenshotPreferences(old)
    let service = ScreenshotService(directory: root, preferences: preferences, home: root)
    service.settingsStore = store
    service.applySettings(store.value)
    preferences.rejectWrites = true
    #expect(await service.enableManaged() == false)
    #expect(store.value.screenshotPreviousDefaults == nil)
    #expect(!service.managedRecoveryNeeded)
    preferences.value = new
    preferences.rejectWrites = false
    #expect(await service.enableManaged())
    #expect(store.value.screenshotPreviousDefaults == new)
    #expect(service.restoreDefaults())
    #expect(preferences.value == new)

    // Simulate a partial write followed by failed rollback.
    preferences.partialFailure = true
    #expect(await service.enableManaged() == false)
    #expect(service.managedRecoveryNeeded)
    #expect(store.value.screenshotPreviousDefaults == new)
    let reopened = ScreenshotService(directory: root, preferences: preferences, home: root)
    reopened.settingsStore = SettingsStore(file: root.appendingPathComponent("settings.json"))
    #expect(reopened.managedRecoveryNeeded)
    #expect(!service.restoreDefaults())
    #expect(service.managedRecoveryNeeded)
    preferences.partialFailure = false
    #expect(service.restoreDefaults())
    #expect(!service.managedRecoveryNeeded)
    #expect(preferences.value == new)
}

/// 0.5.2: the separate-Screenshots-folder mode is undone once, so the corner preview and the Desktop come back.
@Test @MainActor func screenshotsGoBackToMacOSBehaviourOnce() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SettingsStore(file: root.appendingPathComponent("settings.json"))
    store.value.screenshotsEnabled = false
    let preferences = FakeScreenshotPreferences(.init(location: nil, showThumbnail: nil))   // macOS defaults
    let service = ScreenshotService(directory: root, preferences: preferences, home: root)
    service.settingsStore = store
    service.applySettings(store.value)
    #expect(await service.enableManaged())
    #expect(preferences.value.showThumbnail == false)

    #expect(service.restoreSystemBehaviourOnce())
    #expect(preferences.value == .init(location: nil, showThumbnail: nil))   // Desktop, preview back
    #expect(!store.value.screenshotsManaged)
    #expect(store.value.screenshotsDesktopRestored)

    // Only once: someone who chooses the folder again afterwards keeps it.
    #expect(await service.enableManaged())
    #expect(!service.restoreSystemBehaviourOnce())
    #expect(store.value.screenshotsManaged)
}

/// Managed without a saved snapshot (older versions) still comes back to macOS's defaults; a failed write retries.
@Test @MainActor func screenshotRestoreWithoutSnapshotAndRetry() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SettingsStore(file: root.appendingPathComponent("settings.json"))
    store.value.screenshotsEnabled = false
    store.value.screenshotsManaged = true
    let preferences = FakeScreenshotPreferences(.init(location: root.appendingPathComponent("Screenshots").path, showThumbnail: false))
    let service = ScreenshotService(directory: root, preferences: preferences, home: root)
    service.settingsStore = store
    preferences.rejectWrites = true
    #expect(!service.restoreSystemBehaviourOnce())
    #expect(!store.value.screenshotsDesktopRestored)   // not marked done: next launch tries again
    preferences.rejectWrites = false
    #expect(service.restoreSystemBehaviourOnce())
    #expect(preferences.value == .init(location: nil, showThumbnail: nil))
}

/// Nobody in managed mode: nothing changes, and it's marked done.
@Test @MainActor func screenshotRestoreLeavesOthersAlone() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SettingsStore(file: root.appendingPathComponent("settings.json"))
    store.value.screenshotsEnabled = false
    let custom = AppSettings.ScreenshotDefaults(location: "/tmp/mine", showThumbnail: true)
    let preferences = FakeScreenshotPreferences(custom)
    let service = ScreenshotService(directory: root, preferences: preferences, home: root)
    service.settingsStore = store
    #expect(!service.restoreSystemBehaviourOnce())
    #expect(preferences.value == custom)
    #expect(store.value.screenshotsDesktopRestored)
}

@Test @MainActor func desktopIsNotReadUntilScreenshotAccessIsRequested() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    // No Desktop folder under this home, so any read of it fails and shows up as needsDesktopAccess.
    let preferences = FakeScreenshotPreferences(.init(location: nil, showThumbnail: nil))
    let service = ScreenshotService(directory: root, preferences: preferences, home: root)
    var settings = AppSettings()
    service.start(settings: settings)
    defer { service.stop() }
    service.reconcileFolder(retryAccess: true)
    #expect(service.desktopNotAsked)
    #expect(!service.needsDesktopAccess)

    settings.onboardingCompleted = true
    service.applySettings(settings)
    service.reconcileFolder(retryAccess: true)
    #expect(service.desktopNotAsked)
    #expect(!service.needsDesktopAccess)

    let reopened = ScreenshotService(directory: root, preferences: preferences, home: root)
    reopened.start(settings: try AppSettings.decode(JSONEncoder().encode(settings)))
    defer { reopened.stop() }
    #expect(reopened.desktopNotAsked)
    #expect(!reopened.needsDesktopAccess)

    settings.screenshotDesktopAccessRequested = true
    service.applySettings(settings)
    #expect(!service.desktopNotAsked)
    #expect(service.needsDesktopAccess)
}

@Test func existingOnboardedScreenshotUsersKeepTheirDesktopWatchingPreference() throws {
    let existing = try AppSettings.decode(Data(#"{"onboardingCompleted":true}"#.utf8))
    let unfinished = try AppSettings.decode(Data(#"{"onboardingCompleted":false}"#.utf8))
    #expect(existing.screenshotDesktopAccessRequested)
    #expect(!unfinished.screenshotDesktopAccessRequested)
}

@Test func screenshotInboxAsksBeforeAnyProtectedFolder() {
    let home = "/Users/u"
    for path in ["/Users/u/Desktop", "/Users/u/Documents/Screenshots", "/Users/u/Downloads", "/Users/u/Library/Mobile Documents/com~apple~CloudDocs/Shots", "/Volumes/Disk/Shots"] {
        #expect(ScreenshotService.isProtected(path, home: home))
    }
    #expect(!ScreenshotService.isProtected("/Users/u/Screenshots", home: home))
    #expect(!ScreenshotService.isProtected("/Users/u/DesktopStuff", home: home))
}
