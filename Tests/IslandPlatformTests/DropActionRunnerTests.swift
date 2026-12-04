import AppKit
import CoreText
import ImageIO
import IslandCore
import PDFKit
import Testing
import UniformTypeIdentifiers
import Vision
@testable import IslandPlatform

private func withDropFolder(_ body: (URL, DropActionRunner) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder, DropActionRunner(cacheDirectory: folder.appendingPathComponent("Cache", isDirectory: true)))
}

private func file(_ name: String, in folder: URL, contents: String) throws -> URL {
    let url = folder.appendingPathComponent(name)
    try Data(contents.utf8).write(to: url, options: .withoutOverwriting)
    return url
}

private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

@Test func dropRenameNumbersFilesAndFoldersWithoutOverwritingAndUndoesBatch() async throws {
    try await withDropFolder { root, runner in
        let source = try file("report.pdf", in: root, contents: "report")
        let folder = root.appendingPathComponent("project.v2", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        _ = try file("note.txt", in: folder, contents: "inside")
        let occupied = try file("01 report.pdf", in: root, contents: "occupied")

        let result = try await runner.run(.init(.rename(pattern: "{n:2} {name}", folder: nil)), on: [source, folder])
        #expect(result.outputs.map(\.lastPathComponent) == ["01 report 2.pdf", "02 project.v2"])
        #expect(try read(result.outputs[0]) == "report")
        #expect(try read(result.outputs[1].appendingPathComponent("note.txt")) == "inside")
        #expect(try read(occupied) == "occupied")
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        try await runner.undo(try #require(result.undo))
        #expect(try read(source) == "report")
        #expect(try read(folder.appendingPathComponent("note.txt")) == "inside")
        #expect(result.outputs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }
}

@Test(.enabled(if: (try? FileManager.default.temporaryDirectory
    .resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) != true))
func dropCaseOnlyRenameAndUndoUseExactSpellingOnCaseInsensitiveVolume() async throws {
    try await withDropFolder { root, runner in
        let source = try file("report.pdf", in: root, contents: "original")
        let desired = root.appendingPathComponent("REPORT.pdf")
        try #require(FileManager.default.fileExists(atPath: desired.path))
        let result = try await runner.run(.init(.rename(pattern: "REPORT", folder: nil)), on: [source])
        #expect(result.outputs.map(\.lastPathComponent) == ["REPORT.pdf"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["REPORT.pdf"])
        #expect(try read(desired) == "original")

        try await runner.undo(try #require(result.undo))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["report.pdf"])
        #expect(try read(source) == "original")
    }
}

@Test func dropRenameMovesToFolderAndUndoValidatesTheMovedFile() async throws {
    try await withDropFolder { root, runner in
        let target = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let source = try file("report.pdf", in: root, contents: "original")
        let result = try await runner.run(.init(.rename(pattern: "Filed {name}", folder: target.path)), on: [source])
        let output = try #require(result.outputs.first)
        let token = try #require(result.undo)
        #expect(output.path == target.appendingPathComponent("Filed report.pdf").path)
        let parked = target.appendingPathComponent("parked.pdf")
        try FileManager.default.moveItem(at: output, to: parked)
        _ = try file(output.lastPathComponent, in: target, contents: "replacement")
        await #expect(throws: DropActionError.self) { try await runner.undo(token) }
        #expect(try read(output) == "replacement")
        #expect(!FileManager.default.fileExists(atPath: source.path))

        try FileManager.default.removeItem(at: output)
        try FileManager.default.moveItem(at: parked, to: output)
        try await runner.undo(token)
        #expect(try read(source) == "original")
    }
}

@Test func dropRenameRollsBackEarlierItemsIfBatchCannotFinish() async throws {
    try await withDropFolder { root, runner in
        let first = try file("a.txt", in: root, contents: "first")
        let second = try file(String(repeating: "b", count: 245) + ".txt", in: root, contents: "second")
        let pattern = "A long new prefix {name}"
        await #expect(throws: (any Error).self) {
            try await runner.run(.init(.rename(pattern: pattern, folder: nil)), on: [first, second])
        }
        #expect(try read(first) == "first")
        #expect(try read(second) == "second")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("A long new prefix a.txt").path))
        let unchanged = try await runner.run(.init(.rename(pattern: "{name}", folder: nil)), on: [first])
        #expect(unchanged.outputs.isEmpty)
        #expect(unchanged.undo == nil)
    }
}

@Test func dropCompressConvertsOpaqueTIFFPreservesSizeAndReportsSavings() async throws {
    try await withDropFolder { root, runner in
        let source = root.appendingPathComponent("photo.tiff")
        try makeImage(at: source, width: 320, height: 180, type: .tiff, properties: [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "NotchIsland Test"],
        ])
        let original = try Data(contentsOf: source)
        let occupied = try file("photo (compressed).jpg", in: root, contents: "occupied")
        let result = try await runner.run(.init(.imageConvert(.compressed)), on: [source])
        let output = try #require(result.outputs.first)
        #expect(output.lastPathComponent == "photo (compressed) 2.jpg")
        #expect(result.message.hasPrefix("Saved "))
        #expect(result.message.contains(" → "))
        let image = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        #expect(CGImageSourceGetType(image) == UTType.jpeg.identifier as CFString)
        let metadata = try properties(of: output)
        #expect(metadata[kCGImagePropertyPixelWidth] as? Int == 320)
        #expect(metadata[kCGImagePropertyPixelHeight] as? Int == 180)
        #expect(artist(metadata) == nil)
        #expect(try Data(contentsOf: source) == original)
        #expect(try read(occupied) == "occupied")
    }
}

@Test func dropCompressPreservesEveryPageOfMultipageTIFF() async throws {
    try await withDropFolder { root, runner in
        let input = root.appendingPathComponent("pages.tiff")
        let tiff = try #require(CGImageDestinationCreateWithURL(input as CFURL, UTType.tiff.identifier as CFString, 2, nil))
        for (width, height) in [(160, 80), (120, 60)] {
            let frame = root.appendingPathComponent("\(width).png")
            try makeImage(at: frame, width: width, height: height, type: .png)
            let source = try #require(CGImageSourceCreateWithURL(frame as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            CGImageDestinationAddImage(tiff, image, [kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFArtist: "Test author", kCGImagePropertyTIFFCompression: 1,
            ]] as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(tiff))
        let original = try Data(contentsOf: input)

        let result = try await runner.run(.init(.imageConvert(.compressed)), on: [input])
        let output = try #require(result.outputs.first)
        #expect(output.lastPathComponent == "pages (compressed).tiff")
        let encoded = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        #expect(CGImageSourceGetType(encoded) == UTType.tiff.identifier as CFString)
        #expect(CGImageSourceGetCount(encoded) == 2)
        for (index, dimensions) in [(160, 80), (120, 60)].enumerated() {
            let page = try #require(CGImageSourceCreateImageAtIndex(encoded, index, nil))
            #expect(page.width == dimensions.0)
            #expect(page.height == dimensions.1)
            let pageMetadata = try #require(CGImageSourceCopyPropertiesAtIndex(encoded, index, nil) as? [CFString: Any])
            #expect(artist(pageMetadata) == nil)
        }
        #expect(result.message.hasPrefix("Saved "))
        #expect(try Data(contentsOf: input) == original)
    }
}

