import AppKit
import Testing
@testable import IslandPlatform

@Test @MainActor func wakeAndClockObserversFollowTheirOwnersLifetime() {
    let workspace = NotificationCenter(), system = NotificationCenter()
    var calls = 0
    var observer: WallClockObserver? = WallClockObserver()
    func start() { observer?.start(workspace: workspace, system: system) { calls += 1 } }
    start()
    start()
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    system.post(name: .NSSystemClockDidChange, object: nil)
    #expect(calls == 2)
    observer?.stop()
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    #expect(calls == 2)
    start()
    system.post(name: .NSSystemClockDidChange, object: nil)
    observer = nil
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    #expect(calls == 3)
}
