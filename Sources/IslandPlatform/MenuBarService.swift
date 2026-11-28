import AppKit
import ApplicationServices
import IslandCore

/// Menu bar tray and AX actions. AX elements are retained only on this actor.
public actor MenuBarService {
    private var elements: [String: AXUIElement] = [:]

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

    public func items(dividerID: String?, tucking: Bool, geometry: NotchGeometry) async -> [TrayItem]? {
        elements.removeAll()
        guard isTrusted(), let scan = scan(), isTrusted() else { return nil }
        let divider = scan.items.first { $0.isOwn && $0.item.id == dividerID }
            ?? (dividerID == nil ? nil : scan.items.first { $0.isOwn && $0.title == TuckDivider.dividerTitle })
        let others = scan.items.filter { !$0.isOwn }
        let titles = Dictionary(uniqueKeysWithValues: others.map { ($0.item.id, $0.title) })
        let bundleIDs = Dictionary(uniqueKeysWithValues: others.map { ($0.item.id, $0.bundleID) })
        let result = MenuBarLayout.trayItems(others.map(\.item), divider: divider?.item.frame,
                                             tucking: tucking, geometry: geometry, titles: titles, bundleIDs: bundleIDs)
        let returnedIDs = Set(result.map(\.id))
        for entry in others where returnedIDs.contains(entry.item.id) {
            elements[entry.item.id] = entry.element
        }
        return result
    }

    public func activate(_ id: String) async -> Bool {
        guard isTrusted() else { elements.removeAll(); return false }
        guard let element = elements[id] else { return false }
        return Self.performActivation { perform(element, $0) }
    }

    static func performActivation(_ perform: (String) -> AXError) -> Bool {
        if perform(kAXPressAction) == .success { return true }
        return perform(kAXShowMenuAction) == .success
    }
}
