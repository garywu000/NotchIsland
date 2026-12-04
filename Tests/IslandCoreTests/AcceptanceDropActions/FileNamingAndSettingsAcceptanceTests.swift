import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance Drop Actions: FileNaming & AppSettings")
struct FileNamingAndSettingsAcceptanceTests {
    private static let virtualDir = URL(fileURLWithPath: "/virtual/drop-actions-test", isDirectory: true)

    private static func makePreset(
        id: String,
        title: String,
        maxPixel: Int?,
        scale: Double?,
        format: ImagePreset.Format,
        quality: Double = 0.85,
        stripMetadata: Bool = true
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

    // MARK: - FileNaming.unique

    @Test func fileNamingUniqueFreeNameAndSequentialCollisions() {
        let dir = Self.virtualDir

        // Free slot returns original name untouched
        let free = FileNaming.unique("report.pdf", in: dir, exists: { _ in false })
        #expect(free.lastPathComponent == "report.pdf")
        #expect(free.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL)

        // Single collision -> "report 2.pdf"
        let oneTaken: Set<String> = ["report.pdf"]
        let second = FileNaming.unique("report.pdf", in: dir, exists: { oneTaken.contains($0.lastPathComponent) })
        #expect(second.lastPathComponent == "report 2.pdf")

        // Multiple collisions -> "report 4.pdf"
        let threeTaken: Set<String> = ["report.pdf", "report 2.pdf", "report 3.pdf"]
        let fourth = FileNaming.unique("report.pdf", in: dir, exists: { threeTaken.contains($0.lastPathComponent) })
        #expect(fourth.lastPathComponent == "report 4.pdf")

        // Gap in numbering fills the first free slot ("report 2.pdf")
        let gapTaken: Set<String> = ["report.pdf", "report 3.pdf"]
        let gapFill = FileNaming.unique("report.pdf", in: dir, exists: { gapTaken.contains($0.lastPathComponent) })
        #expect(gapFill.lastPathComponent == "report 2.pdf")
    }

    @Test func fileNamingUniqueFoldersMultiDotUnicodeAndHighCollisionCount() {
        let dir = Self.virtualDir

        // Folders (no extension) get numeric suffix without a trailing dot
        let folderTaken: Set<String> = ["Projects", "Projects 2"]
        let nextFolder = FileNaming.unique("Projects", in: dir, exists: { folderTaken.contains($0.lastPathComponent) })
        #expect(nextFolder.lastPathComponent == "Projects 3")
        #expect(!nextFolder.lastPathComponent.hasSuffix("."))

        // Multi-dot filename inserts counter before final extension
        let multiDotTaken: Set<String> = ["backup.tar.gz"]
        let nextMultiDot = FileNaming.unique("backup.tar.gz", in: dir, exists: { multiDotTaken.contains($0.lastPathComponent) })
        #expect(nextMultiDot.lastPathComponent == "backup.tar 2.gz")

        // Spaces and Unicode characters preserved
        let unicodeTaken: Set<String> = ["Summer Photo 🌅.heic"]
        let nextUnicode = FileNaming.unique("Summer Photo 🌅.heic", in: dir, exists: { unicodeTaken.contains($0.lastPathComponent) })
        #expect(nextUnicode.lastPathComponent == "Summer Photo 🌅 2.heic")

        // High collision boundary (50 existing items -> 51)
        var fiftyTaken: Set<String> = ["clip.txt"]
        for i in 2...50 {
            fiftyTaken.insert("clip \(i).txt")
        }
        let fiftyFirst = FileNaming.unique("clip.txt", in: dir, exists: { fiftyTaken.contains($0.lastPathComponent) })
        #expect(fiftyFirst.lastPathComponent == "clip 51.txt")
    }

    // MARK: - FileNaming.converted

    @Test func fileNamingConvertedMatchesContractExamplesAndPresets() {
        // Exact contract examples
        #expect(FileNaming.converted("photo.heic", preset: .web1600) == "photo (1600 px).jpg")
        #expect(FileNaming.converted("photo.heic", preset: .png) == "photo.png")

        // Built-in JPEG and PNG conversions
        #expect(FileNaming.converted("diagram.png", preset: .jpeg) == "diagram.jpg")
        #expect(FileNaming.converted("scan.jpg", preset: .png) == "scan.png")
        #expect(FileNaming.converted("IMG_001.HEIC", preset: .web1600) == "IMG_001 (1600 px).jpg")
        #expect(FileNaming.converted("my.trip.photo.heic", preset: .png) == "my.trip.photo.png")

        // Custom HEIC preset with maxPixel; scale must be ignored when maxPixel is set
        let heic800 = Self.makePreset(
            id: "heic800",
            title: "HEIC 800",
            maxPixel: 800,
            scale: 0.5,
            format: .heic
        )
        #expect(FileNaming.converted("portrait.png", preset: heic800) == "portrait (800 px).heic")

        // Format .same preserves the original file extension
        let same1024 = Self.makePreset(
            id: "same1024",
            title: "Same 1024",
            maxPixel: 1024,
            scale: nil,
            format: .same
        )
        #expect(FileNaming.converted("hero.png", preset: same1024) == "hero (1024 px).png")
        #expect(FileNaming.converted("hero.heic", preset: same1024) == "hero (1024 px).heic")

        // Half preset produces a valid non-empty filename keeping the base name
        let halfResult = FileNaming.converted("photo.png", preset: .half)
        #expect(halfResult.hasPrefix("photo"))
        if ImagePreset.half.format == .same {
            #expect(halfResult.hasSuffix(".png"))
        }
    }

    // MARK: - FileNaming.zipName & combinedPDF

    @Test func fileNamingZipNameAndCombinedPDF() {
        #expect(FileNaming.combinedPDF == "Combined.pdf")

        // Single file strips extension and appends .zip
        #expect(FileNaming.zipName(for: ["report.pdf"]) == "report.zip")
        #expect(FileNaming.zipName(for: ["my.report.v2.pdf"]) == "my.report.v2.zip")
        #expect(FileNaming.zipName(for: ["backup.zip"]) == "backup.zip")

        // Single folder (no extension) appends .zip
        #expect(FileNaming.zipName(for: ["ProjectDocs"]) == "ProjectDocs.zip")

        // Multiple items always produce "Archive.zip"
        #expect(FileNaming.zipName(for: ["a.pdf", "b.pdf"]) == "Archive.zip")
        #expect(FileNaming.zipName(for: ["a.txt", "b.png", "Folder"]) == "Archive.zip")

        // Empty and blank edge cases do not crash and return a valid zip name
        #expect(FileNaming.zipName(for: []) == "Archive.zip")
        let blankZip = FileNaming.zipName(for: [""])
        #expect(blankZip.hasSuffix(".zip"))
        #expect(blankZip.count > 4)
    }

    // MARK: - AppSettings M10a Defaults & Backward-Compatible Decoding

    @Test func appSettingsM10aDefaults() {
        let settings = AppSettings()
        #expect(settings.dropActions == DropAction.defaults)
        #expect(settings.dropGridEnabled == true)
    }

    @Test func appSettingsDecodesOldJSONWithoutDropActionsKeysViaJSONDecoder() throws {
        // 1. Minimal v1 JSON decoded directly with JSONDecoder and AppSettings.decode
        let minimalData = Data("{\"version\":1}".utf8)
        let minimalDirect = try JSONDecoder().decode(AppSettings.self, from: minimalData)
        #expect(minimalDirect.dropActions == DropAction.defaults)
        #expect(minimalDirect.dropGridEnabled == true)

        let minimalChecked = try AppSettings.decode(minimalData)
        #expect(minimalChecked.dropActions == DropAction.defaults)
        #expect(minimalChecked.dropGridEnabled == true)

        // 2. Full pre-M10a JSON without dropActions or dropGridEnabled keys
        let legacyJSON = """
        {
            "version": 1,
            "hoverDelay": 0.45,
            "disabledPopups": ["brightness"],
            "alertThermal": false,
            "alertMemory": true,
            "alertStuckApp": false,
            "alertIgnoredApps": ["com.docker.docker"],
            "alertSpaceSwitch": true,
            "spaceLabels": {"DISP-1:1": "Code"},
            "hideNowPlayingDuringFocus": false,
            "nowPlayingEnabled": false,
            "onboardingCompleted": true,
            "externalPillEnabled": true,
            "clipboardEnabled": false,
            "clipboardLimit": 50,
            "agentsEnabled": false,
            "systemStatsEnabled": false,
            "siriGlowEnabled": false,
            "privacyIndicatorEnabled": false,
            "quickControls": ["focus", "darkMode"],
            "perAppVolumeEnabled": false,
            "rememberAppLevels": true
        }
        """
        let legacyData = Data(legacyJSON.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyData)

        // Existing values preserved
        #expect(decoded.hoverDelay == 0.45)
        #expect(!decoded.shows(.brightness))
        #expect(decoded.alertThermal == false)
        #expect(decoded.alertStuckApp == false)
        #expect(decoded.alertIgnoredApps == ["com.docker.docker"])
        #expect(decoded.alertSpaceSwitch == true)
        #expect(decoded.spaceLabels == ["DISP-1:1": "Code"])
        #expect(decoded.hideNowPlayingDuringFocus == false)
        #expect(decoded.nowPlayingEnabled == false)
        #expect(decoded.onboardingCompleted == true)
        #expect(decoded.clipboardLimit == 50)
        #expect(decoded.quickControls == [.focus, .darkMode])
        #expect(decoded.rememberAppLevels == true)

        // New M10a keys populated with defaults
        #expect(decoded.dropActions == DropAction.defaults)
        #expect(decoded.dropGridEnabled == true)

        // 3. Partial M10a JSON: only dropGridEnabled set -> dropActions falls back to defaults
        let partialGridOnly = Data("{\"version\":1,\"dropGridEnabled\":false}".utf8)
        let decodedPartial = try JSONDecoder().decode(AppSettings.self, from: partialGridOnly)
        #expect(decodedPartial.dropGridEnabled == false)
        #expect(decodedPartial.dropActions == DropAction.defaults)

        // 4. An empty legacy array only gains the migrated Trash action
        let emptyActionsData = Data("{\"version\":1,\"dropActions\":[]}".utf8)
        let decodedEmpty = try JSONDecoder().decode(AppSettings.self, from: emptyActionsData)
        #expect(decodedEmpty.dropActions == [.init(.trash)])
        #expect(decodedEmpty.dropGridEnabled == true)
    }

    @Test func appSettingsM10aFullRoundTripAndInvalidPayloadRejection() throws {
        var custom = AppSettings()
        custom.dropGridEnabled = false
        let customPreset = Self.makePreset(
            id: "social1080",
            title: "Social 1080 px",
            maxPixel: 1080,
            scale: nil,
            format: .jpeg,
            quality: 0.82,
            stripMetadata: true
        )
        custom.dropActions = [
            DropAction(.shelf),
            DropAction(.airDrop, enabled: false),
            DropAction(.share),
            DropAction(.moveTo(folder: "/Users/example/Archive")),
            DropAction(.copyTo(folder: "/Users/example/Shared"), enabled: false),
            DropAction(.zip),
            DropAction(.imageConvert(customPreset)),
            DropAction(.extractText),
            DropAction(.combinePDF),
            DropAction(.runShortcut(name: "Resize & Tag")),
            DropAction(.openWith(bundleID: "com.apple.Preview", appName: "Preview")),
            DropAction(.cameraNotes),
            DropAction(.copyPath),
            DropAction(.reveal),
            DropAction(.trash, enabled: true),
        ]

        let encoded = try JSONEncoder().encode(custom)
        let decodedDirect = try JSONDecoder().decode(AppSettings.self, from: encoded)
        let decodedChecked = try AppSettings.decode(encoded)
        #expect(decodedDirect == custom)
        #expect(decodedChecked == custom)
        #expect(decodedChecked.dropGridEnabled == false)
        #expect(decodedChecked.dropActions == custom.dropActions)

        let invalidPayloads = [
            "{\"version\":1,\"dropGridEnabled\":\"true\"}",
            "{\"version\":1,\"dropGridEnabled\":1}",
            "{\"version\":1,\"dropActions\":\"shelf\"}",
            "{\"version\":1,\"dropActions\":[{\"bogus\":true}]}",
            "{\"version\":2,\"dropGridEnabled\":true}",
        ]
        for payload in invalidPayloads {
            #expect(throws: (any Error).self) {
                _ = try AppSettings.decode(Data(payload.utf8))
            }
        }
    }

