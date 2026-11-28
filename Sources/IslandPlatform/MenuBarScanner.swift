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

    public init() {}

    public func scan(geometry: NotchGeometry) -> Snapshot? {
        guard AXIsProcessTrusted() else { return nil }
        let primaryHeight = CGFloat(CGDisplayBounds(CGMainDisplayID()).height)
        var items: [MenuBarItemFrame] = []
        var complete = true
        var incompleteAppCount = 0
        var unreadableFrameCount = 0
        var unavailableBackgroundCount = 0
        var incompleteReasons: [String: Int] = [:]
        for app in NSWorkspace.shared.runningApplications {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.2)
            var error = AXError.success
            guard let kids = Self.childrenChecked(of: ax, attribute: "AXExtrasMenuBar", error: &error) else {
                if app.isTerminated { continue }
                // Record background AX failures separately, but keep the scan incomplete:
                // system agents can expose status items even with a prohibited activation policy.
                if Self.isUnavailableBackgroundProcess(policy: app.activationPolicy, error: error) {
                    unavailableBackgroundCount += 1
                }
                complete = false
                incompleteAppCount += 1
                incompleteReasons["policy=\(app.activationPolicy.rawValue), AX=\(error.rawValue)", default: 0] += 1
                continue
            }
            for (i, el) in kids.enumerated() {
                guard let frame = Self.frame(of: el, primaryHeight: primaryHeight) else { complete = false; unreadableFrameCount += 1; continue }
                let title = Self.string(el, kAXTitleAttribute) ?? Self.string(el, kAXDescriptionAttribute) ?? ""
                let owner = app.localizedName ?? app.bundleIdentifier ?? "?"
                items.append(MenuBarItemFrame(id: "\(app.bundleIdentifier ?? owner)#\(i)", owner: owner, frame: frame,
                                              isOverflowButton: owner == "MenuBarAgent" && title.localizedCaseInsensitiveContains("Show Hidden Menu Bar Items")))
            }
        }
        return Snapshot(items: items, appMenusMaxX: frontmostMenusMaxX(geometry: geometry), isComplete: complete,
                        incompleteAppCount: incompleteAppCount, unreadableFrameCount: unreadableFrameCount,
                        unavailableBackgroundCount: unavailableBackgroundCount, incompleteReasons: incompleteReasons)
    }

    nonisolated static func isUnavailableBackgroundProcess(policy: NSApplication.ActivationPolicy, error: AXError) -> Bool {
        policy == .prohibited && (error == .cannotComplete || error == .invalidUIElement)
    }

    /// Right edge of the frontmost app's menus left of the notch. nil if ANY menu frame can't be read,
    /// so callers never under-estimate the occupied space (Codex r2 #2). Fast: one app only.
    public func frontmostMenusMaxX(geometry: NotchGeometry) -> CGFloat? {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let primaryHeight = CGFloat(CGDisplayBounds(CGMainDisplayID()).height)
        let ax = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.2)
        var error = AXError.success
        guard let menus = Self.childrenChecked(of: ax, attribute: kAXMenuBarAttribute, error: &error) else { return nil }
        var maxX: CGFloat = geometry.screenFrame.minX
        for m in menus {
            guard let f = Self.frame(of: m, primaryHeight: primaryHeight) else { return nil }
            if f.maxX <= geometry.notchRect.minX + 1 { maxX = max(maxX, f.maxX) }   // ignore menus past the notch
        }
        return maxX
    }

    private static func value(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
    }
    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        guard let v = value(el, attr), CFGetTypeID(v) == CFStringGetTypeID() else { return nil }
        return (v as! String).isEmpty ? nil : (v as! String)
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
        guard let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        var kids: CFTypeRef?
        // Once a menu bar exists, a failure to read its children is always incomplete.
        error = AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        guard error == .success,
              let kids, CFGetTypeID(kids) == CFArrayGetTypeID() else { return nil }
        return (kids as! [AnyObject]).compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }

    private static func children(of el: AXUIElement, attribute: String) -> [AXUIElement] {
        guard let bar = value(el, attribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let kids = value(bar as! AXUIElement, kAXChildrenAttribute), CFGetTypeID(kids) == CFArrayGetTypeID()
        else { return [] }
        return (kids as! [AnyObject]).compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }
    private static func frame(of el: AXUIElement, primaryHeight: CGFloat) -> CGRect? {
        guard let p = value(el, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = value(el, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return NotchGeometry.appKitFrame(fromAX: pt, size: sz, primaryScreenHeight: primaryHeight)
    }
}
