import AppKit
import ApplicationServices
import IslandCore

/// Menu bar tray and AX actions. AX elements are retained only on this actor.
public actor MenuBarService {
    public struct TrayScan: Sendable {
        public let items: [TrayItem]
        public let isComplete: Bool
        /// Last-known rows whose current frame could not be read; these cannot be activated.
        public let retainedIDs: Set<String>
        /// Discard remembered tuck membership for these IDs, even during a partial scan.
        public let invalidatedIDs: Set<String>
        /// Only a complete inventory with a located divider can be used to start tucking.
        public let canTuck: Bool
        public var needsRetry: Bool { !isComplete }
    }

    private var elements: [String: AXUIElement] = [:]
    private var identities = MenuBarScanner.IdentityTracker()
    private var previousItems: [TrayItem] = []

    private let scan: @Sendable () -> MenuBarScanner.StatusScan?
    private let isTrusted: @Sendable () -> Bool
    private let perform: @Sendable (AXUIElement, String) -> AXError

    public init() {
        scan = MenuBarScanner.scanStatusItems
        isTrusted = { AXIsProcessTrusted() }
        perform = { AXUIElementPerformAction($0, $1 as CFString) }
    }

    init(scan: @escaping @Sendable () -> MenuBarScanner.StatusScan?,
         isTrusted: @escaping @Sendable () -> Bool,
         perform: @escaping @Sendable (AXUIElement, String) -> AXError) {
        self.scan = scan
        self.isTrusted = isTrusted
        self.perform = perform
    }

    /// Compatibility API. Use scanItems when making placement or fit decisions.
    public func items(dividerID: String?, tucking: Bool, geometry: NotchGeometry) async -> [TrayItem]? {
        scanItems(dividerID: dividerID, tucking: tucking, geometry: geometry)?.items
    }

    /// Each call takes a fresh inventory, including retries after incomplete results.
    public func scanItems(dividerID: String?, tucking: Bool, geometry: NotchGeometry) -> TrayScan? {
        guard !Task.isCancelled else { return nil }
        let raw = isTrusted() ? scan() : nil
        guard !Task.isCancelled else { return nil }
        guard let raw, isTrusted() else {
            clearInventory()
            return nil
        }
        elements.removeAll()
        let scan = identities.resolve(raw)
        let readable = scan.items.filter { !$0.item.frame.isNull }
        let dividerCandidates = readable.filter { $0.isOwn && $0.title == TuckDivider.dividerTitle && $0.isActivatable }
        let divider = readable.first { $0.isOwn && $0.item.id == dividerID && $0.isActivatable }
            ?? (dividerID != nil && dividerCandidates.count == 1 ? dividerCandidates.first : nil)
        let isComplete = scan.isComplete && ((dividerID == nil && !tucking) || divider != nil)
        let others = readable.filter { !$0.isOwn }
        let titles = Dictionary(uniqueKeysWithValues: others.map { ($0.item.id, $0.title) })
        let bundleIDs = Dictionary(uniqueKeysWithValues: others.map { ($0.item.id, $0.bundleID) })
        var result = MenuBarLayout.trayItems(others.map(\.item), divider: divider?.item.frame,
                                             tucking: tucking, geometry: geometry, titles: titles, bundleIDs: bundleIDs)
        let returnedIDs = Set(result.map(\.id))
        for entry in others where returnedIDs.contains(entry.item.id) && entry.isActivatable {
            elements[entry.item.id] = entry.element
        }
        var retainedIDs: Set<String> = []
        if !isComplete {
            let retained = previousItems.filter {
                !returnedIDs.contains($0.id) && !scan.invalidatedIDs.contains($0.id)
            }
            retainedIDs = Set(retained.map(\.id))
            result += retained
            // Preserve the tray's hidden / tucked / visible order.
            result = [TrayPlacement.hiddenByMacOS, .tucked, .visible].flatMap { placement in
                result.filter { $0.placement == placement }.sorted { $0.frame.minX < $1.frame.minX }
            }
        }
        previousItems = result
        return TrayScan(items: result, isComplete: isComplete, retainedIDs: retainedIDs,
                        invalidatedIDs: scan.invalidatedIDs, canTuck: isComplete && divider != nil)
    }

    private func clearInventory() {
        elements.removeAll()
        previousItems.removeAll()
        identities.reset()
    }

    public func activate(_ id: String) async -> Bool {
        guard isTrusted() else { clearInventory(); return false }
        guard let element = elements[id] else { return false }
        return Self.performActivation { perform(element, $0) }
    }

    static func performActivation(_ perform: (String) -> AXError) -> Bool {
        if perform(kAXPressAction) == .success { return true }
        return perform(kAXShowMenuAction) == .success
    }
}
