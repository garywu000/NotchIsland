import AppKit
import IslandCore

@MainActor
public final class CapsLockWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    public var isAvailable: Bool { AXIsProcessTrusted() }
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastState: Bool?

    public init() {}

    public func start() {
        guard isAvailable else { stop(); return }
        guard localMonitor == nil else { return }
        lastState = NSEvent.modifierFlags.contains(.capsLock)
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.changed(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.changed(event)
            return event
        }
    }

    private func changed(_ event: NSEvent) {
        if let change = Self.transition(to: event.modifierFlags.contains(.capsLock), from: &lastState) {
            stream.continuation.yield(change)
        }
    }

    static func transition(to on: Bool, from previous: inout Bool?) -> TransientEvent? {
        defer { previous = on }
        guard let previous, on != previous else { return nil }
        return .capsLock(on: on)
    }

    public func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        lastState = nil
    }

    isolated deinit { stop(); stream.continuation.finish() }
}