@Test func dropCompressPreservesAlphaAndKeepsLargerOutputs() async throws {
    try await withDropFolder { root, runner in
        let transparent = root.appendingPathComponent("transparent.png")
        let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: 4, height: 4))
        let png = try #require(CGImageDestinationCreateWithURL(transparent as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(png, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(png))
        let alpha = try await runner.run(.init(.imageConvert(.compressed)), on: [transparent])
        let alphaOutput = try #require(alpha.outputs.first)
        #expect(alphaOutput.lastPathComponent == "transparent (compressed).png")
        #expect(try properties(of: alphaOutput)[kCGImagePropertyHasAlpha] as? Bool == true)

        let tiny = root.appendingPathComponent("tiny.png")
        try makeImage(at: tiny, width: 1, height: 1, type: .png)
        let result = try await runner.run(.init(.imageConvert(.compressed)), on: [tiny])
        let output = try #require(result.outputs.first)
        #expect(output.lastPathComponent == "tiny (compressed).jpg")
        #expect(result.message == "Already small — saved 0%")
        #expect(try Data(contentsOf: output).count >= Data(contentsOf: tiny).count)
    }
}

@Test func dropCopyMoveAndUndoRespectExistingFiles() async throws {
    try await withDropFolder { root, runner in
        let target = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let source = try file("report.pdf", in: root, contents: "original")
        let existing = try file("report.pdf", in: target, contents: "existing")
        let dangling = target.appendingPathComponent("report 2.pdf")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: target.appendingPathComponent("missing"))

        let copy = try await runner.run(.init(.copyTo(folder: target.path)), on: [source])
        let copied = try #require(copy.outputs.first)
        #expect(copied.lastPathComponent == "report 3.pdf")
        #expect(try read(copied) == "original")
        #expect(try read(source) == "original")
        #expect(try read(existing) == "existing")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: dangling.path).hasSuffix("/missing"))
        #expect(copy.undo == nil)

        let second = try file("diagram.pdf", in: root, contents: "second original")
        let move = try await runner.run(.init(.moveTo(folder: target.path)), on: [source, second])
        let undo = try #require(move.undo)
        #expect(move.outputs.map(\.lastPathComponent) == ["report 4.pdf", "diagram.pdf"])
        #expect(try read(move.outputs[0]) == "original")
        #expect(try read(move.outputs[1]) == "second original")
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(!FileManager.default.fileExists(atPath: second.path))

        let replacement = try file("diagram.pdf", in: root, contents: "created after move")
        await #expect(throws: DropActionError.self) { try await runner.undo(undo) }
        #expect(try read(replacement) == "created after move")
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(try read(move.outputs[0]) == "original")
        #expect(try read(move.outputs[1]) == "second original")

        try FileManager.default.removeItem(at: replacement)
        try await runner.undo(undo)
        #expect(try read(source) == "original")
        #expect(try read(second) == "second original")
        #expect(try read(existing) == "existing")
        #expect(try read(copied) == "original")
        #expect(move.outputs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }
}

