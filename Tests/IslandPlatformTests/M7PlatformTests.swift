import Foundation
import Testing
import IslandCore
@testable import IslandPlatform

@MainActor private final class MockTap: AudioProcessTap {
    var heartbeat: UInt64 = 1
    var healthy = true
    var stopped = false
    var gain: Float = 1
    var muted = false
    func set(gain: Float, muted: Bool) { self.gain = gain; self.muted = muted }
    func stop() { stopped = true }
}
@MainActor private final class MockBackend: AudioProcessBackend {
    var entries = [AudioProcessEntry(app: .init(id: "app", bundleID: "app", name: "App", pids: [2, 3]), objectIDs: [10, 11], bundleIDs: ["app", "app.helper"], output: .init(device: 1, sampleRate: 48000), playing: true)]
    var created: [MockTap] = []
    var attempts = 0
    var nextError: AudioProcessError?
    var availabilityError: String?
    var restart: (@MainActor @Sendable () -> Void)?
    func startMonitoring(onRestart: @escaping @MainActor @Sendable () -> Void) { restart = onRestart }
    func stopMonitoring() { restart = nil }
    func processes() -> [AudioProcessEntry] { entries }
    func makeTap(for entry: AudioProcessEntry, gain: Float, muted: Bool) throws -> any AudioProcessTap {
        attempts += 1
        if let nextError { self.nextError = nil; throw nextError }
        let tap = MockTap(); tap.set(gain: gain, muted: muted); created.append(tap); return tap
    }
}
@MainActor struct AppVolumeServiceTests {
    @Test func lifecycle() throws {
        let suite = "M7-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = MockBackend()
        var now: TimeInterval = 0
        let service = AppVolumeService(backend: backend, defaults: defaults, uptime: { now })
        service.start(); defer { service.stop() }
        #expect(service.apps.count == 1); #expect(backend.created.isEmpty)
        #expect(service.requestPermissionIfNeeded())
        service.setVolume(0.5, for: "app")
        #expect(service.activeTapCount == 1); #expect(backend.created.last?.gain == 0.25)
        service.setVolume(1, for: "app")
        #expect(service.activeTapCount == 0); #expect(backend.created.last?.stopped == true)
        service.setMuted(true, for: "app")
        #expect(backend.created.last?.muted == true)
        let old = try #require(backend.created.last)
        backend.entries[0].output.device = 2; service.refresh()
        #expect(old.stopped); #expect(service.activeTapCount == 1)
        let beforeRateChange = try #require(backend.created.last)
        backend.entries[0].output.sampleRate = 44100; service.refresh()
        #expect(beforeRateChange.stopped); #expect(service.activeTapCount == 1)
        let beforeDeath = try #require(backend.created.last)
        beforeDeath.healthy = false; service.refresh()
        #expect(beforeDeath.stopped); #expect(service.activeTapCount == 1)
        let beforeRestart = try #require(backend.created.last)
        backend.restart?()
        #expect(beforeRestart.stopped); #expect(service.activeTapCount == 1)
        service.willSleep(); #expect(service.activeTapCount == 0); #expect(backend.created.last?.stopped == true)
        service.didWake(); #expect(service.activeTapCount == 1)
        now = 4; service.refresh()
        #expect(service.activeTapCount == 0); #expect(backend.created.last?.stopped == true)
        service.setMuted(true, for: "app"); #expect(service.activeTapCount == 1)
        service.stop(); #expect(backend.created.filter { !$0.stopped }.isEmpty); #expect(service.activeTapCount == 0)
        #expect(backend.restart == nil)
        service.setVolume(0.2, for: "app"); #expect(service.activeTapCount == 0)
    }
    @Test func blockedGateAndSampleIsolation() throws {
        let suite = "M7-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = MockBackend()
        backend.availabilityError = "Gate blocked"
        let service = AppVolumeService(backend: backend, defaults: defaults)
        service.start()
        #expect(service.liveAvailabilityError == "Gate blocked")
        #expect(!service.requestPermissionIfNeeded())
        service.setVolume(0.25, for: "app")
        #expect(backend.created.isEmpty)
        service.injectSample()
        service.start()
        #expect(service.lastError == nil)
        #expect(service.liveAvailabilityError == nil)
        service.setVolume(0.25, for: "sample.safari")
        #expect(service.apps.last?.volume == 0.25)
        service.resetAll()
        #expect(service.apps.allSatisfy { !$0.needsTap })
        #expect(backend.created.isEmpty)
        service.injectSample(false)
        #expect(service.liveAvailabilityError == "Gate blocked")
        #expect(service.apps.isEmpty)
    }

