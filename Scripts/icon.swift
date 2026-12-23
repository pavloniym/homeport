import AppKit

// Draw directly at each iconset resolution to keep small sizes sharp.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: image)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(pixels) / 100, y: CGFloat(pixels) / 100)
        let base = NSBezierPath(roundedRect: NSRect(x: 8, y: 8, width: 84, height: 84), xRadius: 19, yRadius: 19)
        let navy = NSColor(srgbRed: 0.06, green: 0.14, blue: 0.29, alpha: 1)
        let blue = NSColor(srgbRed: 0.18, green: 0.49, blue: 0.78, alpha: 1)
        let gold = NSColor(srgbRed: 1, green: 0.82, blue: 0.46, alpha: 1)
        NSGradient(starting: navy, ending: blue)!.draw(in: base, angle: -65)
        base.addClip()
        func polygon(_ points: [(Int, Int)], _ color: NSColor) {
            let path = NSBezierPath()
            for (index, point) in points.enumerated() {
                let p = NSPoint(x: point.0, y: point.1)
                if index == 0 { path.move(to: p) } else { path.line(to: p) }
            }
            path.close()
            color.setFill()
            path.fill()
        }
        polygon([(0, 68), (50, 59), (100, 68), (100, 41), (50, 55), (0, 41)], gold.withAlphaComponent(0.55))
        polygon([(32, 64), (50, 78), (68, 64)], .white)
        polygon([(40, 62), (60, 62), (60, 52), (40, 52)], gold)
        polygon([(35, 54), (65, 54), (65, 50), (35, 50)], navy)
        polygon([(40, 50), (60, 50), (65, 20), (35, 20)], .white)
        polygon([(39, 43), (61, 43), (62, 36), (38, 36)], .systemOrange)
        polygon([(47, 21), (47, 30), (53, 30), (53, 21)], navy)
        polygon([(0, 21), (22, 23), (43, 26), (82, 20), (100, 24), (100, 0), (0, 0)], navy)
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try image.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
    }
}
