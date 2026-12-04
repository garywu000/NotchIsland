import AppKit
import Carbon
import IslandCore
import IslandPlatform
import Testing
@testable import NotchIslandApp

@Test @MainActor func shelfCommandReturnRequiresKeyWindowAndMatchingEventWindow() throws {
    let panel = 10
    let other = 11
    func returnEvent(in window: Int, modifiers: NSEvent.ModifierFlags = .command) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                     windowNumber: window, context: nil, characters: "\r",
                                     charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return)))
    }

    let commandReturn = try returnEvent(in: panel)
    #expect(IslandPanel.isShelfShortcut(commandReturn, windowNumber: panel, isKeyWindow: true))
    #expect(!IslandPanel.isShelfShortcut(commandReturn, windowNumber: panel, isKeyWindow: false))
    #expect(!IslandPanel.isShelfShortcut(try returnEvent(in: other), windowNumber: panel, isKeyWindow: true))
    #expect(!IslandPanel.isShelfShortcut(try returnEvent(in: panel, modifiers: [.command, .shift]),
                                         windowNumber: panel, isKeyWindow: true))
}

@Test @MainActor func renameCanBeUndoneAfterAutomationOutlastsItsUndoWindow() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let shelf = ShelfService(store: ShelfStore(directory: root.appendingPathComponent("Store"), cacheDirectory: root.appendingPathComponent("Cache")))
    let operations = DropActionsController(shelf: shelf, activities: ActivityAPIService(),
                                           cameraNotes: CameraNotesStore(file: root.appendingPathComponent("notes.json")),
                                           hub: nil, undoDuration: .milliseconds(250))
    let source = root.appendingPathComponent("report.pdf")
    let content = Data("original".utf8)
    try content.write(to: source)
    let rename = try #require(operations.start(.init(.rename(pattern: "Filed {name}", folder: nil)), on: nil, interactive: false) {
        [ShelfItem(kind: .file, displayName: "report.pdf", url: source)]
    })
    await rename.value
    #expect(operations.canUndo)
    #expect(!files.fileExists(atPath: source.path))

    let next = try #require(operations.start(.init(.shelf), on: nil, interactive: false) {
        try await Task.sleep(for: .milliseconds(400))
        #expect(!operations.canUndo)
        return nil
    })
    await next.value
    #expect(operations.canUndo)
    let undo = try #require(operations.undo(on: nil))
    await undo.value
    #expect(!operations.canUndo)
    #expect(try Data(contentsOf: source) == content)
    shelf.flush()
}
