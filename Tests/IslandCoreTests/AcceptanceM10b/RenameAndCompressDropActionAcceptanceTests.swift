import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M10b: Rename & Compress DropActions")
struct RenameAndCompressDropActionAcceptanceTests {
    private static func assertSendable<T: Sendable>(_: T) {}

    // MARK: - DropAction.Kind.rename Metadata & Codable

    @Test func dropActionRenameIDTitleSymbolAndCodable() throws {
        let inPlace = DropAction(.rename(pattern: "{date} {name}", folder: nil))
        Self.assertSendable(inPlace)
        #expect(inPlace.enabled == true)
        #expect(inPlace.id == "rename:{date} {name}|")
        #expect(inPlace.title == "Rename")
        #expect(inPlace.symbol == "character.cursor.ibeam")

        let interactiveSheet = DropAction(.rename(pattern: "", folder: nil))
        #expect(interactiveSheet.id == "rename:|")
        #expect(interactiveSheet.title == "Rename")
        #expect(interactiveSheet.symbol == "character.cursor.ibeam")

        let emptyFolder = DropAction(.rename(pattern: "{name} {n:2}", folder: ""))
        #expect(emptyFolder.id == "rename:{name} {n:2}|")
        #expect(emptyFolder.symbol == "character.cursor.ibeam")

        let renameAndMove = DropAction(
            .rename(pattern: "{date} {name}", folder: "/Users/example/Archive"),
            enabled: false
        )
        #expect(renameAndMove.enabled == false)
        #expect(renameAndMove.id == "rename:{date} {name}|/Users/example/Archive")
        #expect(renameAndMove.title == "Rename & Move to Archive")
        #expect(renameAndMove.symbol == "character.cursor.ibeam")

        let trailingSlashFolder = DropAction(.rename(pattern: "{name}", folder: "/Users/example/Invoices/"))
        #expect(trailingSlashFolder.title == "Rename & Move to Invoices")
        #expect(trailingSlashFolder.symbol == "character.cursor.ibeam")

        let differentPattern = DropAction(.rename(pattern: "{name} {n:2}", folder: nil))
        let differentFolder = DropAction(.rename(pattern: "{date} {name}", folder: "/Users/example/Inbox"))
        #expect(inPlace.id != differentPattern.id)
        #expect(inPlace.id != renameAndMove.id)
        #expect(renameAndMove.id != differentFolder.id)
        #expect(Set([inPlace, differentPattern, renameAndMove, differentFolder]).count == 4)

        let samples = [inPlace, interactiveSheet, renameAndMove, differentPattern]
        let encoded = try JSONEncoder().encode(samples)
        let decoded = try JSONDecoder().decode([DropAction].self, from: encoded)
        #expect(decoded == samples)
    }

    // MARK: - DropActionRules Applicability for Rename

    @Test func dropActionRulesRenameAppliesToFileFolderImageAndPdfOnly() {
        let renameInPlace = DropAction(.rename(pattern: "", folder: nil))
        let renameMove = DropAction(.rename(pattern: "{date} {name}", folder: "/Users/example/Archive"))
        let actions = [renameInPlace, renameMove]

        let allowedKindSets: [Set<DropItemKind>] = [
            [.file],
            [.folder],
            [.image],
            [.pdf],
            [.file, .folder],
            [.image, .pdf],
            [.file, .folder, .image, .pdf],
        ]
        for kinds in allowedKindSets {
            let onGrid = DropActionRules.applicable(actions, to: kinds, count: kinds.count, onGrid: true)
            let onShelf = DropActionRules.applicable(actions, to: kinds, count: kinds.count, onGrid: false)
            #expect(onGrid == actions)
            #expect(onShelf == actions)
        }

        let rejectedKindSets: [Set<DropItemKind>] = [
            [.text],
            [.link],
            [.text, .link],
            [],
        ]
        for kinds in rejectedKindSets {
            let onGrid = DropActionRules.applicable(actions, to: kinds, count: max(1, kinds.count), onGrid: true)
            let onShelf = DropActionRules.applicable(actions, to: kinds, count: max(1, kinds.count), onGrid: false)
            #expect(onGrid.isEmpty)
            #expect(onShelf.isEmpty)
        }

        #expect(DropActionRules.applicable(actions, to: [.file], count: 0, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable(actions, to: [.file], count: -1, onGrid: false).isEmpty)

        let disabledRename = DropAction(.rename(pattern: "{name}", folder: nil), enabled: false)
        #expect(DropActionRules.applicable([disabledRename], to: [.file], count: 1, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable([disabledRename], to: [.file], count: 1, onGrid: false).isEmpty)

        let shelf = DropAction(.shelf)
        let ordered = DropActionRules.applicable([renameInPlace, shelf], to: [.file], count: 1, onGrid: true)
        #expect(ordered == [shelf, renameInPlace])
    }

