import Foundation

/// One thing held on the File Shelf (shelf redesign, contract S1). Shared by IslandPlatform and the views.
public struct ShelfItem: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable {
        case file          // a reference to a file the user owns (bookmark); removing it never deletes the source
        case promisedFile  // received via a file promise (Mail, Photos, browsers) into the shelf cache
        case image         // raw image data saved into the shelf cache
        case text          // plain text saved as a .txt in the shelf cache
        case link          // a web URL saved as a .webloc in the shelf cache
    }

    public let id: UUID
    public var kind: Kind
    /// What the tile shows, e.g. "Report.pdf", "https://apple.com", "“Meeting notes…”".
    public var displayName: String
    /// Where the item currently lives (resolved from its bookmark for `.file`, inside the cache otherwise).
    public var url: URL
    public var dateAdded: Date
    /// The source file can no longer be found (moved to another volume, deleted). Tiles show it dimmed.
    public var isMissing: Bool

    public init(id: UUID = UUID(), kind: Kind, displayName: String, url: URL, dateAdded: Date = Date(), isMissing: Bool = false) {
        self.id = id; self.kind = kind; self.displayName = displayName; self.url = url
        self.dateAdded = dateAdded; self.isMissing = isMissing
    }

    /// True for items stored in the shelf cache (removed from disk when removed from the shelf).
    public var isOwnedByShelf: Bool { kind != .file }
}

/// What an approaching drag would add, for the drop-target bloom (contract S4).
public struct ShelfDropPreview: Hashable, Sendable {
    public var count: Int
    /// The dominant kind, used to pick the glyph ("doc", "photo", "text.quote", "link").
    public var kind: ShelfItem.Kind
    public init(count: Int, kind: ShelfItem.Kind) { self.count = count; self.kind = kind }
}

/// How a click changes the selection (Finder rules).
public enum ShelfSelectionGesture: Sendable { case single, toggle /* ⌘ */, extend /* ⇧ */ }
