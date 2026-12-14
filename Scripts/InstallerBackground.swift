import AppKit

let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 320,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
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
try canvas.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