    // MARK: - ImagePreset.compressed & DropAction.defaults

    @Test func imagePresetCompressedMatchesContractAndCodable() throws {
        let preset = ImagePreset.compressed
        Self.assertSendable(preset)

        #expect(preset.id == "compressed")
        #expect(preset.title == "Compress")
        #expect(preset.maxPixel == nil)
        #expect(preset.scale == nil)
        #expect(preset.format == .same)
        #expect(preset.quality == 0.72)
        #expect(preset.stripMetadata == true)

        let encodedPreset = try JSONEncoder().encode(preset)
        let decodedPreset = try JSONDecoder().decode(ImagePreset.self, from: encodedPreset)
        #expect(decodedPreset == preset)
        #expect(Set([preset, decodedPreset]).count == 1)

        let action = DropAction(.imageConvert(.compressed))
        #expect(action.id == "imageConvert:compressed")
        #expect(action.title == "Compress")
        #expect(action.symbol == "photo")
        #expect(action.enabled == true)

        #expect(DropActionRules.applicable([action], to: [.image], count: 1, onGrid: true) == [action])
        #expect(DropActionRules.applicable([action], to: [.image], count: 3, onGrid: false) == [action])
        #expect(DropActionRules.applicable([action], to: [.pdf], count: 1, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable([action], to: [.file], count: 1, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable([action], to: [.image, .pdf], count: 2, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable([action], to: [.text], count: 1, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable([action], to: [.link], count: 1, onGrid: true).isEmpty)
    }

    @Test func dropActionDefaultsIncludesCompressedAfterResizeTile() {
        let defaults = DropAction.defaults
        #expect(Set(defaults.map(\.id)).count == defaults.count)
        #expect(defaults.last?.kind == .trash)

        let resizeIndex = defaults.firstIndex(where: { $0.kind == .imageConvert(.web1600) })
        let compressIndex = defaults.firstIndex(where: { $0.kind == .imageConvert(.compressed) })

        #expect(resizeIndex != nil)
        #expect(compressIndex != nil)
        if let resizeIndex, let compressIndex {
            #expect(compressIndex == resizeIndex + 1)
            #expect(defaults[compressIndex].enabled == true)
        }
    }

    // MARK: - FileNaming.converted with ImagePreset.compressed

    @Test func fileNamingConvertedWithCompressedPreset() {
        #expect(FileNaming.converted("photo.jpg", preset: .compressed) == "photo (compressed).jpg")
        #expect(FileNaming.converted("photo.heic", preset: .compressed) == "photo (compressed).heic")
        #expect(FileNaming.converted("photo.jpeg", preset: .compressed) == "photo (compressed).jpeg")
        #expect(FileNaming.converted("my.trip.photo.jpg", preset: .compressed) == "my.trip.photo (compressed).jpg")
        #expect(FileNaming.converted("photo", preset: .compressed) == "photo (compressed)")

        let pngConverted = FileNaming.converted("photo.png", preset: .compressed)
        #expect(pngConverted == "photo (compressed).png" || pngConverted == "photo (compressed).jpg")

        let tiffConverted = FileNaming.converted("scan.tiff", preset: .compressed)
        #expect(tiffConverted == "scan (compressed).tiff" || tiffConverted == "scan (compressed).jpg")

        #expect(FileNaming.converted("photo.heic", preset: .web1600) == "photo (1600 px).jpg")
        #expect(FileNaming.converted("photo.heic", preset: .half) == "photo (50%).heic")
        #expect(FileNaming.converted("photo.heic", preset: .png) == "photo.png")
        #expect(FileNaming.converted("photo.png", preset: .jpeg) == "photo.jpg")
    }

    // MARK: - Concurrency & Idempotency

    @Test func renameAndCompressRulesAreIdempotentAndConcurrentlyDeterministic() async {
        let actions: [DropAction] = [
            DropAction(.rename(pattern: "{date} {name}", folder: nil)),
            DropAction(.imageConvert(.compressed)),
            DropAction(.shelf),
        ]
        let expected = DropActionRules.applicable(actions, to: [.image], count: 2, onGrid: true)
        let repeated = DropActionRules.applicable(expected, to: [.image], count: 2, onGrid: true)
        #expect(expected == repeated)
        #expect(expected.map(\.id) == ["shelf", "rename:{date} {name}|", "imageConvert:compressed"])

        let results = await withTaskGroup(of: ([String], String).self) { group in
            for _ in 0..<16 {
                group.addTask {
                    let ids = DropActionRules.applicable(actions, to: [.image], count: 2, onGrid: true).map(\.id)
                    let converted = FileNaming.converted("photo.jpg", preset: .compressed)
                    return (ids, converted)
                }
            }
            var collected: [([String], String)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        #expect(results.count == 16)
        for (ids, converted) in results {
            #expect(ids == expected.map(\.id))
            #expect(converted == "photo (compressed).jpg")
        }
    }
}
