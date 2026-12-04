import Foundation
import Testing
@testable import IslandCore

@Test func dropActionDefaultsAndSettingsMigration() throws {
    let legacy = try AppSettings.decode(Data(#"{"version":1,"hoverDelay":0.5}"#.utf8))
    #expect(legacy.hoverDelay == 0.5)
    #expect(legacy.dropGridEnabled)
    #expect(legacy.dropActions == DropAction.defaults)
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    #expect(legacy.dropActions.map(\.id) == [
        "shelf", "airDrop", "moveTo:\(home)/Downloads", "copyTo:\(home)/Desktop",
        "zip", "imageConvert:web1600", "imageConvert:compressed", "extractText", "combinePDF", "trash",
    ])
    #expect(legacy.dropActions[2].title == "Move to Downloads")
    #expect(legacy.dropActions[5].title == "Resize 1600 px")

    var custom = legacy
    custom.dropGridEnabled = false
    custom.dropActions = [.init(.shelf), .init(.trash, enabled: false),
                          .init(.openWith(bundleID: "test.app", appName: "Test")), .init(.imageConvert(.half))]
    #expect(try AppSettings.decode(JSONEncoder().encode(custom)) == custom)
}

@Test func dropActionRulesFilterByAllItemsAndKeepShelfFirst() {
    let actions: [DropAction] = [
        .init(.share), .init(.zip, enabled: false), .init(.imageConvert(.png)), .init(.shelf),
        .init(.extractText), .init(.combinePDF), .init(.copyPath), .init(.cameraNotes), .init(.airDrop),
    ]
    func ids(_ kinds: Set<DropItemKind>, _ count: Int) -> [String] {
        DropActionRules.applicable(actions, to: kinds, count: count, onGrid: true).map(\.id)
    }
    #expect(ids([.image], 1) == ["shelf", "share", "imageConvert:png", "extractText", "combinePDF", "copyPath", "airDrop"])
    #expect(ids([.pdf], 1) == ["shelf", "share", "extractText", "copyPath", "airDrop"])
    #expect(ids([.pdf], 2) == ["shelf", "share", "extractText", "combinePDF", "copyPath", "airDrop"])
    #expect(ids([.image, .pdf], 2) == ["shelf", "share", "extractText", "combinePDF", "copyPath", "airDrop"])
    #expect(ids([.text], 2) == ["shelf", "share", "cameraNotes", "airDrop"])
    #expect(ids([.link], 1) == ["shelf", "share", "airDrop"])
    #expect(ids([.image, .text], 2) == ["shelf", "share", "copyPath", "airDrop"])
    #expect(ids([.folder, .file], 2) == ["shelf", "share", "copyPath", "airDrop"])
    #expect(ids([], 0) == ["shelf"])
}

@Test(arguments: [false, true]) func enabledTrashAppliesToFiles(onGrid: Bool) {
    #expect(DropActionRules.applicable(DropAction.defaults, to: [.file], count: 1, onGrid: onGrid).last == .init(.trash))
    #expect(DropActionRules.applicable([.init(.trash, enabled: false)], to: [.file], count: 1, onGrid: onGrid).isEmpty)
    #expect(DropActionRules.applicable([.init(.trash)], to: [.file], count: 1, onGrid: onGrid)
            == [.init(.trash)])
    #expect(DropActionRules.applicable([.init(.trash)], to: [.text], count: 1, onGrid: onGrid).isEmpty)
    #expect(DropActionRules.applicable([.init(.trash)], to: [.text, .link], count: 2, onGrid: onGrid).isEmpty)
    #expect(DropActionRules.applicable([.init(.trash)], to: [.text], count: 1, onGrid: onGrid, includesTextFile: true)
            == [.init(.trash)])
}

@Test func dropGridLayoutCentersEachRowAndHitsOnlyTiles() throws {
    let one = DropGridLayout(count: 1)
    #expect(one.rows == 1)
    #expect(one.height == 150)
    #expect(one.frame(ofTile: 0) == CGRect(x: 198, y: 46, width: 84, height: 72))
    let six = DropGridLayout(count: 6)
    #expect(six.rows == 2)
    #expect(six.height == 230)
    #expect(six.frame(ofTile: 0) == CGRect(x: 14, y: 46, width: 84, height: 72))
    #expect(six.frame(ofTile: 4) == CGRect(x: 382, y: 46, width: 84, height: 72))
    #expect(six.frame(ofTile: 5) == CGRect(x: 198, y: 126, width: 84, height: 72))
    #expect(six.hitTest(CGPoint(x: 215, y: 126)) == 5)
    #expect(six.hitTest(CGPoint(x: 100, y: 66)) == nil)
    #expect(six.hitTest(CGPoint(x: 230, y: 121)) == nil)
    #expect(six.hitTest(CGPoint(x: 240, y: 207)) == nil)
    #expect(six.frame(ofTile: -1).isNull)
    let full = DropGridLayout(count: 13)
    #expect(full == DropGridLayout(count: 10))
    #expect(full.frame(ofTile: 10).isNull)
    let empty = DropGridLayout(count: 0)
    #expect(empty.height == 70)
    #expect(empty.hitTest(.zero) == nil)

    let geometry = try milestoneGeometry()
    let fallback = IslandLayout.spec(for: .dropTarget, geometry: geometry, compactStyle: .chin)
    #expect(fallback.frame.size == CGSize(width: 185, height: 120))
    let grid = IslandLayout.spec(for: .dropTarget, geometry: geometry, compactStyle: .chin, dropTileCount: 6)
    #expect(grid.frame == CGRect(x: 516, y: 752, width: 480, height: 230))
}

@Test func dropFileNamesPreserveExtensionsAndHandleCollisions() {
    let folder = URL(fileURLWithPath: "/tmp/drops", isDirectory: true)
    let taken: Set<String> = ["report.pdf", "report 2.pdf", "project.v2", ".gitignore"]
    let exists: (URL) -> Bool = { taken.contains($0.lastPathComponent) }
    #expect(FileNaming.unique("readme.txt", in: folder, exists: exists).lastPathComponent == "readme.txt")
    #expect(FileNaming.unique("report.pdf", in: folder, exists: exists).lastPathComponent == "report 3.pdf")
    #expect(FileNaming.unique("project.v2/", in: folder, exists: exists).lastPathComponent == "project.v2 2")
    #expect(FileNaming.unique(".gitignore", in: folder, exists: exists).lastPathComponent == ".gitignore 2")
    #expect(FileNaming.converted("photo.heic", preset: .web1600) == "photo (1600 px).jpg")
    #expect(FileNaming.converted("photo.heic", preset: .half) == "photo (50%).heic")
    #expect(FileNaming.converted("photo.heic", preset: .png) == "photo.png")
    #expect(FileNaming.zipName(for: ["report.pdf"]) == "report.zip")
    #expect(FileNaming.zipName(for: ["project.v2/"]) == "project.v2.zip")
    #expect(FileNaming.zipName(for: ["a.txt", "b.txt"]) == "Archive.zip")
    #expect(FileNaming.combinedPDF == "Combined.pdf")
}


@Test func trashTileMigrationPreservesExistingDisabledActionAndGridPreference() throws {
    let legacy = Data(#"{"dropActions":[{"kind":{"trash":{}},"enabled":false}],"trashOnDropGrid":false}"#.utf8)
    let settings = try AppSettings.decode(legacy)
    #expect(settings.dropActions == [.init(.trash, enabled: false)])
    #expect(settings.didAddTrashTile)
    #expect(!settings.trashOnDropGrid)
}
