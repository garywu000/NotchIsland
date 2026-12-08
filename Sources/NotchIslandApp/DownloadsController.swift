import Foundation
import IslandCore
import IslandPlatform

@MainActor @Observable
final class DownloadsController {
    private static let activityID = "notchisland.downloads"

    private enum Event: Sendable {
        case status(FolderWatch, FolderWatcher.DownloadsStatus)
        case ready(FolderWatcher.Candidate)
    }

    private(set) var status: FolderWatcher.DownloadsStatus?
    private let shelf: ShelfService
    private let activities: ActivityAPIService
    private let watcher: FolderWatcher
    @ObservationIgnored private var activeWatch: FolderWatch?
    @ObservationIgnored private var configuration: Task<Void, Never>?
    @ObservationIgnored private var listener: Task<Void, Never>?

    init(shelf: ShelfService, activities: ActivityAPIService) {
        self.shelf = shelf
        self.activities = activities
        let (events, sender) = AsyncStream<Event>.makeStream()
        watcher = FolderWatcher(ignoring: [shelf.inventoryURL], onDownloadsStatus: { watch, status in
            sender.yield(.status(watch, status))
        }, onReady: { candidate in
            sender.yield(.ready(candidate))
        })
        listener = Task { [weak self] in
            for await event in events { await self?.handle(event) }
        }
    }

    func configure(folder: String?) {
        let watch = folder.map { FolderWatch(folder: $0, actionID: "shelf") }
        activeWatch = watch
        updateStatus(nil)
        let previous = configuration
        previous?.cancel()
        configuration = Task { [watcher] in
            await previous?.value
            guard !Task.isCancelled else { return }
            await watcher.configureDownloads(watch)
        }
    }

    private func handle(_ event: Event) async {
        switch event {
        case let .status(watch, status):
            guard activeWatch == watch else { return }
            updateStatus(status)
        case let .ready(candidate):
            guard activeWatch == candidate.watch, await watcher.claim(candidate),
                  activeWatch == candidate.watch, (try? candidate.validate()) != nil else { return }
            shelf.add(fileURLs: [candidate.url])
        }
    }

    private func updateStatus(_ next: FolderWatcher.DownloadsStatus?) {
        guard next != status else { return }
        if case let .available(count) = next, count > 0 {
            let title = count == 1 ? "Download in progress" : "\(count) downloads in progress"
            activities.postInternal(.init(id: Self.activityID, title: title, symbol: "arrow.down.circle"))
        } else if case let .available(count) = status, count > 0 {
            activities.removeInternal(id: Self.activityID)
        }
        status = next
    }

    deinit {
        configuration?.cancel()
        listener?.cancel()
    }
}
