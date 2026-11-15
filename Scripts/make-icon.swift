// Draws the Margin app icon (no assets needed) and writes an .iconset.
// macOS style: a continuous-corner squircle on the 1024 grid (824 pt body, soft drop shadow), lit from above;
// a cream manuscript page with a red margin rule and a handwritten mark in the margin, and a white pencil.
//   swift Scripts/make-icon.swift build/AppIcon.iconset && iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}

/// Apple-style continuous corners: a superellipse-ish rounded rect.
func squircle(_ r: NSRect, radius: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    let k: CGFloat = 1.28 * radius        // longer, smoother corner transition than a circular arc
    let c: CGFloat = 0.62                 // control-point tension
    p.move(to: NSPoint(x: r.minX + k, y: r.minY))
    p.line(to: NSPoint(x: r.maxX - k, y: r.minY))
    p.curve(to: NSPoint(x: r.maxX, y: r.minY + k), controlPoint1: NSPoint(x: r.maxX - k * (1 - c), y: r.minY), controlPoint2: NSPoint(x: r.maxX, y: r.minY + k * (1 - c)))
    p.line(to: NSPoint(x: r.maxX, y: r.maxY - k))
    p.curve(to: NSPoint(x: r.maxX - k, y: r.maxY), controlPoint1: NSPoint(x: r.maxX, y: r.maxY - k * (1 - c)), controlPoint2: NSPoint(x: r.maxX - k * (1 - c), y: r.maxY))
    p.line(to: NSPoint(x: r.minX + k, y: r.maxY))
    p.curve(to: NSPoint(x: r.minX, y: r.maxY - k), controlPoint1: NSPoint(x: r.minX + k * (1 - c), y: r.maxY), controlPoint2: NSPoint(x: r.minX, y: r.maxY - k * (1 - c)))
    p.line(to: NSPoint(x: r.minX, y: r.minY + k))
    p.curve(to: NSPoint(x: r.minX + k, y: r.minY), controlPoint1: NSPoint(x: r.minX, y: r.minY + k * (1 - c)), controlPoint2: NSPoint(x: r.minX + k * (1 - c), y: r.minY))
    p.close()
    return p
}

