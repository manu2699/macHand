// Draws the app icon: a white phone on a Finder-blue rounded square. Usage: swift make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels)
    let plate = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    NSGradient(colors: [NSColor(red: 0.30, green: 0.70, blue: 1.0, alpha: 1), NSColor(red: 0.0, green: 0.42, blue: 0.96, alpha: 1)])!
        .draw(in: NSBezierPath(roundedRect: plate, xRadius: s * 0.18, yRadius: s * 0.18), angle: -90)
    // Folder behind, phone in front.
    NSColor.white.withAlphaComponent(0.55).setFill()
    NSBezierPath(roundedRect: NSRect(x: s * 0.22, y: s * 0.56, width: s * 0.22, height: s * 0.12), xRadius: s * 0.03, yRadius: s * 0.03).fill()
    NSBezierPath(roundedRect: NSRect(x: s * 0.22, y: s * 0.28, width: s * 0.56, height: s * 0.34), xRadius: s * 0.05, yRadius: s * 0.05).fill()
    NSColor.white.setFill()
    let phone = NSRect(x: s * 0.40, y: s * 0.22, width: s * 0.28, height: s * 0.50)
    NSBezierPath(roundedRect: phone, xRadius: s * 0.055, yRadius: s * 0.055).fill()
    NSColor(red: 0.0, green: 0.42, blue: 0.96, alpha: 1).setFill()
    NSBezierPath(roundedRect: phone.insetBy(dx: s * 0.022, dy: s * 0.05), xRadius: s * 0.02, yRadius: s * 0.02).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
