// Renders the app icon set from code: on the dark rounded square the
// other apps' icons share, a broom whose sweep leaves the frame as three
// strokes, with the sparkle of what it left clean, in one cool gradient, so
// the project needs no design tool to produce
// CleanAwayApp/Resources/Assets.xcassets/AppIcon.appiconset.
//
// Run once (or whenever the look changes):
//   swift scripts/generate-app-icon.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.first!).deletingLastPathComponent().deletingLastPathComponent()
let iconset = root.appendingPathComponent("CleanAwayApp/Resources/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// The point `radius` away from `center` at `degrees`, counterclockwise from the right.
func point(_ center: NSPoint, _ radius: CGFloat, _ degrees: CGFloat) -> NSPoint {
    let angle = degrees * .pi / 180
    return NSPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
}

func line(from: NSPoint, to: NSPoint, width: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.lineWidth = width
    path.lineCapStyle = .round
    path.move(to: from)
    path.line(to: to)
    return path
}

/// Drawn on a 1024-point canvas; every size is scaled down from it.
func drawIcon() {
    // macOS icon grid: the squircle occupies ~80% of the canvas, in the
    // same near-black as the other apps' icons.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    color(0x121214).setFill()
    NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185).fill()

    // The glyph is drawn a little larger and scaled about the middle, so
    // it keeps the same margin as the other apps' glyphs.
    let glyph = NSAffineTransform()
    glyph.translateX(by: 512, yBy: 512)
    glyph.scale(by: 0.9)
    glyph.translateX(by: -512, yBy: -512)

    // The broom, drawn upright, then leant over: handle, the band that
    // holds the bristles, the bristles' outline and two lines inside it.
    let lean = NSAffineTransform()
    lean.translateX(by: 610, yBy: 545)
    lean.rotate(byDegrees: -32)
    lean.translateX(by: -560, yBy: -520)
    let band = NSBezierPath(roundedRect: NSRect(x: 470, y: 470, width: 180, height: 56), xRadius: 22, yRadius: 22)
    band.lineWidth = 40
    let bristles = NSBezierPath()
    bristles.lineWidth = 40
    bristles.lineJoinStyle = .round
    bristles.move(to: NSPoint(x: 476, y: 470))
    bristles.line(to: NSPoint(x: 410, y: 250))
    bristles.curve(to: NSPoint(x: 710, y: 250), controlPoint1: NSPoint(x: 500, y: 226), controlPoint2: NSPoint(x: 620, y: 226))
    bristles.line(to: NSPoint(x: 644, y: 470))
    var strokes = [line(from: NSPoint(x: 560, y: 548), to: NSPoint(x: 560, y: 860), width: 44),
                   band, bristles,
                   line(from: NSPoint(x: 520, y: 430), to: NSPoint(x: 500, y: 290), width: 26),
                   line(from: NSPoint(x: 600, y: 430), to: NSPoint(x: 620, y: 290), width: 26)]
    strokes.forEach { $0.transform(using: lean as AffineTransform) }

    // The sweep: three strokes leaving to the left, ahead of the bristles.
    strokes += [line(from: NSPoint(x: 300, y: 450), to: NSPoint(x: 230, y: 450), width: 36),
                line(from: NSPoint(x: 290, y: 370), to: NSPoint(x: 150, y: 370), width: 36),
                line(from: NSPoint(x: 300, y: 290), to: NSPoint(x: 240, y: 290), width: 36)]

    // The sparkle where it has swept: a four-pointed star, filled.
    let star = NSBezierPath()
    let sparkle = NSPoint(x: 820, y: 300)
    for index in 0..<8 {
        let radius: CGFloat = index.isMultiple(of: 2) ? 84 : 20
        let corner = point(sparkle, radius, 90 + CGFloat(index) * 45)
        index == 0 ? star.move(to: corner) : star.line(to: corner)
    }
    star.close()
    strokes.forEach { $0.transform(using: glyph as AffineTransform) }
    star.transform(using: glyph as AffineTransform)

    // All of it white in a layer, then tinted with one cool gradient.
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext.current!.cgContext
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    NSColor.white.setStroke()
    NSColor.white.setFill()
    strokes.forEach { $0.stroke() }
    star.fill()
    NSGraphicsContext.current!.compositingOperation = .sourceIn
    NSGradient(colors: [color(0x99F6E4), color(0x0D9488)])!.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024), angle: -90)
    context.endTransparencyLayer()
    NSGraphicsContext.restoreGraphicsState()
}

var entries: [[String: String]] = []
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let pixels = points * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    entries.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
}
let contents: [String: Any] = ["images": entries, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: iconset.appendingPathComponent("Contents.json"))
print("Wrote \(entries.count) icons to \(iconset.path)")
