// Draws the Tribar app icon: three bars on a rounded square. Usage: make-icon <output.iconset>
import AppKit

func draw(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.09
    let body = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGradient(colors: [NSColor(calibratedRed: 0.36, green: 0.42, blue: 0.98, alpha: 1),
                        NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.42, alpha: 1)])?.draw(in: shape, angle: -90)
    // Top bar (menu bar), middle card (switcher), bottom bar (taskbar).
    let bars: [(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, alpha: CGFloat)] = [
        (0.20, 0.705, 0.60, 0.075, 0.95),
        (0.30, 0.405, 0.40, 0.210, 0.70),
        (0.20, 0.225, 0.60, 0.095, 0.95),
    ]
    for bar in bars {
        let rect = NSRect(x: body.minX + body.width * bar.x, y: body.minY + body.height * bar.y,
                          width: body.width * bar.w, height: body.height * bar.h)
        let radius = min(rect.height / 2, body.width * 0.045)
        NSColor.white.withAlphaComponent(bar.alpha).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Tribar.iconset"
try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    guard let data = draw(size: points * scale) else { fatalError("could not draw \(name)") }
    try data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
}
