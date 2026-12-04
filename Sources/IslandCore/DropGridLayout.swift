import CoreGraphics

public struct DropGridLayout: Sendable, Equatable {
    public static let width: CGFloat = 480
    public static let tile = CGSize(width: 84, height: 72)
    public static let spacing: CGFloat = 8
    public static let columns = 5
    public static let topBand: CGFloat = 32
    public static let padding: CGFloat = 14

    private let count: Int

    public init(count: Int) {
        self.count = min(max(count, 0), 2 * Self.columns)
    }

    public var rows: Int { (count + Self.columns - 1) / Self.columns }

    public var height: CGFloat {
        Self.topBand + Self.padding * 2 + CGFloat(rows) * Self.tile.height
            + CGFloat(rows - 1) * Self.spacing + 18
    }

    public func frame(ofTile index: Int) -> CGRect {
        guard (0..<count).contains(index) else { return .null }
        let row = index / Self.columns
        let column = index % Self.columns
        let tiles = min(Self.columns, count - row * Self.columns)
        let rowWidth = CGFloat(tiles) * Self.tile.width + CGFloat(tiles - 1) * Self.spacing
        return CGRect(x: (Self.width - rowWidth) / 2 + CGFloat(column) * (Self.tile.width + Self.spacing),
                      y: Self.topBand + Self.padding + CGFloat(row) * (Self.tile.height + Self.spacing),
                      width: Self.tile.width, height: Self.tile.height)
    }

    public func hitTest(_ point: CGPoint) -> Int? {
        (0..<count).first { frame(ofTile: $0).contains(point) }
    }
}
