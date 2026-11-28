import Foundation
import Testing
@testable import IslandCore

@Suite("FileShelf Acceptance (Contract C1)")
struct FileShelfAcceptanceTests {
    private static func makeFile(
        _ name: String,
        directory: String = "/Users/example/Shelf",
        id: UUID = UUID(),
        isMissing: Bool = false
    ) -> ShelfItem {
        ShelfItem(
            id: id,
            kind: .file,
            displayName: name,
            url: URL(fileURLWithPath: "\(directory)/\(name)"),
            isMissing: isMissing
        )
    }

    private static func makeItem(
        kind: ShelfItem.Kind,
        name: String,
        path: String,
        id: UUID = UUID()
    ) -> ShelfItem {
        ShelfItem(
            id: id,
            kind: kind,
            displayName: name,
            url: URL(fileURLWithPath: path)
        )
    }

    private static func assertSendable<T: Sendable>(_: T) {}

    // MARK: - Initial State & Empty Data

    @Test func initialStateAndEmptyOperations() {
        var shelf = FileShelf()
        Self.assertSendable(shelf)

        #expect(shelf.items.isEmpty)
        #expect(shelf.selection.isEmpty)

        let addedEmpty = shelf.add([])
        #expect(addedEmpty.isEmpty)
        #expect(shelf.items.isEmpty)
        #expect(shelf.selection.isEmpty)

        let removedEmpty = shelf.remove([])
        #expect(removedEmpty.isEmpty)

        let removedUnknown = shelf.remove([UUID()])
        #expect(removedUnknown.isEmpty)

        let cleared = shelf.clear()
        #expect(cleared.isEmpty)

        shelf.selectAll()
        #expect(shelf.selection.isEmpty)

        shelf.deselectAll()
        #expect(shelf.selection.isEmpty)

        let unknown = UUID()
        shelf.select(unknown, gesture: .single)
        shelf.select(unknown, gesture: .toggle)
        shelf.select(unknown, gesture: .extend)
        #expect(shelf.selection.isEmpty)

        #expect(shelf.dragSet(for: unknown).isEmpty)

        shelf.markMissing(unknown, true)
        shelf.updateURL(unknown, URL(fileURLWithPath: "/Users/example/Shelf/ghost.txt"))
        #expect(shelf.items.isEmpty)
        #expect(shelf.selection.isEmpty)
    }

    // MARK: - add(_:) Ordering, Kinds & Selection

    @Test func addMaintainsNewestLastOrderSupportsAllKindsAndSelectsNothing() {
        var shelf = FileShelf()
        let file = Self.makeFile("Report.pdf")
        let promised = Self.makeItem(
            kind: .promisedFile,
            name: "Attachment.zip",
            path: "/Users/example/Cache/1/Attachment.zip"
        )
        let image = Self.makeItem(
            kind: .image,
            name: "Screenshot.png",
            path: "/Users/example/Cache/2/Screenshot.png"
        )
        let text = Self.makeItem(
            kind: .text,
            name: "“Meeting notes”",
            path: "/Users/example/Cache/3/note.txt"
        )
        let link = Self.makeItem(
            kind: .link,
            name: "apple.com/mac",
            path: "/Users/example/Cache/4/link.webloc"
        )

        let firstBatch = shelf.add([file, promised])
        #expect(firstBatch == [file, promised])
        #expect(shelf.items == [file, promised])
        #expect(shelf.selection.isEmpty)

        // Newly added items are not selected even when another item is already selected
        shelf.select(file.id, gesture: .single)
        let secondBatch = shelf.add([image, text, link])
        #expect(secondBatch == [image, text, link])
        #expect(shelf.items == [file, promised, image, text, link])
        #expect(!shelf.selection.contains(image.id))
        #expect(!shelf.selection.contains(text.id))
        #expect(!shelf.selection.contains(link.id))
    }

    // MARK: - add(_:) De-duplication

