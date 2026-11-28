import Foundation

/// Session-local references only. Removing a shelf item never deletes its source.
public struct FileShelf: Sendable {
    public private(set) var files: [URL] = []

    public init() {}

    @discardableResult
    public mutating func add(_ urls: [URL]) -> [URL] {
        var existing = Set(files)
        let added = urls.filter(\.isFileURL).map(\.standardizedFileURL).filter {
            existing.insert($0).inserted
        }
        files.append(contentsOf: added)
        return added
    }

    public mutating func remove(_ url: URL) {
        files.removeAll { $0 == url.standardizedFileURL }
    }

    public mutating func clear() { files.removeAll() }
}
