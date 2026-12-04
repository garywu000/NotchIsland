import AppKit
import IslandCore

/// Watches for ⌘C and confirms it with a pop-up once the clipboard really changed. Like Caps Lock, seeing other
/// apps' key presses needs Accessibility; only the shortcut itself is looked at, never what was copied.
@MainActor
public final class CopyWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    public var isAvailable: Bool { AXIsProcessTrusted() }
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var detector = CopyDetector()
    private var poll: Task<Void, Never>?
    private var sequence = 0
    var changeCount: () -> Int = { NSPasteboard.general.changeCount }

    public init() {}

    public func start() {
        guard isAvailable else { stop(); return }
        guard localMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.keyDown(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.keyDown(event)
            return event
        }
    }

    private func keyDown(_ event: NSEvent) {
        let flags = event.modifierFlags
        guard CopyDetector.isCopyShortcut(characters: event.charactersIgnoringModifiers,
                                          command: flags.contains(.command), shift: flags.contains(.shift),
                                          option: flags.contains(.option), control: flags.contains(.control),
                                          isRepeat: event.isARepeat) else { return }
        copyPressed()
    }

    /// The app copies after the key event is delivered, so check the clipboard every 50 ms until it changes
    /// or the window ends.
    func copyPressed(now: Date = .now) {
        detector.copyPressed(changeCount: changeCount(), at: now)
        poll?.cancel()
        poll = Task { @MainActor [weak self] in
            while let self, self.detector.isWaiting, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                if self.detector.check(changeCount: self.changeCount(), at: .now) {
                    self.sequence &+= 1
                    self.stream.continuation.yield(.copied(sequence: self.sequence))
                }
            }
        }
    }

    public func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        poll?.cancel()
        poll = nil
        detector = CopyDetector()
    }

    isolated deinit { stop(); stream.continuation.finish() }
}
