import AppKit
import Foundation
import IslandCore
import Testing
@testable import IslandPlatform

@Test @MainActor func m5ActivityLimitsAndExpiry() {
    var now = Date(timeIntervalSince1970: 10000)
    let service = ActivityAPIService(now: { now })
    for i in 0..<21 {
        service.handle(URL(string: "notchisland://activity?id=a\(i)&title=Build")!)
    }
    #expect(service.activities.count == 8)
    #expect(service.activities.first?.id == "a19")
    #expect(service.activities.last?.id == "a12")
    now.addTimeInterval(1)
    service.handle(URL(string: "notchisland://activity?id=a19&title=Build&state=succeeded")!)
    #expect(service.activities.first?.state == .succeeded)
    service.handle(URL(string: "notchisland://activity?id=a19&action=end")!)
    #expect(service.activities.count == 7)
    now.addTimeInterval(1800)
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
    #expect(ScreenshotService.location(nil).path == NSHomeDirectory() + "/Desktop")
    #expect(ScreenshotService.location("~/Screenshots").path == NSHomeDirectory() + "/Screenshots")
}

@MainActor private final class FakeScreenshotPreferences: ScreenshotPreferences {
    var value: AppSettings.ScreenshotDefaults
    var reloads = 0
    init(_ value: AppSettings.ScreenshotDefaults) { self.value = value }
    func read() -> AppSettings.ScreenshotDefaults { value }
    func write(_ value: AppSettings.ScreenshotDefaults) -> Bool { self.value = value; return true }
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
        #expect(await service.enableManaged())
        #expect(preferences.value.location == root.appendingPathComponent("Screenshots").path)
        #expect(preferences.value.showThumbnail == false)
        #expect(SettingsStore(file: file).value.screenshotPreviousDefaults == previous)
        #expect(preferences.reloads == 0)
        #expect(service.restoreDefaults())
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
