import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M10b: FolderWatch, FolderWatchRules & AppSettings")
struct FolderWatchAndSettingsAcceptanceTests {
    private static func assertSendable<T: Sendable>(_: T) {}

    // MARK: - FolderWatch Model

    @Test func folderWatchDefaultsIdentityEquatableAndCodable() throws {
        let defaultWatch = FolderWatch(folder: "/Users/example/Inbox", actionID: "shelf")
        Self.assertSendable(defaultWatch)
        #expect(defaultWatch.folder == "/Users/example/Inbox")
        #expect(defaultWatch.actionID == "shelf")
        #expect(defaultWatch.enabled == true)
        #expect(defaultWatch.includeSubfolders == false)

        let secondDefaultWatch = FolderWatch(folder: "/Users/example/Inbox", actionID: "shelf")
        #expect(defaultWatch.id != secondDefaultWatch.id)
        #expect(defaultWatch != secondDefaultWatch)

        let disabledWatch = FolderWatch(folder: "/Users/example/Scans", actionID: "extractText", enabled: false)
        #expect(disabledWatch.enabled == false)
        #expect(disabledWatch.includeSubfolders == false)

        let recursiveWatch = FolderWatch(folder: "/Users/example/Photos", actionID: "imageConvert:compressed", includeSubfolders: true)
        #expect(recursiveWatch.enabled == true)
        #expect(recursiveWatch.includeSubfolders == true)

        let customWatch = FolderWatch(
            folder: "/Users/example/Drop",
            actionID: "rename:{date} {name}|/Users/example/Archive",
            enabled: false,
            includeSubfolders: true
        )
        #expect(customWatch.folder == "/Users/example/Drop")
        #expect(customWatch.actionID == "rename:{date} {name}|/Users/example/Archive")
        #expect(customWatch.enabled == false)
        #expect(customWatch.includeSubfolders == true)

        let encoded = try JSONEncoder().encode([defaultWatch, customWatch])
        let decoded = try JSONDecoder().decode([FolderWatch].self, from: encoded)
        #expect(decoded == [defaultWatch, customWatch])
        #expect(decoded[0].id == defaultWatch.id)
        #expect(decoded[1].id == customWatch.id)
    }

    // MARK: - FolderWatchRules.isCandidate

    @Test func isCandidateRejectsHiddenTempPartialAndEmptyNames() {
        let rejected = [
            "",
            ".",
            "..",
            ".DS_Store",
            ".localized",
            ".gitignore",
            ".hidden.pdf",
            "~$",
            "~$Budget.xlsx",
            "~$Report.docx",
            "video.mp4.crdownload",
            "archive.zip.part",
            "installer.dmg.download",
            "movie.mkv.partial",
            "draft.tmp",
            "bundle.opdownload",
            "photo.jpg.icloud",
            ".photo.jpg.icloud",
            "VIDEO.MP4.CRDOWNLOAD",
            "ARCHIVE.PART",
            "INSTALLER.DOWNLOAD",
            "MOVIE.PARTIAL",
            "DRAFT.TMP",
            "BUNDLE.OPDOWNLOAD",
            "PHOTO.ICLOUD",
        ]

        for name in rejected {
            #expect(FolderWatchRules.isCandidate(name) == false)
        }
    }

    @Test func isCandidateAcceptsNormalAndNonMatchingEdgeNames() {
        let accepted = [
            "report.pdf",
            "photo.heic",
            "IMG_001.JPG",
            "README",
            "archive.tar.gz",
            "~backup.txt",
            "$temp.txt",
            "part1.pdf",
            "download.zip",
            "partial_notes.txt",
            "draft.tmp.pdf",
            "my_icloud_backup.zip",
            "Summer Photo 🌅.png",
        ]

        for name in accepted {
            #expect(FolderWatchRules.isCandidate(name) == true)
        }
    }

    // MARK: - FolderWatchRules.isReady

