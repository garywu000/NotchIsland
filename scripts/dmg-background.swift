// Draws the installer window's backdrop in the product page's language: black, one faint studio light
// from the top, the island at the top edge, and a quiet arrow from the app to Applications.
// Usage: swift scripts/dmg-background.swift <out.png> <scale>   (make-dmg.sh joins 1x and 2x into a TIFF)
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let scale = Double(args[2]) else {
    FileHandle.standardError.write("usage: dmg-background.swift <out.png> <scale>\n".data(using: .utf8)!)
    exit(2)
}
let size = CGSize(width: 640, height: 400)   // keep in sync with make-dmg.sh's window bounds and icon positions
let appCenter = CGPoint(x: 170, y: 205), applicationsCenter = CGPoint(x: 470, y: 205)   // top-left origin, like Finder

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
// Flip to top-left coordinates so positions match Finder's.
ctx.translateBy(x: 0, y: size.height)
ctx.scaleBy(x: 1, y: -1)

// Background and studio light.
NSColor.black.setFill()
CGRect(origin: .zero, size: size).fill()
let light = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                       colors: [NSColor(white: 1, alpha: 0.10).cgColor, NSColor(white: 1, alpha: 0).cgColor] as CFArray,
                       locations: [0, 1])!
ctx.saveGState()
ctx.scaleBy(x: 1.6, y: 1)
ctx.drawRadialGradient(light, startCenter: CGPoint(x: size.width / 2 / 1.6, y: 0), startRadius: 0,
                       endCenter: CGPoint(x: size.width / 2 / 1.6, y: 0), endRadius: 300, options: [])
ctx.restoreGState()

// The island at the top edge, with a soft blue glow below it.
let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [NSColor(red: 0.04, green: 0.52, blue: 1, alpha: 0.22).cgColor,
                               NSColor(red: 0.04, green: 0.52, blue: 1, alpha: 0).cgColor] as CFArray,
                      locations: [0, 1])!
ctx.saveGState()
ctx.scaleBy(x: 2.4, y: 1)
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: size.width / 2 / 2.4, y: 30), startRadius: 0,
                       endCenter: CGPoint(x: size.width / 2 / 2.4, y: 30), endRadius: 70, options: [])
ctx.restoreGState()
let island = CGRect(x: size.width / 2 - 104, y: -1, width: 208, height: 38)
let path = NSBezierPath()
let r: CGFloat = 15
path.move(to: CGPoint(x: island.minX, y: island.minY))
path.line(to: CGPoint(x: island.maxX, y: island.minY))
path.line(to: CGPoint(x: island.maxX, y: island.maxY - r))
path.appendArc(withCenter: CGPoint(x: island.maxX - r, y: island.maxY - r), radius: r, startAngle: 0, endAngle: 90)
path.line(to: CGPoint(x: island.minX + r, y: island.maxY))
path.appendArc(withCenter: CGPoint(x: island.minX + r, y: island.maxY - r), radius: r, startAngle: 90, endAngle: 180)
path.close()
NSColor.black.setFill()
path.fill()
NSColor(white: 1, alpha: 0.14).setStroke()
path.lineWidth = 1
path.stroke()

func draw(_ text: String, size pt: CGFloat, weight: NSFont.Weight, color: NSColor, centerX: CGFloat, top: CGFloat, kern: CGFloat = 0) {
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: pt, weight: weight), .foregroundColor: color, .kern: kern]
    let s = NSAttributedString(string: text, attributes: attrs)
    let w = s.size().width
    ctx.saveGState()
    // Text draws upright in a flipped context only through a flipped NSGraphicsContext.
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    s.draw(at: CGPoint(x: centerX - w / 2, y: top))
    NSGraphicsContext.restoreGraphicsState()
    ctx.restoreGState()
}

// Inside the island: a green dot and a short label, like a live activity.
NSColor(red: 0.19, green: 0.82, blue: 0.35, alpha: 1).setFill()
NSBezierPath(ovalIn: CGRect(x: island.minX + 22, y: 14, width: 9, height: 9)).fill()
draw("Ready to install", size: 12.5, weight: .semibold, color: NSColor(white: 0.96, alpha: 1), centerX: size.width / 2 + 8, top: 10.5)

// Headline.
draw("Put the notch to work.", size: 22, weight: .semibold, color: NSColor(white: 0.96, alpha: 1), centerX: size.width / 2, top: 68, kern: -0.5)

// Arrow from the app to Applications: a short dotted run ending in a chevron.
let y = appCenter.y
let from = appCenter.x + 78, to = applicationsCenter.x - 78
NSColor(white: 1, alpha: 0.32).setFill()
var x = from
while x < to - 16 {
    NSBezierPath(ovalIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)).fill()
    x += 12
}
let chevron = NSBezierPath()
chevron.move(to: CGPoint(x: to - 12, y: y - 8))
chevron.line(to: CGPoint(x: to - 3, y: y))
chevron.line(to: CGPoint(x: to - 12, y: y + 8))
chevron.lineWidth = 2.4
chevron.lineCapStyle = .round
chevron.lineJoinStyle = .round
NSColor(white: 1, alpha: 0.55).setStroke()
chevron.stroke()

// Instructions under the icons (Finder draws the icon labels themselves).
draw("Drag Notch Island into Applications, then open it from Launchpad or Spotlight.",
     size: 12.5, weight: .regular, color: NSColor(red: 0.525, green: 0.525, blue: 0.545, alpha: 1),
     centerX: size.width / 2, top: 340)

NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: args[1]))
