import AppKit

/// The menu bar icon: a screen with the island hanging from the middle of its top edge, so it reads as
/// "the notch" at a glance (the old plain capsule was hard to recognise — user report). A template image, so
/// macOS tints it for light and dark menu bars and for the highlighted state.
enum MenuBarIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 16), flipped: false) { _ in
            NSColor.black.set()
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.75, y: 1.75, width: 18.5, height: 12.5), xRadius: 3, yRadius: 3)
            screen.lineWidth = 1.5
            screen.stroke()
            // The island: flat where it meets the bezel, round underneath.
            let island = NSBezierPath()
            let left: CGFloat = 6, right: CGFloat = 16, top: CGFloat = 14.5, bottom: CGFloat = 9.6, r: CGFloat = 2.4
            island.move(to: NSPoint(x: left, y: top))
            island.line(to: NSPoint(x: left, y: bottom + r))
            island.appendArc(withCenter: NSPoint(x: left + r, y: bottom + r), radius: r, startAngle: 180, endAngle: 270)
            island.line(to: NSPoint(x: right - r, y: bottom))
            island.appendArc(withCenter: NSPoint(x: right - r, y: bottom + r), radius: r, startAngle: 270, endAngle: 360)
            island.line(to: NSPoint(x: right, y: top))
            island.close()
            island.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Notch Island"
        return image
    }
}
