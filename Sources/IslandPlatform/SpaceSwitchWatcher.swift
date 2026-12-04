import AppKit
import IslandCore

/// One watcher per island keeps a switch on one monitor from announcing on another.
@MainActor
public final class SpaceSwitchWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    public var labels: [String: String] = [:]
    public var isAvailable: Bool { FullScreenDisplays.spaces != nil }
    private let displayID: CGDirectDisplayID?
    private var observer: NSObjectProtocol?
    private var previousIDs: [String: UInt64] = [:]

    public init(displayID: CGDirectDisplayID? = nil) { self.displayID = displayID }

    public func start() {
        guard isAvailable, observer == nil else { return }
        _ = update()
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.observer != nil, let event = self.update() else { return }
                self.stream.continuation.yield(event)
            }
        }
    }

    public func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        previousIDs.removeAll()
    }

    isolated deinit { stop(); stream.continuation.finish() }

    /// For the Settings labels editor: the island display's UUID (the label key prefix) and its desktop count.
    public func desktops() -> (displayUUID: String, count: Int)? {
        guard let id = displayID ?? NSScreen.screens.first(where: { NotchGeometry(screen: $0) != nil })?.displayID,
              let uuid = FullScreenDisplays.displayUUID(id), let spaces = FullScreenDisplays.spaces?(),
              let display = FullScreenDisplays.managedDisplay(in: spaces, uuid: uuid, isMain: id == CGMainDisplayID(),
                                                               separateSpaces: NSScreen.screensHaveSeparateSpaces),
              let list = display["Spaces"] as? [[String: Any]] else { return nil }
        return (uuid, list.filter { $0["type"] as? Int == 0 }.count)
    }

    private func update() -> TransientEvent? {
        guard let id = displayID ?? NSScreen.screens.first(where: { NotchGeometry(screen: $0) != nil })?.displayID,
              let uuid = FullScreenDisplays.displayUUID(id), let spaces = FullScreenDisplays.spaces?(),
              let display = FullScreenDisplays.managedDisplay(in: spaces, uuid: uuid, isMain: id == CGMainDisplayID(),
                                                               separateSpaces: NSScreen.screensHaveSeparateSpaces) else { return nil }
        return Self.change(display: display, uuid: uuid, previous: &previousIDs, labels: labels)
    }

    static func change(display: [String: Any], uuid: String, previous: inout [String: UInt64],
                       labels: [String: String]) -> TransientEvent? {
        func spaceID(_ space: [String: Any]) -> UInt64? {
            ((space["ManagedSpaceID"] ?? space["id64"]) as? NSNumber)?.uint64Value
        }
        guard let current = display["Current Space"] as? [String: Any], let id = spaceID(current) else { return nil }
        let before = previous.updateValue(id, forKey: uuid)
        guard let before, before != id, current["type"] as? Int == 0,
              let spaces = display["Spaces"] as? [[String: Any]] else { return nil }
        let desktops = spaces.filter { $0["type"] as? Int == 0 }.compactMap(spaceID)
        guard let offset = desktops.firstIndex(of: id) else { return nil }
        let index = offset + 1
        return .spaceSwitch(index: index, count: desktops.count, label: labels["\(uuid):\(index)"])
    }
}