    @Test func tapLimitAndReset() throws {
        let suite = "M7-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = MockBackend()
        backend.entries = (0..<9).map { i in
            .init(app: .init(id: "app.\(i)", bundleID: "app.\(i)", name: "App", pids: [Int32(i + 10)]),
                  objectIDs: [UInt32(i + 100)], bundleIDs: ["app.\(i)"],
                  output: .init(device: 1, sampleRate: 48000), playing: true)
        }
        let service = AppVolumeService(backend: backend, defaults: defaults)
        service.start(); defer { service.stop() }
        #expect(service.requestPermissionIfNeeded())
        for entry in backend.entries { service.setMuted(true, for: entry.app.id) }
        #expect(service.activeTapCount == 8)
        #expect(backend.created.count == 8)
        #expect(service.apps.last?.status == .failed("Eight adjusted apps maximum"))
        service.resetAll()
        #expect(service.activeTapCount == 0)
        #expect(backend.created.allSatisfy { $0.stopped })
        #expect(service.apps.allSatisfy { !$0.needsTap && $0.status == .direct })
    }

    @Test func rememberedLevelsWaitForPlayback() throws {
        let suite = "M7-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = MockBackend()
        let first = AppVolumeService(backend: backend, defaults: defaults)
        first.start()
        #expect(first.requestPermissionIfNeeded())
        first.setVolume(0.4, for: "app")
        first.stop()
        let second = AppVolumeService(backend: backend, defaults: defaults)
        second.rememberLevels = true
        second.start()
        #expect(second.activeTapCount == 0)
        second.setVolume(0.4, for: "app")
        second.stop()
        let third = AppVolumeService(backend: backend, defaults: defaults)
        third.rememberLevels = true
        third.start(reattachOnNewPlayback: true)
        defer { third.stop() }
        #expect(third.apps.first?.volume == 0.4)
        #expect(third.activeTapCount == 0)
        backend.entries[0].playing = false; third.refresh()
        #expect(third.activeTapCount == 0)
        backend.entries[0].playing = true; third.refresh()
        #expect(third.activeTapCount == 1)
        third.resetAll()
        #expect(third.activeTapCount == 0)
    }

