// Renders the app icon from the brand artwork: ../brand/icon-dark.svg (the forest tile) is drawn into every size of an
// .iconset, on the macOS icon grid (the plate fills 824 of 1024 points, centred, with a soft shadow in the margin).
// AppKit only; NSImage draws SVG natively, so the plate is crisp at every size.
// Why the dark tile: an .icns holds one look, and macOS derives its Dark, Clear and Tinted icon styles from it. The cream
// tile, and a solid cream window, washed out there. A real light/dark pair needs an asset catalog compiled by Xcode, which this build does not use.
// Usage: swift make-icon.swift <out.iconset>   (run from mac/, as build-app.sh does)
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

// brand/ sits next to mac/: found from the working directory (mac/) or from this script's own location.
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let candidates = [URL(fileURLWithPath: "../brand/icon-dark.svg"), here.appendingPathComponent("../brand/icon-dark.svg")]
guard let source = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
      let art = NSImage(contentsOf: source) else {
    FileHandle.standardError.write(Data("make-icon: cannot load brand/icon-dark.svg\n".utf8))
    exit(1)
}

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let s = CGFloat(pixels) / 1024
    let plate = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 10 * s
    shadow.shadowOffset = NSSize(width: 0, height: -6 * s)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    art.draw(in: plate, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
