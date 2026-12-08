import CoreGraphics

public enum OpenMode: Sendable, Equatable { case hover, pinned }

public enum ExpandedTab: String, Sendable, CaseIterable { case now, menuBar, shelf, clipboard, mirror, notes, audio
    public static let visibleTabs: [Self] = [.now, .clipboard, .shelf, .menuBar]
}

public enum IslandPresentation: Sendable, Equatable {
    case idle
    case anticipation(compactUnderneath: Bool)
    case compact
    case dropTarget
    case transient(TransientKind)
    case expanded(OpenMode, ExpandedTab)
}

public enum CompactStyle: Sendable, Equatable {
    case wings(leading: CGFloat, trailing: CGFloat)
    case chin
}

public struct IslandShapeSpec: Sendable, Equatable {
    public var frame: CGRect
    public var bottomRadius: CGFloat
    public var earRadius: CGFloat

    public init(frame: CGRect, bottomRadius: CGFloat, earRadius: CGFloat) {
        self.frame = frame
        self.bottomRadius = bottomRadius
        self.earRadius = earRadius
    }
}

public enum IslandLayout {
    public static let bluetoothWingWidth: CGFloat = 34

    /// Equal space for the device and battery on either side of the camera or the floating pill's center.
    public static func bluetoothWingWidth(for geometry: NotchGeometry) -> CGFloat {
        let notch = geometry.notchRect
        let screen = geometry.screenFrame
        return max(0, min(bluetoothWingWidth, notch.minX - screen.minX, screen.maxX - notch.maxX))
    }

    /// A privacy-only indicator gets short, equal wings, or sits below the camera when one side is crowded.
    public static func privacyCompactStyle(leftRoom: CGFloat, rightRoom: CGFloat, dotCount: Int) -> CompactStyle {
        let needed = max(22, CGFloat(dotCount) * 9 + 7)
        let wing = min(max(28, needed), leftRoom, rightRoom)
        return wing >= needed ? .wings(leading: wing, trailing: wing) : .chin
    }

    // Reserve equal space for the two utility groups even when only one is visible.
    public static let tabUtilityWidth: CGFloat = 30
    public static let tabUtilityHeight: CGFloat = 26
    public static let promotedNotesWidth: CGFloat = 30   // icon-only, same as its neighbours (M7 QA)
    public static let tabUtilitySpacing: CGFloat = 4
    public static let tabUtilityInset: CGFloat = 12
    public static var tabRowSideReservation: CGFloat {
        tabUtilityInset + tabUtilityWidth + tabUtilitySpacing + promotedNotesWidth
    }

    /// Target shape in screen coordinates, with its top edge at the screen top.
    public static func spec(for p: IslandPresentation, geometry: NotchGeometry,
                            compactStyle: CompactStyle, stretch: CGFloat = 0,
                            expandedHeight: CGFloat = 170, dropTileCount: Int = 1) -> IslandShapeSpec {
        let notch = geometry.notchRect
        let screen = geometry.screenFrame
        var shape = IslandShapeSpec(frame: notch, bottomRadius: 10, earRadius: 0)

        switch p {
        case .idle:
            break
        case .compact:
            shape.earRadius = 8
            switch compactStyle {
            case let .wings(leading, trailing):
                shape.frame = CGRect(x: notch.minX - leading, y: notch.minY,
                                     width: notch.width + leading + trailing, height: notch.height)
                // Tight wings (crowded menu bar): a softer top flare keeps clear of the next icon.
                if min(leading, trailing) > 0, max(leading, trailing) < 28 { shape.earRadius = 5 }
            case .chin:
                shape.frame.size.height += 22
                shape.bottomRadius = 16
            }
        case let .anticipation(compactUnderneath):
            shape = spec(for: compactUnderneath ? .compact : .idle, geometry: geometry,
                         compactStyle: compactStyle)
            shape.frame.origin.x -= 8
            shape.frame.size.width += 16
            shape.frame.size.height += 7
            shape.earRadius = 8
        case let .transient(kind):
            // Width per kind (design review #3): 224 for volume/brightness/input source, 272 otherwise.
            let width = kind == .bluetooth ? notch.width + 2 * bluetoothWingWidth(for: geometry) : kind.islandWidth
            shape.frame.origin.x = notch.midX - width / 2
            shape.frame.size = CGSize(width: width, height: notch.height + kind.extraHeight)
            shape.bottomRadius = kind.bottomRadius
            shape.earRadius = 8
        case .dropTarget:
            if dropTileCount > 1 {
                shape.frame.origin.x = notch.midX - DropGridLayout.width / 2
                shape.frame.size = CGSize(width: DropGridLayout.width, height: DropGridLayout(count: dropTileCount).height)
                shape.bottomRadius = 28   // concentric with the 14 pt tiles inside 14 pt padding
                shape.earRadius = 8
            } else {
                // The single-action fallback stays within the notch width.
                shape.frame.size.height += 88
                shape.bottomRadius = 20
            }
        case .expanded:
            // Height is content-driven in M2 (176–272 pt, Gemini design review #1); the app sets it.
            shape = IslandShapeSpec(frame: CGRect(x: notch.midX - 240, y: screen.maxY - expandedHeight,
                                                   width: 480, height: expandedHeight),
                                    bottomRadius: 28, earRadius: 8)
        }

        if shape.frame.width > screen.width {
            shape.frame.origin.x = screen.minX
            shape.frame.size.width = screen.width
        }
        shape.frame.size.height += stretch
        if geometry.isFloating {
            shape.earRadius = 0
            shape.bottomRadius = min(28, shape.frame.height / 2)
            if p == .dropTarget, dropTileCount <= 1 { shape.frame = CGRect(x: notch.midX - 90, y: 0, width: 180, height: shape.frame.height) }
        }
        shape.frame.origin.y = notch.maxY - shape.frame.height
        return shape
    }
}

public extension NotchGeometry {
    /// Room for compact wings between the notch and the neighbouring menu bar items.
    func compactStyle(leftMaxX: CGFloat?, rightMinX: CGFloat?, padding: CGFloat = 12,
                      preferredWing: CGFloat = 67.5, minimumWing: CGFloat = 36) -> CompactStyle {
        let leftRoom = leftMaxX.map { notchRect.minX - $0 - padding } ?? preferredWing
        let rightRoom = rightMinX.map { $0 - notchRect.maxX - padding } ?? preferredWing

        func wingWidth(_ room: CGFloat) -> CGFloat {
            let width = min(preferredWing, room)
            return width >= minimumWing ? width : 0
        }

        let leading = wingWidth(leftRoom)
        let trailing = wingWidth(rightRoom)
        return leading == 0 && trailing == 0 ? .chin : .wings(leading: leading, trailing: trailing)
    }
}
