import AppKit

// PRIVATE API (SkyLight / CoreGraphics Services). Used by open-source notch apps so their window stays
// fixed while desktops slide during a three-finger Space swipe, like hardware. If Apple changes it,
// `StickySpace.attach` simply does nothing and the panel behaves like a normal all-Spaces window.
private typealias CGSConnectionID = UInt32
private typealias CGSSpaceID = UInt64
@_silgen_name("_CGSDefaultConnection") private func _CGSDefaultConnection() -> CGSConnectionID
@_silgen_name("CGSSpaceCreate") private func CGSSpaceCreate(_ cid: CGSConnectionID, _ flag: Int, _ options: NSDictionary?) -> CGSSpaceID
@_silgen_name("CGSSpaceDestroy") private func CGSSpaceDestroy(_ cid: CGSConnectionID, _ space: CGSSpaceID)
@_silgen_name("CGSSpaceSetAbsoluteLevel") private func CGSSpaceSetAbsoluteLevel(_ cid: CGSConnectionID, _ space: CGSSpaceID, _ level: Int)
@_silgen_name("CGSAddWindowsToSpaces") private func CGSAddWindowsToSpaces(_ cid: CGSConnectionID, _ windows: NSArray, _ spaces: NSArray)
@_silgen_name("CGSShowSpaces") private func CGSShowSpaces(_ cid: CGSConnectionID, _ spaces: NSArray)
@_silgen_name("CGSHideSpaces") private func CGSHideSpaces(_ cid: CGSConnectionID, _ spaces: NSArray)

/// A private window-server space that sits above every desktop and never slides.
@MainActor
public final class StickySpace {
    private let connection = _CGSDefaultConnection()
    private let space: CGSSpaceID

    public init() {
        space = CGSSpaceCreate(connection, 0x1, nil)
        CGSSpaceSetAbsoluteLevel(connection, space, 100)
        CGSShowSpaces(connection, [space] as NSArray)
    }

    public func attach(_ window: NSWindow) {
        CGSAddWindowsToSpaces(connection, [window.windowNumber] as NSArray, [space] as NSArray)
    }

    deinit {
        let (c, s) = (connection, space)
        CGSHideSpaces(c, [s] as NSArray)
        CGSSpaceDestroy(c, s)
    }
}
