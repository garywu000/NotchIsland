import AppKit
import Darwin
import IslandCore
import Synchronization

public struct DropActionResult: Sendable {
    public let outputs: [URL]
    public let message: String
    public let undo: UndoToken?
}

public final class UndoToken: Sendable {
    fileprivate struct Entry: Sendable {
        let original: URL
        var current: URL
        let identity: DropFileIdentity
        var sourceRemovalPending: DropFileIdentity? = nil
        var restoredIdentity: DropFileIdentity? = nil
        var recoveryFolder: URL? = nil

        mutating func trackStagedFile(_ file: URL) {
            current = file
            recoveryFolder = file.deletingLastPathComponent()
        }
    }

    fileprivate let entries: Mutex<[Entry]>

    fileprivate init(entries: [Entry]) { self.entries = Mutex(entries) }

    public var originalURLs: [URL] { entries.withLock { $0.map(\.original) } }
    public var currentURLs: [URL] { entries.withLock { $0.map(\.current) } }
}

struct DropFileIdentity: Equatable, Sendable {
    let volume: dev_t
    let inode: ino_t
    let birthSeconds: Int
    let birthNanoseconds: Int
    let isRegularFile: Bool

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        self.init(info)
    }

    init(_ info: stat) {
        isRegularFile = info.st_mode & S_IFMT == S_IFREG
        volume = info.st_dev
        inode = info.st_ino
        birthSeconds = info.st_birthtimespec.tv_sec
        birthNanoseconds = info.st_birthtimespec.tv_nsec
    }
}

