import Foundation

/// Copy confirmation: a check appears only when ⌘C was pressed (or something clicked) **and** the clipboard actually changed
/// soon after, so ⌘C with nothing selected (or an app that ignores it) shows nothing.
public struct CopyDetector: Sendable, Equatable {
    /// How long after ⌘C the clipboard may change and still count (some apps write a beat late).
    public static let window: TimeInterval = 1.0

    private var pending: (changeCount: Int, at: Date)?

    public init() {}

    /// Plain ⌘C only: ⇧⌘C, ⌥⌘C, ⌃⌘C are other commands in many apps. `characters` is the key's
    /// layout-aware character without modifiers, so Dvorak and AZERTY users get it on their own C key.
    public static func isCopyShortcut(characters: String?, command: Bool, shift: Bool, option: Bool, control: Bool,
                                      isRepeat: Bool) -> Bool {
        command && !shift && !option && !control && !isRepeat && characters?.lowercased() == "c"
    }

    public var isWaiting: Bool { pending != nil }

    /// ⌘C was pressed or something was clicked; remember the clipboard as it was. A second gesture while still
    /// waiting keeps the first baseline (so ⌘C then a quick click can't hide the copy) and restarts the window.
    public mutating func copyPressed(changeCount: Int, at now: Date) {
        if let pending, now.timeIntervalSince(pending.at) <= Self.window {
            self.pending = (pending.changeCount, now)
        } else {
            pending = (changeCount, now)
        }
    }

    /// Called while waiting. True once, when the clipboard changed inside the window; the wait ends on a
    /// change or when the window runs out.
    public mutating func check(changeCount: Int, at now: Date) -> Bool {
        guard let pending else { return false }
        if changeCount != pending.changeCount {
            self.pending = nil
            return now.timeIntervalSince(pending.at) <= Self.window
        }
        if now.timeIntervalSince(pending.at) > Self.window { self.pending = nil }
        return false
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pending?.changeCount == rhs.pending?.changeCount && lhs.pending?.at == rhs.pending?.at
    }
}