@Test func dropCopyTreatsDottedFoldersAsFolders() async throws {
    try await withDropFolder { root, runner in
        let source = root.appendingPathComponent("project.v2", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        _ = try file("readme.txt", in: source, contents: "source")

        let copy = try await runner.run(.init(.copyTo(folder: root.path)), on: [source])
        let output = try #require(copy.outputs.first)
        #expect(output.lastPathComponent == "project.v2 2")
        #expect(try read(output.appendingPathComponent("readme.txt")) == "source")
        #expect(try read(source.appendingPathComponent("readme.txt")) == "source")

        await #expect(throws: DropActionError.self) {
            try await runner.run(.init(.copyTo(folder: source.path)), on: [source])
        }
    }
}

@Test func dropZipPreservesSingleNameAndStagesMultipleItems() async throws {
    try await withDropFolder { root, runner in
        let first = try file("report.pdf", in: root, contents: "first")
        let occupied = try file("report.zip", in: root, contents: "old archive")
        let secondFolder = root.appendingPathComponent("Second", isDirectory: true)
        try FileManager.default.createDirectory(at: secondFolder, withIntermediateDirectories: false)
        let second = try file("report.pdf", in: secondFolder, contents: "second")

        let single = try await runner.run(.init(.zip), on: [first])
        let singleArchive = try #require(single.outputs.first)
        #expect(singleArchive.path == root.appendingPathComponent("report 2.zip").path)
        #expect(try read(occupied) == "old archive")
        let singleExtraction = root.appendingPathComponent("Unzip Single", isDirectory: true)
        try unzip(singleArchive, into: singleExtraction)
        #expect(try read(singleExtraction.appendingPathComponent(root.lastPathComponent).appendingPathComponent("report.pdf")) == "first")

        let multi = try await runner.run(.init(.zip), on: [first, second])
        let multiArchive = try #require(multi.outputs.first)
        #expect(multiArchive.path == root.appendingPathComponent("Archive.zip").path)
        let multiExtraction = root.appendingPathComponent("Unzip Multi", isDirectory: true)
        try unzip(multiArchive, into: multiExtraction)
        #expect(try read(multiExtraction.appendingPathComponent("Archive/report.pdf")) == "first")
        #expect(try read(multiExtraction.appendingPathComponent("Archive/report 2.pdf")) == "second")
        #expect(try read(first) == "first")
        #expect(try read(second) == "second")
    }
}

