import AppKit

/// Wall-clock deadlines need reconciliation after either a clock adjustment or sleep.
@MainActor
public final class WallClockObserver {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    public init() {}

    public func start(workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
                      system: NotificationCenter = .default,
                      reconcile: @escaping @MainActor @Sendable () -> Void) {
        guard tokens.isEmpty else { return }
        for (center, name) in [(workspace, NSWorkspace.didWakeNotification), (system, .NSSystemClockDidChange)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { reconcile() }
            }
            tokens.append((center, token))
        }
    }

    public func stop() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens.removeAll()
    }

    isolated deinit { stop() }
}