    @Test func addDeduplicatesFileItemsByStandardizedFileURL() {
        var shelf = FileShelf()
        let original = ShelfItem(
            kind: .file,
            displayName: "report.pdf",
            url: URL(fileURLWithPath: "/Users/example/Docs/report.pdf")
        )
        let exactDuplicate = ShelfItem(
            kind: .file,
            displayName: "report-copy-label.pdf",
            url: URL(fileURLWithPath: "/Users/example/Docs/report.pdf")
        )
        let unstandardizedURL = URL(fileURLWithPath: "/Users/example/Docs/sub/.././report.pdf")
        #expect(original.url.standardizedFileURL == unstandardizedURL.standardizedFileURL)
        let unstandardizedDuplicate = ShelfItem(
            kind: .file,
            displayName: "report.pdf",
            url: unstandardizedURL
        )
        let sameNameOtherDir = ShelfItem(
            kind: .file,
            displayName: "report.pdf",
            url: URL(fileURLWithPath: "/Users/example/Archive/report.pdf")
        )

        #expect(shelf.add([original]) == [original])

        // Exact duplicate and unstandardized equivalent path are rejected (idempotent)
        #expect(shelf.add([exactDuplicate]).isEmpty)
        #expect(shelf.add([unstandardizedDuplicate]).isEmpty)
        #expect(shelf.items == [original])

        // Same displayName in a different directory is distinct
        #expect(shelf.add([sameNameOtherDir]) == [sameNameOtherDir])
        #expect(shelf.items == [original, sameNameOtherDir])
    }

    @Test func addDeduplicatesWithinSameBatchAndAllowsReaddAfterRemoval() {
        var shelf = FileShelf()
        let a1 = ShelfItem(
            kind: .file,
            displayName: "a.txt",
            url: URL(fileURLWithPath: "/Users/example/Docs/a.txt")
        )
        let a2 = ShelfItem(
            kind: .file,
            displayName: "a.txt",
            url: URL(fileURLWithPath: "/Users/example/Docs/./nested/../a.txt")
        )
        let b = ShelfItem(
            kind: .file,
            displayName: "b.txt",
            url: URL(fileURLWithPath: "/Users/example/Docs/b.txt")
        )
        let c = ShelfItem(
            kind: .file,
            displayName: "c.txt",
            url: URL(fileURLWithPath: "/Users/example/Docs/c.txt")
        )

        // Duplicate inside a single batch: first wins, only added items returned
        let batch1 = shelf.add([a1, a2, b])
        #expect(batch1 == [a1, b])
        #expect(shelf.items == [a1, b])

        // Mixed batch against existing shelf: only truly new items returned
        let bDup = ShelfItem(
            kind: .file,
            displayName: "b.txt",
            url: URL(fileURLWithPath: "/Users/example/Docs/b.txt")
        )
        let cDup = ShelfItem(
            kind: .file,
            displayName: "c.txt",
            url: URL(fileURLWithPath: "/Users/example/Docs/x/../c.txt")
        )
        let batch2 = shelf.add([bDup, c, cDup])
        #expect(batch2 == [c])
        #expect(shelf.items == [a1, b, c])

        // Removing a1 allows a new item with the same URL to be added again
        let removed = shelf.remove([a1.id])
        #expect(removed == [a1])

        let aReadded = ShelfItem(
            kind: .file,
            displayName: "a.txt",
            url: URL(fileURLWithPath: "/Users/example/Docs/a.txt")
        )
        let batch3 = shelf.add([aReadded])
        #expect(batch3 == [aReadded])
        #expect(shelf.items == [b, c, aReadded])
    }

    @Test func addOnlyDeduplicatesFileKindByURL() {
        var shelf = FileShelf()
        let sharedURL = URL(fileURLWithPath: "/Users/example/Cache/shared")

        let text1 = ShelfItem(kind: .text, displayName: "“First”", url: sharedURL)
        let text2 = ShelfItem(kind: .text, displayName: "“Second”", url: sharedURL)
        let image = ShelfItem(kind: .image, displayName: "img.png", url: sharedURL)
        let link = ShelfItem(kind: .link, displayName: "example.com", url: sharedURL)
        let promised = ShelfItem(kind: .promisedFile, displayName: "doc.pdf", url: sharedURL)
        let file = ShelfItem(kind: .file, displayName: "shared", url: sharedURL)

        let addedNonFiles = shelf.add([text1, text2, image, link, promised])
        #expect(addedNonFiles == [text1, text2, image, link, promised])

        // Existing non-.file items at the same URL must not block a `.file` item
        let addedFile = shelf.add([file])
        #expect(addedFile == [file])
        #expect(shelf.items.count == 6)

        // A second `.file` at that URL IS deduplicated
        let fileDup = ShelfItem(kind: .file, displayName: "shared-dup", url: sharedURL)
        #expect(shelf.add([fileDup]).isEmpty)
        #expect(shelf.items.count == 6)
    }

