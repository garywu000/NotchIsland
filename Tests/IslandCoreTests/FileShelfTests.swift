import Foundation
import Testing
@testable import IslandCore

private func file(_ path: String) -> ShelfItem {
    ShelfItem(kind: .file, displayName: path, url: URL(fileURLWithPath: path))
}

@Test func shelfDeduplicatesStandardizedFileReferencesOnly() {
    var shelf = FileShelf()
    let a = file("/tmp/a.txt"), b = file("/tmp/b.txt")
    let duplicate = file("/tmp/folder/../a.txt")
    let owned = ShelfItem(kind: .text, displayName: "Text", url: a.url)
    #expect(shelf.add([a, b, duplicate, owned]) == [a, b, owned])
    #expect(shelf.add([file("/tmp/a.txt")]).isEmpty)
    #expect(shelf.items == [a, b, owned])
    #expect(shelf.selection.isEmpty)
}

@Test func shelfSelectionAndDragSet() {
    var shelf = FileShelf()
    let items = (0..<5).map { file("/tmp/\($0)") }
    shelf.add(items)
    shelf.select(items[2].id, gesture: .single)
    shelf.select(items[4].id, gesture: .extend)
    #expect(shelf.dragSet(for: items[3].id) == Array(items[2...4]))
    shelf.select(items[0].id, gesture: .extend)
    #expect(shelf.selection == Set(items[0...2].map(\.id)))
    shelf.select(items[1].id, gesture: .toggle)
    #expect(shelf.dragSet(for: items[0].id) == [items[0], items[2]])
    #expect(shelf.dragSet(for: items[4].id) == [items[4]])
    #expect(shelf.dragSet(for: UUID()).isEmpty)
    shelf.selectAll()
    #expect(shelf.selection.count == 5)
    shelf.deselectAll()
    #expect(shelf.selection.isEmpty)
}

@Test func shelfRemovalAndUpdates() {
    var shelf = FileShelf()
    let a = file("/tmp/a"), b = file("/tmp/b")
    shelf.add([a, b])
    shelf.selectAll()
    #expect(shelf.remove([a.id]) == [a])
    #expect(shelf.selection == [b.id])
    shelf.markMissing(b.id, true)
    shelf.updateURL(b.id, a.url)
    #expect(shelf.items[0].isMissing)
    #expect(shelf.items[0].url == a.url)
    #expect(shelf.clear().map(\.id) == [b.id])
    #expect(shelf.items.isEmpty && shelf.selection.isEmpty)
}
