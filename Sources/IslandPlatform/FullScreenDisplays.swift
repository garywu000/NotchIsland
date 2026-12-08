import AppKit

/// A fullscreen Space stays fullscreen when focus moves to a different display. The Space query
/// also covers the letterboxed mode macOS uses for some apps on screens with a camera housing.
public enum FullScreenDisplays {
    private typealias Connection = @convention(c) () -> UInt32
    private typealias CopySpaces = @convention(c) (UInt32) -> Unmanaged<CFArray>?
    static let spaces: (@Sendable () -> [[String: Any]]?)? = {
        guard let handle = dlopen(nil, RTLD_LAZY) else { return nil }
        defer { dlclose(handle) }
        guard let connection = dlsym(handle, "_CGSDefaultConnection"),
              let copy = dlsym(handle, "CGSCopyManagedDisplaySpaces") else { return nil }
        let getConnection = unsafeBitCast(connection, to: Connection.self)
        let copySpaces = unsafeBitCast(copy, to: CopySpaces.self)
        return { copySpaces(getConnection())?.takeRetainedValue() as? [[String: Any]] }
    }()

    static func displayUUID(_ id: CGDirectDisplayID) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    static func managedDisplay(in spaces: [[String: Any]], uuid: String?, isMain: Bool,
                               separateSpaces: Bool) -> [String: Any]? {
        spaces.first {
            guard let name = $0["Display Identifier"] as? String else { return false }
            return name == uuid || (name == "Main" && (isMain || !separateSpaces))
        }
    }

    public struct Request: Sendable {
        private let displays: [CGDirectDisplayID]
        private let frontPID: pid_t?
        private let main: CGDirectDisplayID
        private let separateSpaces: Bool

        @MainActor
        public init(displays: [CGDirectDisplayID]) {
            self.displays = displays
            frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            main = CGMainDisplayID()
            separateSpaces = NSScreen.screensHaveSeparateSpaces
        }

        public func current() -> Set<CGDirectDisplayID> {
            let managed = spaces?() ?? []
            var full: Set<CGDirectDisplayID> = []
            var remaining: [CGDirectDisplayID: CGRect] = [:]
            for id in displays {
                let space = managedDisplay(in: managed, uuid: displayUUID(id), isMain: id == main,
                                           separateSpaces: separateSpaces)?["Current Space"] as? [String: Any]
                if space?["type"] as? Int == 4 { full.insert(id) }
                else { remaining[id] = CGDisplayBounds(id) }
            }
            // The public fallback also detects borderless full-display video on an ordinary desktop.
            // Only ask WindowServer for the window list when a display still needs that fallback.
            guard !remaining.isEmpty, let frontPID,
                  let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]] else { return full }
            for window in windows where !remaining.isEmpty {
                guard window[kCGWindowLayer as String] as? Int == 0,
                      window[kCGWindowOwnerPID as String] as? pid_t == frontPID,
                      let rect = window[kCGWindowBounds as String] as? NSDictionary,
                      let bounds = CGRect(dictionaryRepresentation: rect)
                else { continue }
                for (id, target) in remaining where Self.fillsDisplay(bounds, target: target) {
                    full.insert(id)
                    remaining.removeValue(forKey: id)
                }
            }
            return full
        }

        private static func fillsDisplay(_ bounds: CGRect, target: CGRect) -> Bool {
            abs(bounds.minX - target.minX) < 1 && abs(bounds.minY - target.minY) < 1
                && abs(bounds.width - target.width) < 1 && abs(bounds.height - target.height) < 1
        }
    }

    @MainActor
    public static func current(for screens: [NSScreen]) -> Set<CGDirectDisplayID> {
        Request(displays: screens.map(\.displayID)).current()
    }
}

public extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