    @Test func transientFailureRetryAndPause() throws {
        let suite = "M7-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = MockBackend()
        var now: TimeInterval = 0
        let service = AppVolumeService(backend: backend, defaults: defaults, uptime: { now })
        service.start(); defer { service.stop() }
        #expect(service.requestPermissionIfNeeded())
        backend.nextError = .unsupportedFormat
        service.setVolume(0.4, for: "app")
        #expect(backend.attempts == 1 && service.activeTapCount == 0)
        now = 2; service.refresh()
        #expect(backend.attempts == 1)
        now = 3; service.refresh()
        #expect(backend.attempts == 2 && service.activeTapCount == 1)
        #expect(service.lastError == nil)
        let beforePause = try #require(backend.created.last)
        backend.entries[0].playing = false; now = 7; service.refresh()
        #expect(beforePause.stopped && service.activeTapCount == 0)
        #expect(service.lastError == nil && service.apps.first?.volume == 0.4)
        backend.entries[0].playing = true; service.refresh()
        #expect(service.activeTapCount == 1)
        backend.nextError = .unsupportedFormat
        backend.entries[0].output.device = 2; service.refresh()
        #expect(service.activeTapCount == 0)
        backend.entries[0].output.device = 3; service.refresh()
        #expect(service.activeTapCount == 1 && service.lastError == nil)
        backend.nextError = .permission
        backend.entries[0].output.device = 4; service.refresh()
        #expect(service.permissionState == .denied)
        let attempts = backend.attempts
        now = 100; service.refresh()
        #expect(backend.attempts == attempts)
    }
    @Test func hiddenMixerSuspendsAndSampleResetPreservesRealLevels() throws {
        let suite = "M7-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = MockBackend()
        let service = AppVolumeService(backend: backend, defaults: defaults)
        defer { service.stop() }
        service.setMixerVisible(true)
        #expect(service.isPolling)
        service.setMixerVisible(false)
        #expect(!service.isPolling && backend.restart == nil)
        service.injectSample()
        service.setMixerVisible(true)
        #expect(!service.isPolling)
        service.injectSample(false)
        #expect(service.isPolling && service.apps.first?.id == "app")
        service.setMixerVisible(true)
        #expect(service.requestPermissionIfNeeded())
        service.setVolume(0.4, for: "app")
        service.setMixerVisible(false)
        #expect(service.isPolling && service.activeTapCount == 1)
        service.rememberLevels = true
        let persisted = try #require(defaults.data(forKey: "M7RememberedAppLevels"))
        service.injectSample()
        service.resetAll()
        #expect(defaults.data(forKey: "M7RememberedAppLevels") == persisted)
        service.injectSample(false)
        #expect(service.apps.first?.volume == 0.4)
        service.rememberLevels = false
        service.resetAll()
        #expect(!service.isPolling && service.activeTapCount == 0)
    }
    /// M9 audit: helpers register as background apps of their own; they must group under their host.
    @Test func backgroundHelperIsNotItsOwnHost() {
        typealias Host = HALAudioProcessBackend.HostCandidate
        let hosts = [
            Host(bundleID: "com.google.Chrome", regular: true, prohibited: false),
            Host(bundleID: "com.google.Chrome.helper", regular: false, prohibited: false),
            Host(bundleID: "com.apple.WebKit.GPU", regular: false, prohibited: false),
            Host(bundleID: "com.apple.WebKit.GPU", regular: false, prohibited: false),
            Host(bundleID: "com.example.menubar", regular: false, prohibited: false),
            Host(bundleID: "com.example.hidden", regular: false, prohibited: true),
        ]
        #expect(HALAudioProcessBackend.bundleOwner(bundle: "com.google.Chrome.helper", among: hosts) == 0)
        #expect(HALAudioProcessBackend.bundleOwner(bundle: "com.google.Chrome", among: hosts) == 0)
        // No WebKit instance owns another: the responsible-PID lookup decides instead.
        #expect(HALAudioProcessBackend.bundleOwner(bundle: "com.apple.WebKit.GPU", among: hosts) == nil)
        // A background (menu bar) app still owns its own nested helpers.
        #expect(HALAudioProcessBackend.bundleOwner(bundle: "com.example.menubar.helper", among: hosts) == 4)
        #expect(HALAudioProcessBackend.bundleOwner(bundle: "com.example.hidden.helper", among: hosts) == nil)
        #expect(HALAudioProcessBackend.bundleOwner(bundle: nil, among: hosts) == nil)
        // The PID fallback applies the same rule (Codex audit r1 #2): another WebKit GPU instance is not a host,
        // so the search goes on to the real app, or finds none and the service gets no mixer row.
        #expect(!HALAudioProcessBackend.isHost(hosts[3], of: "com.apple.WebKit.GPU"))
        #expect(HALAudioProcessBackend.isHost(hosts[0], of: "com.apple.WebKit.GPU"))
        #expect(HALAudioProcessBackend.isHost(hosts[4], of: "com.apple.WebKit.GPU"))
        #expect(!HALAudioProcessBackend.isHost(hosts[5], of: "com.apple.WebKit.GPU"))
        let apps: [Int32: HALAudioProcessBackend.HostCandidate] = [50: hosts[3], 60: hosts[0]]
        let isHost = { (pid: Int32) in apps[pid].map { HALAudioProcessBackend.isHost($0, of: "com.apple.WebKit.GPU") } ?? false }
        let parents: [Int32: Int32] = [40: 50, 50: 60, 60: 1, 41: 50]
        #expect(HALAudioProcessBackend.ownerPID(of: 40, bundle: "com.apple.WebKit.GPU", parent: { parents[$0] },
                                                responsible: { _ in 50 }, isHost: isHost) == 60)
        let orphanParents: [Int32: Int32] = [41: 50, 50: 1]
        #expect(HALAudioProcessBackend.ownerPID(of: 41, bundle: "com.apple.WebKit.GPU", parent: { orphanParents[$0] },
                                                responsible: { _ in 50 }, isHost: isHost) == nil)
    }
    /// Codex audit r2 #2: a host found by PID without a bundle ID never lends the helper's shared bundle to the row.
    @Test func rowIdentityNeverUsesSharedHelperBundle() {
        let gpu = "com.apple.WebKit.GPU"
        let bundleless = HALAudioProcessBackend.rowIdentity(pid: 40, bundle: gpu, processBundle: gpu, owner: (60, nil))
        #expect(bundleless.id == "pid:60" && bundleless.canonical == nil)
        #expect(HALAudioProcessBackend.restoreBundles(actual: gpu, canonical: bundleless.canonical).isEmpty)
        let safari = HALAudioProcessBackend.rowIdentity(pid: 40, bundle: gpu, processBundle: gpu, owner: (60, "com.apple.Safari"))
        #expect(safari.id == "com.apple.Safari" && safari.canonical == "com.apple.Safari")
        let own = HALAudioProcessBackend.rowIdentity(pid: 70, bundle: "com.spotify.client", processBundle: "com.spotify.client", owner: nil)
        #expect(own.id == "com.spotify.client")
        #expect(HALAudioProcessBackend.rowIdentity(pid: 80, bundle: nil, processBundle: nil, owner: nil).id == "pid:80")
    }
    @Test func helperOwnershipAndRestoreScope() {
        #expect(HALAudioProcessBackend.belongsToBundle("com.GOOGLE.Chrome.Helper", parent: "com.google.Chrome"))
        #expect(!HALAudioProcessBackend.belongsToBundle("com.google.Chromecast", parent: "com.google.Chrome"))
        let parents: [Int32: Int32] = [20: 15, 15: 10, 10: 1, 30: 1, 40: 41, 41: 40]
        #expect(HALAudioProcessBackend.ancestorPID(of: 20, parent: { parents[$0] }, isHost: { $0 == 10 }) == 10)
        #expect(HALAudioProcessBackend.ancestorPID(of: 30, parent: { parents[$0] }, isHost: { $0 == 10 }) == nil)
        #expect(HALAudioProcessBackend.ancestorPID(of: 40, parent: { parents[$0] }, isHost: { _ in false }) == nil)
        // Launchd-parented WebKit helpers must be attributed to their respective hosts.
        let responsible: [Int32: Int32] = [30: 10, 31: 11, 32: 32, 33: 1]
        for (pid, expected) in [(30, 10), (31, 11)] as [(Int32, Int32)] {
            #expect(HALAudioProcessBackend.ownerPID(of: pid, bundle: "com.apple.WebKit.GPU", parent: { _ in 1 }, responsible: { responsible[$0] }, isHost: { $0 == 10 || $0 == 11 }) == expected)
        }
        for pid: Int32 in [32, 33, 34] {
            #expect(HALAudioProcessBackend.ownerPID(of: pid, bundle: "com.apple.WebKit.WebContent", parent: { _ in 1 }, responsible: { responsible[$0] }, isHost: { $0 == 10 || $0 == 11 }) == nil)
        }
        #expect(HALAudioProcessBackend.ownerPID(of: 30, bundle: "com.apple.audio.daemon", parent: { _ in 1 }, responsible: { responsible[$0] }, isHost: { $0 == 10 }) == nil)
        #expect(HALAudioProcessBackend.restoreBundles(actual: "com.apple.WebKit.GPU", canonical: "com.apple.Safari") == ["com.apple.Safari"])
        #expect(HALAudioProcessBackend.restoreBundles(actual: "com.google.Chrome.Helper", canonical: "com.google.Chrome") == ["com.google.Chrome", "com.google.Chrome.Helper"])
    }
    @Test func groupingExcludesOwnProcessAndAudioDaemons() throws {
        func entry(_ canonical: String, _ actual: String, _ pid: Int32, playing: Bool = true) -> AudioProcessEntry {
            .init(app: .init(id: canonical, bundleID: canonical, name: canonical, pids: [pid]),
                  objectIDs: [UInt32(pid + 100)], bundleIDs: [canonical, actual],
                  output: .init(device: 1, sampleRate: 48000), playing: playing)
        }
        let grouped = HALAudioProcessBackend.group([
            entry("com.google.Chrome", "com.google.Chrome", 10, playing: false),
            entry("com.google.Chrome", "com.google.Chrome.helper", 11),
            entry("com.google.Chrome", "com.google.Chrome.helper", 11),
            entry("dev.notchisland.app", "dev.notchisland.app", 12),
            entry("com.apple.audio.coreaudiod", "com.apple.audio.coreaudiod", 13),
            entry("ownPID", "ownPID", 14)
        ], ownPID: 14, ownBundleID: "dev.notchisland.app")
        let chrome = try #require(grouped.first)
        #expect(grouped.count == 1)
        #expect(chrome.app.pids == [10, 11])
        #expect(chrome.objectIDs == [110, 111])
        #expect(chrome.bundleIDs == ["com.google.Chrome", "com.google.Chrome.helper"])
        #expect(chrome.playing)
    }
}
@MainActor struct CameraNotesStoreTests {
    @Test func scratchSourceAndBlankTitle() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CameraNotesStore(file: folder.appendingPathComponent("notes.json"))
        var note = store.create(title: "Saved", body: "Old")
        store.selectScratch("Agenda", title: "Calendar Agenda")
        #expect(store.activeNoteID == nil && store.scratchTitle == "Calendar Agenda")
        note.title = "  \n"; note.body = "Updated"
        store.update(note)
        #expect(store.scratchText == nil && store.activeNoteID == note.id)
        #expect(store.activeNote?.title == "Untitled")
        #expect(store.activeNote?.body == "Updated")
    }
    @Test func persistenceImportAndQuarantine() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("notes.json")
        let store = CameraNotesStore(file: url)
        let note = store.create(title: "Title", body: "Body")
        #expect(CameraNotesStore(file: url).notes == [note])
        var edited = note; edited.body = "New"; store.update(edited)
        #expect(CameraNotesStore(file: url).notes.first?.body == "New")
        store.delete(note.id); #expect(CameraNotesStore(file: url).notes.isEmpty)
        for ext in ["txt", "md"] {
            let file = folder.appendingPathComponent("agenda.\(ext)")
            try Data("Agenda".utf8).write(to: file)
            #expect(try store.importFile(at: file).body == "Agenda")
            try Data(repeating: 65, count: CameraNotesStore.maximumImportBytes + 1).write(to: file)
            #expect(throws: (any Error).self) { try store.importFile(at: file) }
        }
        try Data("broken".utf8).write(to: url)
        #expect(CameraNotesStore(file: url).notes.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("notes.json.corrupt-") })
    }
}
