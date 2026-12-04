import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance Drop Actions: Types, Defaults & Rules")
struct DropActionTypesAndRulesAcceptanceTests {
    private static func assertSendable<T: Sendable>(_: T) {}

    private static func makeCustomPreset(
        id: String = "custom800",
        title: String = "Custom 800 px",
        maxPixel: Int? = 800,
        scale: Double? = nil,
        format: ImagePreset.Format = .heic,
        quality: Double = 0.75,
        stripMetadata: Bool = false
    ) -> ImagePreset {
        var preset = ImagePreset.web1600
        preset.id = id
        preset.title = title
        preset.maxPixel = maxPixel
        preset.scale = scale
        preset.format = format
        preset.quality = quality
        preset.stripMetadata = stripMetadata
        return preset
    }

    private static func allDistinctActionSamples() -> [DropAction] {
        [
            DropAction(.shelf),
            DropAction(.airDrop),
            DropAction(.share),
            DropAction(.moveTo(folder: "/Users/example/Downloads")),
            DropAction(.copyTo(folder: "/Users/example/Desktop")),
            DropAction(.zip),
            DropAction(.imageConvert(.web1600)),
            DropAction(.extractText),
            DropAction(.combinePDF),
            DropAction(.runShortcut(name: "Daily Export")),
            DropAction(.openWith(bundleID: "com.apple.Preview", appName: "Preview")),
            DropAction(.cameraNotes),
            DropAction(.copyPath),
            DropAction(.reveal),
            DropAction(.trash),
        ]
    }

    // MARK: - DropItemKind

    @Test func dropItemKindCasesRawValuesAndCodable() throws {
        let all = DropItemKind.allCases
        #expect(all.count == 6)
        #expect(Set(all) == Set([.file, .folder, .image, .pdf, .text, .link]))
        #expect(DropItemKind.file.rawValue == "file")
        #expect(DropItemKind.folder.rawValue == "folder")
        #expect(DropItemKind.image.rawValue == "image")
        #expect(DropItemKind.pdf.rawValue == "pdf")
        #expect(DropItemKind.text.rawValue == "text")
        #expect(DropItemKind.link.rawValue == "link")

        let encoded = try JSONEncoder().encode(all)
        let decoded = try JSONDecoder().decode([DropItemKind].self, from: encoded)
        #expect(decoded == all)
        Self.assertSendable(DropItemKind.image)
    }

    // MARK: - ImagePreset

    @Test func imagePresetDefaultsFormatAndCodable() throws {
        let presets: [ImagePreset] = [.web1600, .half, .png, .jpeg]
        let ids = Set(presets.map(\.id))
        #expect(ids.count == 4)

        for preset in presets {
            Self.assertSendable(preset)
            #expect(!preset.id.isEmpty)
            #expect(!preset.title.isEmpty)
            #expect(preset.quality >= 0.0)
            #expect(preset.quality <= 1.0)
        }

        #expect(ImagePreset.web1600.id == "web1600")
        #expect(ImagePreset.web1600.maxPixel == 1600)
        #expect(ImagePreset.web1600.format == .jpeg)
        #expect(ImagePreset.web1600.quality > 0.0)

        #expect(ImagePreset.half.maxPixel == nil)
        #expect(ImagePreset.half.scale == 0.5)

        #expect(ImagePreset.png.format == .png)
        #expect(ImagePreset.png.maxPixel == nil)
        #expect(ImagePreset.png.scale == nil)

        #expect(ImagePreset.jpeg.format == .jpeg)
        #expect(ImagePreset.jpeg.maxPixel == nil)
        #expect(ImagePreset.jpeg.scale == nil)
        #expect(ImagePreset.jpeg.quality > 0.0)

        let formats: [ImagePreset.Format] = [.jpeg, .png, .heic, .same]
        let formatsData = try JSONEncoder().encode(formats)
        let decodedFormats = try JSONDecoder().decode([ImagePreset.Format].self, from: formatsData)
        #expect(decodedFormats == formats)

        let custom = Self.makeCustomPreset(
            id: "thumb400",
            title: "Thumb 400",
            maxPixel: 400,
            scale: 0.25,
            format: .heic,
            quality: 0.8,
            stripMetadata: true
        )
        let presetData = try JSONEncoder().encode(custom)
        let decodedPreset = try JSONDecoder().decode(ImagePreset.self, from: presetData)
        #expect(decodedPreset == custom)
        #expect(Set([custom, decodedPreset]).count == 1)
    }

