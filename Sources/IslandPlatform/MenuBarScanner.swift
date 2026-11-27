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
    }

    public init() {}

    public func scan(geometry: NotchGeometry) -> Snapshot? {
        guard AXIsProcessTrusted() else { return nil }
        let primaryHeight = CGFloat(CGDisplayBounds(CGMainDisplayID()).height)
        var items: [MenuBarItemFrame] = []
        var complete = true
        for app in NSWorkspace.shared.runningApplications {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.2)
            guard let kids = Self.childrenChecked(of: ax, attribute: "AXExtrasMenuBar") else { complete = false; continue }
            for (i, el) in kids.enumerated() {
                guard let frame = Self.frame(of: el, primaryHeight: primaryHeight) else { complete = false; continue }
                let title = Self.string(el, kAXTitleAttribute) ?? Self.string(el, kAXDescriptionAttribute) ?? ""
                let owner = app.localizedName ?? app.bundleIdentifier ?? "?"
                items.append(MenuBarItemFrame(id: "\(app.bundleIdentifier ?? owner)#\(i)", owner: owner, frame: frame,
                                              isOverflowButton: owner == "MenuBarAgent" && title.localizedCaseInsensitiveContains("hidden")))
            }
        }
        return Snapshot(items: items, appMenusMaxX: frontmostMenusMaxX(geometry: geometry), isComplete: complete)
    }

    /// Right edge of the frontmost app's menus left of the notch. nil if ANY menu frame can't be read,
    /// so callers never under-estimate the occupied space (Codex r2 #2). Fast: one app only.
    public func frontmostMenusMaxX(geometry: NotchGeometry) -> CGFloat? {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let primaryHeight = CGFloat(CGDisplayBounds(CGMainDisplayID()).height)
        let ax = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.2)
        guard let menus = Self.childrenChecked(of: ax, attribute: kAXMenuBarAttribute) else { return nil }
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
    private static func childrenChecked(of el: AXUIElement, attribute: String) -> [AXUIElement]? {
        var bar: CFTypeRef?
        switch AXUIElementCopyAttributeValue(el, attribute as CFString, &bar) {
        case .success: break
        case .noValue, .attributeUnsupported, .notImplemented: return []
        default: return nil   // timeout, cannot complete, API disabled…
        }
        guard let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        var kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids) == .success,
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
