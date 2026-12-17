import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
let fm = FileManager.default
let iconsetURL = outputICNS.deletingLastPathComponent().appendingPathComponent("AppIcon.iconset", isDirectory: true)
try? fm.removeItem(at: iconsetURL)
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let cgSize = CGSize(width: size, height: size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )
    guard let rep, let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let rect = CGRect(origin: .zero, size: cgSize)
    let inset = rect.insetBy(dx: CGFloat(size) * 0.06, dy: CGFloat(size) * 0.06)
    let radius = CGFloat(size) * 0.22

    let bgPath = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)
    let gradient = NSGradient(
        starting: NSColor(calibratedWhite: 0.12, alpha: 1.0),
        ending: NSColor(calibratedWhite: 0.04, alpha: 1.0)
    )
    gradient?.draw(in: bgPath, angle: -90)

    NSColor.white.withAlphaComponent(0.22).setStroke()
    bgPath.lineWidth = max(1, CGFloat(size) * 0.02)
    bgPath.stroke()

    let circleSize = CGFloat(size) * 0.48
    let circleRect = CGRect(
        x: (CGFloat(size) - circleSize) / 2,
        y: (CGFloat(size) - circleSize) / 2,
        width: circleSize,
        height: circleSize
    )
    let circle = NSBezierPath(ovalIn: circleRect)
    NSColor(calibratedWhite: 0.96, alpha: 1.0).setFill()
    circle.fill()

    // Bolt glyph inside circle
    let cx = CGFloat(size) / 2
    let cy = CGFloat(size) / 2
    let s = CGFloat(size) * 0.15
    let bolt = NSBezierPath()
    bolt.move(to: CGPoint(x: cx + s * 0.18, y: cy + s * 1.05))
    bolt.line(to: CGPoint(x: cx - s * 0.65, y: cy - s * 0.08))
    bolt.line(to: CGPoint(x: cx - s * 0.05, y: cy - s * 0.08))
    bolt.line(to: CGPoint(x: cx - s * 0.22, y: cy - s * 1.05))
    bolt.line(to: CGPoint(x: cx + s * 0.65, y: cy + s * 0.12))
    bolt.line(to: CGPoint(x: cx + s * 0.05, y: cy + s * 0.12))
    bolt.close()
    NSColor(calibratedWhite: 0.06, alpha: 1.0).setFill()
    bolt.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in specs {
    if let data = renderIcon(size: px) {
        try data.write(to: iconsetURL.appendingPathComponent(filename))
    }
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetURL.path, "-o", outputICNS.path]
try proc.run()
proc.waitUntilExit()
try? fm.removeItem(at: iconsetURL)
exit(proc.terminationStatus)
