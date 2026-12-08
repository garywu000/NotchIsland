import Testing
@testable import IslandPlatform

@Suite @MainActor struct NotificationMirrorWatcherTests {
    @Test func stopCancelsThePendingScanBeforeItReachesNotificationCenter() async throws {
        var processLookups = 0
        let watcher = NotificationMirrorWatcher(isTrusted: { true }, notificationCenterPID: {
            processLookups += 1
            return nil
        })
        watcher.start()
        defer { watcher.stop() }
        let pending = try #require(watcher.pendingScan)

        watcher.stop()
        await pending.value

        #expect(!watcher.isRunning)
        #expect(watcher.pendingScan == nil)
        #expect(processLookups == 1)
    }

    @Test func rapidRestartRunsOnlyTheNewSessionScan() async throws {
        var processLookups = 0
        let watcher = NotificationMirrorWatcher(isTrusted: { true }, notificationCenterPID: {
            processLookups += 1
            return nil
        })
        watcher.start()
        defer { watcher.stop() }
        let oldScan = try #require(watcher.pendingScan)

        watcher.stop()
        watcher.start()
        let newScan = try #require(watcher.pendingScan)
        await oldScan.value
        await newScan.value

        #expect(watcher.isRunning)
        #expect(watcher.pendingScan == nil)
        #expect(processLookups == 3) // Two initial lookups and the new delayed scan.
    }
}
