import Foundation
import IslandCore
import Testing

@Test func renamePatternExpandsTokensWithTheProvidedCalendar() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 9, hour: 3, minute: 4, second: 5)))
    let pattern = "{date} {time} {parent} {name} {n} {n:3}.{ext}"
    #expect(RenamePattern.apply(pattern, name: "file.backup.pdf", isFolder: false, date: date,
                                index: 7, parent: "Work", calendar: calendar) == "2026-01-09 030405 Work file.backup 7 007.pdf")
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: -5 * 3600))
    #expect(RenamePattern.apply("{date} {time}", name: "note", isFolder: false, date: date,
                                index: 1, parent: "", calendar: calendar) == "2026-01-08 220405")
}

@Test func renamePatternHandlesFoldersExtensionsLiteralTextAndFallbacks() {
    let date = Date(timeIntervalSince1970: 0)
    #expect(RenamePattern.apply("  {name}:/ {other}  ", name: "a.txt", isFolder: false, date: date,
                                index: 1, parent: "") == "a-- {other}.txt")
    #expect(RenamePattern.apply("{name} {n:2}", name: "project.v2", isFolder: true, date: date,
                                index: 100, parent: "") == "project.v2 100")
    #expect(RenamePattern.apply("{name} {ext}", name: "README", isFolder: false, date: date,
                                index: 1, parent: "") == "README")
    #expect(RenamePattern.apply("{name}.{ext}", name: "sample.JPEG", isFolder: false, date: date,
                                index: 1, parent: "") == "sample.JPEG")
    #expect(RenamePattern.apply("{name}", name: "{n}.txt", isFolder: false, date: date,
                                index: 1, parent: "") == "{n}.txt")
    for pattern in ["", "  ", "{parent}", ".", ".."] {
        #expect(RenamePattern.apply(pattern, name: "original.txt", isFolder: false, date: date,
                                    index: 1, parent: "") == "original.txt")
    }
}

@Test func renamePatternPreviewUsesOneBasedIndicesAndPresets() {
    let date = Date(timeIntervalSince1970: 0)
    #expect(RenamePattern.presets == ["{date} {name}", "{name} {n:2}", "{parent} – {name}"])
    #expect(RenamePattern.preview("{parent}{n:2} {name}", names: ["a.jpg", "b", "c.pdf"], date: date)
        == ["01 a.jpg", "02 b", "03 c.pdf"])
    #expect(RenamePattern.preview("{n}", names: [], date: date).isEmpty)
}

@Test func renameActionHasStableIdentityAndAppliesToFileKinds() {
    let rename = DropAction(.rename(pattern: "{name} {n}", folder: nil))
    let move = DropAction(.rename(pattern: "{name} {n}", folder: "/tmp/My Folder"))
    #expect(rename.id == "rename:{name} {n}|")
    #expect(rename.title == "Rename")
    #expect(rename.symbol == "character.cursor.ibeam")
    #expect(move.id == "rename:{name} {n}|/tmp/My Folder")
    #expect(move.title == "Rename & Move to My Folder")
    for kind in [DropItemKind.file, .folder, .image, .pdf] {
        #expect(DropActionRules.applicable([rename], to: [kind], count: 1, onGrid: true) == [rename])
    }
    for kind in [DropItemKind.text, .link] {
        #expect(DropActionRules.applicable([rename], to: [kind], count: 1, onGrid: false).isEmpty)
    }
}

