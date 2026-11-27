import AppKit
import ApplicationServices
import IslandCore

/// Reads menu bar status items through the Accessibility API (Milestone 0, spike B).
/// Needs the Accessibility permission; without it `scan` returns nil and callers fall back to defaults.
public actor MenuBarScanner {
    public struct Snapshot: Sendable {
        public let items: [MenuBarItemFrame]
        /// Right edge of the frontmost app's menus (left of the notch), if readable.
        public let appMenusMaxX: CGFloat?
    }

    public init() {}

    public func scan(geometry: NotchGeometry) -> Snapshot? {
        guard AXIsProcessTrusted() else { return nil }
        let primaryHeight = CGFloat(CGDisplayBounds(CGMainDisplayID()).height)
        var items: [MenuBarItemFrame] = []
        for app in NSWorkspace.shared.runningApplications {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.2)
            for (i, el) in Self.children(of: ax, attribute: "AXExtrasMenuBar").enumerated() {
                guard let frame = Self.frame(of: el, primaryHeight: primaryHeight) else { continue }
                let title = Self.string(el, kAXTitleAttribute) ?? Self.string(el, kAXDescriptionAttribute) ?? ""
                let owner = app.localizedName ?? app.bundleIdentifier ?? "?"
                items.append(MenuBarItemFrame(id: "\(app.bundleIdentifier ?? owner)#\(i)", owner: owner, frame: frame,
                                              isOverflowButton: owner == "MenuBarAgent" && title.localizedCaseInsensitiveContains("hidden")))
            }
        }
        var menusMaxX: CGFloat?
        if let front = NSWorkspace.shared.frontmostApplication {
            let ax = AXUIElementCreateApplication(front.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.2)
            menusMaxX = Self.children(of: ax, attribute: kAXMenuBarAttribute)
                .compactMap { Self.frame(of: $0, primaryHeight: primaryHeight)?.maxX }
                .filter { $0 <= geometry.notchRect.minX + 1 }   // ignore menus pushed past the notch
                .max()
        }
        return Snapshot(items: items, appMenusMaxX: menusMaxX)
    }

    private static func value(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
    }
    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        guard let v = value(el, attr), CFGetTypeID(v) == CFStringGetTypeID() else { return nil }
        return (v as! String).isEmpty ? nil : (v as! String)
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
