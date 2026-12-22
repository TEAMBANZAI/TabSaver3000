// Draws the icon: a floppy disk whose label is a small browser window with tabs.
// Usage: make_icon <output.iconset>
import AppKit

func color(_ hex: Int) -> CGColor {
    CGColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw(_ c: CGContext, size: CGFloat) {
    let scale = size / 1024
    c.scaleBy(x: scale, y: scale)
    c.translateBy(x: 512, y: 512)
    func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
        CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
    func fill(_ rect: CGRect, _ hex: Int, radius: CGFloat = 0) {
        c.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        c.setFillColor(color(hex))
        c.fillPath()
    }

    // Tile
    let tile = CGPath(roundedRect: box(-412, -412, 412, 412), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale, color: CGColor(gray: 0, alpha: 0.35))
    c.addPath(tile)
    c.setFillColor(color(0x5B2BD9))
    c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(tile)
    c.clip()
    let shades = CGGradient(colorsSpace: nil, colors: [color(0x9B5CFF), color(0x3A1C9C)] as CFArray, locations: nil)!
    c.drawLinearGradient(shades, start: CGPoint(x: -200, y: 412), end: CGPoint(x: 200, y: -412),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()

    // Disk, with its corner cut off. The thick outline rounds the other corners.
    let d: CGFloat = 256, cut: CGFloat = 92
    c.beginPath()
    c.addLines(between: [CGPoint(x: -d, y: -d), CGPoint(x: d, y: -d), CGPoint(x: d, y: d - cut),
                         CGPoint(x: d - cut, y: d), CGPoint(x: -d, y: d)])
    c.closePath()
    c.setFillColor(color(0xFFF6EC))
    c.setStrokeColor(color(0xFFF6EC))
    c.setLineWidth(56)
    c.setLineJoin(.round)
    c.drawPath(using: .fillStroke)

    // Shutter
    fill(box(-150, 92, 120, 284), 0xFF6B4A)
    fill(box(36, 126, 84, 250), 0xFFF6EC, radius: 10)

    // Label: two tabs on top of a page
    fill(box(-206, -60, -36, 44), 0x3A1C9C, radius: 30)
    fill(box(-16, -60, 124, 32), 0xB79BFF, radius: 28)
    fill(box(-206, -240, 206, -8), 0x3A1C9C, radius: 30)
    fill(box(-206, -60, -146, -8), 0x3A1C9C)

    if size >= 128 {
        let text = NSAttributedString(string: "3000", attributes: [
            .font: NSFont.systemFont(ofSize: 126, weight: .black), .foregroundColor: NSColor.white])
        let line = CTLineCreateWithAttributedString(text)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        c.textPosition = CGPoint(x: -width / 2, y: -170)
        CTLineDraw(line, c)
    }
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale
        let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c, size: CGFloat(px))
        let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: out.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