@Test func dropZipUsesShelfCacheWhenSiblingDirectoryIsReadOnly() async throws {
    try await withDropFolder { root, runner in
        let locked = root.appendingPathComponent("Read Only", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: locked, withIntermediateDirectories: false)
        let source = try file("item.txt", in: locked, contents: "original")
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }

        let result = try await runner.run(.init(.zip), on: [source])
        #expect(result.outputs.map(\.path) == [root.appendingPathComponent("Cache/item.zip").path])
        #expect(try read(source) == "original")
    }
}

@Test func dropActionChecksCancellationBeforeWriting() async throws {
    try await withDropFolder { root, runner in
        let source = try file("item.txt", in: root, contents: "original")
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await runner.run(.init(.zip), on: [source])
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["item.txt"])
    }
}

@Test func dropImageConvertAppliesOrientationAndMetadataPreset() async throws {
    try await withDropFolder { root, runner in
        let source = root.appendingPathComponent("photo.jpg")
        try makeImage(at: source, width: 1800, height: 900, type: .jpeg, properties: [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "NotchIsland Test"],
        ])
        let original = try Data(contentsOf: source)
        let occupied = try file("photo (1600 px).jpg", in: root, contents: "existing")
        let web = try await runner.run(.init(.imageConvert(.web1600)), on: [source])
        let webURL = try #require(web.outputs.first)
        #expect(webURL.lastPathComponent == "photo (1600 px) 2.jpg")
        let webProperties = try properties(of: webURL)
        #expect(webProperties[kCGImagePropertyPixelWidth] as? Int == 800)
        #expect(webProperties[kCGImagePropertyPixelHeight] as? Int == 1600)
        #expect((webProperties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        #expect(artist(webProperties) == nil)

        let half = try await runner.run(.init(.imageConvert(.half)), on: [source])
        let halfURL = try #require(half.outputs.first)
        let halfProperties = try properties(of: halfURL)
        #expect(halfURL.lastPathComponent == "photo (50%).jpg")
        #expect(halfProperties[kCGImagePropertyPixelWidth] as? Int == 450)
        #expect(halfProperties[kCGImagePropertyPixelHeight] as? Int == 900)
        #expect(artist(halfProperties) == "NotchIsland Test")
        #expect(try Data(contentsOf: source) == original)
        #expect(try read(occupied) == "existing")
    }
}

@Test func dropPDFCombinesDocumentsAndImagesInOrder() async throws {
    try await withDropFolder { root, runner in
        let first = root.appendingPathComponent("pages.pdf")
        let last = root.appendingPathComponent("last.pdf")
        try makePDF(at: first, widths: [100, 150])
        try makePDF(at: last, widths: [300])
        let image = root.appendingPathComponent("photo.png")
        try makeImage(at: image, width: 200, height: 100, type: .png)
        let originalPDF = try Data(contentsOf: first)
        let occupied = try file("Combined.pdf", in: root, contents: "existing")

        let result = try await runner.run(.init(.combinePDF), on: [first, image, last])
        let combined = try #require(result.outputs.first)
        #expect(combined.lastPathComponent == "Combined 2.pdf")
        let document = try #require(PDFDocument(url: combined))
        #expect(document.pageCount == 4)
        #expect((0..<document.pageCount).compactMap { document.page(at: $0)?.bounds(for: .mediaBox).width } == [100, 150, 200, 300])
        #expect(try Data(contentsOf: first) == originalPDF)
        #expect(try read(occupied) == "existing")
    }
}

