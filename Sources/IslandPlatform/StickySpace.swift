import AppKit

// PRIVATE API (SkyLight / CoreGraphics Services), used by open-source notch apps so their window stays
// fixed while desktops slide during a three-finger Space swipe, like hardware.
// Every symbol is resolved at runtime: if any is missing, or the space can't be created, `StickySpace()`
// returns nil and the panel keeps its public all-Spaces behaviour. Nothing is linked directly, so a macOS
// update that removes these can't stop the app from launching.

private typealias CGSConnectionID = UInt32
private typealias CGSSpaceID = UInt64

private struct CGSFunctions {
    typealias DefaultConnection = @convention(c) () -> CGSConnectionID
    typealias SpaceCreate = @convention(c) (CGSConnectionID, Int, CFDictionary?) -> CGSSpaceID
    typealias SpaceDestroy = @convention(c) (CGSConnectionID, CGSSpaceID) -> Void
    typealias SetLevel = @convention(c) (CGSConnectionID, CGSSpaceID, Int) -> Void
    typealias Windows = @convention(c) (CGSConnectionID, CFArray, CFArray) -> Void
    typealias Spaces = @convention(c) (CGSConnectionID, CFArray) -> Void
    typealias CopySpaces = @convention(c) (CGSConnectionID, Int, CFArray) -> Unmanaged<CFArray>?

    let defaultConnection: DefaultConnection
    let create: SpaceCreate
    let destroy: SpaceDestroy
    let setLevel: SetLevel
    let addWindows: Windows
    let removeWindows: Windows
    let show: Spaces
    let hide: Spaces
    let copySpaces: CopySpaces

    init?() {
        guard let h = dlopen(nil, RTLD_NOW) else { return nil }
        defer { dlclose(h) }   // the process image stays loaded; this just drops our reference
        func sym<T>(_ name: String, _: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: T.self) } }
        guard let dc = sym("_CGSDefaultConnection", DefaultConnection.self),
              let cr = sym("CGSSpaceCreate", SpaceCreate.self),
              let de = sym("CGSSpaceDestroy", SpaceDestroy.self),
              let sl = sym("CGSSpaceSetAbsoluteLevel", SetLevel.self),
              let aw = sym("CGSAddWindowsToSpaces", Windows.self),
              let rw = sym("CGSRemoveWindowsFromSpaces", Windows.self),
              let sh = sym("CGSShowSpaces", Spaces.self),
              let hi = sym("CGSHideSpaces", Spaces.self),
              let cs = sym("CGSCopySpacesForWindows", CopySpaces.self)
        else { return nil }
        (defaultConnection, create, destroy, setLevel, addWindows, removeWindows, show, hide, copySpaces) = (dc, cr, de, sl, aw, rw, sh, hi, cs)
    }
}

/// A private window-server space that sits above every desktop and never slides.
@MainActor
public final class StickySpace {
    private let f: CGSFunctions
    private let connection: CGSConnectionID
    private let space: CGSSpaceID
    private var windows: [Int] = []
    private var invalidated = false

    public init?() {
        guard let f = CGSFunctions() else { return nil }
        let connection = f.defaultConnection()
        guard connection != 0 else { return nil }
        let space = f.create(connection, 0x1, nil)
        guard space != 0 else { return nil }
        self.f = f
        self.connection = connection
        self.space = space
        f.setLevel(connection, space, 100)
        f.show(connection, [space] as CFArray)
    }

    /// Moves the window into the space and checks the window server actually did it (Codex r2 #4).
    /// Returns false (and leaves the window as it was) if it didn't.
    @discardableResult
    public func attach(_ window: NSWindow) -> Bool {
        let n = window.windowNumber
        guard !invalidated, n > 0 else { return false }
        if windows.contains(n) { return true }
        f.addWindows(connection, [n] as CFArray, [space] as CFArray)
        // All-spaces mask: lower masks (e.g. 0x7) hide custom spaces and report nothing (probed on macOS 27).
        let copied = f.copySpaces(connection, 0xFFFF, [n] as CFArray)?.takeRetainedValue()
        let spaces = (copied as? [NSNumber]) ?? []
        guard spaces.contains(where: { $0.uint64Value == space }) else {
            f.removeWindows(connection, [n] as CFArray, [space] as CFArray)
            return false
        }
        windows.append(n)
        return true
    }

    /// Removes our windows and destroys the space. Safe to call more than once.
    public func invalidate() {
        guard !invalidated else { return }
        invalidated = true
        if !windows.isEmpty { f.removeWindows(connection, windows as CFArray, [space] as CFArray) }
        windows.removeAll()
        f.hide(connection, [space] as CFArray)
        f.destroy(connection, space)
    }
}
