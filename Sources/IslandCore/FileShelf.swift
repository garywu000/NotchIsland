import Foundation

/// Session-local references only. Removing a shelf item never deletes its source.
public struct FileShelf: Sendable {
    public private(set) var files: [URL] = []

    public init() {}

    public mutating func add(_ urls: [URL]) {
        for url in urls where url.isFileURL {
            let file = url.standardizedFileURL
            if !files.contains(file) { files.append(file) }
        }
    }

    public mutating func remove(_ url: URL) {
        files.removeAll { $0 == url.standardizedFileURL }
    }

    public mutating func clear() { files.removeAll() }
}