    // MARK: - DropAction Identity, Metadata, Defaults & Codable

    @Test func dropActionStableIDsMetadataAndCodableForAllKinds() throws {
        let samples = Self.allDistinctActionSamples()
        #expect(samples.count == 15)

        let ids = samples.map(\.id)
        #expect(Set(ids).count == samples.count)

        for action in samples {
            Self.assertSendable(action)
            #expect(action.enabled == true)
            #expect(!action.id.isEmpty)
            #expect(!action.title.isEmpty)
            #expect(!action.symbol.isEmpty)

            let recreated = DropAction(action.kind)
            #expect(recreated == action)
            #expect(recreated.id == action.id)

            let disabled = DropAction(action.kind, enabled: false)
            #expect(disabled.enabled == false)
            #expect(disabled.kind == action.kind)
            #expect(disabled.id == action.id)
        }

        // Contract-documented stable ID formats
        #expect(DropAction(.shelf).id == "shelf")
        #expect(DropAction(.moveTo(folder: "/Users/x/Downloads")).id == "moveTo:/Users/x/Downloads")
        #expect(DropAction(.imageConvert(.web1600)).id == "imageConvert:web1600")

        // Different associated values produce distinct IDs
        let moveA = DropAction(.moveTo(folder: "/Users/x/Downloads"))
        let moveB = DropAction(.moveTo(folder: "/Users/x/Documents"))
        let copyA = DropAction(.copyTo(folder: "/Users/x/Downloads"))
        #expect(moveA.id != moveB.id)
        #expect(moveA.id != copyA.id)

        let convertWeb = DropAction(.imageConvert(.web1600))
        let convertPNG = DropAction(.imageConvert(.png))
        #expect(convertWeb.id != convertPNG.id)

        let shortcutA = DropAction(.runShortcut(name: "Alpha"))
        let shortcutB = DropAction(.runShortcut(name: "Beta"))
        #expect(shortcutA.id != shortcutB.id)

        let openA = DropAction(.openWith(bundleID: "com.apple.Preview", appName: "Preview"))
        let openB = DropAction(.openWith(bundleID: "com.apple.TextEdit", appName: "TextEdit"))
        #expect(openA.id != openB.id)

        // Codable round-trip preserves all 15 kinds and enabled states
        var mixed = samples
        mixed[3].enabled = false
        mixed[14].enabled = false
        let encoded = try JSONEncoder().encode(mixed)
        let decoded = try JSONDecoder().decode([DropAction].self, from: encoded)
        #expect(decoded == mixed)
    }

    @Test func dropActionDefaultsMatchContractOrderWithTrashLast() {
        let defaults = DropAction.defaults
        #expect(defaults.count == 10)
        #expect(Set(defaults.map(\.id)).count == 10)

        for action in defaults {
            #expect(action.enabled == true)
        }

        #expect(defaults[0].kind == .shelf)
        #expect(defaults[1].kind == .airDrop)

        if case .moveTo(let moveFolder) = defaults[2].kind {
            #expect(moveFolder.hasSuffix("/Downloads") || moveFolder == "~/Downloads")
        } else {
            Issue.record("Expected defaults[2] to be .moveTo Downloads, got \(defaults[2].kind)")
        }

        if case .copyTo(let copyFolder) = defaults[3].kind {
            #expect(copyFolder.hasSuffix("/Desktop") || copyFolder == "~/Desktop")
        } else {
            Issue.record("Expected defaults[3] to be .copyTo Desktop, got \(defaults[3].kind)")
        }

        #expect(defaults[4].kind == .zip)
        #expect(defaults[5].kind == .imageConvert(.web1600))
        #expect(defaults[6].kind == .imageConvert(.compressed))
        #expect(defaults[7].kind == .extractText)
        #expect(defaults[8].kind == .combinePDF)
        #expect(defaults.last?.kind == .trash)
    }

    // MARK: - DropActionRules: Ordering, Enabled Filtering & Shelf-First

