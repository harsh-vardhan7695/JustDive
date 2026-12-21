// Renders the JustDive app icon (a water orb with a diving wave) into an .iconset.
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let inset = s * 0.09
    let tile = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: s * 0.2, cornerHeight: s * 0.2, transform: nil)
    // Deep-water tile.
    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [CGColor(red: 0.05, green: 0.20, blue: 0.33, alpha: 1), CGColor(red: 0.02, green: 0.05, blue: 0.11, alpha: 1)] as CFArray,
                        locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])
    // Orb.
    let c = CGPoint(x: s / 2, y: s / 2)
    let r = s * 0.27
    let orb = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    ctx.saveGState()
    ctx.addEllipse(in: orb); ctx.clip()
    let og = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [CGColor(red: 0.45, green: 0.98, blue: 1.0, alpha: 1), CGColor(red: 0.05, green: 0.40, blue: 0.70, alpha: 1)] as CFArray,
                        locations: [0, 1])!
    ctx.drawRadialGradient(og, startCenter: CGPoint(x: c.x - r * 0.35, y: c.y + r * 0.4), startRadius: 0, endCenter: c, endRadius: r * 1.2, options: [])
    // Wave.
    let wave = CGMutablePath()
    wave.move(to: CGPoint(x: c.x - r, y: c.y - r))
    for i in 0...60 {
        let x = c.x - r + CGFloat(i) / 60 * r * 2
        let y = c.y - r * 0.05 + sin(CGFloat(i) / 60 * .pi * 2.6) * r * 0.16
        wave.addLine(to: CGPoint(x: x, y: y))
    }
    wave.addLine(to: CGPoint(x: c.x + r, y: c.y - r)); wave.closeSubpath()
    ctx.addPath(wave)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.30)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addEllipse(in: orb)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55)); ctx.setLineWidth(max(1, s * 0.012)); ctx.strokePath()
    // Diver's arrow: dropping into the orb.
    let a = CGMutablePath()
    let top = c.y + r + s * 0.07
    a.move(to: CGPoint(x: c.x, y: top))
    a.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.25))
    ctx.addPath(a)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95)); ctx.setLineWidth(s * 0.035); ctx.setLineCap(.round); ctx.strokePath()
    let head = CGMutablePath()
    head.move(to: CGPoint(x: c.x - s * 0.06, y: c.y + r * 0.25 + s * 0.06))
    head.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.25))
    head.addLine(to: CGPoint(x: c.x + s * 0.06, y: c.y + r * 0.25 + s * 0.06))
    ctx.addPath(head); ctx.strokePath()
    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
