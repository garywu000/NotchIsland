import Foundation
import Testing
@testable import IslandCore

/// Encodes settings, then drops the keys an older build never wrote.
private func legacy(_ settings: AppSettings) throws -> AppSettings {
    var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as! [String: Any]
    object["didAddTrashTile"] = nil
    object["trashOnDropGrid"] = nil
    return try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
}

@Test func migrationNeverRevivesAWatchThatPointedAtARemovedTrashAction() throws {
    var old = AppSettings()
    old.dropActions.removeAll { $0.kind == .trash }
    old.folderWatches = [FolderWatch(folder: "/Users/sam/Downloads", actionID: DropAction(.trash).id)]
    let migrated = try legacy(old)
    #expect(migrated.dropActions.last?.kind == .trash)
    #expect(migrated.trashOnDropGrid)
    #expect(migrated.folderWatches.allSatisfy { !$0.enabled })
}

@Test func legacyTrashActionWithoutTheFlagStaysOffTheGrid() throws {
    var old = AppSettings()
    if !old.dropActions.contains(where: { $0.kind == .trash }) { old.dropActions.append(.init(.trash)) }
    let migrated = try legacy(old)
    #expect(!migrated.trashOnDropGrid)
}

@Test func reAddingTrashDisablesItsOldWatchesButKeepsOthers() {
    var settings = AppSettings()
    settings.dropActions.removeAll { $0.kind == .trash }
    settings.folderWatches = [FolderWatch(folder: "/a", actionID: DropAction(.trash).id),
                              FolderWatch(folder: "/b", actionID: "zip")]
    settings.addDropAction(.init(.trash))
    #expect(settings.folderWatches.map(\.enabled) == [false, true])
}

@Test func fullGridKeepsTrashAsTheLastTile() {
    let many = (0..<11).map { DropAction(.rename(pattern: "p\($0)", folder: nil)) }
    let actions = [DropAction(.shelf)] + many + [DropAction(.trash)]
    let fitted = DropActionRules.fitGrid(actions, capacity: 10)
    #expect(fitted.count == 10)
    #expect(fitted.first?.kind == .shelf)
    #expect(fitted.last?.kind == .trash)
    #expect(DropActionRules.fitGrid(Array(actions.prefix(5)), capacity: 10).count == 5)
    #expect(DropActionRules.fitGrid(Array(actions.prefix(12)), capacity: 10) == Array(actions.prefix(10)))
}
