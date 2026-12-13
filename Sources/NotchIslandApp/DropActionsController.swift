import AppKit
import IslandCore
import IslandPlatform

private extension ShelfItem {
    var representsFile: Bool { kind != .text && kind != .link }
}

/// Coordinates Shelf references, activity rows and the short Undo window across displays.
@MainActor @Observable
final class DropActionsController {
    static let activityID = "notchisland.drop-action"
    static let interactiveRename = DropAction(.rename(pattern: "", folder: nil))
    static let shelfActions: [DropAction] = [interactiveRename, .init(.share), .init(.cameraNotes), .init(.copyPath), .init(.reveal)]

    private struct PendingUndo {
        let id = UUID()
        let token: UndoToken
        let references: [ShelfItem]
        let outputIDs: Set<UUID>
        var remaining: Duration
    }

    private let shelf: ShelfService
    private let activities: ActivityAPIService
    private let runner: DropActionRunner
    @ObservationIgnored private weak var hub: ActivityHub?
    @ObservationIgnored private lazy var watcher = FolderWatcher(ignoring: [shelf.inventoryURL]) { [weak self] candidate in
        Task { @MainActor in self?.enqueue(.watch(candidate)) }
    }
    @ObservationIgnored private var watchConfig: Task<Void, Never>?
    @ObservationIgnored private var jobs: [Job] = []
    private enum Job {
        case watch(FolderWatcher.Candidate)
        case cli(DropActionRequest)
    }
    @ObservationIgnored private var task: Task<Void, Never>?
    private var pendingUndo: [PendingUndo] = []
    @ObservationIgnored private let undoDuration: Duration
    @ObservationIgnored private var undoCountdownStarted: ContinuousClock.Instant?
    @ObservationIgnored private var undoExpiry: Task<Void, Never>?
    private(set) var isRunning = false {
        didSet {
            if isRunning { pauseUndoCountdown() }
            else { resumeUndoCountdown() }
        }
    }
    @ObservationIgnored private var showsProgress = false
    var canUndo: Bool { !pendingUndo.isEmpty && !isRunning }

    init(shelf: ShelfService, activities: ActivityAPIService, cameraNotes: CameraNotesStore,
         hub: ActivityHub?, undoDuration: Duration = .seconds(10)) {
        self.shelf = shelf
        self.activities = activities
        self.hub = hub
        self.undoDuration = undoDuration
        let cache = shelf.cacheDirectory
        runner = DropActionRunner(cacheDirectory: shelf.dropActionCacheDirectory,
                                  cameraNotes: cameraNotes, shelfOwnedDirectory: cache)
    }

    func menuActions(for ids: Set<UUID>, settings: AppSettings) -> [DropAction] {
        let items = shelf.available(ids)
        let configured = Set(settings.dropActions.map(\.id))
        let actions = settings.dropActions + Self.shelfActions.filter { !configured.contains($0.id) }
        return applicable(actions, to: items, onGrid: false)
            .filter { $0.kind != .shelf && $0.kind != .trash }
    }

    func canTrashSelection(_ ids: Set<UUID>) -> Bool {
        shelf.available(ids).contains(where: \.representsFile)
    }

    func gridActions(for items: [ShelfItem], settings: AppSettings) -> [DropAction] {
        let configured = Set(settings.dropActions.map(\.id))
        let actions = [DropAction(.shelf)] + settings.dropActions.filter { $0.kind != .shelf }
            + Self.shelfActions.filter { !configured.contains($0.id) }
        return Array(applicable(actions, to: items, onGrid: false).prefix(2 * DropGridLayout.columns))
    }

    private func applicable(_ actions: [DropAction], to items: [ShelfItem], onGrid: Bool,
                            allowTextFile: Bool = true) -> [DropAction] {
        let kinds = shelf.actionKinds(for: items, allowTextFile: allowTextFile)
        let includesTextFile = kinds == [.text] && items.contains(where: \.representsFile)
        return DropActionRules.applicable(actions, to: kinds, count: items.count, onGrid: onGrid,
                                          includesTextFile: includesTextFile)
    }

    func run(_ action: DropAction, selected ids: Set<UUID>, on island: IslandController) {
        island.send(.backgroundTapped)
        let items = shelf.available(ids)
        run(action, on: island) { items }
    }

    /// Starts immediately so native drops can capture the pasteboard before AppKit releases it.
    func run(_ action: DropAction, on island: IslandController, expectedCount: Int? = nil,
             materialize: @escaping @MainActor () async -> [ShelfItem]) {
        start(action, on: island, expectedCount: expectedCount, interactive: true) { await materialize() }
    }