    // MARK: - remove(_:) & clear()

    @Test func removeReturnsRemovedItemsPreservesOrderAndDropsSelection() {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeItem(kind: .text, name: "“note”", path: "/Users/example/Cache/b/note.txt")
        let c = Self.makeFile("c.txt")
        let d = Self.makeItem(kind: .image, name: "d.png", path: "/Users/example/Cache/d/d.png")
        _ = shelf.add([a, b, c, d])

        // Select a, b, and d
        shelf.select(a.id, gesture: .single)
        shelf.select(b.id, gesture: .toggle)
        shelf.select(d.id, gesture: .toggle)
        #expect(shelf.selection == Set([a.id, b.id, d.id]))

        // Remove a selected cache-owned item + an unselected file + an unknown ID
        let removed = shelf.remove([b.id, c.id, UUID()])
        #expect(removed.count == 2)
        #expect(Set(removed) == Set([b, c]))
        #expect(removed.contains(where: { $0.id == b.id && $0.isOwnedByShelf }))
        #expect(shelf.items == [a, d])
        #expect(shelf.selection == Set([a.id, d.id]))

        // Removing the same IDs again is idempotent
        #expect(shelf.remove([b.id, c.id]).isEmpty)
        #expect(shelf.items == [a, d])
        #expect(shelf.selection == Set([a.id, d.id]))

        // Removing remaining selected items leaves selection empty
        let removedRest = shelf.remove([a.id, d.id])
        #expect(Set(removedRest) == Set([a, d]))
        #expect(shelf.items.isEmpty)
        #expect(shelf.selection.isEmpty)
    }

    @Test func removeAnchorThenExtendDoesNotCrashAndSelectsTarget() {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeFile("b.txt")
        let c = Self.makeFile("c.txt")
        let d = Self.makeFile("d.txt")
        _ = shelf.add([a, b, c, d])

        // Anchor on b, then remove b
        shelf.select(b.id, gesture: .single)
        _ = shelf.remove([b.id])
        #expect(shelf.selection.isEmpty)

        // Extend with removed anchor must not crash and should select d
        shelf.select(d.id, gesture: .extend)
        #expect(shelf.selection == Set([d.id]))
    }

    @Test func clearReturnsAllItemsEmptiesSelectionAndIsIdempotent() {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeItem(kind: .promisedFile, name: "b.png", path: "/Users/example/Cache/b.png")
        let c = Self.makeFile("c.txt")
        _ = shelf.add([a, b, c])
        shelf.select(a.id, gesture: .single)
        shelf.select(c.id, gesture: .toggle)

        let cleared = shelf.clear()
        #expect(cleared == [a, b, c])
        #expect(shelf.items.isEmpty)
        #expect(shelf.selection.isEmpty)

        // Second clear is idempotent
        #expect(shelf.clear().isEmpty)

        // Shelf works cleanly after clear, including re-adding previously present file URLs
        let aAgain = Self.makeFile("a.txt")
        let d = Self.makeFile("d.txt")
        #expect(shelf.add([aAgain, d]) == [aAgain, d])
        shelf.select(d.id, gesture: .extend)
        #expect(shelf.selection == Set([d.id]))
    }

    // MARK: - Selection Rules (Finder Semantics)

    @Test func selectSingleReplacesExistingSelectionAndIsIdempotent() {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeFile("b.txt")
        let c = Self.makeFile("c.txt")
        _ = shelf.add([a, b, c])

        shelf.select(a.id, gesture: .single)
        #expect(shelf.selection == Set([a.id]))

        // Idempotent repeat
        shelf.select(a.id, gesture: .single)
        #expect(shelf.selection == Set([a.id]))

        // Replaces single selection
        shelf.select(c.id, gesture: .single)
        #expect(shelf.selection == Set([c.id]))

        // Replaces multi-selection
        shelf.selectAll()
        #expect(shelf.selection.count == 3)
        shelf.select(b.id, gesture: .single)
        #expect(shelf.selection == Set([b.id]))
    }