    @Test func applicableAlwaysPlacesShelfFirstPreservesRelativeOrderAndSkipsDisabled() {
        let zip = DropAction(.zip)
        let disabledAirDrop = DropAction(.airDrop, enabled: false)
        let moveDownloads = DropAction(.moveTo(folder: "/Users/x/Downloads"))
        let disabledMoveDocs = DropAction(.moveTo(folder: "/Users/x/Documents"), enabled: false)
        let share = DropAction(.share)
        let shelf = DropAction(.shelf)

        let actions = [zip, disabledAirDrop, moveDownloads, disabledMoveDocs, share, shelf]
        let result = DropActionRules.applicable(actions, to: [.file], count: 1, onGrid: true)

        #expect(result == [shelf, zip, moveDownloads, share])
    }

    @Test func applicableShelfAndAirDropAndShareApplyToAllKinds() {
        let shelf = DropAction(.shelf)
        let airDrop = DropAction(.airDrop)
        let share = DropAction(.share)
        let actions = [airDrop, share, shelf]

        for kind in DropItemKind.allCases {
            let result = DropActionRules.applicable(actions, to: [kind], count: 1, onGrid: true)
            #expect(result == [shelf, airDrop, share])
        }

        let mixed = DropActionRules.applicable(
            actions,
            to: [.file, .folder, .image, .pdf, .text, .link],
            count: 6,
            onGrid: true
        )
        #expect(mixed == [shelf, airDrop, share])
    }

    // MARK: - DropActionRules: File-Backed Actions

    @Test func applicableFileBackedActionsAllowFileFolderImagePdfAndRejectTextLinkOnly() {
        let fileBacked: [DropAction] = [
            DropAction(.moveTo(folder: "/Users/x/Downloads")),
            DropAction(.copyTo(folder: "/Users/x/Desktop")),
            DropAction(.zip),
            DropAction(.copyPath),
            DropAction(.reveal),
            DropAction(.openWith(bundleID: "com.apple.Preview", appName: "Preview")),
            DropAction(.runShortcut(name: "Process")),
        ]

        let allowedKindSets: [Set<DropItemKind>] = [
            [.file],
            [.folder],
            [.image],
            [.pdf],
            [.file, .folder],
            [.image, .pdf],
            [.file, .text],
            [.image, .link],
        ]
        for kinds in allowedKindSets {
            let onGrid = DropActionRules.applicable(fileBacked, to: kinds, count: kinds.count, onGrid: true)
            #expect(onGrid == fileBacked)
            let onShelf = DropActionRules.applicable(fileBacked, to: kinds, count: kinds.count, onGrid: false)
            #expect(onShelf == fileBacked)
        }

        let rejectedKindSets: [Set<DropItemKind>] = [
            [.text],
            [.link],
            [.text, .link],
        ]
        for kinds in rejectedKindSets {
            let onGrid = DropActionRules.applicable(fileBacked, to: kinds, count: kinds.count, onGrid: true)
            #expect(onGrid.isEmpty)
            let onShelf = DropActionRules.applicable(fileBacked, to: kinds, count: kinds.count, onGrid: false)
            #expect(onShelf.isEmpty)
        }
    }

    // MARK: - DropActionRules: Image Convert, Extract Text, Combine PDF, Camera Notes

    @Test func applicableImageConvertRequiresEveryItemBeImage() {
        let web = DropAction(.imageConvert(.web1600))
        let png = DropAction(.imageConvert(.png))
        let actions = [web, png]

        #expect(DropActionRules.applicable(actions, to: [.image], count: 1, onGrid: true) == actions)
        #expect(DropActionRules.applicable(actions, to: [.image], count: 5, onGrid: true) == actions)

        let disallowed: [Set<DropItemKind>] = [
            [.pdf],
            [.file],
            [.folder],
            [.text],
            [.link],
            [.image, .pdf],
            [.image, .file],
            [.image, .folder],
            [.image, .text],
            [.image, .link],
        ]
        for kinds in disallowed {
            let result = DropActionRules.applicable(actions, to: kinds, count: max(1, kinds.count), onGrid: true)
            #expect(result.isEmpty)
        }
    }