    @Test func isReadyDefaultAndCustomStableSampleThresholds() {
        #expect(FolderWatchRules.isReady(sizes: []) == false)
        #expect(FolderWatchRules.isReady(sizes: [1024]) == false)
        #expect(FolderWatchRules.isReady(sizes: [1024, 1024]) == true)
        #expect(FolderWatchRules.isReady(sizes: [512, 1024]) == false)
        #expect(FolderWatchRules.isReady(sizes: [1024, 512]) == false)
        #expect(FolderWatchRules.isReady(sizes: [512, 1024, 1024]) == true)
        #expect(FolderWatchRules.isReady(sizes: [100, 200, 300, 300]) == true)
        #expect(FolderWatchRules.isReady(sizes: [100, 100, 200]) == false)

        #expect(FolderWatchRules.isReady(sizes: [1024, 1024], stableSamples: 3) == false)
        #expect(FolderWatchRules.isReady(sizes: [1024, 1024, 1024], stableSamples: 3) == true)
        #expect(FolderWatchRules.isReady(sizes: [512, 1024, 1024], stableSamples: 3) == false)
        #expect(FolderWatchRules.isReady(sizes: [512, 1024, 1024, 1024], stableSamples: 3) == true)
        #expect(FolderWatchRules.isReady(sizes: [1024, 1024, 1024, 2048], stableSamples: 3) == false)

        #expect(FolderWatchRules.isReady(sizes: [1], stableSamples: 1) == true)
        #expect(FolderWatchRules.isReady(sizes: [], stableSamples: 1) == false)

        let fiveGigabytes: Int64 = 5_000_000_000
        #expect(FolderWatchRules.isReady(sizes: [fiveGigabytes, fiveGigabytes]) == true)
        #expect(FolderWatchRules.isReady(sizes: [Int64.max, Int64.max]) == true)
    }

    @Test func isReadyRejectsZeroNegativeSizesAndInvalidSampleCounts() {
        #expect(FolderWatchRules.isReady(sizes: [0, 0]) == false)
        #expect(FolderWatchRules.isReady(sizes: [0, 0, 0], stableSamples: 3) == false)
        #expect(FolderWatchRules.isReady(sizes: [0], stableSamples: 1) == false)
        #expect(FolderWatchRules.isReady(sizes: [-1, -1]) == false)
        #expect(FolderWatchRules.isReady(sizes: [-512, -512], stableSamples: 2) == false)
        #expect(FolderWatchRules.isReady(sizes: [1024, 0, 0]) == false)
        #expect(FolderWatchRules.isReady(sizes: [0, 1024]) == false)
        #expect(FolderWatchRules.isReady(sizes: [0, 1024, 1024]) == true)

        #expect(FolderWatchRules.isReady(sizes: [1024, 1024], stableSamples: 0) == false)
        #expect(FolderWatchRules.isReady(sizes: [], stableSamples: 0) == false)
        #expect(FolderWatchRules.isReady(sizes: [1024, 1024], stableSamples: -1) == false)
    }

    // MARK: - AppSettings.folderWatches Backward Compatibility & Round-Trip