    @Test func selectToggleAddsRemovesNonContiguousItemsAndSetsAnchor() {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeFile("b.txt")
        let c = Self.makeFile("c.txt")
        let d = Self.makeFile("d.txt")
        let e = Self.makeFile("e.txt")
        _ = shelf.add([a, b, c, d, e])

        // Toggle from empty selection adds item
        shelf.select(a.id, gesture: .toggle)
        #expect(shelf.selection == Set([a.id]))

        // Build non-contiguous selection
        shelf.select(c.id, gesture: .toggle)
        shelf.select(e.id, gesture: .toggle)
        #expect(shelf.selection == Set([a.id, c.id, e.id]))

        // Toggle already-selected item removes only that item
        shelf.select(c.id, gesture: .toggle)
        #expect(shelf.selection == Set([a.id, e.id]))

        // Toggle off all remaining selected items -> empty
        shelf.select(a.id, gesture: .toggle)
        shelf.select(e.id, gesture: .toggle)
        #expect(shelf.selection.isEmpty)

        // Toggle from empty establishes anchor for subsequent extend
        shelf.select(b.id, gesture: .toggle)
        shelf.select(d.id, gesture: .extend)
        #expect(shelf.selection == Set([b.id, c.id, d.id]))
    }

    @Test func selectExtendForwardBackwardBoundsAndStableAnchor() {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeFile("b.txt")
        let c = Self.makeFile("c.txt")
        let d = Self.makeFile("d.txt")
        let e = Self.makeFile("e.txt")
        _ = shelf.add([a, b, c, d, e])

        // Extend with no prior anchor selects the target item and anchors on it
        shelf.select(b.id, gesture: .extend)
        #expect(shelf.selection == Set([b.id]))

        // Forward extend from b to d -> [b, c, d]
        shelf.select(d.id, gesture: .extend)
        #expect(shelf.selection == Set([b.id, c.id, d.id]))

        // Backward extend from anchor d to b -> [b, c, d]
        shelf.select(d.id, gesture: .single)
        shelf.select(b.id, gesture: .extend)
        #expect(shelf.selection == Set([b.id, c.id, d.id]))

        // Anchor remains fixed across repeated extends (expand, shrink, reverse across anchor)
        shelf.select(c.id, gesture: .single)
        shelf.select(e.id, gesture: .extend)
        #expect(shelf.selection == Set([c.id, d.id, e.id]))

        shelf.select(d.id, gesture: .extend)
        #expect(shelf.selection == Set([c.id, d.id]))

        shelf.select(a.id, gesture: .extend)
        #expect(shelf.selection == Set([a.id, b.id, c.id]))

        // Extend to anchor itself -> single item
        shelf.select(c.id, gesture: .extend)
        #expect(shelf.selection == Set([c.id]))

        // Full-span boundaries in both directions
        shelf.select(a.id, gesture: .single)
        shelf.select(e.id, gesture: .extend)
        #expect(shelf.selection == Set([a.id, b.id, c.id, d.id, e.id]))

        shelf.select(e.id, gesture: .single)
        shelf.select(a.id, gesture: .extend)
        #expect(shelf.selection == Set([a.id, b.id, c.id, d.id, e.id]))
    }

    @Test func selectAllDeselectAllAndSingleItemBoundaries() {
        var shelf = FileShelf()
        let only = Self.makeFile("only.txt")
        _ = shelf.add([only])

        // Single-item boundaries
        shelf.selectAll()
        #expect(shelf.selection == Set([only.id]))
        shelf.selectAll()
        #expect(shelf.selection == Set([only.id]))

        shelf.select(only.id, gesture: .extend)
        #expect(shelf.selection == Set([only.id]))

        shelf.select(only.id, gesture: .toggle)
        #expect(shelf.selection.isEmpty)

        // Multi-item selectAll & deselectAll
        let second = Self.makeFile("second.txt")
        let third = Self.makeFile("third.txt")
        _ = shelf.add([second, third])

        shelf.selectAll()
        #expect(shelf.selection == Set([only.id, second.id, third.id]))

        shelf.deselectAll()
        #expect(shelf.selection.isEmpty)
        #expect(shelf.items == [only, second, third])

        // Idempotent second deselectAll
        shelf.deselectAll()
        #expect(shelf.selection.isEmpty)
    }

