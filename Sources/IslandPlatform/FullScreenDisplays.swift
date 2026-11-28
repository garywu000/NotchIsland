import AppKit

/// A fullscreen Space stays fullscreen when focus moves to a different display. The Space query
/// also covers the letterboxed mode macOS uses for some apps on screens with a camera housing.
@MainActor
public enum FullScreenDisplays {
    private typealias Connection = @convention(c) () -> UInt32
    private typealias CopySpaces = @convention(c) (UInt32) -> Unmanaged<CFArray>?
    private static let spaces: (() -> [[String: Any]]?)? = {
        guard let handle = dlopen(nil, RTLD_LAZY) else { return nil }
        defer { dlclose(handle) }
        guard let connection = dlsym(handle, "_CGSDefaultConnection"),
              let copy = dlsym(handle, "CGSCopyManagedDisplaySpaces") else { return nil }
        let getConnection = unsafeBitCast(connection, to: Connection.self)
        let copySpaces = unsafeBitCast(copy, to: CopySpaces.self)
        return { copySpaces(getConnection())?.takeRetainedValue() as? [[String: Any]] }
    }()

    public static func current(for screens: [NSScreen]) -> Set<CGDirectDisplayID> {
        let managed = spaces?() ?? []
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let bounds = windows.compactMap { window -> CGRect? in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  window[kCGWindowOwnerPID as String] as? pid_t == frontPID,
                  let rect = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: rect)
        }
        let main = CGMainDisplayID()
        return Set(screens.compactMap { screen in
            let id = screen.displayID
            let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
            let identifier = uuid.map { CFUUIDCreateString(nil, $0) as String }
            let space = managed.first {
                guard let name = $0["Display Identifier"] as? String else { return false }
                return name == identifier || (name == "Main" && (id == main || !NSScreen.screensHaveSeparateSpaces))
            }?["Current Space"] as? [String: Any]
            if space?["type"] as? Int == 4 { return id }
            // Public fallback, also detects borderless full-display video on an ordinary desktop.
            let target = CGDisplayBounds(id)
            return bounds.contains(where: {
                abs($0.minX - target.minX) < 1 && abs($0.minY - target.minY) < 1 &&
                abs($0.width - target.width) < 1 && abs($0.height - target.height) < 1
            }) ? id : nil
        })
    }
}

public extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
