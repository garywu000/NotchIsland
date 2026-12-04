import Darwin
import Foundation
import IslandCore

/// The timer and filesystem walks live off the main actor. Each enabled watch owns its seed,
/// pending size samples, and history even when another watch's settings change.
public actor FolderWatcher {
    public struct Candidate: Sendable {
        public let watch: FolderWatch
        public let url: URL
        let sample: Sample

        public func validate() throws {
            _ = try DropActionDocuments.openRegularFile(url, expected: sample)
        }
    }

    struct Sample: Equatable, Sendable {
        let identity: DropFileIdentity
        let size: Int64

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            self.init(info)
        }

        init?(_ info: stat) {
            identity = DropFileIdentity(info)
            guard identity.isRegularFile else { return nil }
            size = info.st_size
        }

        func check(_ actual: Sample?, at url: URL) throws {
            guard actual == self else {
                throw DropActionError("\(url.lastPathComponent) changed after the folder watch checked it.")
            }
        }
    }

    private struct State {
        var watch: FolderWatch
        let root: URL
        var seeded = false
        var seen: [String: DropFileIdentity] = [:]
        var previous: [URL: Sample] = [:]
        var outputs: Set<String> = []

        func contains(_ url: URL) -> Bool {
            let parent = url.deletingLastPathComponent().path
            return parent == root.path || (watch.includeSubfolders && url.pathComponents.starts(with: root.pathComponents))
        }

        func isOutput(_ url: URL) -> Bool {
            guard !outputs.isEmpty else { return false }
            var path = url
            while path.pathComponents.count > root.pathComponents.count {
                if outputs.contains(path.path) { return true }
                path.deleteLastPathComponent()
            }
            return false
        }
    }

    private var states: [UUID: State] = [:]
    private var timer: (any DispatchSourceTimer)?
    private let ignoredFiles: Set<String>
    private let onReady: @Sendable (Candidate) -> Void

    public init(ignoring files: [URL] = [], onReady: @escaping @Sendable (Candidate) -> Void) {
        self.ignoredFiles = Set(files.map { Self.canonicalPath($0).path })
        self.onReady = onReady
    }

    public func configure(_ watches: [FolderWatch]) {
        let enabled = watches.filter(\.enabled)
        let active = Set(enabled.map(\.id))
        states = states.filter { active.contains($0.key) }
        for watch in enabled {
            if var state = states[watch.id], state.watch.folder == watch.folder,
               state.watch.includeSubfolders == watch.includeSubfolders {
                // Discard unfinished size samples when the chosen action changes.
                if state.watch.actionID != watch.actionID { state.previous = [:] }
                state.watch = watch
                states[watch.id] = state
            } else {
                let directory = URL(fileURLWithPath: (watch.folder as NSString).expandingTildeInPath, isDirectory: true)
                let root = Self.canonicalDirectory(directory)
                var state = State(watch: watch, root: root)
                if let snapshot = scan(state) {
                    state.seen = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.key.path, $0.value.identity) })
                    state.seeded = true
                }
                states[watch.id] = state
            }
        }
        if states.isEmpty {
            timer?.cancel()
            timer = nil
        } else if timer == nil {
            let source = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            source.schedule(deadline: .now() + .seconds(2), leeway: .milliseconds(100))
            source.setEventHandler { [weak self] in Task { await self?.tick() } }
            timer = source
            source.resume()
        }
    }

    private func tick() {
        guard let timer else { return }
        poll()
        // Start the next interval after this walk, even if the filesystem was slow.
        timer.schedule(deadline: .now() + .seconds(2), leeway: .milliseconds(100))
    }

    func poll() {
        for id in Array(states.keys) {
            guard var state = states[id], let snapshot = scan(state) else {
                states[id]?.previous = [:]
                continue
            }
            var ready: [Candidate] = []
            var previous: [URL: Sample] = [:]
            for (url, sample) in snapshot where state.seen[url.path] != sample.identity && !state.isOutput(url) {
                if !state.seeded {
                    state.seen[url.path] = sample.identity
                } else if let last = state.previous[url], last.identity == sample.identity,
                          FolderWatchRules.isReady(sizes: [last.size, sample.size]) {
                    state.seen[url.path] = sample.identity
                    ready.append(.init(watch: state.watch, url: url, sample: sample))
                } else {
                    previous[url] = sample
                }
            }
            state.seeded = true
            state.previous = previous
            states[id] = state
            for file in ready.sorted(by: { $0.url.path < $1.url.path }) { onReady(file) }
        }
    }

    /// Recheck a queued file after the app has finished its previous action and recorded its outputs.
    public func claim(_ candidate: Candidate) -> Bool {
        guard var state = states[candidate.watch.id], state.watch == candidate.watch,
              !state.isOutput(candidate.url), let sample = Sample(candidate.url) else { return false }
        if sample == candidate.sample { return true }
        if state.seen[candidate.url.path] == candidate.sample.identity {
            state.seen[candidate.url.path] = nil
            state.previous[candidate.url] = sample
            states[candidate.watch.id] = state
        }
        return false
    }

    public func ignoreOutputs(_ urls: [URL]) {
        let paths = urls.map(Self.canonicalPath)
        for id in Array(states.keys) {
            guard var state = states[id] else { continue }
            for url in paths where state.contains(url) { state.outputs.insert(url.path) }
            states[id] = state
        }
    }

    private func scan(_ state: State) -> [URL: Sample]? {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: state.root.path, isDirectory: &directory), directory.boolValue else { return nil }
        let options: FileManager.DirectoryEnumerationOptions = state.watch.includeSubfolders
            ? [.skipsPackageDescendants, .skipsHiddenFiles] : [.skipsSubdirectoryDescendants, .skipsHiddenFiles]
        guard let entries = FileManager.default.enumerator(at: state.root, includingPropertiesForKeys: nil,
                                                            options: options) else { return nil }
        var snapshot: [URL: Sample] = [:]
        for case let url as URL in entries {
            guard FolderWatchRules.isCandidate(url.lastPathComponent), !ignoredFiles.contains(url.path), !state.isOutput(url) else {
                entries.skipDescendants()
                continue
            }
            if let sample = Sample(url) { snapshot[url] = sample }
        }
        return snapshot
    }

    private static func canonicalPath(_ url: URL) -> URL {
        canonicalDirectory(url.deletingLastPathComponent()).appendingPathComponent(url.lastPathComponent)
    }

    /// Directory enumeration uses physical paths (e.g. /private/var) even if the picker or
    /// runner used an alias (e.g. /var). Use the same spelling in the output exclusion set.
    private static func canonicalDirectory(_ url: URL) -> URL {
        if let path = realpath(url.path, nil) {
            defer { free(path) }
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
        let directory = url.standardizedFileURL
        let parent = directory.deletingLastPathComponent()
        guard parent.path != directory.path else { return directory }
        return canonicalDirectory(parent).appendingPathComponent(directory.lastPathComponent, isDirectory: true)
    }

    deinit { timer?.cancel() }
}