@Test(.enabled("Vision text recognition is unavailable, including in the restricted sandbox") {
    // Probe Vision directly so a runner regression still fails the test.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = try textImage(in: root)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    do {
        try VNImageRequestHandler(url: url).perform([request])
        return true
    } catch {
        let error = error as NSError
        // In the restricted sandbox Vision can fail without supplying an Objective-C error.
        if error.domain == "Foundation._GenericObjCError" { return false }
        throw error
    }
})
func dropOCRReturnsTextAndWritesItToTheShelfOutput() async throws {
    try await withDropFolder { root, runner in
        let image = try textImage(in: root)
        let result = try await runner.run(.init(.extractText), on: [image])
        #expect(result.message.localizedCaseInsensitiveContains("Notch Island Test"))
        let output = try #require(result.outputs.first)
        #expect(output.lastPathComponent == "words.txt")
        #expect(try read(output) == result.message)
    }
}

private func textImage(in root: URL) throws -> URL {
    let image = root.appendingPathComponent("words.png")
    try makeImage(at: image, width: 800, height: 160, type: .png) { context in
        let string = NSAttributedString(string: "Notch Island Test", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 68, nil),
        ])
        context.textPosition = CGPoint(x: 28, y: 46)
        CTLineDraw(CTLineCreateWithAttributedString(string), context)
    }
    return image
}

@Test @MainActor func dropCameraNotesImportsTextIntoTheExistingStore() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let input = try file("Agenda.md", in: root, contents: "# Local notes")
    let notesURL = root.appendingPathComponent("notes.json")
    let notes = CameraNotesStore(file: notesURL)
    let runner = DropActionRunner(cameraNotes: notes)
    let result = try await runner.run(.init(.cameraNotes), on: [input])
    #expect(result.outputs.isEmpty)
    #expect(notes.activeNote?.title == "Agenda")
    #expect(notes.activeNote?.body == "# Local notes")
    #expect(CameraNotesStore(file: notesURL).notes == notes.notes)
    #expect(try read(input) == "# Local notes")
}

private func unzip(_ input: URL, into output: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    process.arguments = ["-x", "-k", input.path, output.path]
    try process.run()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
}

private func makeImage(at url: URL, width: Int, height: Int, type: UTType,
                       properties: [CFString: Any] = [:], draw: (CGContext) -> Void = { _ in }) throws {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(.white)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(.black)
    draw(context)
    let image = try #require(context.makeImage())
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
}

private func properties(of url: URL) throws -> [CFString: Any] {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
}

private func artist(_ properties: [CFString: Any]) -> String? {
    (properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFArtist] as? String
}

private func makePDF(at url: URL, widths: [CGFloat]) throws {
    let writer = try #require(CGContext(url as CFURL, mediaBox: nil, nil))
    for width in widths {
        let rect = CGRect(x: 0, y: 0, width: width, height: 80)
        writer.beginPDFPage([kCGPDFContextMediaBox: NSData(bytes: [rect], length: MemoryLayout<CGRect>.size)] as CFDictionary)
        writer.fill(rect.insetBy(dx: 10, dy: 10))
        writer.endPDFPage()
    }
    writer.closePDF()
}

private enum MoveTestFailure: Error { case interrupted }

@Test func crossVolumeMoveKeepsRecoveryWhenBothPathsAreClaimed() async throws {
    try await withDropFolder { root, _ in
        let target = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let source = try file("original.txt", in: root, contents: "original data")
        let occupiedDestination = target.appendingPathComponent("original.txt")
        let runner = DropActionRunner(forceCrossVolume: true) { event in
            switch event {
            case let .willPublish(_, candidate) where candidate.path == occupiedDestination.path:
                // The source must still be at its original path when the final name is claimed.
                #expect(try read(source) == "original data")
                _ = try file(candidate.lastPathComponent, in: target, contents: "destination occupant")
            case .didPublish:
                // A sync client replaces the original immediately after publication.
                try Data("source occupant".utf8).write(to: source, options: .atomic)
            default: break
            }
        }
        let result = try await runner.run(.init(.moveTo(folder: target.path)), on: [source])
        let token = try #require(result.undo)
        let recoverable = try #require(result.outputs.first)
        #expect(token.currentURLs == [recoverable])
        #expect(recoverable.lastPathComponent == "original 2.txt")
        #expect(try read(recoverable) == "original data")
        #expect(try read(source) == "source occupant")
        #expect(try read(occupiedDestination) == "destination occupant")
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).count == 2)
        await #expect(throws: DropActionError.self) { try await runner.undo(token) }
        try FileManager.default.removeItem(at: source)
        try await runner.undo(token)
        #expect(try read(source) == "original data")
        #expect(try read(occupiedDestination) == "destination occupant")
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path) == ["original.txt"])
    }
}