    @Test func applicableExtractTextRequiresEveryItemBeImageOrPDF() {
        let ocr = DropAction(.extractText)
        let actions = [ocr]

        #expect(DropActionRules.applicable(actions, to: [.image], count: 1, onGrid: true) == actions)
        #expect(DropActionRules.applicable(actions, to: [.pdf], count: 1, onGrid: true) == actions)
        #expect(DropActionRules.applicable(actions, to: [.image, .pdf], count: 2, onGrid: true) == actions)
        #expect(DropActionRules.applicable(actions, to: [.pdf], count: 3, onGrid: false) == actions)

        let disallowed: [Set<DropItemKind>] = [
            [.file],
            [.folder],
            [.text],
            [.link],
            [.image, .file],
            [.pdf, .folder],
            [.pdf, .text],
            [.image, .pdf, .file],
        ]
        for kinds in disallowed {
            let result = DropActionRules.applicable(actions, to: kinds, count: max(1, kinds.count), onGrid: true)
            #expect(result.isEmpty)
        }
    }

    @Test func applicableCombinePDFBoundaries() {
        let combine = DropAction(.combinePDF)
        let actions = [combine]

        // Single PDF cannot be combined with itself
        #expect(DropActionRules.applicable(actions, to: [.pdf], count: 1, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable(actions, to: [.pdf], count: 1, onGrid: false).isEmpty)

        // Two or more PDFs can be combined
        #expect(DropActionRules.applicable(actions, to: [.pdf], count: 2, onGrid: true) == actions)
        #expect(DropActionRules.applicable(actions, to: [.pdf], count: 10, onGrid: true) == actions)

        // Single image or multiple images can become a PDF
        #expect(DropActionRules.applicable(actions, to: [.image], count: 1, onGrid: true) == actions)
        #expect(DropActionRules.applicable(actions, to: [.image], count: 4, onGrid: true) == actions)

        // Mix of images and PDFs is allowed
        #expect(DropActionRules.applicable(actions, to: [.image, .pdf], count: 2, onGrid: true) == actions)

        // Any non-image/non-PDF kind disqualifies combinePDF even when count >= 2
        let disallowed: [Set<DropItemKind>] = [
            [.file],
            [.folder],
            [.text],
            [.link],
            [.image, .file],
            [.pdf, .file],
            [.pdf, .folder],
            [.image, .text],
            [.image, .pdf, .link],
        ]
        for kinds in disallowed {
            #expect(DropActionRules.applicable(actions, to: kinds, count: 3, onGrid: true).isEmpty)
        }
    }

    @Test func applicableCameraNotesAppliesOnlyToText() {
        let notes = DropAction(.cameraNotes)
        let actions = [notes]

        #expect(DropActionRules.applicable(actions, to: [.text], count: 1, onGrid: true) == actions)
        #expect(DropActionRules.applicable(actions, to: [.text], count: 2, onGrid: false) == actions)

        let disallowed: [Set<DropItemKind>] = [
            [.file],
            [.folder],
            [.image],
            [.pdf],
            [.link],
            [.text, .file],
            [.text, .link],
            [.text, .image],
        ]
        for kinds in disallowed {
            #expect(DropActionRules.applicable(actions, to: kinds, count: max(1, kinds.count), onGrid: true).isEmpty)
        }
    }

    // MARK: - DropActionRules: Trash & Default Grid Combinations

    @Test func applicableTrashOnGridAndShelfTab() {
        let fromDefaults = DropActionRules.applicable(DropAction.defaults, to: [.file], count: 1, onGrid: true)
        #expect(fromDefaults.last?.kind == .trash)

        // Disabled trash never appears on the grid
        let shelf = DropAction(.shelf)
        let disabledTrash = DropAction(.trash, enabled: false)
        let gridDisabled = DropActionRules.applicable([shelf, disabledTrash], to: [.file], count: 1, onGrid: true)
        #expect(!gridDisabled.contains(where: { $0.kind == .trash }))

        // Explicitly enabled trash applies to file-like kinds on Shelf tab and grid, never to text/link-only
        let enabledTrash = DropAction(.trash, enabled: true)
        for kind in [DropItemKind.file, .folder, .image, .pdf] {
            let onShelf = DropActionRules.applicable([enabledTrash], to: [kind], count: 1, onGrid: false)
            #expect(onShelf == [enabledTrash])
            let defaultGrid = DropActionRules.applicable([shelf, enabledTrash], to: [kind], count: 1, onGrid: true)
            #expect(defaultGrid == [shelf, enabledTrash])
            let hiddenOnGrid = DropActionRules.applicable([shelf, enabledTrash], to: [kind], count: 1,
                                                          onGrid: true, trashOnGrid: false)
            #expect(hiddenOnGrid == [shelf])
        }

        for kind in [DropItemKind.text, .link] {
            let onShelf = DropActionRules.applicable([enabledTrash], to: [kind], count: 1, onGrid: false)
            #expect(onShelf.isEmpty)
            let defaultGrid = DropActionRules.applicable([shelf, enabledTrash], to: [kind], count: 1, onGrid: true)
            #expect(defaultGrid == [shelf])
        }
    }

