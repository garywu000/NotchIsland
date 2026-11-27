import AppKit
import IslandCore

public extension NotchGeometry {
    /// Geometry for a real screen; nil if it has no notch.
    @MainActor init?(screen: NSScreen) {
        self.init(screenFrame: screen.frame,
                  leftAuxRect: screen.auxiliaryTopLeftArea,
                  rightAuxRect: screen.auxiliaryTopRightArea,
                  safeAreaTop: screen.safeAreaInsets.top)
    }

    /// The built-in notched screen, if any.
    @MainActor static var builtIn: NotchGeometry? {
        NSScreen.screens.lazy.compactMap { NotchGeometry(screen: $0) }.first
    }
}
