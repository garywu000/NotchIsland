import Foundation
import Testing
@testable import IslandCore

@Test func shelfReferencesAreUniqueAndRemovalOnlyChangesReferences() {
    var shelf = FileShelf()
    let a = URL(fileURLWithPath: "/tmp/a.txt")
    let b = URL(fileURLWithPath: "/tmp/b.txt")
    shelf.add([a, b, a, URL(string: "https://example.com")!])
    #expect(shelf.files == [a, b])
    shelf.remove(a)
    #expect(shelf.files == [b])
    shelf.clear()
    #expect(shelf.files.isEmpty)
}
