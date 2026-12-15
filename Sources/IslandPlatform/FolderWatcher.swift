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

    public enum DownloadsStatus: Equatable, Sendable {
        case available(active: Int)
        case unavailable
    }

    private struct Snapshot {
        var files: [URL: Sample] = [:]
        var downloadTargets: Set<String> = []
        var activeDownloads = 0
    }

    private struct State {
        var watch: FolderWatch
        let root: URL
        var downloadsStatus: DownloadsStatus?
        var downloadTargets: Set<String> = []
        var seeded = false
        var seen: [String: DropFileIdentity] = [:]
        var previous: [URL: Sample] = [:]
        var outputs: Set<String> = []

        init(watch: FolderWatch) {
            self.watch = watch
            let directory = URL(fileURLWithPath: (watch.folder as NSString).expandingTildeInPath, isDirectory: true)
            root = FolderWatcher.canonicalDirectory(directory)
        }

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
    private var timerID: UUID?
    private var directorySource: (any DispatchSourceFileSystemObject)?
    /// Regular watches are woken by file-system events and poll only while files are still settling; they used to
    /// walk the whole tree every 2 s all day (Codex 0.9.0 sweep #17). Without a stream they fall back to polling.
    private var eventStream: FSEventStreamRef?
    private var eventsBox: EventsBox?
    /// Serial, so stopping the stream here can't overlap a callback that still reads the box.
    private let eventsQueue = DispatchQueue(label: "dev.notchisland.folder-events", qos: .utility)
    private final class EventsBox: @unchecked Sendable {
        weak var watcher: FolderWatcher?
        init(_ watcher: FolderWatcher) { self.watcher = watcher }
    }
    private var eventDriven: Bool { directorySource != nil || eventStream != nil }
    private let ignoredFiles: Set<String>
    private let onDownloadsStatus: (@Sendable (FolderWatch, DownloadsStatus) -> Void)?
    private let onReady: @Sendable (Candidate) -> Void

    public init(ignoring files: [URL] = [],
                onDownloadsStatus: (@Sendable (FolderWatch, DownloadsStatus) -> Void)? = nil,
                onReady: @escaping @Sendable (Candidate) -> Void) {
        self.ignoredFiles = Set(files.map { Self.canonicalPath($0).path })
        self.onDownloadsStatus = onDownloadsStatus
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
                var state = State(watch: watch)
                if let snapshot = scan(state) {
                    state.seen = Dictionary(uniqueKeysWithValues: snapshot.files.map { ($0.key.path, $0.value.identity) })
                    state.seeded = true
                }
                states[watch.id] = state
            }
        }
        restartEvents()
        if states.isEmpty { cancelPoll() }
        else { schedulePoll(after: .seconds(2)) }
    }

    /// Waits for a running callback, then ends the stream; only after that may the box go. The callback never waits for
    /// this actor, so it can't deadlock. (On a concurrent queue a late callback could read a freed box and crash.)
    private func stopEvents() {
        if let stream = eventStream {
            eventsQueue.sync { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
            eventStream = nil
        }
        eventsBox = nil
    }

    private func restartEvents() {
        stopEvents()
        let paths = Array(Set(states.values.map(\.root.path))).sorted()
        guard !paths.isEmpty else { return }
        let box = EventsBox(self)
        eventsBox = box
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let box = Unmanaged<EventsBox>.fromOpaque(info).takeUnretainedValue()
            Task { await box.watcher?.filesChanged() }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, eventsQueue)
        guard FSEventStreamStart(stream) else { FSEventStreamInvalidate(stream); FSEventStreamRelease(stream); return }
        eventStream = stream
    }

    private func filesChanged() {
        guard !states.isEmpty else { return }
        schedulePoll(after: .milliseconds(250))
    }

    /// Downloads uses one non-recursive directory watch. Once files settle, only a folder change wakes it.
    public func configureDownloads(_ watch: FolderWatch?) {
        stopDownloadsObservation()
        guard let watch, watch.enabled else { return }
        let state = State(watch: watch)
        let descriptor = open(state.root.path, O_EVTONLY | O_CLOEXEC | O_DIRECTORY)
        guard descriptor >= 0 else {
            onDownloadsStatus?(watch, .unavailable)
            return
        }

        let invalidation: DispatchSource.FileSystemEvent = [.delete, .rename, .revoke]
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                               eventMask: [.write, invalidation],
                                                               queue: .global(qos: .utility))
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self, weak source] in
            guard let source else { return }
            let invalidated = !source.data.intersection(invalidation).isEmpty
            Task { await self?.downloadsDirectoryChanged(watch.id, invalidated: invalidated) }
        }
        directorySource = source
        states[watch.id] = state
        source.resume()
        poll()
    }

    private func stopDownloadsObservation() {
        directorySource?.cancel()
        directorySource = nil
        states.removeAll()
        cancelPoll()
    }

    private func downloadsDirectoryChanged(_ id: UUID, invalidated: Bool) {
        guard let state = states[id] else { return }
        if invalidated {
            stopDownloadsObservation()
            onDownloadsStatus?(state.watch, .unavailable)
        } else {
            schedulePoll(after: .milliseconds(250))
        }
    }

    private func schedulePoll(after delay: DispatchTimeInterval) {
        guard timer == nil else { return }
        let id = UUID()
        let source = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        source.schedule(deadline: .now() + delay, leeway: .milliseconds(100))
        source.setEventHandler { [weak self] in Task { await self?.tick(id) } }
        timer = source
        timerID = id
        source.resume()
    }

    private func cancelPoll() {
        timer?.cancel()
        timer = nil
        timerID = nil
    }

    private func tick(_ id: UUID) {
        guard timerID == id, let timer else { return }
        poll()
        if eventDriven && states.values.allSatisfy({ $0.previous.isEmpty }) {
            cancelPoll()
        } else {
            // Allow a full settling interval after each walk, even on a slow filesystem.
            timer.schedule(deadline: .now() + .seconds(2), leeway: .milliseconds(100))
        }
    }

    func poll() {
        for id in Array(states.keys) {
            guard var state = states[id] else { continue }
            let downloads = directorySource != nil
            guard let snapshot = scan(state, downloads: downloads) else {
                state.previous = [:]
                if downloads { publishDownloadsStatus(.unavailable, for: &state) }
                states[id] = state
                continue
            }
            if downloads {
                state.downloadTargets = snapshot.downloadTargets
                publishDownloadsStatus(.available(active: snapshot.activeDownloads), for: &state)
                let paths = Set(snapshot.files.keys.map(\.path))
                state.seen = state.seen.filter { paths.contains($0.key) }
            }
            var ready: [Candidate] = []
            var previous: [URL: Sample] = [:]
            for (url, sample) in snapshot.files where state.seen[url.path] != sample.identity && !state.isOutput(url) {
                let hasPartial = snapshot.downloadTargets.contains(url.lastPathComponent)
                if !state.seeded {
                    // A zero-byte destination with a partial can finish in place after opt-in.
                    if !hasPartial || sample.size > 0 { state.seen[url.path] = sample.identity }
                } else if hasPartial {
                    continue
                } else if let last = state.previous[url], last.identity == sample.identity,
                          FolderWatchRules.isReady(sizes: [last.size, sample.size]) {
                    state.seen[url.path] = sample.identity
                    ready.append(.init(watch: state.watch, url: url, sample: sample))
                } else if !downloads || sample.size > 0 || state.previous[url] != sample {
                    // A permanent empty file must not keep the Downloads timer awake.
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
              !state.isOutput(candidate.url), !state.downloadTargets.contains(candidate.url.lastPathComponent),
              let sample = Sample(candidate.url) else { return false }
        if sample == candidate.sample { return true }
        if state.seen[candidate.url.path] == candidate.sample.identity {
            state.seen[candidate.url.path] = nil
            state.previous[candidate.url] = sample
            states[candidate.watch.id] = state
            if eventDriven { schedulePoll(after: .seconds(2)) }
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

    private func publishDownloadsStatus(_ status: DownloadsStatus, for state: inout State) {
        guard state.downloadsStatus != status else { return }
        state.downloadsStatus = status
        onDownloadsStatus?(state.watch, status)
    }

    private func scan(_ state: State, downloads: Bool = false) -> Snapshot? {
        if downloads { return scanDownloads(state) }
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: state.root.path, isDirectory: &directory), directory.boolValue else { return nil }
        let options: FileManager.DirectoryEnumerationOptions = state.watch.includeSubfolders
            ? [.skipsPackageDescendants, .skipsHiddenFiles] : [.skipsSubdirectoryDescendants, .skipsHiddenFiles]
        guard let entries = FileManager.default.enumerator(at: state.root, includingPropertiesForKeys: nil,
                                                            options: options) else { return nil }
        var snapshot = Snapshot()
        for case let url as URL in entries {
            guard FolderWatchRules.isCandidate(url.lastPathComponent), !ignoredFiles.contains(url.path), !state.isOutput(url) else {
                entries.skipDescendants()
                continue
            }
            if let sample = Sample(url) { snapshot.files[url] = sample }
        }
        return snapshot
    }

    private func scanDownloads(_ state: State) -> Snapshot? {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: state.root, includingPropertiesForKeys: nil,
                                                                         options: .skipsHiddenFiles) else { return nil }
        var snapshot = Snapshot()
        for url in entries where !ignoredFiles.contains(url.path) {
            let name = url.lastPathComponent
            if let target = FolderWatchRules.downloadDestination(for: name) {
                var info = stat()
                guard lstat(url.path, &info) == 0 else { continue }
                let type = info.st_mode & S_IFMT
                // A Safari partial can be a package. Symlinks are neither downloads nor Shelf candidates.
                if type == S_IFREG || (type == S_IFDIR && url.pathExtension.lowercased() == "download") {
                    snapshot.activeDownloads += 1
                    snapshot.downloadTargets.insert(target)
                }
            } else if FolderWatchRules.isCandidate(name), let sample = Sample(url) {
                snapshot.files[url] = sample
            }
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

    isolated deinit {
        directorySource?.cancel()
        timer?.cancel()
        stopEvents()
    }
}
