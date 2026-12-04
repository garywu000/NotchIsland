import Foundation

public enum DropItemKind: String, Sendable, Codable, CaseIterable {
    case file, folder, image, pdf, text, link
}

public struct DropAction: Sendable, Codable, Equatable, Hashable, Identifiable {
    public enum Kind: Sendable, Codable, Equatable, Hashable {
        case shelf, airDrop, share, moveTo(folder: String), copyTo(folder: String), zip
        case imageConvert(ImagePreset), extractText, combinePDF, runShortcut(name: String)
        case openWith(bundleID: String, appName: String), cameraNotes, copyPath, reveal, trash
        case rename(pattern: String, folder: String?)
    }

    public var kind: Kind
    public var enabled: Bool

    public init(_ kind: Kind, enabled: Bool = true) {
        self.kind = kind
        self.enabled = enabled
    }

    public var id: String {
        switch kind {
        case .shelf: "shelf"
        case .airDrop: "airDrop"
        case .share: "share"
        case let .moveTo(folder): "moveTo:\(folder)"
        case let .copyTo(folder): "copyTo:\(folder)"
        case .zip: "zip"
        case let .imageConvert(preset): "imageConvert:\(preset.id)"
        case .extractText: "extractText"
        case .combinePDF: "combinePDF"
        case let .runShortcut(name): "runShortcut:\(name)"
        case let .openWith(bundleID, _): "openWith:\(bundleID)"
        case .cameraNotes: "cameraNotes"
        case .copyPath: "copyPath"
        case .reveal: "reveal"
        case .trash: "trash"
        case let .rename(pattern, folder): "rename:\(pattern)|\(folder ?? "")"
        }
    }

    public var title: String {
        switch kind {
        case .shelf: "Shelf"
        case .airDrop: "AirDrop"
        case .share: "Share…"
        case let .moveTo(folder): "Move to \(Self.folderName(folder))"
        case let .copyTo(folder): "Copy to \(Self.folderName(folder))"
        case .zip: "Zip"
        case let .imageConvert(preset): preset.title
        case .extractText: "Extract Text"
        case .combinePDF: "Combine PDF"
        case let .runShortcut(name): "Run \(name)"
        case let .openWith(_, appName): "Open With \(appName)"
        case .cameraNotes: "Save to Camera Notes"
        case .copyPath: "Copy Path"
        case .reveal: "Reveal in Finder"
        case .trash: "Trash"
        case let .rename(_, folder): folder.map { "Rename & Move to \(Self.folderName($0))" } ?? "Rename"
        }
    }

    public var symbol: String {
        switch kind {
        case .shelf: "tray.and.arrow.down"
        case .airDrop: "dot.radiowaves.up.forward"
        case .share: "square.and.arrow.up"
        case .moveTo: "folder"
        case .copyTo: "folder.badge.plus"
        case .zip: "doc.zipper"
        case .imageConvert: "photo"
        case .extractText: "text.viewfinder"
        case .combinePDF: "doc.on.doc"
        case .runShortcut: "square.stack.3d.up"
        case .openWith: "arrow.up.right.square"
        case .cameraNotes: "note.text"
        case .copyPath: "link"
        case .reveal: "magnifyingglass"
        case .trash: "trash"
        case .rename: "character.cursor.ibeam"
        }
    }

    private static func folderName(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).lastPathComponent
    }

    package var unattendedIssue: String? {
        if case let .rename(pattern, _) = kind, pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Choose a Rename preset with a pattern for unattended actions."
        }
        return nil
    }

    package var folderWatchIssue: String? {
        switch kind {
        case .shelf, .moveTo, .copyTo, .zip, .imageConvert, .extractText, .combinePDF, .trash, .rename:
            return unattendedIssue
        case .runShortcut, .openWith, .cameraNotes, .airDrop, .share, .reveal, .copyPath:
            return "\(title) is unavailable for folder monitoring because its effects can’t be tracked."
        }
    }

    public static let defaults: [DropAction] = [
        .init(.shelf), .init(.airDrop),
        .init(.moveTo(folder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path)),
        .init(.copyTo(folder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path)),
        .init(.zip), .init(.imageConvert(.web1600)), .init(.imageConvert(.compressed)),
        .init(.extractText), .init(.combinePDF), .init(.trash),
    ]
}

public struct ImagePreset: Sendable, Codable, Equatable, Hashable {
    public enum Format: String, Sendable, Codable { case jpeg, png, heic, same }

    public var id: String
    public var title: String
    /// Longest edge. A limit larger than the image leaves its size unchanged.
    public var maxPixel: Int?
    public var scale: Double?
    public var format: Format
    public var quality: Double
    public var stripMetadata: Bool

    public init(id: String, title: String, maxPixel: Int? = nil, scale: Double? = nil,
                format: Format, quality: Double = 0.85, stripMetadata: Bool = false) {
        self.id = id
        self.title = title
        self.maxPixel = maxPixel
        self.scale = scale
        self.format = format
        self.quality = quality
        self.stripMetadata = stripMetadata
    }

    public static let web1600 = ImagePreset(id: "web1600", title: "Resize 1600 px", maxPixel: 1600,
                                             format: .jpeg, stripMetadata: true)
    public static let half = ImagePreset(id: "half", title: "Resize 50%", scale: 0.5, format: .same)
    public static let png = ImagePreset(id: "png", title: "Convert to PNG", format: .png)
    public static let jpeg = ImagePreset(id: "jpeg", title: "Convert to JPEG", format: .jpeg)
    public static let compressed = ImagePreset(id: "compressed", title: "Compress", format: .same,
                                               quality: 0.72, stripMetadata: true)
}

