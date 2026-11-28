import CoreGraphics

// Milestone 3 shared types for the menu bar tray (written by Claude; contract for Codex and Gemini).

/// Where a status item currently lives.
public enum TrayPlacement: String, Sendable, Equatable, CaseIterable {
    case visible          // in the menu bar, right of the notch
    case hiddenByMacOS    // pushed behind macOS 27's « overflow button (or under the notch)
    case tucked           // deliberately tucked away by the user via the NotchIsland divider
}

/// One status item as the tray shows it. `id` is stable across scans (bundle id + index or title).
public struct TrayItem: Sendable, Equatable, Identifiable {
    public var id: String
    public var owner: String          // app name, e.g. "Google Drive"
    public var bundleID: String?
    public var title: String          // AX title/description, may be empty
    public var frame: CGRect          // AppKit screen coordinates at scan time
    public var placement: TrayPlacement
    public init(id: String, owner: String, bundleID: String?, title: String, frame: CGRect, placement: TrayPlacement) {
        self.id = id; self.owner = owner; self.bundleID = bundleID; self.title = title
        self.frame = frame; self.placement = placement
    }
}