struct DropActionError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// AppKit presentation stays on the main actor. File and document work runs on this actor.
public actor DropActionRunner {
    private let cacheDirectory: URL
    private let shelfOwnedDirectory: URL?
    private let cameraNotes: CameraNotesStore?
    private let files = FileManager.default

    enum MoveEvent {
        case copyProgress
        case willPublish(URL, URL)
        case didPublish(URL, URL)
        case didRelocate(URL, URL)
    }

    private let forceCrossVolume: Bool
    private let moveEvent: (@Sendable (MoveEvent) throws -> Void)?

    public init(cacheDirectory: URL? = nil, cameraNotes: CameraNotesStore? = nil, shelfOwnedDirectory: URL? = nil) {
        let shelfCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.notchisland.app/Shelf", isDirectory: true)
        self.cacheDirectory = cacheDirectory ?? shelfCache.appendingPathComponent("Drop Actions", isDirectory: true)
        self.shelfOwnedDirectory = shelfOwnedDirectory ?? (cacheDirectory == nil ? shelfCache : nil)
        self.cameraNotes = cameraNotes
        forceCrossVolume = false
        moveEvent = nil
    }

    init(forceCrossVolume: Bool, moveEvent: @escaping @Sendable (MoveEvent) throws -> Void) {
        cacheDirectory = FileManager.default.temporaryDirectory
        shelfOwnedDirectory = nil
        cameraNotes = nil
        self.forceCrossVolume = forceCrossVolume
        self.moveEvent = moveEvent
    }

    public func run(_ action: DropAction, on urls: [URL]) async throws -> DropActionResult {
        try await run(action, on: urls, shareFrom: nil)
    }

    public func run(_ action: DropAction, on urls: [URL], shareFrom view: NSView?,
                    renameDate: Date? = nil, watched candidate: FolderWatcher.Candidate? = nil) async throws -> DropActionResult {
        try Task.checkCancellation()
        guard action.enabled else { throw DropActionError("This action is disabled.") }
        let expected = candidate?.sample
        if let candidate {
            guard urls == [candidate.url] else { throw DropActionError("Folder watches process one file at a time.") }
            if let issue = action.folderWatchIssue { throw DropActionError(issue) }
        }
        guard let first = urls.first, urls.allSatisfy(\.isFileURL) else {
            throw DropActionError("No files to process.")
        }
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { for url in scoped { url.stopAccessingSecurityScopedResource() } }
        for url in urls where !Self.exists(url) {
            throw DropActionError("Couldn't find \(url.lastPathComponent).")
        }
        let items = urls.count == 1 ? "1 file" : "\(urls.count) files"
        var outputs: [URL] = []
        var message: String
        do {
            switch action.kind {
            case .shelf:
                try candidate?.validate()
                outputs = urls
                message = "Added to Shelf"
            case .airDrop:
                try await DropActionPresentation.airDrop(urls)
                message = "Opened AirDrop"
            case .share:
                try await DropActionPresentation.share(urls, from: view)
                message = "Opened Share"
            case let .copyTo(folder):
                let directory = try destinationFolder(folder)
                guard !urls.contains(where: { Self.isInside(directory, directory: $0) }) else {
                    throw DropActionError("Can't copy a folder into itself.")
                }
                for url in urls {
                    outputs.append(try writeOutput(expected == nil ? Self.filename(url) : url.lastPathComponent, in: directory) {
                        if let expected {
                            try copyForRelocation(url, identity: expected.identity, to: $0, cancellable: true, expected: expected)
                        } else {
                            try files.copyItem(at: url, to: $0)
                        }
                    })
                }
                message = "Copied \(items) to \(directory.lastPathComponent)"
            case let .moveTo(folder):
                let directory = try destinationFolder(folder)
                return try relocate(urls, to: directory, expected: expected, message: "Moved \(items) to \(directory.lastPathComponent)")
            case let .rename(pattern, folder):
                let directory = try folder.map(destinationFolder)
                let message = directory.map { "Renamed \(items) and moved to \($0.lastPathComponent)" } ?? "Renamed \(items)"
                return try relocate(urls, to: directory, renamePattern: pattern, date: renameDate ?? .now,
                                    expected: expected, message: message)
            case .trash:
                return try relocate(urls, to: nil, expected: expected, message: "Trashed \(items)")
            case .zip:
                let name = FileNaming.zipName(for: expected == nil ? urls.map(Self.filename) : [first.lastPathComponent])
                let temporaryDirectory = files.temporaryDirectory
                guard !urls.contains(where: { Self.isInside(temporaryDirectory, directory: $0) }) else {
                    throw DropActionError("Can't stage a zip inside the folder being archived.")
                }
                let folder = try makeStaging(in: temporaryDirectory)
                defer { try? files.removeItem(at: folder) }
                let source: URL
                if let expected {
                    let inputs = folder.appendingPathComponent("Inputs", isDirectory: true)
                    try files.createDirectory(at: inputs, withIntermediateDirectories: false)
                    source = inputs.appendingPathComponent(first.lastPathComponent)
                    try copyForRelocation(first, identity: expected.identity, to: source, cancellable: true, expected: expected)
                } else {
                    source = urls.count == 1 ? first : try stageArchive(urls, in: folder)
                }
                let archive = folder.appendingPathComponent(name)
                try await Self.command("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", source.path, archive.path])
                outputs = [try writeOutput(name, beside: first) { try files.moveItem(at: archive, to: $0) }]
                message = "Zipped \(items)"
            case let .imageConvert(preset):
                let compressing = preset.id == ImagePreset.compressed.id
                var originalBytes: Int64 = 0
                var outputBytes: Int64 = 0
                for url in urls {
                    let inputBytes = compressing ? try (expected?.size ?? Self.fileSize(url)) : 0
                    let output = try DropActionDocuments.convert(url, preset: preset, expected: expected) { name, encode in
                        try writeOutput(name, beside: url, write: encode)
                    }
                    outputs.append(output)
                    if compressing {
                        originalBytes += inputBytes
                        outputBytes += try Self.fileSize(output)
                    }
                }
                if compressing {
                    if outputBytes >= originalBytes {
                        message = "Already small — saved 0%"
                    } else {
                        let percent = Int((100 * (1 - Double(outputBytes) / Double(originalBytes))).rounded())
                        let before = ByteCountFormatter.string(fromByteCount: originalBytes, countStyle: .file)
                        let after = ByteCountFormatter.string(fromByteCount: outputBytes, countStyle: .file)
                        message = "Saved \(percent)% (\(before) → \(after))"
                    }
                } else {
                    message = urls.count == 1 ? "Converted 1 image" : "Converted \(urls.count) images"
                }
            case .extractText:
                let text = try await DropActionDocuments.recognize(urls, expected: expected)
                let name = first.deletingPathExtension().lastPathComponent + ".txt"
                outputs = [try writeOutput(name, beside: first) {
                    try Data(text.utf8).write(to: $0, options: .withoutOverwriting)
                }]
                message = text
            case .combinePDF:
                outputs = [try writeOutput(FileNaming.combinedPDF, beside: first) {
                    try DropActionDocuments.combinePDF(urls, at: $0, expected: expected)
                }]
                message = "Combined \(items) into a PDF"
            case let .runShortcut(name):
                let inputs = urls.flatMap { ["--input-path", $0.path] }
                let arguments = name.hasPrefix("-") ? ["run"] + inputs + ["--", name] : ["run", name] + inputs
                try await Self.command("/usr/bin/shortcuts", arguments)
                message = "Ran \(name)"
            case let .openWith(bundleID, appName):
                try await DropActionPresentation.open(urls, with: bundleID)
                message = "Opened with \(appName)"
            case .cameraNotes:
                let notes = try urls.map { try CameraNotesStore.readImport(at: $0) }
                try Task.checkCancellation()
                try await DropActionPresentation.saveNotes(notes, in: cameraNotes)
                message = "Saved to Camera Notes"
            case .copyPath:
                try await DropActionPresentation.copyPaths(urls)
                message = urls.count == 1 ? "Copied path" : "Copied \(urls.count) paths"
            case .reveal:
                await DropActionPresentation.reveal(urls)
                message = "Revealed in Finder"
            }
        } catch {
            // Report any finished files even if a later item failed or the user cancelled.
            guard !outputs.isEmpty else { throw error }
            message = error is CancellationError ? "Cancelled after \(outputs.count) files" : error.localizedDescription
        }
        return .init(outputs: outputs, message: message, undo: nil)
    }

    public func undo(_ token: UndoToken) async throws {
        try Task.checkCancellation()
        try token.entries.withLock { entries in
            // Preserve batch preflight, then check each identity again inside the restore.
            for entry in entries { try checkRestore(entry) }
            for index in entries.indices.reversed() {
                try Task.checkCancellation()
                try restore(&entries[index], cancellable: true)
            }
        }
    }

    private func checkRestore(_ entry: UndoToken.Entry) throws {
        let originalIdentity = DropFileIdentity(entry.original)
        if let restored = entry.restoredIdentity, originalIdentity == restored { return }
        if let pendingSource = entry.sourceRemovalPending, originalIdentity == pendingSource { return }
        try requireIdentity(entry.identity, at: entry.current)
        guard originalIdentity == nil || isCaseAlias(entry.original, of: entry.current, identity: entry.identity) else {
            throw DropActionError("Can't undo: \(entry.original.path) is occupied.")
        }
    }

    private func restore(_ entry: inout UndoToken.Entry, cancellable: Bool) throws {
        try checkRestore(entry)
        defer {
            if entry.restoredIdentity != nil, let folder = entry.recoveryFolder, rmdir(folder.path) == 0 {
                entry.recoveryFolder = nil
            }
        }
        if let restored = entry.restoredIdentity, DropFileIdentity(entry.original) == restored {
            // A previous attempt may have published the restored copy before cleanup failed.
            if DropFileIdentity(entry.current) == entry.identity {
                try removeCurrent(&entry, keeping: restored)
            }
            return
        }
        if let pendingSource = entry.sourceRemovalPending, DropFileIdentity(entry.original) == pendingSource {
            if DropFileIdentity(entry.current) == entry.identity {
                try removeCurrent(&entry, keeping: pendingSource)
            }
            entry.restoredIdentity = pendingSource
            return
        }

        let original = entry.original
        let current = entry.current
        let identity = entry.identity
        if !forceCrossVolume || isCaseAlias(original, of: current, identity: identity) {
            do {
                try withClaimedFile(current, identity: identity, stagingIn: original.deletingLastPathComponent(),
                                    onStranded: { file in
                    entry.trackStagedFile(file)
                }) { staged in
                    try renameExclusively(staged, to: original)
                }
                entry.restoredIdentity = identity
                return
            } catch let error as POSIXError where error.code == .EXDEV {
                // The claim left the current path in place.
            }
        }
        let copy = try copyAndPublish(current, identity: identity,
                                      in: original.deletingLastPathComponent(), cancellable: cancellable) {
            try moveEvent?(.willPublish(current, original))
            if cancellable { try Task.checkCancellation() }
            try requireIdentity(identity, at: current)
            try renameExclusively($0, to: original)
            return original
        }
        entry.restoredIdentity = copy.identity
        try removeCurrent(&entry, keeping: copy.identity)
    }

    private func removeCurrent(_ entry: inout UndoToken.Entry, keeping restored: DropFileIdentity) throws {
        let original = entry.original
        try removeGuarded(entry.current, identity: entry.identity, onStranded: { entry.trackStagedFile($0) }) {
            try requireIdentity(restored, at: original)
        }
    }

    private func relocate(_ urls: [URL], to directory: URL?, renamePattern: String? = nil, date: Date = .now,
                          expected: FolderWatcher.Sample? = nil, message: String) throws -> DropActionResult {
        let sources = urls.map(\.standardizedFileURL)
        guard Set(sources).count == sources.count,
              !sources.contains(where: { source in
                  sources.contains { $0 != source && Self.isInside($0, directory: source) }
              }) else {
            throw DropActionError("Select each file once and select either a folder or its contents.")
        }
        if let directory, sources.contains(where: { Self.isInside(directory, directory: $0) }) {
            throw DropActionError("Can't move a folder into itself.")
        }

        var entries: [UndoToken.Entry] = []
        var resultMessage = message
        do {
            for (index, source) in sources.enumerated() {
                try Task.checkCancellation()
                let parent = source.deletingLastPathComponent().resolvingSymlinksInPath()
                if let target = directory ?? (renamePattern == nil ? nil : parent) {
                    let filename = expected == nil ? Self.filename(source) : source.lastPathComponent
                    var name = filename
                    if let renamePattern {
                        let isFolder = filename.hasSuffix("/")
                        name = RenamePattern.apply(renamePattern, name: source.lastPathComponent, isFolder: isFolder,
                                                   date: date, index: index + 1,
                                                   parent: source.deletingLastPathComponent().lastPathComponent)
                        guard !name.utf8.contains(0) else { throw DropActionError("The new name contains an invalid character.") }
                        if isFolder { name += "/" }
                    }
                    if parent.path == target.path, name == filename {
                        try expected?.check(FolderWatcher.Sample(source), at: source)
                        continue
                    }
                    let identity = try expected?.identity ?? requireIdentity(at: source)
                    let desired = target.appendingPathComponent(name)
                    let stage = expected != nil || isCaseAlias(desired, of: source, identity: identity)

                    if stage {
                        let needsPublishEvent = try withClaimedFile(source, identity: identity, stagingIn: parent, onStranded: { staged in
                            entries.append(.init(original: source, current: staged, identity: identity,
                                                 recoveryFolder: staged.deletingLastPathComponent()))
                        }) { staged in
                            try expected?.check(FolderWatcher.Sample(staged), at: source)
                            try Task.checkCancellation()
                            return try commitMove(staged, original: source, identity: identity, name: name, target: target,
                                                  privatelyStaged: true, expected: expected, entries: &entries)
                        }
                        if needsPublishEvent, let moved = entries.last { try moveEvent?(.didPublish(source, moved.current)) }
                    } else {
                        _ = try commitMove(source, original: source, identity: identity, name: name, target: target,
                                           privatelyStaged: false, expected: nil, entries: &entries)
                    }
                    if let moved = entries.last { try moveEvent?(.didRelocate(source, moved.current)) }
                } else {
                    if let expected {
                        let entry = try withClaimedFile(source, identity: expected.identity, stagingIn: parent, onStranded: { staged in
                            entries.append(.init(original: source, current: staged, identity: expected.identity,
                                                 recoveryFolder: staged.deletingLastPathComponent()))
                        }) { staged in
                            try expected.check(FolderWatcher.Sample(staged), at: source)
                            try Task.checkCancellation()
                            return try trash(staged, original: source)
                        }
                        entries.append(entry)
                    } else {
                        entries.append(try trash(source, original: source))
                    }
                }
                try Task.checkCancellation()
            }
        } catch {
            // Rollback runs even for a cancelled task. Keep the current location of anything it couldn't restore.
            var pending: [UndoToken.Entry] = []
            var rollbackErrors: [String] = []
            for var entry in entries.reversed() {
                do { try restore(&entry, cancellable: false) }
                catch {
                    pending.append(entry)
                    rollbackErrors.append(error.localizedDescription)
                }
            }
            guard !pending.isEmpty else { throw error }
            entries = Array(pending.reversed())
            let reason = error is CancellationError ? "Action cancelled." : error.localizedDescription
            resultMessage = "\(reason) Some files couldn't be restored. \(rollbackErrors.joined(separator: " "))"
        }

        let token = entries.isEmpty ? nil : UndoToken(entries: entries)
        let outputs = directory == nil && renamePattern == nil
            ? [] : entries.filter { DropFileIdentity($0.current) == $0.identity }.map(\.current)
        let unchanged = renamePattern == nil ? "Already in \(directory?.lastPathComponent ?? "place")" : "Names unchanged"
        return .init(outputs: outputs, message: entries.isEmpty ? unchanged : resultMessage, undo: token)
    }

    private func trash(_ input: URL, original: URL) throws -> UndoToken.Entry {
        var trashed: NSURL?
        try files.trashItem(at: input, resultingItemURL: &trashed)
        guard let trashed else {
            throw DropActionError("Couldn't locate \(original.lastPathComponent) in the Trash.")
        }
        let destination = trashed as URL
        return .init(original: original, current: destination, identity: try requireIdentity(at: destination))
    }

    /// Returns whether the caller must send didPublish after the private claim finishes.
    private func commitMove(_ input: URL, original: URL, identity: DropFileIdentity, name: String, target: URL,
                            privatelyStaged: Bool, expected: FolderWatcher.Sample?,
                            entries: inout [UndoToken.Entry]) throws -> Bool {
        let moved = try moveUniquely(input, identity: identity, as: name, in: target, expected: expected,
                                     caseOnly: privatelyStaged && expected == nil)
        entries.append(.init(original: original, current: moved.current, identity: moved.identity,
                             sourceRemovalPending: moved.sourceRemovalPending))
        if privatelyStaged, moved.sourceRemovalPending == nil { return true }

        try moveEvent?(.didPublish(original, moved.current))
        try Task.checkCancellation()
        if moved.sourceRemovalPending != nil {
            let index = entries.count - 1
            if privatelyStaged {
                try expected?.check(FolderWatcher.Sample(input), at: original)
                try requireIdentity(moved.identity, at: moved.current)
                guard unlink(input.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            } else {
                try removeGuarded(original, identity: identity, onStranded: { staged in
                    entries[index] = .init(original: original, current: staged, identity: identity,
                                           recoveryFolder: staged.deletingLastPathComponent())
                }) {
                    try requireIdentity(moved.identity, at: moved.current)
                }
            }
            entries[index].sourceRemovalPending = nil
        }
        return false
    }

    private func destinationFolder(_ path: String) throws -> URL {
        let directory = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true).resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw DropActionError("Couldn't find the folder \(directory.lastPathComponent).")
        }
        return directory
    }

    private static func isInside(_ url: URL, directory: URL) -> Bool {
        let base = directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return url.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with: base)
    }

    private static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    private func isCaseAlias(_ destination: URL, of source: URL, identity: DropFileIdentity) -> Bool {
        let requested = destination.lastPathComponent
        let original = source.lastPathComponent
        let parent = source.deletingLastPathComponent().resolvingSymlinksInPath()
        guard original != requested, original.caseInsensitiveCompare(requested) == .orderedSame,
              destination.deletingLastPathComponent().resolvingSymlinksInPath().path == parent.path,
              DropFileIdentity(destination) == identity,
              let entries = try? files.contentsOfDirectory(atPath: parent.path) else { return false }
        // A separate hard link on a case-sensitive volume can have the same inode.
        return !entries.contains { $0.utf8.elementsEqual(requested.utf8) }
    }

    private static func filename(_ url: URL) -> String {
        let directory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        return url.lastPathComponent + (directory ? "/" : "")
    }

    private static func fileSize(_ url: URL) throws -> Int64 {
        let file = try DropActionDocuments.openRegularFile(url)
        defer { try? file.close() }
        return Int64(try file.seekToEnd())
    }

    private func makeStaging(in directory: URL) throws -> URL {
        let folder = directory.appendingPathComponent(".notchisland-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder
    }

    private func outputStaging(beside source: URL) throws -> URL {
        let directory = source.deletingLastPathComponent()
        // Shelf-owned inputs can be deleted by removing their tiles. Never put outputs inside those item folders.
        if shelfOwnedDirectory.map({ !Self.isInside(directory, directory: $0) }) ?? true,
           let staging = try? makeStaging(in: directory) { return staging }
        try files.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        return try makeStaging(in: cacheDirectory)
    }

    private func writeOutput(_ name: String, in directory: URL? = nil, beside source: URL? = nil,
                             write: (URL) throws -> Void) throws -> URL {
        try Task.checkCancellation()
        let staging: URL
        if let directory { staging = try makeStaging(in: directory) }
        else if let source { staging = try outputStaging(beside: source) }
        else { preconditionFailure("An output needs a destination") }
        defer { try? files.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent(name)
        try write(temporary)
        try Task.checkCancellation()
        return try publish(temporary, as: name, in: staging.deletingLastPathComponent())
    }

    private func publish(_ temporary: URL, as name: String, in directory: URL) throws -> URL {
        try uniqueDestination(name, in: directory) { try renameExclusively(temporary, to: $0) }
    }

    private func moveUniquely(_ source: URL, identity: DropFileIdentity, as name: String, in directory: URL,
                              expected: FolderWatcher.Sample?, caseOnly: Bool) throws -> UndoToken.Entry {
        if !forceCrossVolume || caseOnly {
            do {
                let destination = try uniqueDestination(name, in: directory) {
                    if let expected { try expected.check(FolderWatcher.Sample(source), at: source) }
                    else { try requireIdentity(identity, at: source) }
                    try renameExclusively(source, to: $0)
                }
                return .init(original: source, current: destination, identity: identity)
            } catch let error as POSIXError where error.code == .EXDEV && !caseOnly {
                // Leave the source in place until the cross-volume copy has been published.
            }
        }
        let copy = try copyAndPublish(source, identity: identity, in: directory, cancellable: true, expected: expected) { staged in
            try uniqueDestination(name, in: directory) {
                try moveEvent?(.willPublish(source, $0))
                try Task.checkCancellation()
                if let expected { try expected.check(FolderWatcher.Sample(source), at: source) }
                else { try requireIdentity(identity, at: source) }
                try renameExclusively(staged, to: $0)
            }
        }
        return .init(original: source, current: copy.url, identity: copy.identity, sourceRemovalPending: identity)
    }

    private func uniqueDestination(_ name: String, in directory: URL, commit: (URL) throws -> Void) throws -> URL {
        while true {
            let destination = FileNaming.unique(name, in: directory, exists: Self.exists)
            do {
                try commit(destination)
                return destination
            } catch let error as POSIXError where error.code == .EEXIST {
                // Another writer can claim the name between the lookup and the exclusive rename.
                continue
            }
        }
    }

    private func renameExclusively(_ source: URL, to destination: URL) throws {
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private func requireIdentity(at url: URL) throws -> DropFileIdentity {
        guard let identity = DropFileIdentity(url) else {
            throw DropActionError("Couldn't find the original \(url.path).")
        }
        return identity
    }

    private func requireIdentity(_ expected: DropFileIdentity, at url: URL) throws {
        guard try requireIdentity(at: url) == expected else {
            throw DropActionError("The file at \(url.path) has been replaced.")
        }
    }

    /// Claim a path into our private directory before restoring or deleting it. Checking the
    /// claimed file closes the gap between the identity check and the pathname-based rename.
    private func withClaimedFile<Value>(_ source: URL, identity: DropFileIdentity, stagingIn directory: URL,
                                        onStranded: (URL) -> Void = { _ in }, use: (URL) throws -> Value) throws -> Value {
        try requireIdentity(identity, at: source)
        let folder = try makeStaging(in: directory)
        defer { _ = rmdir(folder.path) }
        let staged = folder.appendingPathComponent(source.lastPathComponent)
        try renameExclusively(source, to: staged)
        let claimedIdentity = DropFileIdentity(staged)
        do {
            try requireIdentity(identity, at: staged)
            return try use(staged)
        } catch {
            do { try renameExclusively(staged, to: source) }
            catch {
                if claimedIdentity == identity { onStranded(staged) }
                throw DropActionError("Couldn't put the file back at \(source.path). It is at \(staged.path).")
            }
            throw error
        }
    }

    private func removeGuarded(_ source: URL, identity: DropFileIdentity, onStranded: (URL) -> Void,
                               confirmCopy: () throws -> Void) throws {
        // Keep any partially removed directory private, so rollback can restore the complete copy.
        let claimed = try withClaimedFile(source, identity: identity, stagingIn: source.deletingLastPathComponent(),
                                          onStranded: onStranded) { staged in
            try confirmCopy()
            return staged
        }
        do {
            try files.removeItem(at: claimed)
            _ = rmdir(claimed.deletingLastPathComponent().path)
        } catch {
            throw DropActionError("Couldn't finish removing \(source.path). Remaining files are at \(claimed.path).")
        }
    }

    private func copyAndPublish(_ source: URL, identity: DropFileIdentity, in directory: URL, cancellable: Bool,
                                expected: FolderWatcher.Sample? = nil, publish: (URL) throws -> URL) throws -> (url: URL, identity: DropFileIdentity) {
        let folder = try makeStaging(in: directory)
        defer { try? files.removeItem(at: folder) }
        let staged = folder.appendingPathComponent(source.lastPathComponent)
        try requireIdentity(identity, at: source)
        try copyForRelocation(source, identity: identity, to: staged, cancellable: cancellable, expected: expected)
        if cancellable { try Task.checkCancellation() }
        try requireIdentity(identity, at: source)
        let publishedIdentity = try requireIdentity(at: staged)
        return (try publish(staged), publishedIdentity)
    }

    private struct CopyStatus {
        let cancellable: Bool
        let moveEvent: (@Sendable (MoveEvent) throws -> Void)?
        var error: (any Error)?
    }

    private func copyForRelocation(_ source: URL, identity: DropFileIdentity, to staged: URL, cancellable: Bool,
                                   expected: FolderWatcher.Sample? = nil) throws {
        guard let state = copyfile_state_alloc() else { throw POSIXError(.ENOMEM) }
        defer { copyfile_state_free(state) }

        var status = CopyStatus(cancellable: cancellable, moveEvent: moveEvent)
        let callback: copyfile_callback_t = { kind, stage, _, _, _, context in
            guard let status = context?.assumingMemoryBound(to: CopyStatus.self) else { return COPYFILE_QUIT }
            if stage == COPYFILE_ERR { return COPYFILE_QUIT }
            if kind == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS {
                do { try status.pointee.moveEvent?(.copyProgress) }
                catch {
                    status.pointee.error = error
                    return COPYFILE_QUIT
                }
            }
            return status.pointee.cancellable && Task.isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        let callbackPointer = unsafeBitCast(callback, to: UnsafeRawPointer.self)
        try withUnsafeMutablePointer(to: &status) { status in
            guard copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), callbackPointer) == 0,
                  copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), status) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            if cancellable { try Task.checkCancellation() }

            let result: Int32
            let failure: Int32
            if identity.isRegularFile {
                // Pin the data source to the expected inode for the duration of the copy.
                let input = open(source.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
                guard input >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                defer { close(input) }
                var info = stat()
                guard fstat(input, &info) == 0, DropFileIdentity(info) == identity else {
                    throw DropActionError("The file at \(source.path) has been replaced.")
                }
                try expected?.check(FolderWatcher.Sample(info), at: source)
                let output = open(staged.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
                guard output >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                defer { close(output) }
                result = fcopyfile(input, output, state, copyfile_flags_t(COPYFILE_ALL))
                failure = errno
                if let expected {
                    try expected.check(fstat(input, &info) == 0 ? FolderWatcher.Sample(info) : nil, at: source)
                }
            } else {
                let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_EXCL)
                result = copyfile(source.path, staged.path, state, flags)
                failure = errno
            }
            if cancellable { try Task.checkCancellation() }
            if let error = status.pointee.error { throw error }
            guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
        }
    }

    private func stageArchive(_ sources: [URL], in folder: URL) throws -> URL {
        let archive = folder.appendingPathComponent("Archive", isDirectory: true)
        try files.createDirectory(at: archive, withIntermediateDirectories: false)
        for source in sources {
            try Task.checkCancellation()
            let destination = FileNaming.unique(Self.filename(source), in: archive, exists: Self.exists)
            let isRegularFile = (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            if !isRegularFile || link(source.path, destination.path) != 0 { try files.copyItem(at: source, to: destination) }
        }
        return archive
    }

    private static func command(_ path: String, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let (stream, continuation) = AsyncStream<Int32>.makeStream(bufferingPolicy: .bufferingNewest(1))
        process.terminationHandler = {
            continuation.yield($0.terminationStatus)
            continuation.finish()
        }
        let started = Mutex(false)
        try await withTaskCancellationHandler {
            try started.withLock {
                try Task.checkCancellation()
                try process.run()
                $0 = true
            }
            // Await termination even on cancellation before removing the subprocess's staging files.
            let status = await Task.detached { await stream.first { _ in true } }.value
            try Task.checkCancellation()
            guard status == 0 else {
                throw DropActionError("\(process.executableURL?.lastPathComponent ?? "Command") failed (\(status ?? -1)).")
            }
        } onCancel: {
            started.withLock { if $0, process.isRunning { process.terminate() } }
        }
    }
}

@MainActor
private enum DropActionPresentation {
    private static var picker: NSSharingServicePicker?
    private static var airDropService: NSSharingService?

    static func share(_ urls: [URL], from anchor: NSView?) throws {
        let attachedAnchor = anchor?.window != nil ? anchor : nil
        guard let view = attachedAnchor ?? NSApp?.keyWindow?.contentView ?? NSApp?.windows.first(where: \.isVisible)?.contentView,
              let window = view.window else {
            throw DropActionError("Open a window to show the sharing menu.")
        }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let rect = view.bounds.contains(point) ? CGRect(origin: point, size: CGSize(width: 1, height: 1)) : view.bounds
        let picker = NSSharingServicePicker(items: urls)
        self.picker = picker
        picker.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }

    static func airDrop(_ urls: [URL]) throws {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            throw DropActionError("AirDrop is unavailable.")
        }
        airDropService = service
        service.perform(withItems: urls)
    }

    static func open(_ urls: [URL], with bundleID: String) async throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw DropActionError("Couldn't find the selected app.")
        }
        _ = try await NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: .init())
    }

    static func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    static func copyPaths(_ urls: [URL]) throws {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(urls.map(\.path).joined(separator: "\n"), forType: .string) else {
            throw DropActionError("Couldn't copy the paths.")
        }
    }

    static func saveNotes(_ notes: [CameraNote], in store: CameraNotesStore?) throws {
        try (store ?? CameraNotesStore()).addImportedNotes(notes)
    }
}