    @Test func deselectAllClearsExtendAnchor() {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeFile("b.txt")
        let c = Self.makeFile("c.txt")
        _ = shelf.add([a, b, c])

        shelf.select(a.id, gesture: .single)
        shelf.deselectAll()
        #expect(shelf.selection.isEmpty)

        // Under Finder rules, Shift-clicking after deselecting all selects only the clicked item
        shelf.select(c.id, gesture: .extend)
        #expect(shelf.selection == Set([c.id]))
    }

    @Test func selectIgnoresUnknownIDs() {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeFile("b.txt")
        _ = shelf.add([a, b])
        shelf.select(a.id, gesture: .single)

        let unknown = UUID()
        shelf.select(unknown, gesture: .single)
        #expect(!shelf.selection.contains(unknown))

        shelf.select(unknown, gesture: .toggle)
        #expect(!shelf.selection.contains(unknown))

        shelf.select(unknown, gesture: .extend)
        #expect(!shelf.selection.contains(unknown))

        let validIDs = Set(shelf.items.map(\.id))
        #expect(shelf.selection.isSubset(of: validIDs))
    }

    // MARK: - dragSet(for:)

    @Test func dragSetReturnsSelectionInItemOrderOrSingleUnselectedItem() {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeFile("b.txt")
        let c = Self.makeFile("c.txt")
        let d = Self.makeFile("d.txt")
        let e = Self.makeFile("e.txt")
        _ = shelf.add([a, b, c, d, e])

        // Empty selection -> drags only the targeted item without changing selection
        #expect(shelf.dragSet(for: c.id) == [c])
        #expect(shelf.selection.isEmpty)

        // Select in scrambled/reverse order: e, b, d
        shelf.select(e.id, gesture: .toggle)
        shelf.select(b.id, gesture: .toggle)
        shelf.select(d.id, gesture: .toggle)

        // Dragging any selected item returns the whole selection in SHELF item order
        #expect(shelf.dragSet(for: e.id) == [b, d, e])
        #expect(shelf.dragSet(for: b.id) == [b, d, e])
        #expect(shelf.dragSet(for: d.id) == [b, d, e])

        // Dragging an unselected item returns only that item and leaves selection intact
        #expect(shelf.dragSet(for: a.id) == [a])
        #expect(shelf.dragSet(for: c.id) == [c])
        #expect(shelf.selection == Set([b.id, d.id, e.id]))

        // Removing a selected item updates subsequent dragSet
        _ = shelf.remove([d.id])
        #expect(shelf.dragSet(for: e.id) == [b, e])

        // selectAll -> dragSet returns all remaining items in shelf order
        shelf.selectAll()
        #expect(shelf.dragSet(for: c.id) == [a, b, c, e])

        // Unknown ID -> empty array
        #expect(shelf.dragSet(for: UUID()).isEmpty)
    }

    // MARK: - markMissing(_:_:) & updateURL(_:_:)

    @Test func markMissingTogglesFlagPreservesOrderAndSelection() throws {
        var shelf = FileShelf()
        let a = Self.makeFile("a.txt")
        let b = Self.makeFile("b.txt")
        _ = shelf.add([a, b])
        shelf.select(a.id, gesture: .single)

        shelf.markMissing(a.id, true)
        let markedA = try #require(shelf.items.first)
        #expect(markedA.id == a.id)
        #expect(markedA.isMissing == true)
        #expect(markedA.url == a.url)
        #expect(markedA.displayName == a.displayName)
        #expect(shelf.items.last == b)
        #expect(shelf.selection == Set([a.id]))
        #expect(shelf.dragSet(for: a.id).first?.isMissing == true)

        // Idempotent repeat
        shelf.markMissing(a.id, true)
        #expect(shelf.items[0].isMissing == true)

        // Clear missing flag
        shelf.markMissing(a.id, false)
        #expect(shelf.items[0].isMissing == false)
        shelf.markMissing(a.id, false)
        #expect(shelf.items[0].isMissing == false)

        // Unknown ID is a safe no-op
        shelf.markMissing(UUID(), true)
        #expect(shelf.items.map(\.isMissing) == [false, false])
    }

