import AppKit
import IslandCore

/// Confirms a copy with a pop-up once the clipboard really changed right after the person did something: pressed ⌘C,
/// or clicked (a Copy button, a menu's Copy, a share sheet). Seeing other apps' key presses needs Accessibility;
/// clicks don't, so copy buttons are noticed even without it. Only the gesture is looked at, never what was copied,
/// and clipboard changes nobody asked for (Universal Clipboard, apps writing on their own) show nothing.
@MainActor
public final class CopyWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    public var isAvailable: Bool { AXIsProcessTrusted() }
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var clickMonitor: Any?
    private var detector = CopyDetector()
    private var poll: Task<Void, Never>?
    private var sequence = 0
    var changeCount: () -> Int = { NSPasteboard.general.changeCount }
    var clock: () -> Date = { .now }

    public init() {}

    public func start() {
        if clickMonitor == nil {
            // Other apps only: clicks inside the island (its own clipboard list) aren't copies to confirm.
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] _ in
                MainActor.assumeIsolated { self?.copyPressed() }
            }
        }
        guard isAvailable else { stopKeys(); return }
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

    /// The app copies after the key or click is delivered, so check the clipboard every 50 ms until it changes
    /// or the window ends (a cheap counter read; nothing runs between gestures).
    func copyPressed() {
        detector.copyPressed(changeCount: changeCount(), at: clock())
        poll?.cancel()
        poll = Task { @MainActor [weak self] in
            while let self, self.detector.isWaiting, !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard !Task.isCancelled else { return }
                if self.detector.check(changeCount: self.changeCount(), at: self.clock()) {
                    self.sequence &+= 1
                    self.stream.continuation.yield(.copied(sequence: self.sequence))
                }
            }
        }
    }

    private func stopKeys() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }

    public func stop() {
        stopKeys()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        poll?.cancel()
        poll = nil
        detector = CopyDetector()
    }

    isolated deinit { stop(); stream.continuation.finish() }
}