public enum DropActionRules {
    /// The grid holds a fixed number of tiles. When there are more actions, Trash keeps the last tile so it
    /// is always reachable while dragging.
    public static func fitGrid(_ actions: [DropAction], capacity: Int) -> [DropAction] {
        guard actions.count > capacity, capacity > 0 else { return actions }
        guard let trash = actions.first(where: { $0.kind == .trash }) else { return Array(actions.prefix(capacity)) }
        return Array(actions.filter { $0.kind != .trash }.prefix(capacity - 1)) + [trash]
    }

    /// Enabled actions that apply to the dragged kinds, with the Shelf fallback first.
    public static func applicable(_ actions: [DropAction], to kinds: Set<DropItemKind>,
                                  count: Int, onGrid: Bool) -> [DropAction] {
        applicable(actions, to: kinds, count: count, onGrid: onGrid, trashOnGrid: true)
    }

    public static func applicable(_ actions: [DropAction], to kinds: Set<DropItemKind>,
                                  count: Int, onGrid: Bool, trashOnGrid: Bool) -> [DropAction] {
        applicable(actions, to: kinds, count: count, onGrid: onGrid, trashOnGrid: trashOnGrid, includesTextFile: false)
    }

    package static func applicable(_ actions: [DropAction], to kinds: Set<DropItemKind>, count: Int,
                                   onGrid: Bool, trashOnGrid: Bool = true, includesTextFile: Bool) -> [DropAction] {
        var result: [DropAction] = []
        let fileLike: Set<DropItemKind> = [.file, .folder, .image, .pdf]
        let imageOrPDF: Set<DropItemKind> = [.image, .pdf]
        for action in actions where action.enabled {
            let applies: Bool
            switch action.kind {
            case .shelf:
                applies = true
            case .airDrop, .share:
                applies = count > 0
            case .moveTo, .copyTo, .zip, .copyPath, .reveal, .openWith, .runShortcut:
                applies = count > 0 && !fileLike.isDisjoint(with: kinds)
            case .rename:
                applies = count > 0 && (includesTextFile || !fileLike.isDisjoint(with: kinds))
            case .trash:
                applies = (!onGrid || trashOnGrid) && count > 0 && (includesTextFile || !fileLike.isDisjoint(with: kinds))
            case .imageConvert:
                applies = count > 0 && kinds == [.image]
            case .extractText:
                applies = count > 0 && !kinds.isEmpty && kinds.isSubset(of: imageOrPDF)
            case .combinePDF:
                applies = count > 0 && !kinds.isEmpty && kinds.isSubset(of: imageOrPDF)
                    && (count >= 2 || kinds.contains(.image))
            case .cameraNotes:
                applies = count > 0 && kinds == [.text]
            }
            if applies {
                if action.kind == .shelf { result.insert(action, at: 0) }
                else { result.append(action) }
            }
        }
        return result
    }
}

public enum FileNaming {
    /// A trailing slash identifies a folder, including folders with dots in their names.
    public static func unique(_ name: String, in directory: URL, exists: (URL) -> Bool) -> URL {
        let isFolder = name.hasSuffix("/")
        let filename = isFolder ? String(name.dropLast()) : name
        let ext = isFolder ? "" : (filename as NSString).pathExtension
        let stem = ext.isEmpty ? filename : (filename as NSString).deletingPathExtension
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var candidate = directory.appendingPathComponent(filename, isDirectory: isFolder)
        var number = 2
        while exists(candidate) {
            candidate = directory.appendingPathComponent("\(stem) \(number)\(suffix)", isDirectory: isFolder)
            number += 1
        }
        return candidate
    }

    public static func converted(_ name: String, preset: ImagePreset) -> String {
        converted(name, preset: preset, preservingFormat: false)
    }

    package static func converted(_ name: String, preset: ImagePreset, preservingFormat: Bool) -> String {
        let sourceExtension = (name as NSString).pathExtension
        let ext: String = switch preset.format {
        case .jpeg: "jpg"
        case .png: "png"
        case .heic: "heic"
        case .same:
            preset.id == ImagePreset.compressed.id && !preservingFormat
                && ["png", "tif", "tiff"].contains(sourceExtension.lowercased()) ? "jpg" : sourceExtension
        }
        var stem = (name as NSString).deletingPathExtension
        if preset.id == ImagePreset.compressed.id { stem += " (compressed)" }
        else if let limit = preset.maxPixel { stem += " (\(limit) px)" }
        else if let scale = preset.scale {
            let percentage = (scale * 100).formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
                .grouping(.never).precision(.fractionLength(0...2)))
            stem += " (\(percentage)%)"
        }
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    public static func zipName(for names: [String]) -> String {
        guard names.count == 1, let name = names.first else { return "Archive.zip" }
        let stem = name.hasSuffix("/") ? String(name.dropLast()) : (name as NSString).deletingPathExtension
        // A blank name (e.g. a nameless promise) still gets a usable archive name.
        return stem.trimmingCharacters(in: .whitespaces).isEmpty ? "Archive.zip" : stem + ".zip"
    }

    public static let combinedPDF = "Combined.pdf"
}