    @Test func updateURLModifiesInPlaceAndUpdatesFileDeduplication() throws {
        var shelf = FileShelf()
        let oldURL = URL(fileURLWithPath: "/Users/example/Docs/old-name.pdf")
        let newURL = URL(fileURLWithPath: "/Users/example/Docs/new-name.pdf")
        let other = Self.makeFile("other.pdf", directory: "/Users/example/Docs")
        let target = ShelfItem(kind: .file, displayName: "old-name.pdf", url: oldURL)
        _ = shelf.add([target, other])
        shelf.select(target.id, gesture: .single)

        shelf.updateURL(target.id, newURL)

        let updated = try #require(shelf.items.first)
        #expect(updated.id == target.id)
        #expect(updated.kind == .file)
        #expect(updated.url == newURL)
        #expect(shelf.items.count == 2)
        #expect(shelf.items[1] == other)
        #expect(shelf.selection == Set([target.id]))

        // Idempotent repeat
        shelf.updateURL(target.id, newURL)
        #expect(shelf.items[0].url == newURL)

        // Deduplication now tracks the updated URL (including unstandardized form)
        let dupOfNew = ShelfItem(
            kind: .file,
            displayName: "new-name.pdf",
            url: URL(fileURLWithPath: "/Users/example/Docs/sub/../new-name.pdf")
        )
        #expect(shelf.add([dupOfNew]).isEmpty)

        // The old URL is no longer in the shelf and can now be added
        let reusedOld = ShelfItem(kind: .file, displayName: "old-name.pdf", url: oldURL)
        #expect(shelf.add([reusedOld]) == [reusedOld])
        #expect(shelf.items.count == 3)

        // Unknown ID is a safe no-op
        shelf.updateURL(UUID(), URL(fileURLWithPath: "/Users/example/Docs/nobody.pdf"))
        #expect(shelf.items.count == 3)
        #expect(shelf.items[0].url == newURL)
    }

    // MARK: - Large Boundary & Concurrency

    @Test func largeShelfOrderingRangeExtendDragSetAndBatchRemove() {
        var shelf = FileShelf()
        let items = (0..<100).map { Self.makeFile("file-\($0).txt") }
        let added = shelf.add(items)
        #expect(added == items)
        #expect(shelf.items == items)

        // Backward range extend across middle (75 down to 25 -> 51 items)
        shelf.select(items[75].id, gesture: .single)
        shelf.select(items[25].id, gesture: .extend)
        #expect(shelf.selection.count == 51)
        #expect(shelf.dragSet(for: items[50].id) == Array(items[25...75]))

        // Batch remove every even index in 25...75
        let toRemove = Set((25...75).filter { $0.isMultiple(of: 2) }.map { items[$0].id })
        let removed = shelf.remove(toRemove)
        #expect(removed.count == toRemove.count)
        #expect(shelf.items.count == 100 - toRemove.count)
        #expect(shelf.selection.isDisjoint(with: toRemove))
        #expect(shelf.selection.count == 51 - toRemove.count)
    }

    @Test func sendableValueSemanticsAndConcurrentSnapshots() async {
        var original = FileShelf()
        let items = (0..<16).map { Self.makeFile("concurrent-\($0).txt") }
        _ = original.add(items)
        original.select(items[12].id, gesture: .toggle)
        original.select(items[3].id, gesture: .toggle)
        original.select(items[7].id, gesture: .toggle)

        let snapshot = original
        let expectedDragSet = [items[3], items[7], items[12]]

        // Mutating a value copy must not affect the snapshot
        var mutatedCopy = snapshot
        _ = mutatedCopy.clear()
        #expect(snapshot.items.count == 16)
        #expect(snapshot.selection.count == 3)

        // Concurrent tasks can safely read and mutate independent copies of the Sendable struct
        let results = await withTaskGroup(of: [ShelfItem].self) { group in
            for i in 0..<16 {
                group.addTask {
                    var local = snapshot
                    let extra = Self.makeFile("worker-\(i).txt")
                    _ = local.add([extra])
                    return local.dragSet(for: items[7].id)
                }
            }
            var collected: [[ShelfItem]] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        #expect(results.count == 16)
        for drag in results {
            #expect(drag == expectedDragSet)
        }
    }
}
