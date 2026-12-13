import AppKit
import ApplicationServices
import IslandCore

/// Reads menu bar status items through the Accessibility API (Milestone 0, spike B).
/// Needs the Accessibility permission; without it `scan` returns nil and callers fall back to defaults.
public actor MenuBarScanner {
    public struct Snapshot: Sendable {
        public let items: [MenuBarItemFrame]
        /// Right edge of the frontmost app's menus (left of the notch); nil if unreadable.
        public let appMenusMaxX: CGFloat?
        /// False if any app's status items couldn't be fully read (timeout, missing frame). Callers must
        /// then not trust the gaps as free space (Codex review M1 #2).
        public let isComplete: Bool
        public let incompleteAppCount: Int
        public let unreadableFrameCount: Int
        public let unavailableBackgroundCount: Int
        public let incompleteReasons: [String: Int]
    }

    // AX references stay with the actor performing the scan. Only value snapshots cross actors.
    struct StatusItem {
        var item: MenuBarItemFrame
        let element: AXUIElement
        let title: String
        let bundleID: String?
        let isOwn: Bool
        var hasStableIdentifier = true
        var isActivatable = true
    }

    struct StatusScan {
        var items: [StatusItem] = []
        var incompleteAppCount = 0
        var unreadableFrameCount = 0
        var unavailableBackgroundCount = 0
        var incompleteReasons: [String: Int] = [:]
        var invalidatedIDs: Set<String> = []
        var hasAmbiguousIdentities = false
        // nil is used by synthetic scans that cannot report per-process availability.
        var unavailablePIDs: Set<pid_t>?

        func mayBeMissing(_ entry: StatusItem) -> Bool {
            guard !isComplete else { return false }
            guard let unavailablePIDs else { return true }
            var pid: pid_t = 0
            guard AXUIElementGetPid(entry.element, &pid) == .success else { return true }
            return unavailablePIDs.contains(pid)
        }

        var isComplete: Bool {
            incompleteAppCount == 0 && unreadableFrameCount == 0 && !hasAmbiguousIdentities
        }
    }

    /// Only a unique AX identifier from a known bundle is durable across launches.
    /// Other identities are scoped to this tracker and matched using live AX references.
    struct IdentityTracker {
        private var previous: [String: [StatusItem]] = [:]
        private var duplicateIdentifiers: Set<String> = []

        mutating func reset() { previous.removeAll() }

        mutating func resolve(_ raw: StatusScan) -> StatusScan {
            var scan = raw
            scan.items = []
            let groups = Dictionary(grouping: raw.items, by: { $0.item.id })
            var next: [String: [StatusItem]] = [:]
            for (base, entries) in groups {
                let old = previous[base] ?? []
                let unique = entries.allSatisfy { entry in
                    raw.items.filter { CFEqual($0.element, entry.element) }.count == 1
                }
                let missingPrevious = old.contains { entry in
                    raw.mayBeMissing(entry) && !entries.contains { CFEqual($0.element, entry.element) }
                }
                if entries.contains(where: \.hasStableIdentifier)
                    && (entries.count > 1 || !unique || missingPrevious) {
                    duplicateIdentifiers.insert(base)
                }
                let durable = entries.count == 1 && entries[0].hasStableIdentifier
                    && !duplicateIdentifiers.contains(base)
                // A changed group can represent an index reassignment by the AX provider.
                // Invalidate the whole fallback group instead of guessing which icon survived.
                let sameGroup = unique && entries.count == old.count && entries.allSatisfy { entry in
                    old.filter { CFEqual($0.element, entry.element) }.count == 1
                }
                var resolved: [StatusItem] = []
                for var entry in entries {
                    if durable {
                        entry.item.id = base
                    } else if sameGroup, let match = old.first(where: { CFEqual($0.element, entry.element) }),
                              match.item.id != base {
                        entry.item.id = match.item.id
                    } else {
                        entry.item.id = "session:\(UUID().uuidString)"
                    }
                    entry.isActivatable = unique
                    resolved.append(entry)
                }
                if !unique { scan.hasAmbiguousIdentities = true }
                scan.invalidatedIDs.formUnion(Set(old.map(\.item.id)).subtracting(resolved.map(\.item.id)))
                next[base] = resolved
                scan.items.append(contentsOf: resolved)
            }
            for (base, entries) in previous where groups[base] == nil {
                let retained = entries.filter { entry in
                    // A live reference now appearing under a different identity cannot
                    // also represent the old row, even in a partial scan.
                    raw.mayBeMissing(entry) && !raw.items.contains { CFEqual($0.element, entry.element) }
                }
                scan.invalidatedIDs.formUnion(Set(entries.map(\.item.id)).subtracting(retained.map(\.item.id)))
                if !retained.isEmpty { next[base] = retained }
            }
            scan.invalidatedIDs.formUnion(duplicateIdentifiers)
            previous = next
            return scan
        }
    }

    private var identities = IdentityTracker()
    private let collectStatusItems: @Sendable () -> StatusScan?

    public init() {
        collectStatusItems = Self.scanStatusItems
    }

    init(collectStatusItems: @escaping @Sendable () -> StatusScan?) {
        self.collectStatusItems = collectStatusItems
    }

    public func scan(geometry: NotchGeometry) -> Snapshot? {
        guard !Task.isCancelled else { return nil }
        let raw = collectStatusItems()
        guard !Task.isCancelled else { return nil }
        guard let raw else { identities.reset(); return nil }
        let scan = identities.resolve(raw)
        return Snapshot(items: scan.items.map(\.item).filter { !$0.frame.isNull }, appMenusMaxX: frontmostMenusMaxX(geometry: geometry),
                        isComplete: scan.isComplete,
                        incompleteAppCount: scan.incompleteAppCount, unreadableFrameCount: scan.unreadableFrameCount,
                        unavailableBackgroundCount: scan.unavailableBackgroundCount, incompleteReasons: scan.incompleteReasons)
    }

    static func scanStatusItems() -> StatusScan? {
        guard !Task.isCancelled, AXIsProcessTrusted() else { return nil }
        let primaryHeight = CGFloat(CGDisplayBounds(CGMainDisplayID()).height)
        var scan = StatusScan(unavailablePIDs: [])
        for app in NSWorkspace.shared.runningApplications {
            guard !Task.isCancelled else { return nil }
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.2)
            var error = AXError.success
            guard let kids = Self.childrenChecked(of: ax, attribute: "AXExtrasMenuBar", error: &error) else {
                if app.isTerminated { continue }
                // Record background AX failures separately, but keep the scan incomplete:
                // system agents can expose status items even with a prohibited activation policy.
                if Self.isUnavailableBackgroundProcess(policy: app.activationPolicy, error: error) {
                    scan.unavailableBackgroundCount += 1
                }
                scan.incompleteAppCount += 1
                scan.unavailablePIDs?.insert(app.processIdentifier)
                scan.incompleteReasons["policy=\(app.activationPolicy.rawValue), AX=\(error.rawValue)", default: 0] += 1
                continue
            }
            let owner = app.localizedName ?? app.bundleIdentifier ?? "?"
            let isOwn = app.processIdentifier == ProcessInfo.processInfo.processIdentifier
            var identityReadFailed = false
            for el in kids {
                guard !Task.isCancelled else { return nil }
                var identifierError = AXError.success
                let identifier = Self.string(el, kAXIdentifierAttribute, error: &identifierError)
                guard Self.isIdentityAttributeReadable(identifierError) else {
                    identityReadFailed = true
                    continue
                }
                var titleError = AXError.success
                let axTitle = Self.string(el, kAXTitleAttribute, error: &titleError)
                guard identifier != nil || Self.isIdentityAttributeReadable(titleError) else {
                    identityReadFailed = true
                    continue
                }
                let title = axTitle ?? Self.string(el, kAXDescriptionAttribute) ?? ""
                let baseID = Self.statusItemID(owner: app.bundleIdentifier ?? owner, identifier: identifier,
                                               title: axTitle, index: 0)
                let frame = Self.frame(of: el, primaryHeight: primaryHeight)
                if frame == nil { scan.unreadableFrameCount += 1 }
                // Include unreadable items in identity matching so a duplicate cannot masquerade
                // as a unique identifier simply because its frame was unavailable.
                let item = MenuBarItemFrame(id: baseID, owner: owner, frame: frame ?? .null,
                                            isOverflowButton: owner == "MenuBarAgent" && title.localizedCaseInsensitiveContains("Show Hidden Menu Bar Items"))
                scan.items.append(StatusItem(item: item, element: el, title: title, bundleID: app.bundleIdentifier,
                                             isOwn: isOwn, hasStableIdentifier: identifier != nil && app.bundleIdentifier != nil))
            }
            if identityReadFailed {
                scan.incompleteAppCount += 1
                scan.unavailablePIDs?.insert(app.processIdentifier)
                scan.incompleteReasons["unreadable AX identity", default: 0] += 1
            }
        }
        return !Task.isCancelled && AXIsProcessTrusted() ? scan : nil
    }

    static func statusItemID(owner: String, identifier: String?, title: String?, index: Int) -> String {
        // Length-prefix the value so duplicate suffixes cannot collide with literal AX titles.
        if let identifier, !identifier.isEmpty { return "\(owner)#ax:\(identifier.utf8.count):\(identifier)" }
        if let title, !title.isEmpty { return "\(owner)#title:\(title.utf8.count):\(title)" }
        return "\(owner)#index:\(index)"
    }

    nonisolated static func isUnavailableBackgroundProcess(policy: NSApplication.ActivationPolicy, error: AXError) -> Bool {
        policy == .prohibited && (error == .cannotComplete || error == .invalidUIElement)
    }

    /// Right edge of the frontmost app's menus left of the notch. nil if ANY menu frame can't be read,
    /// so callers never under-estimate the occupied space (Codex r2 #2). Fast: one app only.
    /// Not isolated to the scanner, so it never waits behind a full status-item scan: after switching apps
    /// the left wing must follow the new app's menus right away.
    public nonisolated func frontmostMenusMaxX(geometry: NotchGeometry) -> CGFloat? {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let primaryHeight = CGFloat(CGDisplayBounds(CGMainDisplayID()).height)
        let ax = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.2)
        var error = AXError.success
        guard let menus = Self.childrenChecked(of: ax, attribute: kAXMenuBarAttribute, error: &error) else { return nil }
        var maxX: CGFloat? = nil
        for m in menus {
            guard let f = Self.frame(of: m, primaryHeight: primaryHeight) else { return nil }
            // On a notched bar, menus macOS pushed past the notch don't count; for the external pill every menu
            // does, a wide one crossing the middle included (Codex 0.9.0 sweep #14).
            if geometry.isFloating || f.maxX <= geometry.notchRect.minX + 1 { maxX = max(maxX ?? f.maxX, f.maxX) }
        }
        return maxX ?? (geometry.isFloating ? nil : geometry.screenFrame.minX)   // no menus: nothing to avoid
    }

    private static func value(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
    }
    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var error = AXError.success
        return string(el, attr, error: &error)
    }

    private static func string(_ el: AXUIElement, _ attr: String, error: inout AXError) -> String? {
        var value: CFTypeRef?
        error = AXUIElementCopyAttributeValue(el, attr as CFString, &value)
        guard error == .success else { return nil }
        guard let value, CFGetTypeID(value) == CFStringGetTypeID() else {
            error = .failure
            return nil
        }
        let string = value as! String
        return string.isEmpty ? nil : string
    }

    private static func isIdentityAttributeReadable(_ error: AXError) -> Bool {
        error == .success || error == .noValue || error == .attributeUnsupported || error == .notImplemented
    }
    /// Like `children`, but distinguishes "this app has no status items" ([]) from "couldn't read" (nil).
    private static func childrenChecked(of el: AXUIElement, attribute: String, error: inout AXError) -> [AXUIElement]? {
        var bar: CFTypeRef?
        error = AXUIElementCopyAttributeValue(el, attribute as CFString, &bar)
        switch error {
        case .success: break
        case .noValue, .attributeUnsupported, .notImplemented: return []
        default: return nil   // timeout, cannot complete, API disabled…
        }
        guard let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        var kids: CFTypeRef?
        // Once a menu bar exists, a failure to read its children is always incomplete.
        error = AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        guard error == .success,
              let kids, CFGetTypeID(kids) == CFArrayGetTypeID() else { return nil }
        let values = kids as! [AnyObject]
        guard values.allSatisfy({ CFGetTypeID($0) == AXUIElementGetTypeID() }) else { return nil }
        return values.map { $0 as! AXUIElement }
    }

    private static func children(of el: AXUIElement, attribute: String) -> [AXUIElement] {
        guard let bar = value(el, attribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let kids = value(bar as! AXUIElement, kAXChildrenAttribute), CFGetTypeID(kids) == CFArrayGetTypeID()
        else { return [] }
        return (kids as! [AnyObject]).compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }
    private static func frame(of el: AXUIElement, primaryHeight: CGFloat) -> CGRect? {
        // Read both coordinates in one IPC when the AX provider supports batch reads.
        var attributes: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(el, [kAXPositionAttribute, kAXSizeAttribute] as CFArray,
                                                          AXCopyMultipleAttributeOptions(rawValue: 0), &attributes)
        if error == .success, let values = attributes as? [AnyObject], values.count == 2,
           let frame = frame(position: values[0], size: values[1], primaryHeight: primaryHeight) {
            return frame
        }
        // Some providers expose these attributes only through individual reads.
        guard let position = value(el, kAXPositionAttribute), let size = value(el, kAXSizeAttribute) else { return nil }
        return frame(position: position, size: size, primaryHeight: primaryHeight)
    }

    private static func frame(position p: CFTypeRef, size s: CFTypeRef, primaryHeight: CGFloat) -> CGRect? {
        guard CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        guard pt.x.isFinite, pt.y.isFinite, sz.width.isFinite, sz.height.isFinite,
              sz.width >= 0, sz.height >= 0 else { return nil }
        return NotchGeometry.appKitFrame(fromAX: pt, size: sz, primaryScreenHeight: primaryHeight)
    }
}
