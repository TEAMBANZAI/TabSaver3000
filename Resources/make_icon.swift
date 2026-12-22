// Draws the icon: a mirror-image browser wheel with a floppy disk where the blue dot should be.
// Usage: make_icon <output.iconset>
import AppKit

func color(_ hex: Int) -> CGColor {
    CGColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw(_ c: CGContext, size: CGFloat) {
    c.scaleBy(x: size / 1024, y: size / 1024)
    c.translateBy(x: 512, y: 512)
    let R: CGFloat = 440, r: CGFloat = 220
    func point(_ radius: CGFloat, _ degrees: CGFloat) -> CGPoint {
        CGPoint(x: radius * cos(degrees * .pi / 180), y: radius * sin(degrees * .pi / 180))
    }
    func circle(_ radius: CGFloat) -> CGRect { CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2) }

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12 * size / 1024), blur: 28 * size / 1024,
                color: CGColor(gray: 0, alpha: 0.35))
    c.setFillColor(color(0xFFFFFF))
    c.fillEllipse(in: circle(R - 2))
    c.restoreGState()

    // Each blade runs along a tangent of the inner circle; r/R = 1/2 puts its tip 60° further round.
    for (start, fill) in [(CGFloat(-30), 0xE8453C), (90, 0xFBC116), (210, 0x2DA94F)] {
        c.beginPath()
        c.move(to: point(r, start))
        c.addLine(to: point(R, start + 60))
        c.addArc(center: .zero, radius: R, startAngle: (start + 60) * .pi / 180,
                 endAngle: (start + 180) * .pi / 180, clockwise: false)
        c.addLine(to: point(r, start + 120))
        c.addArc(center: .zero, radius: r, startAngle: (start + 120) * .pi / 180,
                 endAngle: start * .pi / 180, clockwise: true)
        c.closePath()
        c.setFillColor(color(fill))
        c.fillPath()
    }

    c.setFillColor(color(0xFFFFFF))
    c.fillEllipse(in: circle(r + 14))
    c.setFillColor(color(0x1A73E8))
    c.fillEllipse(in: circle(r - 28))

    // Floppy disk
    let d: CGFloat = 118, cut: CGFloat = 44
    c.beginPath()
    c.addLines(between: [CGPoint(x: -d, y: -d), CGPoint(x: d, y: -d), CGPoint(x: d, y: d - cut),
                         CGPoint(x: d - cut, y: d), CGPoint(x: -d, y: d)])
    c.closePath()
    c.setFillColor(color(0xFFFFFF))
    c.setStrokeColor(color(0xFFFFFF))
    c.setLineWidth(16)
    c.setLineJoin(.round)
    c.drawPath(using: .fillStroke)
    c.setFillColor(color(0x174EA6))
    c.fill(CGRect(x: -66, y: 38, width: 118, height: 88))       // shutter
    c.fill(CGRect(x: -86, y: -126, width: 172, height: 118))    // label
    c.setFillColor(color(0xFFFFFF))
    c.fill(CGRect(x: 8, y: 54, width: 28, height: 56))          // shutter window

    if size >= 128 {
        let text = NSAttributedString(string: "3000", attributes: [
            .font: NSFont.systemFont(ofSize: 58, weight: .black), .foregroundColor: NSColor.white])
        let line = CTLineCreateWithAttributedString(text)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        c.textPosition = CGPoint(x: -width / 2, y: -88)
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