    @discardableResult
    func start(_ action: DropAction, on island: IslandController?, expectedCount: Int? = nil, renameDate: Date? = nil,
               interactive: Bool, watched candidate: FolderWatcher.Candidate? = nil,
               materialize: @escaping @MainActor () async throws -> [ShelfItem]?) -> Task<Void, Never>? {
        guard !isRunning else { return nil }
        isRunning = true
        task = Task.immediate { @MainActor [weak island] in
            let progress = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                showsProgress = true
                activities.postInternal(.init(id: Self.activityID, title: action.title, symbol: action.symbol))
            }
            // Raw-drag inputs are removed afterwards unless something still needs them (see below).
            var temporary: [ShelfItem] = []
            defer {
                shelf.discardTemporaryInputs(temporary)
                progress.cancel()
                if showsProgress { activities.removeInternal(id: Self.activityID) }
                showsProgress = false
                isRunning = false
                task = nil
                scheduleNext()
            }

            do {
                guard var items = try await materialize() else { return }
                temporary = items
                await Task.yield()
                try Task.checkCancellation()
                guard !items.isEmpty, items.allSatisfy({ !$0.isMissing }) else {
                    island?.showTransient(.notice(title: "Couldn't read the dropped items", symbol: "exclamationmark.triangle"))
                    return
                }
                let incomplete = expectedCount.map { items.count < $0 } ?? false
                let allowTextFile = interactive || action.kind == .cameraNotes
                guard !incomplete,
                      applicable([action], to: items, onGrid: false, allowTextFile: allowTextFile).contains(action) else {
                    guard interactive else {
                        island?.showTransient(.notice(title: "\(action.title) doesn’t apply to these files",
                                                      symbol: "exclamationmark.triangle"))
                        return
                    }
                    // A file promise can arrive incomplete or differ from its declared type.
                    temporary = []
                    let count = shelf.addItems(items)
                    island?.openTab(.shelf)
                    let title = incomplete ? "Some items couldn't be read" : (count > 0 ? "Added to Shelf" : "Already on the Shelf")
                    island?.showTransient(.notice(title: title, symbol: "tray.and.arrow.down.fill"))
                    return
                }
                if interactive, case let .rename(pattern, folder) = action.kind {
                    items.removeAll { $0.kind == .text || $0.kind == .link }
                    if pattern.isEmpty {
                        temporary = []   // the rename sheet still needs them
                        island?.showRenameSheet(items: items, folder: folder)
                        return
                    }
                }
                if action.kind == .trash { items.removeAll { !$0.representsFile } }
                if action.kind == .shelf {
                    try candidate?.validate()
                    let count = shelf.addItems(items)
                    let title = count == 0 ? "Already on the Shelf" : count == 1 ? "Added to Shelf" : "Added \(count) items to Shelf"
                    island?.showTransient(.notice(title: title, symbol: action.symbol))
                    return
                }
                // Only actions that are finished with their inputs when they return; Share, Open With, Reveal,
                // Copy Path and the like hand the file to someone who may read it later, and moves keep Undo.
                switch action.kind {
                case .copyTo, .zip, .imageConvert, .extractText, .combinePDF: break
                default: temporary = []
                }
                let references = shelf.relocationSnapshot(for: items)
                let result = try await runner.run(action, on: items.map(\.url), shareFrom: island?.panel.contentView,
                                                  renameDate: renameDate, watched: candidate)
                var published = result.outputs
                if let token = result.undo {
                    if action.kind == .trash { published += token.currentURLs }
                    let moved = Set(token.originalURLs.map { $0.standardizedFileURL.path })
                    let tracked = references.filter { moved.contains($0.url.standardizedFileURL.path) }
                    let outputIDs = shelf.addRelocationOutputs(result.outputs, token: token, references: tracked)
                    offerUndo(token, references: tracked, outputIDs: outputIDs)
                    if interactive { island?.openTab(.shelf) }
                } else {
                    published += shelf.addActionOutputs(result.outputs)
                }
                if !published.isEmpty { await watcher.ignoreOutputs(published) }
                let summary = action.kind == .extractText
                    ? (result.message.isEmpty ? "No text found" : "Extracted text")
                    : result.message
                let title = result.outputs.isEmpty ? summary : "\(summary) · On the Shelf"
                island?.showTransient(.notice(title: title, symbol: action.symbol))
            } catch is CancellationError {
                island?.showTransient(.notice(title: "Action cancelled", symbol: "xmark.circle"))
            } catch {
                island?.showTransient(.notice(title: error.localizedDescription, symbol: "exclamationmark.triangle"))
            }
        }
        return task
    }

    func cancel() { task?.cancel() }

    func stop() {
        jobs.removeAll()
        configureWatches([])
        cancel()
    }

    func submit(_ action: DropAction, items: [ShelfItem], renameDate: Date, on island: IslandController) {
        start(action, on: island, renameDate: renameDate, interactive: true) { items }
    }

    func configureWatches(_ watches: [FolderWatch]) {
        let previous = watchConfig
        watchConfig = Task { [watcher] in
            await previous?.value
            await watcher.configure(watches)
        }
    }

    func receive(_ request: Result<DropActionRequest, DropActionRequest.ParseError>) {
        switch request {
        case let .success(request): enqueue(.cli(request))
        case let .failure(error): notice(error.localizedDescription)
        }
    }

    private func notice(_ message: String) {
        (hub?.shortcutIsland ?? hub?.island)?.showTransient(.notice(title: message, symbol: "exclamationmark.triangle"))
    }

    private func enqueue(_ job: Job) {
        jobs.append(job)
        startNext()
    }

    func resumeQueuedJobs() { scheduleNext() }

    private func scheduleNext() {
        guard !jobs.isEmpty else { return }
        Task { @MainActor in startNext() }
    }

    private func startNext() {
        guard !isRunning, let hub, !hub.islands.contains(where: {
            if case .rename = $0.dropInterface { return true }
            return false
        }) else { return }
        while !jobs.isEmpty {
            let job = jobs.removeFirst()
            let island = hub.shortcutIsland ?? hub.island
            let action: DropAction?
            let urls: [URL]
            var candidate: FolderWatcher.Candidate?
            switch job {
            case let .watch(file):
                guard hub.settings.folderWatches.contains(file.watch) else { continue }
                action = file.watch.actionID == "shelf" ? .init(.shelf) :
                    hub.settings.dropActions.first { $0.enabled && $0.id == file.watch.actionID }
                urls = [file.url]
                candidate = file
            case let .cli(.shelfAdd(paths)):
                action = .init(.shelf)
                urls = paths
            case let .cli(.run(id, paths)):
                action = DropActionRequest.enabledAction(matching: id, in: hub.settings.dropActions)
                urls = paths
            }
            guard let action else {
                notice("File action is unavailable")
                continue
            }
            if let issue = candidate == nil ? action.unattendedIssue : action.folderWatchIssue {
                notice(issue)
                continue
            }
            start(action, on: island, interactive: false, watched: candidate) { [watcher, weak self] in
                if let candidate, !(await watcher.claim(candidate)) { return nil }
                let items = try await Self.fileItems(urls)
                // The watch may have been turned off during those waits: then nothing happens to the file
                // (Codex 0.9.0 sweep #3; a Trash watch must never act after it's disabled).
                if let candidate, self?.watchStillWants(candidate) != true { return nil }
                return items
            }
            return
        }
    }

    private func watchStillWants(_ candidate: FolderWatcher.Candidate) -> Bool {
        guard let hub, hub.settings.folderWatches.contains(candidate.watch) else { return false }
        return candidate.watch.actionID == "shelf"
            || hub.settings.dropActions.contains { $0.enabled && $0.id == candidate.watch.actionID }
    }

    @concurrent private static func fileItems(_ urls: [URL]) async throws -> [ShelfItem] {
        try urls.map { url in
            try Task.checkCancellation()
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
            }
            return ShelfItem(kind: .file, displayName: url.lastPathComponent, url: url)
        }
    }

    private func offerUndo(_ token: UndoToken, references: [ShelfItem], outputIDs: Set<UUID>) {
        pendingUndo.append(.init(token: token, references: references, outputIDs: outputIDs, remaining: undoDuration))
    }

    private func pauseUndoCountdown() {
        undoExpiry?.cancel()
        undoExpiry = nil
        guard let start = undoCountdownStarted else { return }
        undoCountdownStarted = nil
        let elapsed = start.duration(to: .now)
        for index in pendingUndo.indices { pendingUndo[index].remaining -= elapsed }
        pendingUndo.removeAll { $0.remaining <= .zero }
    }

    private func resumeUndoCountdown() {
        guard let first = pendingUndo.first else { return }
        let start = ContinuousClock.now
        undoCountdownStarted = start
        undoExpiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(until: start.advanced(by: first.remaining), clock: .continuous) }
            catch { return }
            self?.pauseUndoCountdown()
            self?.resumeUndoCountdown()
        }
    }

    @discardableResult
    func undo(on island: IslandController?) -> Task<Void, Never>? {
        guard canUndo else { return nil }
        isRunning = true
        guard let entry = pendingUndo.last else {
            isRunning = false
            return nil
        }
        island?.send(.backgroundTapped)
        return Task { @MainActor [weak island] in
            defer {
                isRunning = false
                scheduleNext()
            }
            do {
                try await runner.undo(entry.token)
                await watcher.ignoreOutputs(entry.token.originalURLs)
                shelf.restoreRelocationReferences(entry.references, replacing: entry.outputIDs)
                pendingUndo.removeAll { $0.id == entry.id }
                island?.showTransient(.notice(title: "Restored original locations", symbol: "arrow.uturn.backward"))
            } catch {
                island?.showTransient(.notice(title: error.localizedDescription, symbol: "exclamationmark.triangle"))
            }
        }
    }
}