@Test func folderWatchCandidatesExcludeHiddenAndTemporaryNames() {
    let excluded = ["", ".hidden", "~$Report.docx", "file.crdownload", "file.part", "file.download",
                    "file.partial", "file.TMP", "file.opdownload", "file.icloud"]
    for name in excluded { #expect(!FolderWatchRules.isCandidate(name)) }
    for name in ["photo.jpg", "part", "file.part.zip", "~Draft.txt"] { #expect(FolderWatchRules.isCandidate(name)) }
}

@Test func folderWatchReadinessUsesConsecutivePositiveSizes() {
    #expect(FolderWatchRules.isReady(sizes: [3, 8, 8]))
    #expect(!FolderWatchRules.isReady(sizes: [3, 8, 8], stableSamples: 3))
    #expect(FolderWatchRules.isReady(sizes: [2, 8, 8, 8], stableSamples: 3))
    #expect(!FolderWatchRules.isReady(sizes: [0, 0]))
    #expect(!FolderWatchRules.isReady(sizes: [-1, -1]))
    #expect(!FolderWatchRules.isReady(sizes: [8]))
    #expect(!FolderWatchRules.isReady(sizes: [8, 7, 8]))
    #expect(!FolderWatchRules.isReady(sizes: [], stableSamples: 0))
    #expect(FolderWatchRules.isReady(sizes: [8], stableSamples: 1))
}

@Test func folderWatchesDefaultAndRoundTripWithSettings() throws {
    let old = try AppSettings.decode(Data(#"{"version":1,"dropGridEnabled":false}"#.utf8))
    #expect(old.folderWatches.isEmpty)
    #expect(!old.dropGridEnabled)
    let watch = FolderWatch(folder: "/tmp/Inbox", actionID: "shelf")
    #expect(watch.enabled)
    #expect(!watch.includeSubfolders)
    let minimal = Data("""
    {"id":"\(watch.id)","folder":"/tmp/Inbox","actionID":"shelf"}
    """.utf8)
    #expect(try JSONDecoder().decode(FolderWatch.self, from: minimal) == watch)
    var settings = AppSettings()
    settings.folderWatches = [watch, .init(folder: "/tmp/Images", actionID: "imageConvert:compressed",
                                         enabled: false, includeSubfolders: true)]
    settings.dropActions.append(.init(.rename(pattern: "{n} {name}", folder: "/tmp/Processed")))
    #expect(try AppSettings.decode(JSONEncoder().encode(settings)) == settings)
}

@Test func compressionPresetAndNamingMatchTheActionGrid() {
    let preset = ImagePreset.compressed
    #expect(preset.id == "compressed")
    #expect(preset.title == "Compress")
    #expect(preset.maxPixel == nil)
    #expect(preset.scale == nil)
    #expect(preset.format == .same)
    #expect(preset.quality == 0.72)
    #expect(preset.stripMetadata)
    #expect(FileNaming.converted("photo.jpg", preset: preset) == "photo (compressed).jpg")
    #expect(FileNaming.converted("photo.TIFF", preset: preset) == "photo (compressed).jpg")
    #expect(FileNaming.converted("photo.HEIC", preset: preset) == "photo (compressed).HEIC")
    #expect(FileNaming.converted("photo", preset: preset) == "photo (compressed)")
    #expect(DropAction.defaults.drop(while: { $0.kind != .imageConvert(.web1600) }).dropFirst().first?.kind
        == .imageConvert(.compressed))
}

@Test func dropActionRequestsParseCLIPathsInOrder() throws {
    let first = URL(fileURLWithPath: "/tmp/file & 雪#?.pdf")
    let second = URL(fileURLWithPath: "/tmp/b.png")
    let shelfURL = try #require(URL(string: "notchisland://shelf/add?path=/tmp/file%20%26%20%E9%9B%AA%23%3F.pdf&path=/tmp/b.png"))
    #expect(try DropActionRequest.parse(shelfURL).get() == .shelfAdd([first, second]))
    let runURL = try #require(URL(string: "notchisland://action/run?id=ReSiZe%201600%20px&path=file%3A%2F%2Flocalhost%2Ftmp%2Fb.png"))
    #expect(try DropActionRequest.parse(runURL).get() == .run(id: "ReSiZe 1600 px", paths: [second]))
    #expect(DropActionRequest.enabledAction(matching: "ReSiZe 1600 px", in: DropAction.defaults)?.kind == .imageConvert(.web1600))
    #expect(DropActionRequest.enabledAction(matching: "imageConvert:compressed", in: DropAction.defaults)?.kind == .imageConvert(.compressed))
    #expect(DropActionRequest.enabledAction(matching: "ZIP", in: [.init(.zip, enabled: false)]) == nil)
}

@Test func dropActionRequestsRejectNonlocalOrMalformedPaths() throws {
    for raw in [
        "notchisland://shelf/add",
        "notchisland://shelf/add?path=relative.png",
        "notchisland://shelf/add?path=/tmp/good&path=https://example.test/p.png",
        "notchisland://shelf/add?path=file%3A%2F%2Fexample.test%2Ftmp%2Fp.png",
        "notchisland://shelf/add?path=/tmp/bad%00name",
        "notchisland://shelf/add?path=//example.test/path",
        "notchisland://shelf/unknown?path=/tmp/path",
        "notchisland://action/run?id=zip&id=trash&path=/tmp/path",
        "notchisland://action/run?path=/tmp/path",
        "https://action/run?id=zip&path=/tmp/path",
    ] {
        let url = try #require(URL(string: raw))
        #expect(throws: DropActionRequest.ParseError.self) { try DropActionRequest.parse(url).get() }
    }
}