    @Test func applicableWithDefaultsMatchesExpectedGridForCommonDrags() {
        // Single image: all default actions apply
        let singleImage = DropActionRules.applicable(DropAction.defaults, to: [.image], count: 1, onGrid: true)
        #expect(singleImage.count == 10)
        #expect(singleImage.first?.kind == .shelf)

        // Single PDF: shelf, airDrop, moveTo, copyTo, zip, extractText, trash
        let singlePDF = DropActionRules.applicable(DropAction.defaults, to: [.pdf], count: 1, onGrid: true)
        #expect(singlePDF.count == 7)
        #expect(singlePDF.first?.kind == .shelf)
        #expect(!singlePDF.contains(where: { if case .imageConvert = $0.kind { return true } else { return false } }))
        #expect(!singlePDF.contains(where: { $0.kind == .combinePDF }))
        #expect(singlePDF.contains(where: { $0.kind == .extractText }))

        // Two PDFs also gain Combine PDF
        let twoPDFs = DropActionRules.applicable(DropAction.defaults, to: [.pdf], count: 2, onGrid: true)
        #expect(twoPDFs.count == 8)
        #expect(twoPDFs.contains(where: { $0.kind == .combinePDF }))

        // Text-only drag: only shelf and airDrop from defaults
        let textOnly = DropActionRules.applicable(DropAction.defaults, to: [.text], count: 1, onGrid: true)
        #expect(textOnly.map(\.kind) == [.shelf, .airDrop])

        // Link-only drag: only shelf and airDrop from defaults
        let linkOnly = DropActionRules.applicable(DropAction.defaults, to: [.link], count: 1, onGrid: true)
        #expect(linkOnly.map(\.kind) == [.shelf, .airDrop])
    }

    // MARK: - Empty / Invalid Inputs, Idempotency & Concurrency

    @Test func applicableHandlesEmptyInputsAndAvoidsVacuousTruth() {
        // Empty action list always yields empty result
        #expect(DropActionRules.applicable([], to: [.file], count: 1, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable([], to: [], count: 0, onGrid: true).isEmpty)

        // Empty kinds must not vacuously satisfy all-image / all-pdf / only-text / file-backed rules
        let restrictedActions: [DropAction] = [
            DropAction(.moveTo(folder: "/Users/x/Downloads")),
            DropAction(.copyTo(folder: "/Users/x/Desktop")),
            DropAction(.zip),
            DropAction(.imageConvert(.web1600)),
            DropAction(.extractText),
            DropAction(.combinePDF),
            DropAction(.cameraNotes),
            DropAction(.copyPath),
            DropAction(.reveal),
            DropAction(.openWith(bundleID: "com.apple.Preview", appName: "Preview")),
            DropAction(.runShortcut(name: "Quick")),
            DropAction(.trash, enabled: true),
        ]
        #expect(DropActionRules.applicable(restrictedActions, to: [], count: 0, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable(restrictedActions, to: [], count: 2, onGrid: true).isEmpty)
        #expect(DropActionRules.applicable(restrictedActions, to: [], count: -1, onGrid: false).isEmpty)
    }

    @Test func applicableIsIdempotentAndConcurrentDeterministic() async {
        let customActions: [DropAction] = [
            DropAction(.zip),
            DropAction(.imageConvert(.web1600)),
            DropAction(.imageConvert(.png)),
            DropAction(.combinePDF),
            DropAction(.extractText),
            DropAction(.shelf),
        ]

        let first = DropActionRules.applicable(customActions, to: [.image], count: 2, onGrid: true)
        let second = DropActionRules.applicable(first, to: [.image], count: 2, onGrid: true)
        #expect(first == second)
        #expect(first.first?.kind == .shelf)

        let results = await withTaskGroup(of: [DropAction].self) { group in
            for _ in 0..<16 {
                group.addTask {
                    DropActionRules.applicable(customActions, to: [.image], count: 2, onGrid: true)
                }
            }
            var collected: [[DropAction]] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        #expect(results.count == 16)
        for result in results {
            #expect(result == first)
        }
    }
}