@Test func dropUndoRechecksIdentityAfterAnEarlierCrossVolumeRestore() async throws {
    try await withDropFolder { root, _ in
        let target = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let first = try file("first.txt", in: root, contents: "first original")
        let second = try file("second.txt", in: root, contents: "second original")
        let firstOutput = target.appendingPathComponent(first.lastPathComponent)
        let displaced = target.appendingPathComponent("displaced.txt")
        let runner = DropActionRunner(forceCrossVolume: true) { event in
            if case let .willPublish(from, to) = event, from.path != second.path, to.path == second.path {
                try FileManager.default.moveItem(at: firstOutput, to: displaced)
                _ = try file(firstOutput.lastPathComponent, in: target, contents: "replacement")
            }
        }
        let move = try await runner.run(.init(.moveTo(folder: target.path)), on: [first, second])
        let undo = try #require(move.undo)
        await #expect(throws: DropActionError.self) { try await runner.undo(undo) }
        #expect(try read(second) == "second original")
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(try read(firstOutput) == "replacement")

        try FileManager.default.removeItem(at: firstOutput)
        try FileManager.default.moveItem(at: displaced, to: firstOutput)
        try await runner.undo(undo)
        #expect(try read(first) == "first original")
        #expect(try read(second) == "second original")
    }
}

@Test func dropRollbackDoesNotRestoreAReplacement() async throws {
    try await withDropFolder { root, _ in
        let target = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let first = try file("first.txt", in: root, contents: "first original")
        let second = try file("second.txt", in: root, contents: "second original")
        let firstOutput = target.appendingPathComponent(first.lastPathComponent)
        let displaced = target.appendingPathComponent("displaced.txt")
        let runner = DropActionRunner(forceCrossVolume: false) { event in
            if case let .didRelocate(source, _) = event, source.path == second.path {
                try FileManager.default.moveItem(at: firstOutput, to: displaced)
                _ = try file(firstOutput.lastPathComponent, in: target, contents: "replacement")
                throw MoveTestFailure.interrupted
            }
        }
        let result = try await runner.run(.init(.moveTo(folder: target.path)), on: [first, second])
        let undo = try #require(result.undo)
        #expect(result.outputs.isEmpty)
        #expect(try read(second) == "second original")
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(try read(firstOutput) == "replacement")
        await #expect(throws: DropActionError.self) { try await runner.undo(undo) }

        try FileManager.default.removeItem(at: firstOutput)
        try FileManager.default.moveItem(at: displaced, to: firstOutput)
        try await runner.undo(undo)
        #expect(try read(first) == "first original")
    }
}

