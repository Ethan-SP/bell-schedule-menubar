import AppKit

for scale in [1, 2] {
    let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: 320 * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(scale))
    transform.concat()
    NSColor(white: 0.96, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 600, height: 320).fill()
    func centered(_ text: NSString, y: CGFloat, size: CGFloat, color: NSColor) {
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .semibold),
                                                   .foregroundColor: color]
        let width = text.size(withAttributes: style).width
        text.draw(at: NSPoint(x: (600 - width) / 2, y: y), withAttributes: style)
    }
    centered("Install Bell Schedule", y: 256, size: 24, color: .darkGray)
    centered("→", y: 133, size: 54, color: .systemBlue)
    centered("Drag BellSchedule to Applications", y: 34, size: 16, color: .darkGray)
    NSGraphicsContext.current = nil
    canvas.size = NSSize(width: 600, height: 320)
    try canvas.representation(using: .tiff, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + (scale == 1 ? ".tiff" : "@2x.tiff")))
}
