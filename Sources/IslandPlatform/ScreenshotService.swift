import AppKit
import CoreServices
import Darwin
import IslandCore
import UniformTypeIdentifiers

@MainActor @Observable
public final class ScreenshotService {
    private struct Kept: Codable, Equatable {
        let url: URL
        let inode: UInt64
        var volumeUUID: String? = nil
        var originalURL: URL? = nil
    }
    public private(set) var items: [ScreenshotItem] = []
    public private(set) var needsDesktopAccess = false
    /// The Screenshot Inbox waits for the user to ask before touching the Desktop.
    public var desktopNotAsked: Bool { isDesktopAccessDeferred(for: folder) }
    /// Folders macOS asks about (Files & Folders, iCloud Drive, other volumes): the inbox waits for the user's click
    /// before reading any of them, not only the Desktop (Codex 0.9.0 sweep #5).
    private func isDesktop(_ url: URL) -> Bool { Self.isProtected(url.standardizedFileURL.path, home: home.standardizedFileURL.path) }
    public nonisolated static func isProtected(_ path: String, home: String) -> Bool {
        let protected = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents"].map { home + "/" + $0 }
        return path.hasPrefix("/Volumes/") || protected.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
    /// What the access button names: "Desktop", or the folder's own name.
    public var folderName: String { folder.lastPathComponent }
    private func isDesktopAccessDeferred(for folder: URL) -> Bool {
        !settings.screenshotDesktopAccessRequested && isDesktop(folder)
    }
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let shelf: ShelfService
    private var settings = AppSettings()
    @ObservationIgnored private var kept: [Kept] = []
    @ObservationIgnored private var seen: [URL: UInt64] = [:]
    @ObservationIgnored private var samples: [ScreenshotItem] = []
    @ObservationIgnored private var query: NSMetadataQuery?
    @ObservationIgnored private var watchedFolder: URL?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var watch: DispatchSourceFileSystemObject?
    @ObservationIgnored private var tidyTimer: Timer?
    @ObservationIgnored private var thumbnailIDs: [URL: UUID] = [:]
    @ObservationIgnored private var sharingPicker: NSSharingServicePicker?
    @ObservationIgnored private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    private var index: URL { directory.appendingPathComponent("Screenshots.json") }
    @ObservationIgnored public var settingsStore: SettingsStore?
    @ObservationIgnored private let preferences: any ScreenshotPreferences
    @ObservationIgnored private let home: URL
    private var changingDefaults = false
    public var managedRecoveryNeeded: Bool {
        !changingDefaults && settingsStore?.value.screenshotsManaged == false && settingsStore?.value.screenshotPreviousDefaults != nil
    }
    public var folder: URL { Self.location(preferences.read().location, home: home) }

    public init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland"), shelf: ShelfService = ShelfService(), preferences: any ScreenshotPreferences = SystemScreenshotPreferences(), home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.directory = directory
        self.shelf = shelf
        self.preferences = preferences
        self.home = home
        if let data = try? Data(contentsOf: index), let values = try? JSONDecoder().decode([Kept].self, from: data) { kept = values }
    }
    public nonisolated static func location(_ value: String?, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let path = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2)), isDirectory: true).standardizedFileURL }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL }
        return home.appendingPathComponent("Desktop", isDirectory: true).standardizedFileURL
    }
    public func applySettings(_ settings: AppSettings) {
        let changed = self.settings.screenshotsEnabled != settings.screenshotsEnabled
            || self.settings.screenshotsManaged != settings.screenshotsManaged
            || self.settings.screenshotDesktopAccessRequested != settings.screenshotDesktopAccessRequested
        self.settings = settings
        if changed {
            stop()
            if settings.screenshotsEnabled { start(settings: settings) }
            else { items = samples; needsDesktopAccess = false }
        }
    }
    public func start(settings: AppSettings) {
        self.settings = settings
        guard settings.screenshotsEnabled, query == nil else { return }
        let folder = folder
        if isDesktopAccessDeferred(for: folder) {
            items = samples
            needsDesktopAccess = false
            return
        }
        watchedFolder = folder
        let listing = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        needsDesktopAccess = listing == nil && isDesktop(folder)
        guard let listing else { return }
        seen = Dictionary(uniqueKeysWithValues: listing.compactMap { url in inode(url).map { (url.standardizedFileURL, $0) } })
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1")
        query.searchScopes = [folder.path]
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSoon() }
            })
        }
        self.query = query
        query.start()
        let fd = open(folder.path, O_EVTONLY)
        if fd >= 0 {
            let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            watcher.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.refreshSoon() } }
            watcher.setCancelHandler { close(fd) }
            watch = watcher
            watcher.resume()
        }
        refresh()
        tidy()
        let timer = Timer(timeInterval: 21600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tidy() } }
        tidyTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    public func stop() {
        query?.stop()
        query = nil
        watchedFolder = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        watch?.cancel()
        watch = nil
        tidyTimer?.invalidate()
        tidyTimer = nil
        pendingRefresh?.cancel(); pendingRefresh = nil
        verdicts = [:]
    }
    /// Rebind when the system screenshot location changes, and retry access when Settings is revisited.
    public func reconcileFolder(retryAccess: Bool = false) {
        guard settings.screenshotsEnabled else { return }
        let folder = folder
        if isDesktopAccessDeferred(for: folder) {
            if watchedFolder != nil {
                stop()
                items = samples
                needsDesktopAccess = false
            }
            return
        }
        // Recheck a denied request so enabling Desktop access in System Settings takes effect without a restart.
        if watchedFolder != folder || (query == nil && (retryAccess || needsDesktopAccess)) {
            stop()
            start(settings: settings)
        }
    }
    private func inode(_ url: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber)?.uint64Value
    }
    private nonisolated static func isCapture(_ url: URL) -> Bool {
        if let metadata = MDItemCreate(kCFAllocatorDefault, url.path as CFString),
           let value = MDItemCopyAttribute(metadata, "kMDItemIsScreenCapture" as CFString) as? NSNumber, value.boolValue { return true }
        let name = "com.apple.metadata:kMDItemIsScreenCapture"
        let length = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard length > 0, length < 4096 else { return false }
        var data = Data(count: length)
        let count = data.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, length, 0, XATTR_NOFOLLOW) }
        guard count == length else { return false }
        return ((try? PropertyListSerialization.propertyList(from: data, format: nil)) as? NSNumber)?.boolValue == true
    }
    private func isRegular(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular
    }
    private func volumeUUID(_ url: URL) -> String? {
        try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }
    private func matches(_ record: Kept, url: URL, inode id: UInt64) -> Bool {
        guard record.inode == id else { return false }
        if let volume = record.volumeUUID { return volumeUUID(url) == volume }
        return record.url == url || record.originalURL == url
    }
    func isKept(_ url: URL) -> Bool {
        if (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames)?.contains("Kept") == true { return true }
        guard let id = inode(url) else { return false }
        if kept.contains(where: { matches($0, url: url, inode: id) }) { return true }
        return url.deletingLastPathComponent().path == folder.appendingPathComponent("Kept", isDirectory: true).path
    }
    /// Folder and Spotlight events come in bursts (one screenshot fires several): they're folded into one pass
    /// a moment later (Codex 0.9.0 sweep #9).
    @ObservationIgnored private var pendingRefresh: DispatchWorkItem?
    private func refreshSoon() {
        guard pendingRefresh == nil else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.pendingRefresh = nil; self?.refresh() } }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
    /// Whether each file in the folder is a screenshot, so a busy Desktop's other files are asked about once, not
    /// on every pass. A "no" is kept only for files older than a minute (a new screenshot's flag can come late).
    @ObservationIgnored private var verdicts: [URL: (inode: UInt64?, capture: Bool)] = [:]
    private func isCaptureRemembered(_ url: URL, created: Date?) -> Bool {
        let key = url.standardizedFileURL, id = inode(url)
        if let known = verdicts[key], known.inode == id { return known.capture }
        let capture = isRegular(url) && Self.isCapture(url)
        if capture || Date.now.timeIntervalSince(created ?? .now) > 60 { verdicts[key] = (id, capture) }
        return capture
    }
    private func refresh() {
        pendingRefresh?.cancel(); pendingRefresh = nil
        let folder = folder
        guard settings.screenshotsEnabled, !isDesktopAccessDeferred(for: folder) else { return }
        let listed = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let present = Set(listed.map(\.standardizedFileURL))
        verdicts = verdicts.filter { present.contains($0.key) }
        var captures = Set(listed.filter {
            isCaptureRemembered($0, created: try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate)
        }.map(\.standardizedFileURL))
        if let query {
            query.disableUpdates()
            for result in query.results {
                if let item = result as? NSMetadataItem, let path = item.value(forAttribute: NSMetadataItemPathKey) as? String {
                    let url = URL(fileURLWithPath: path).standardizedFileURL
                    if url.deletingLastPathComponent().path == folder.path, !captures.contains(url),
                       isRegular(url), Self.isCapture(url) { captures.insert(url) }
                }
            }
            query.enableUpdates()
        }
        captures.formUnion(kept.filter { matches($0, url: $0.url, inode: inode($0.url) ?? 0) && isRegular($0.url) }.map(\.url))
        let keptFolder = folder.appendingPathComponent("Kept", isDirectory: true)
        if (try? FileManager.default.attributesOfItem(atPath: keptFolder.path)[.type] as? FileAttributeType) == .typeDirectory {
            let files = (try? FileManager.default.contentsOfDirectory(at: keptFolder, includingPropertiesForKeys: nil)) ?? []
            captures.formUnion(files.filter { isRegular($0) && Self.isCapture($0) }.map(\.standardizedFileURL))
        }
        let now = Date.now
        items = (captures.compactMap { url -> ScreenshotItem? in
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? now
            let kept = isKept(url)
            guard kept || now.timeIntervalSince(date) < 30 * 86400 else { return nil }
            if !kept, let id = inode(url), seen[url] != id { stream.continuation.yield(.screenshotTaken(url: url)) }
            return ScreenshotItem(url: url, date: date, isKept: kept)
        } + samples).sorted { $0.date > $1.date }
        for url in captures { seen[url] = inode(url) }
    }
    @discardableResult private func saveKept() -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(kept).write(to: index, options: .atomic)
            return true
        } catch { return false }
    }
    /// Returns where the file is afterwards (it moves into or out of Kept/), or nil if nothing changed.
    @discardableResult public func keep(_ url: URL) -> URL? { setKept(url, true) }
    @discardableResult public func unkeep(_ url: URL) -> URL? { setKept(url, false) }
    @discardableResult private func setKept(_ url: URL, _ value: Bool) -> URL? {
        if let i = samples.firstIndex(where: { $0.url == url }) {
            samples[i].isKept = value
            if let j = items.firstIndex(where: { $0.url == url }) { items[j].isKept = value }
            return url
        }
        guard items.contains(where: { $0.url == url }), isRegular(url), let id = inode(url) else { return nil }
        let existing = kept.first { matches($0, url: url, inode: id) }
        guard isKept(url) != value else { return nil }
        let fm = FileManager.default
        let before = kept
        var destination = url
        if value {
            guard Self.isCapture(url), url.deletingLastPathComponent().standardizedFileURL.path == folder.path else { return nil }
            let keptFolder = folder.appendingPathComponent("Kept", isDirectory: true)
            do {
                try fm.createDirectory(at: keptFolder, withIntermediateDirectories: false)
            } catch {
                guard (try? fm.attributesOfItem(atPath: keptFolder.path)[.type] as? FileAttributeType) == .typeDirectory else { return nil }
            }
            destination = uniqueDestination(in: keptFolder, name: url.lastPathComponent)
            // Persist the identity before moving, so an interrupted move still leaves a recoverable record.
            kept.append(Kept(url: destination, inode: id, volumeUUID: volumeUUID(url), originalURL: url))
        } else {
            let parent = existing?.originalURL?.deletingLastPathComponent() ?? folder
            guard (try? fm.attributesOfItem(atPath: parent.path)[.type] as? FileAttributeType) == .typeDirectory else { return nil }
            destination = uniqueDestination(in: parent, name: existing?.originalURL?.lastPathComponent ?? url.lastPathComponent)
            if url.deletingLastPathComponent().path == parent.path { destination = url }
            kept.removeAll { matches($0, url: url, inode: id) }
        }
        if value, !saveKept() { kept = before; return nil }
        if destination != url {
            do { try fm.moveItem(at: url, to: destination) }
            catch { kept = before; if value { saveKept() }; return nil }
        }
        if !value, !saveKept() {
            kept = before
            if destination != url { try? fm.moveItem(at: destination, to: url) }
            return nil
        }
        seen[destination] = id
        var mutable = destination
        if var tags = try? destination.resourceValues(forKeys: [.tagNamesKey]) {
            var names = tags.tagNames ?? []
            names.removeAll { $0 == "Kept" }
            if value { names.append("Kept") }
            tags.tagNames = names
            try? mutable.setResourceValues(tags)
        }
        refresh()
        return destination
    }
    private func uniqueDestination(in folder: URL, name: String) -> URL {
        let candidate = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        let unique = folder.appendingPathComponent(stem + "-" + UUID().uuidString)
        return ext.isEmpty ? unique : unique.appendingPathExtension(ext)
    }
    public func trash(_ urls: Set<URL>) {
        for url in urls where items.contains(where: { $0.url == url }) {
            if samples.contains(where: { $0.url == url }) { samples.removeAll { $0.url == url }; continue }
            if isRegular(url), Self.isCapture(url), (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil {
                kept.removeAll { $0.url == url }
            }
        }
        saveKept()
        refresh()
    }
    public func copy(_ urls: Set<URL>) {
        let valid = urls.filter { url in items.contains { $0.url == url } }
        guard !valid.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(valid.map { $0 as NSURL })
    }
    public func reveal(_ urls: Set<URL>) { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
    public func markup(_ url: URL) {
        guard let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else { return }
        NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
    }
    public func share(_ urls: Set<URL>, from view: NSView, rect: NSRect) {
        let picker = NSSharingServicePicker(items: Array(urls))
        sharingPicker = picker
        picker.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }
    public func thumbnail(for item: ScreenshotItem) -> NSImage {
        let id = thumbnailIDs[item.url] ?? UUID()
        thumbnailIDs[item.url] = id
        return shelf.thumbnail(for: ShelfItem(id: id, kind: .file, displayName: item.url.lastPathComponent, url: item.url))
    }
    public func thumbnail(for url: URL) -> NSImage { thumbnail(for: items.first { $0.url == url } ?? ScreenshotItem(url: url, date: .now)) }
    public func dragItems(for urls: Set<URL>) -> [NSDraggingItem] {
        items.filter { urls.contains($0.url) }.map {
            let item = NSDraggingItem(pasteboardWriter: $0.url as NSURL)
            item.setDraggingFrame(NSRect(x: 0, y: 0, width: 84, height: 52), contents: thumbnail(for: $0))
            return item
        }
    }
    public nonisolated static func tidyCandidates(_ items: [ScreenshotItem], folder: URL, days: Int, now: Date, since: Date? = nil,
                                                  isCapture: (URL) -> Bool) -> [URL] {
        guard days > 0 else { return [] }
        return items.filter { item in !item.isKept && item.url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == folder.resolvingSymlinksInPath().standardizedFileURL.path
            && since.map { item.date >= $0 } ?? true
            && now.timeIntervalSince(item.date) > Double(days) * 86400 && isCapture(item.url) }.map(\.url)
    }
    public func tidy() {
        let folder = folder
        guard settings.screenshotsEnabled, settings.screenshotTidyDays > 0, !isDesktopAccessDeferred(for: folder) else { return }
        // First run: start the clock now, so screenshots that were already there are never trashed.
        guard let since = settingsStore?.value.screenshotTidySince ?? settings.screenshotTidySince else {
            settingsStore?.value.screenshotTidySince = .now
            return
        }
        let listed = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let candidates = listed.compactMap { url -> ScreenshotItem? in
            guard let date = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate else { return nil }
            return ScreenshotItem(url: url, date: date, isKept: isKept(url))
        }
        let identities = Dictionary(uniqueKeysWithValues: candidates.compactMap { item in inode(item.url).map { (item.url, $0) } })
        for url in Self.tidyCandidates(candidates, folder: folder, days: settings.screenshotTidyDays, now: .now, since: since, isCapture: { isRegular($0) && Self.isCapture($0) }) {
            guard let id = identities[url], inode(url) == id, !isKept(url), isRegular(url), Self.isCapture(url) else { continue }
            _ = try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        refresh()
    }
    public func enableManaged() async -> Bool {
        guard !changingDefaults, let store = settingsStore else { return false }
        if store.value.screenshotsManaged { return true }
        guard !managedRecoveryNeeded else { return false }
        changingDefaults = true
        defer { changingDefaults = false }
        let target = home.appendingPathComponent("Screenshots", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        } catch { return false }
        let previous = preferences.read()
        store.value.screenshotPreviousDefaults = previous
        guard store.error == nil else {
            rollbackSetup(previous, store: store)
            return false
        }
        let desired = AppSettings.ScreenshotDefaults(location: target.path, showThumbnail: false)
        guard preferences.write(desired) else {
            rollbackSetup(previous, store: store)
            return false
        }
        try? await Task.sleep(for: .seconds(1))
        if preferences.read() != desired {
            preferences.reloadSystemUI()
            guard preferences.read() == desired else {
                rollbackSetup(previous, store: store)
                return false
            }
        }
        store.value.screenshotsManaged = true
        guard store.error == nil else {
            rollbackSetup(previous, store: store)
            return false
        }
        stop(); start(settings: store.value)
        return true
    }
    private func rollbackSetup(_ previous: AppSettings.ScreenshotDefaults, store: SettingsStore) {
        _ = preferences.write(previous)
        var value = store.value
        value.screenshotsManaged = false
        let verified = preferences.read() == previous
        value.screenshotPreviousDefaults = verified ? nil : previous
        store.value = value
        if verified, store.error != nil {
            // Keep the recovery snapshot if clearing it could not be persisted.
            store.value.screenshotPreviousDefaults = previous
        }
    }

    @discardableResult public func restoreDefaults() -> Bool {
        guard !changingDefaults, let store = settingsStore, let previous = store.value.screenshotPreviousDefaults else { return false }
        changingDefaults = true
        defer { changingDefaults = false }
        let managed = preferences.read()
        let recovering = !store.value.screenshotsManaged
        let wrote = preferences.write(previous)
        guard (wrote || recovering), preferences.read() == previous else {
            if !recovering { _ = preferences.write(managed) }
            return false
        }
        var value = store.value
        value.screenshotsManaged = false
        value.screenshotPreviousDefaults = nil
        let before = store.value
        store.value = value
        guard store.error == nil else {
            store.value = before
            if !recovering { _ = preferences.write(managed) }
            return false
        }
        stop(); start(settings: value)
        return true
    }
    /// Once per install (0.5.2): anyone using the separate Screenshots folder goes back to how macOS was before —
    /// screenshots on the Desktop with the preview in the corner. True when something was changed.
    @discardableResult public func restoreSystemBehaviourOnce() -> Bool {
        guard let store = settingsStore, !store.value.screenshotsDesktopRestored else { return false }
        var changed = false
        if store.value.screenshotsManaged || managedRecoveryNeeded {
            // No saved snapshot means macOS's own defaults were in place: clearing both keys brings them back.
            if store.value.screenshotPreviousDefaults == nil {
                store.value.screenshotPreviousDefaults = .init(location: nil, showThumbnail: nil)
            }
            changed = restoreDefaults()
            guard changed else { return false }   // try again next launch
        }
        store.value.screenshotsDesktopRestored = true
        return changed
    }

    public func addSample() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = root.appendingPathComponent("Screenshot.png")
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        for y in 0..<100 { for x in 0..<160 { bitmap.setColor(.systemBlue, atX: x, y: y) } }
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return }
        do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false); try png.write(to: url) } catch { return }
        let sample = ScreenshotItem(url: url, date: .now)
        samples.insert(sample, at: 0)
        items.insert(sample, at: 0)
        stream.continuation.yield(.screenshotTaken(url: url))
    }
}

/// Injectable preferences boundary; no screenshot settings are changed by tests.
@MainActor public protocol ScreenshotPreferences {
    func read() -> AppSettings.ScreenshotDefaults
    func write(_ value: AppSettings.ScreenshotDefaults) -> Bool
    func reloadSystemUI()
}

@MainActor public struct SystemScreenshotPreferences: ScreenshotPreferences {
    private let domain = "com.apple.screencapture" as CFString
    public init() {}
    public func read() -> AppSettings.ScreenshotDefaults {
        .init(location: CFPreferencesCopyAppValue("location" as CFString, domain) as? String,
              showThumbnail: CFPreferencesCopyAppValue("show-thumbnail" as CFString, domain) as? Bool)
    }
    public func write(_ value: AppSettings.ScreenshotDefaults) -> Bool {
        CFPreferencesSetAppValue("location" as CFString, value.location as CFString?, domain)
        CFPreferencesSetAppValue("show-thumbnail" as CFString, value.showThumbnail.map { $0 ? kCFBooleanTrue : kCFBooleanFalse } ?? nil, domain)
        return CFPreferencesAppSynchronize(domain)
    }
    public func reloadSystemUI() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["SystemUIServer"]
        try? process.run()
    }
}
