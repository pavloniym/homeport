import AppKit

let work = URL(fileURLWithPath: CommandLine.arguments[1])
let header = NSImage(contentsOf: work.appendingPathComponent("banner.png"))!
let hint = "Перетащите Homeport в папку «Программы»" as NSString
let blue = NSColor(srgbRed: 0.14, green: 0.42, blue: 0.78, alpha: 1)
let label = NSColor(srgbRed: 0.12, green: 0.20, blue: 0.35, alpha: 1)

for scale in 1...2 {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: 398 * scale,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = NSSize(width: 600, height: 398)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    NSColor(srgbRed: 0.928, green: 0.953, blue: 0.99, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 600, height: 398).fill()
    header.draw(in: NSRect(x: 0, y: 252, width: 600, height: 146))
    let style: [NSAttributedString.Key: Any] = [.foregroundColor: label, .font: NSFont.systemFont(ofSize: 16, weight: .medium)]
    hint.draw(at: NSPoint(x: (600 - hint.size(withAttributes: style).width) / 2, y: 205), withAttributes: style)
    blue.setStroke()
    let arrow = NSBezierPath()
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 4
    arrow.move(to: NSPoint(x: 268, y: 126))
    arrow.line(to: NSPoint(x: 332, y: 126))
    arrow.move(to: NSPoint(x: 318, y: 140))
    arrow.line(to: NSPoint(x: 332, y: 126))
    arrow.line(to: NSPoint(x: 318, y: 112))
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let name = scale == 1 ? "install.png" : "install@2x.png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: work.appendingPathComponent(name))
}
