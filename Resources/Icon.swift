import AppKit

// Draw the monochrome preview icon at every native resolution.
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let s = CGFloat(px)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: s / 1024, y: s / 1024)
        let square = NSBezierPath(
            roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 182, yRadius: 182)
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -15), blur: 23, color: NSColor.black.withAlphaComponent(0.22).cgColor)
        NSColor.white.setFill()
        square.fill()
        ctx.restoreGState()
        NSGradient(starting: NSColor(white: 0.89, alpha: 1), ending: .white)?.draw(in: square, angle: 90)
        for (i, h) in [155, 312, 472, 312, 155].enumerated() {
            let w: CGFloat = px < 64 ? 58 : 52
            let x = CGFloat(512 + (i - 2) * 104)
            let bar = NSBezierPath(
                roundedRect: NSRect(x: x - w / 2, y: 512 - CGFloat(h) / 2, width: w, height: CGFloat(h)),
                xRadius: w / 2, yRadius: w / 2)
            NSColor(white: 0.12, alpha: 1).setFill()
            bar.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
    }
}
