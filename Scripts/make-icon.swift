// Draws the Margin app icon (no assets needed) and writes an .iconset.
import AppKit
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()
    let inset = s * 0.09, r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: r, xRadius: s * 0.2, yRadius: s * 0.2)
    NSGradient(colors: [NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1), NSColor(srgbRed: 0.16, green: 0.18, blue: 0.24, alpha: 1)])!.draw(in: path, angle: 90)
    // page
    let page = NSRect(x: r.minX + r.width * 0.22, y: r.minY + r.height * 0.14, width: r.width * 0.56, height: r.height * 0.72)
    NSColor(srgbRed: 0.96, green: 0.94, blue: 0.90, alpha: 1).setFill()
    NSBezierPath(roundedRect: page, xRadius: s * 0.03, yRadius: s * 0.03).fill()
    // margin line
    NSColor(srgbRed: 0.0, green: 0.47, blue: 0.83, alpha: 1).setFill()
    NSRect(x: page.minX + page.width * 0.16, y: page.minY, width: max(1, s * 0.012), height: page.height).fill()
    // text lines
    NSColor(srgbRed: 0.55, green: 0.55, blue: 0.58, alpha: 1).setFill()
    for i in 0..<6 {
        let y = page.maxY - page.height * (0.18 + CGFloat(i) * 0.12)
        let w = page.width * (i == 2 ? 0.5 : 0.62)
        NSBezierPath(roundedRect: NSRect(x: page.minX + page.width * 0.26, y: y, width: w, height: s * 0.022), xRadius: s * 0.01, yRadius: s * 0.01).fill()
    }
    // red strike-through
    NSColor(srgbRed: 0.95, green: 0.30, blue: 0.30, alpha: 1).setFill()
    let ly = page.maxY - page.height * 0.42 + s * 0.006
    NSBezierPath(roundedRect: NSRect(x: page.minX + page.width * 0.22, y: ly, width: page.width * 0.6, height: s * 0.028), xRadius: s * 0.012, yRadius: s * 0.012).fill()
    img.unlockFocus()
    let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
    return rep.representation(using: .png, properties: [:])!
}
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
