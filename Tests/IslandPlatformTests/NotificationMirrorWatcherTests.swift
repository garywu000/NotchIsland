import IslandCore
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

    @Test func incompleteBannersWaitForFaceTimeControlsAndDeliverOnce() {
        let watcher = NotificationMirrorWatcher(isTrusted: { true }, notificationCenterPID: { nil })
        let message = MirroredNotification(id: "message", app: "Messages", title: "Sample", body: "Hello")
        let preview = MirroredNotification(id: "call", app: "FaceTime", title: "Sample caller", body: "FaceTime Video")
        var call = preview
        call.actions = ["Decline", "Accept"]
        #expect(watcher.newNotifications(ids: ["old"], now: 0) { _ in
            Issue.record("The startup banner should be ignored.")
            return message
        }.isEmpty)
        #expect(watcher.newNotifications(ids: ["call", "message"], now: 1) { $0 == "call" ? nil : message } == [message])
        #expect(watcher.newNotifications(ids: ["call", "message"], now: 1.5) { _ in preview }.isEmpty)
        #expect(watcher.newNotifications(ids: ["call", "message"], now: 2) { _ in call } == [call])
        #expect(watcher.newNotifications(ids: ["call", "message"], now: 3) { _ in
            Issue.record("Presented banners should not be read again.")
            return call
        }.isEmpty)
    }

    @Test func retryExpiresAndShowsOrdinaryFaceTimePreviewOnce() {
        let watcher = NotificationMirrorWatcher(isTrusted: { true }, notificationCenterPID: { nil })
        let missed = MirroredNotification(id: "missed", app: "FaceTime", title: "Missed call", body: "")
        _ = watcher.newNotifications(ids: [], now: 0) { _ in nil }
        #expect(watcher.newNotifications(ids: ["missed", "empty"], now: 1) { $0 == "missed" ? missed : nil }.isEmpty)
        #expect(watcher.newNotifications(ids: ["missed", "empty"], now: 4) { $0 == "missed" ? missed : nil } == [missed])
        #expect(watcher.newNotifications(ids: ["missed", "empty"], now: 5) { _ in
            Issue.record("Expired incomplete banners should stop retrying.")
            return nil
        }.isEmpty)
    }
}
