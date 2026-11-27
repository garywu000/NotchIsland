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

    let defaultConnection: DefaultConnection
    let create: SpaceCreate
    let destroy: SpaceDestroy
    let setLevel: SetLevel
    let addWindows: Windows
    let removeWindows: Windows
    let show: Spaces
    let hide: Spaces

    init?() {
        guard let h = dlopen(nil, RTLD_NOW) else { return nil }
        func sym<T>(_ name: String, _: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: T.self) } }
        guard let dc = sym("_CGSDefaultConnection", DefaultConnection.self),
              let cr = sym("CGSSpaceCreate", SpaceCreate.self),
              let de = sym("CGSSpaceDestroy", SpaceDestroy.self),
              let sl = sym("CGSSpaceSetAbsoluteLevel", SetLevel.self),
              let aw = sym("CGSAddWindowsToSpaces", Windows.self),
              let rw = sym("CGSRemoveWindowsFromSpaces", Windows.self),
              let sh = sym("CGSShowSpaces", Spaces.self),
              let hi = sym("CGSHideSpaces", Spaces.self)
        else { return nil }
        (defaultConnection, create, destroy, setLevel, addWindows, removeWindows, show, hide) = (dc, cr, de, sl, aw, rw, sh, hi)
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

    public func attach(_ window: NSWindow) {
        let n = window.windowNumber
        guard !invalidated, n > 0, !windows.contains(n) else { return }
        f.addWindows(connection, [n] as CFArray, [space] as CFArray)
        windows.append(n)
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