    @Test func fileNamingAndSettingsDecodingConcurrentDeterminism() async throws {
        let legacyData = Data("{\"version\":1,\"hoverDelay\":0.5}".utf8)
        let taken: Set<String> = ["photo.heic", "photo 2.heic"]
        let dir = Self.virtualDir

        let results = try await withThrowingTaskGroup(of: (String, String, String, Bool).self) { group in
            for _ in 0..<16 {
                group.addTask {
                    let uniqueName = FileNaming.unique("photo.heic", in: dir) { url in
                        taken.contains(url.lastPathComponent)
                    }.lastPathComponent
                    let convertedName = FileNaming.converted("photo.heic", preset: .web1600)
                    let zippedName = FileNaming.zipName(for: ["report.pdf"])
                    let settings = try JSONDecoder().decode(AppSettings.self, from: legacyData)
                    let matchesDefaults = settings.dropActions == DropAction.defaults && settings.dropGridEnabled
                    return (uniqueName, convertedName, zippedName, matchesDefaults)
                }
            }
            var collected: [(String, String, String, Bool)] = []
            for try await item in group {
                collected.append(item)
            }
            return collected
        }

        #expect(results.count == 16)
        for (uniqueName, convertedName, zippedName, matchesDefaults) in results {
            #expect(uniqueName == "photo 3.heic")
            #expect(convertedName == "photo (1600 px).jpg")
            #expect(zippedName == "report.zip")
            #expect(matchesDefaults == true)
        }
    }
}