    @Test func appSettingsDefaultsAndDecodesOldJSONWithoutFolderWatches() throws {
        let fresh = AppSettings()
        #expect(fresh.folderWatches.isEmpty)

        let minimalData = Data("{\"version\":1}".utf8)
        let minimalDirect = try JSONDecoder().decode(AppSettings.self, from: minimalData)
        let minimalChecked = try AppSettings.decode(minimalData)
        #expect(minimalDirect.folderWatches.isEmpty)
        #expect(minimalChecked.folderWatches.isEmpty)

        let preM10bJSON = """
        {
            "version": 1,
            "hoverDelay": 0.4,
            "dropGridEnabled": false,
            "trashOnDropGrid": true,
            "dropActions": [
                {"kind": {"shelf": {}}, "enabled": true},
                {"kind": {"zip": {}}, "enabled": true}
            ]
        }
        """
        let preM10bData = Data(preM10bJSON.utf8)
        let decodedDirect = try JSONDecoder().decode(AppSettings.self, from: preM10bData)
        let decodedChecked = try AppSettings.decode(preM10bData)

        #expect(decodedDirect.folderWatches.isEmpty)
        #expect(decodedChecked.folderWatches.isEmpty)
        #expect(decodedChecked.hoverDelay == 0.4)
        #expect(decodedChecked.dropGridEnabled == false)
        #expect(decodedChecked.trashOnDropGrid == true)
        #expect(decodedChecked.dropActions == [DropAction(.shelf), DropAction(.zip), DropAction(.trash)])

        let explicitEmptyData = Data("{\"version\":1,\"folderWatches\":[]}".utf8)
        let decodedExplicitEmpty = try JSONDecoder().decode(AppSettings.self, from: explicitEmptyData)
        #expect(decodedExplicitEmpty.folderWatches.isEmpty)
    }

    @Test func appSettingsFolderWatchesRoundTripAndInvalidPayloadRejection() throws {
        var settings = AppSettings()
        let watchA = FolderWatch(folder: "/Users/example/Downloads/Auto", actionID: "shelf")
        let watchB = FolderWatch(
            folder: "/Users/example/Screenshots",
            actionID: "imageConvert:compressed",
            enabled: false,
            includeSubfolders: true
        )
        let watchC = FolderWatch(
            folder: "/Users/example/Invoices",
            actionID: "rename:{date} {name}|/Users/example/Archive",
            enabled: true,
            includeSubfolders: false
        )
        settings.folderWatches = [watchA, watchB, watchC]
        settings.dropActions = [
            DropAction(.shelf),
            DropAction(.imageConvert(.compressed)),
            DropAction(.rename(pattern: "{date} {name}", folder: "/Users/example/Archive")),
        ]

        let encoded = try JSONEncoder().encode(settings)
        let decodedDirect = try JSONDecoder().decode(AppSettings.self, from: encoded)
        let decodedChecked = try AppSettings.decode(encoded)

        #expect(decodedDirect == settings)
        #expect(decodedChecked == settings)
        #expect(decodedChecked.folderWatches == [watchA, watchB, watchC])

        let invalidPayloads = [
            "{\"version\":1,\"folderWatches\":\"invalid\"}",
            "{\"version\":1,\"folderWatches\":[{\"bogus\":true}]}",
            "{\"version\":1,\"folderWatches\":[{\"folder\":\"/tmp\"}]}",
        ]
        for payload in invalidPayloads {
            #expect(throws: (any Error).self) {
                _ = try AppSettings.decode(Data(payload.utf8))
            }
        }
    }

    @Test func folderWatchRulesAndSettingsDecodingAreConcurrentlyDeterministic() async throws {
        let legacyData = Data("{\"version\":1,\"hoverDelay\":0.35}".utf8)

        let results = try await withThrowingTaskGroup(of: (Bool, Bool, Bool, Bool).self) { group in
            for _ in 0..<16 {
                group.addTask {
                    let valid = FolderWatchRules.isCandidate("report.pdf")
                    let partial = FolderWatchRules.isCandidate("report.pdf.crdownload")
                    let ready = FolderWatchRules.isReady(sizes: [128, 256, 256], stableSamples: 2)
                    let settings = try JSONDecoder().decode(AppSettings.self, from: legacyData)
                    return (valid, partial, ready, settings.folderWatches.isEmpty)
                }
            }
            var collected: [(Bool, Bool, Bool, Bool)] = []
            for try await item in group {
                collected.append(item)
            }
            return collected
        }

        #expect(results.count == 16)
        for (valid, partial, ready, watchesEmpty) in results {
            #expect(valid == true)
            #expect(partial == false)
            #expect(ready == true)
            #expect(watchesEmpty == true)
        }
    }
}
