// Draws the ReviewLens app icon and writes a 1024x1024 PNG.
// Usage: swift scripts/make-icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

// 1. Background tile (macOS icon grid: 824pt tile centered in 1024 canvas)
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
ctx.saveGState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 28
shadow.set()
rgb(60, 50, 140).setFill()
tilePath.fill()
ctx.restoreGState()

ctx.saveGState()
tilePath.addClip()
NSGradient(colors: [rgb(124, 92, 255), rgb(64, 110, 240), rgb(30, 160, 220)])!
    .draw(in: tile, angle: -60)
// subtle top highlight
NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
    .draw(in: NSRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2), angle: -90)
ctx.restoreGState()

// 2. Code document with diff lines
let doc = NSRect(x: 230, y: 250, width: 440, height: 540)
ctx.saveGState()
let docShadow = NSShadow()
docShadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
docShadow.shadowOffset = NSSize(width: 0, height: -10)
docShadow.shadowBlurRadius = 24
docShadow.set()
NSColor.white.setFill()
NSBezierPath(roundedRect: doc, xRadius: 44, yRadius: 44).fill()
ctx.restoreGState()

struct DiffRow { let kind: Int; let indent: CGFloat; let length: CGFloat } // 0 ctx, 1 add, -1 del
let rows: [DiffRow] = [
    .init(kind: 0, indent: 0, length: 250),
    .init(kind: 0, indent: 40, length: 200),
    .init(kind: -1, indent: 40, length: 240),
    .init(kind: 1, indent: 40, length: 270),
    .init(kind: 1, indent: 80, length: 180),
    .init(kind: 0, indent: 40, length: 150),
    .init(kind: 0, indent: 0, length: 90),
]
let rowH: CGFloat = 44, gap: CGFloat = 22
var y = doc.maxY - 70 - rowH
for r in rows {
    let band = NSRect(x: doc.minX + 18, y: y - 9, width: doc.width - 36, height: rowH + 18)
    if r.kind != 0 {
        (r.kind > 0 ? rgb(52, 199, 89, 0.18) : rgb(255, 69, 58, 0.16)).setFill()
        NSBezierPath(roundedRect: band, xRadius: 14, yRadius: 14).fill()
        // +/- marker
        let mx = doc.minX + 44, my = y + rowH / 2
        let marker = NSBezierPath()
        marker.lineWidth = 10
        marker.lineCapStyle = .round
        marker.move(to: NSPoint(x: mx - 13, y: my)); marker.line(to: NSPoint(x: mx + 13, y: my))
        if r.kind > 0 { marker.move(to: NSPoint(x: mx, y: my - 13)); marker.line(to: NSPoint(x: mx, y: my + 13)) }
        (r.kind > 0 ? rgb(40, 170, 80) : rgb(230, 60, 50)).setStroke()
        marker.stroke()
    }
    let color: NSColor = r.kind > 0 ? rgb(40, 170, 80) : r.kind < 0 ? rgb(230, 60, 50) : rgb(170, 175, 195)
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: doc.minX + 80 + r.indent, y: y + 10, width: r.length, height: rowH - 20),
                 xRadius: 12, yRadius: 12).fill()
    y -= rowH + gap
}

// 3. Magnifying glass over the changed lines
let center = NSPoint(x: 640, y: 430)
let radius: CGFloat = 150
ctx.saveGState()
let lensShadow = NSShadow()
lensShadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
lensShadow.shadowOffset = NSSize(width: 0, height: -10)
lensShadow.shadowBlurRadius = 22
lensShadow.set()
// handle
let handle = NSBezierPath()
handle.lineWidth = 64
handle.lineCapStyle = .round
let dir = CGFloat(-45) * .pi / 180
handle.move(to: NSPoint(x: center.x + cos(dir) * (radius + 20), y: center.y + sin(dir) * (radius + 20)))
handle.line(to: NSPoint(x: center.x + cos(dir) * (radius + 120), y: center.y + sin(dir) * (radius + 120)))
rgb(40, 36, 80).setStroke()
handle.stroke()
// rim
let rimRect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
let rim = NSBezierPath(ovalIn: rimRect)
rim.lineWidth = 40
rgb(255, 255, 255).setStroke()
rim.stroke()
ctx.restoreGState()
// glass tint + sparkle
NSColor.white.withAlphaComponent(0.28).setFill()
NSBezierPath(ovalIn: rimRect.insetBy(dx: 20, dy: 20)).fill()
let ring = NSBezierPath(ovalIn: rimRect)
ring.lineWidth = 40
rgb(255, 204, 0).setStroke()
ring.lineWidth = 14
ring.stroke()

// sparkle (AI hint) inside lens
func sparkle(at c: NSPoint, r: CGFloat) {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: c.x, y: c.y + r))
    p.curve(to: NSPoint(x: c.x + r, y: c.y), controlPoint1: NSPoint(x: c.x + r * 0.15, y: c.y + r * 0.15), controlPoint2: NSPoint(x: c.x + r * 0.15, y: c.y + r * 0.15))
    p.curve(to: NSPoint(x: c.x, y: c.y - r), controlPoint1: NSPoint(x: c.x + r * 0.15, y: c.y - r * 0.15), controlPoint2: NSPoint(x: c.x + r * 0.15, y: c.y - r * 0.15))
    p.curve(to: NSPoint(x: c.x - r, y: c.y), controlPoint1: NSPoint(x: c.x - r * 0.15, y: c.y - r * 0.15), controlPoint2: NSPoint(x: c.x - r * 0.15, y: c.y - r * 0.15))
    p.curve(to: NSPoint(x: c.x, y: c.y + r), controlPoint1: NSPoint(x: c.x - r * 0.15, y: c.y + r * 0.15), controlPoint2: NSPoint(x: c.x - r * 0.15, y: c.y + r * 0.15))
    p.close()
    p.fill()
}
rgb(255, 176, 0).setFill()
sparkle(at: NSPoint(x: center.x + 10, y: center.y + 20), r: 70)
sparkle(at: NSPoint(x: center.x + 80, y: center.y + 85), r: 30)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
