import Foundation

/// Ordered shelf contents and Finder-style selection.
public struct FileShelf: Sendable {
    public private(set) var items: [ShelfItem] = []
    public private(set) var selection: Set<UUID> = []
    private var anchor: UUID?

    public init() {}

    /// Compatibility for the existing shelf diagnostics.
    public var files: [URL] { items.map(\.url) }

    @discardableResult
    public mutating func add(_ new: [ShelfItem]) -> [ShelfItem] {
        var existing = Set(items.filter { $0.kind == .file }.map { $0.url.standardizedFileURL })
        var ids = Set(items.map(\.id))
        let added = new.filter { item in
            guard !ids.contains(item.id) else { return false }
            if item.kind == .file {
                guard existing.insert(item.url.standardizedFileURL).inserted else { return false }
            }
            ids.insert(item.id)
            return true
        }
        items.append(contentsOf: added)
        return added
    }

    @discardableResult
    public mutating func remove(_ ids: Set<UUID>) -> [ShelfItem] {
        let removed = items.filter { ids.contains($0.id) }
        items.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        if let anchor, ids.contains(anchor) { self.anchor = nil }
        return removed
    }

    @discardableResult
    public mutating func clear() -> [ShelfItem] {
        let removed = items
        items.removeAll()
        deselectAll()
        return removed
    }

    public mutating func select(_ id: UUID, gesture: ShelfSelectionGesture) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        switch gesture {
        case .single:
            selection = [id]
            anchor = id
        case .toggle:
            if selection.remove(id) == nil { selection.insert(id) }
            anchor = id
        case .extend:
            let start = items.firstIndex { $0.id == anchor } ?? index
            selection = Set(items[min(start, index)...max(start, index)].map(\.id))
            if anchor == nil { anchor = id }
        }
    }

    public mutating func selectAll() {
        selection = Set(items.map(\.id))
        anchor = items.first?.id
    }

    public mutating func deselectAll() {
        selection.removeAll()
        anchor = nil
    }

    public func dragSet(for id: UUID) -> [ShelfItem] {
        items.filter { selection.contains(id) ? selection.contains($0.id) : $0.id == id }
    }

    public mutating func markMissing(_ id: UUID, _ missing: Bool) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isMissing = missing
    }

    public mutating func updateURL(_ id: UUID, _ url: URL) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].url = url
    }
}