func withShadow(_ blur: CGFloat, _ dy: CGFloat, _ alpha: CGFloat, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowBlurRadius = blur; sh.shadowOffset = NSSize(width: 0, height: -dy); sh.shadowColor = NSColor(white: 0, alpha: alpha)
    sh.set(); body()
    NSGraphicsContext.restoreGraphicsState()
}

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let u = s / 1024                      // design units: the 1024 grid
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high

    // Body: 824 × 824 centred, a little higher than centre like Apple's grid; deep ink blue, lit from the top.
    let body = NSRect(x: 100 * u, y: 112 * u, width: 824 * u, height: 824 * u)
    let shape = squircle(body, radius: 185 * u)
    withShadow(28 * u, 12 * u, 0.32) { rgb(0x1B2A6B).setFill(); shape.fill() }
    NSGradient(colors: [rgb(0x4C7DF0), rgb(0x2B4FC4), rgb(0x1A2F86)], atLocations: [0, 0.55, 1], colorSpace: .sRGB)!.draw(in: shape, angle: -90)
    // Soft top glow and a hairline highlight on the rim.
    NSGraphicsContext.saveGraphicsState(); shape.addClip()
    NSGradient(colors: [NSColor(white: 1, alpha: 0.22), NSColor(white: 1, alpha: 0)])!
        .draw(fromCenter: NSPoint(x: body.midX, y: body.maxY + 40 * u), radius: 0, toCenter: NSPoint(x: body.midX, y: body.maxY + 40 * u), radius: 620 * u, options: [])
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 1, alpha: 0.18).setStroke(); shape.lineWidth = 2 * u; shape.stroke()

    // The page, tilted a little, floating above the body.
    NSGraphicsContext.saveGraphicsState()
    let t = NSAffineTransform(); t.translateX(by: 505 * u, yBy: 520 * u); t.rotate(byDegrees: -5); t.concat()
    let page = NSRect(x: -215 * u, y: -285 * u, width: 430 * u, height: 570 * u)
    let pagePath = NSBezierPath(roundedRect: page, xRadius: 26 * u, yRadius: 26 * u)
    withShadow(40 * u, 22 * u, 0.38) { rgb(0xFBF8F1).setFill(); pagePath.fill() }
    NSGradient(colors: [rgb(0xFFFDF8), rgb(0xF3EEE3)])!.draw(in: pagePath, angle: -90)
    // Margin rule.
    rgb(0xE5484D, 0.85).setFill()
    NSBezierPath(rect: NSRect(x: page.minX + 92 * u, y: page.minY + 26 * u, width: 5 * u, height: page.height - 52 * u)).fill()
    // Text lines, the third one struck through.
    let widths: [CGFloat] = [270, 250, 262, 238, 270, 180]
    for (i, w) in widths.enumerated() {
        let y = page.maxY - (104 + CGFloat(i) * 66) * u
        rgb(0xC9C2B4).setFill()
        NSBezierPath(roundedRect: NSRect(x: page.minX + 128 * u, y: y, width: w * u, height: 20 * u), xRadius: 10 * u, yRadius: 10 * u).fill()
    }
    // A proofreader's check mark in the margin, next to the struck line.
    let ink = NSBezierPath()
    let my = page.maxY - (104 + 2 * 66) * u + 10 * u
    ink.move(to: NSPoint(x: page.minX + 30 * u, y: my + 4 * u))
    ink.curve(to: NSPoint(x: page.minX + 50 * u, y: my - 20 * u), controlPoint1: NSPoint(x: page.minX + 38 * u, y: my - 4 * u), controlPoint2: NSPoint(x: page.minX + 44 * u, y: my - 14 * u))
    ink.curve(to: NSPoint(x: page.minX + 80 * u, y: my + 36 * u), controlPoint1: NSPoint(x: page.minX + 58 * u, y: my - 2 * u), controlPoint2: NSPoint(x: page.minX + 68 * u, y: my + 22 * u))
    ink.lineWidth = 10 * u; ink.lineCapStyle = .round; ink.lineJoinStyle = .round
    rgb(0xE5484D).setStroke(); ink.stroke()
    // Red strike through line 3.
    let sy = page.maxY - (104 + 2 * 66) * u + 10 * u
    let strike = NSBezierPath(); strike.move(to: NSPoint(x: page.minX + 118 * u, y: sy - 2 * u)); strike.line(to: NSPoint(x: page.minX + 404 * u, y: sy + 4 * u))
    strike.lineWidth = 11 * u; strike.lineCapStyle = .round; rgb(0xE5484D).setStroke(); strike.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // The pencil: white, glossy, lying diagonally across the lower right with its tip on the page.
    NSGraphicsContext.saveGraphicsState()
    let p = NSAffineTransform(); p.translateX(by: 575 * u, yBy: 455 * u); p.rotate(byDegrees: -38); p.concat()
    let len = 430 * u, w = 60 * u
    let barrel = NSBezierPath(roundedRect: NSRect(x: 0, y: -w / 2, width: len, height: w), xRadius: w / 2, yRadius: w / 2)
    withShadow(30 * u, 20 * u, 0.40) { rgb(0xF4F5F7).setFill(); barrel.fill() }
    NSGradient(colors: [rgb(0xFFFFFF), rgb(0xE9EBEF), rgb(0xC9CDD5)], atLocations: [0, 0.45, 1], colorSpace: .sRGB)!.draw(in: barrel, angle: 90)
    // Flat end cap band.
    rgb(0xD5D9E0).setFill(); NSBezierPath(rect: NSRect(x: len - 40 * u, y: -w / 2, width: 4 * u, height: w)).fill()
    // Sharpened tip.
    let cone = NSBezierPath()
    cone.move(to: NSPoint(x: 0, y: -w / 2 + 3 * u)); cone.line(to: NSPoint(x: -92 * u, y: 0)); cone.line(to: NSPoint(x: 0, y: w / 2 - 3 * u)); cone.close()
    NSGradient(colors: [rgb(0xF0E2CB), rgb(0xD9C29E)])!.draw(in: cone, angle: 90)
    let lead = NSBezierPath()
    lead.move(to: NSPoint(x: -64 * u, y: -9 * u)); lead.line(to: NSPoint(x: -92 * u, y: 0)); lead.line(to: NSPoint(x: -64 * u, y: 9 * u)); lead.close()
    rgb(0x3A3D45).setFill(); lead.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128),
                   ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