@Test(arguments: [false, true]) func dropCancelsSingleCrossVolumeMove(duringCopy: Bool) async throws {
    try await withDropFolder { root, _ in
        let target = root.appendingPathComponent("Out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let source = try file("original.txt", in: root, contents: "original data")
        let runner = DropActionRunner(forceCrossVolume: true) { event in
            switch event {
            case .copyProgress where duringCopy:
                withUnsafeCurrentTask { $0?.cancel() }
            case .didRelocate where !duringCopy:
                #expect(!FileManager.default.fileExists(atPath: source.path))
                withUnsafeCurrentTask { $0?.cancel() }
            default: break
            }
        }
        let move = Task { try await runner.run(.init(.moveTo(folder: target.path)), on: [source]) }
        await #expect(throws: CancellationError.self) { try await move.value }
        #expect(try read(source) == "original data")
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
    }
}

@Test func dropDocumentReadersRejectNamedPipes() async throws {
    try await withDropFolder { root, runner in
        let pipe = root.appendingPathComponent("blocked.png")
        let notes = root.appendingPathComponent("blocked.txt")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        try #require(mkfifo(notes.path, 0o600) == 0)
        for kind in [DropAction.Kind.extractText, .combinePDF, .imageConvert(.half), .cameraNotes] {
            let input = kind == .cameraNotes ? notes : pipe
            do {
                _ = try await runner.run(.init(kind), on: [input])
                Issue.record("Expected a regular-file error")
            } catch {
                #expect(error.localizedDescription.contains("Expected a regular file"))
            }
        }
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: root.path)) == ["blocked.png", "blocked.txt"])
    }
}

@Test func dropResizeInOriginalFormatRejectsAnimatedGIF() async throws {
    try await withDropFolder { root, runner in
        let png = root.appendingPathComponent("frame.png")
        try makeImage(at: png, width: 16, height: 8, type: .png)
        let frameSource = try #require(CGImageSourceCreateWithURL(png as CFURL, nil))
        let frame = try #require(CGImageSourceCreateImageAtIndex(frameSource, 0, nil))
        let gif = root.appendingPathComponent("animated.gif")
        let destination = try #require(CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, 2, nil))
        for delay in [0.1, 0.3] {
            CGImageDestinationAddImage(destination, frame, [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
            ]] as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(destination))
        let original = try Data(contentsOf: gif)
        do {
            _ = try await runner.run(.init(.imageConvert(.half)), on: [gif])
            Issue.record("Expected the preset to reject a multi-frame image")
        } catch {
            #expect(error.localizedDescription.contains("multi-frame"))
        }
        #expect(try Data(contentsOf: gif) == original)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: root.path)) == ["frame.png", "animated.gif"])

        let compressed = try await runner.run(.init(.imageConvert(.compressed)), on: [gif])
        let output = try #require(compressed.outputs.first)
        let encoded = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        #expect(CGImageSourceGetCount(encoded) == 2)
        for (index, delay) in [0.1, 0.3].enumerated() {
            let page = try #require(CGImageSourceCopyPropertiesAtIndex(encoded, index, nil) as? [CFString: Any])
            let timing = try #require(page[kCGImagePropertyGIFDictionary] as? [CFString: Any])
            #expect(timing[kCGImagePropertyGIFUnclampedDelayTime] as? Double == delay)
        }
    }
}

@Test func crossVolumeMoveAndUndoPreserveDirectoriesAndSymlinks() async throws {
    try await withDropFolder { root, _ in
        let files = FileManager.default
        let target = root.appendingPathComponent("Out", isDirectory: true)
        let source = root.appendingPathComponent("project.v2", isDirectory: true)
        try files.createDirectory(at: target, withIntermediateDirectories: false)
        try files.createDirectory(at: source, withIntermediateDirectories: false)
        _ = try file("data.txt", in: source, contents: "original")
        try files.createSymbolicLink(atPath: source.appendingPathComponent("link").path, withDestinationPath: "data.txt")

        let runner = DropActionRunner(forceCrossVolume: true) { _ in }
        let result = try await runner.run(.init(.moveTo(folder: target.path)), on: [source])
        let output = try #require(result.outputs.first)
        #expect(try read(output.appendingPathComponent("data.txt")) == "original")
        #expect(try files.destinationOfSymbolicLink(atPath: output.appendingPathComponent("link").path) == "data.txt")
        #expect(!files.fileExists(atPath: source.path))
        try await runner.undo(try #require(result.undo))
        #expect(try read(source.appendingPathComponent("data.txt")) == "original")
        #expect(try files.destinationOfSymbolicLink(atPath: source.appendingPathComponent("link").path) == "data.txt")
        #expect(try files.contentsOfDirectory(atPath: target.path).isEmpty)
    }
}
