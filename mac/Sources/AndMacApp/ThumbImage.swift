import AppKit
import ImageIO
import IOSurface
import CoreVideo
import AndMacCore

/// Decodes thumbnail JPEGs off the main thread (003) and fixes up T1 previews from listing metadata.
enum ThumbImage {
    static func decode(_ jpeg: Data, entry: FileEntry, isPreview: Bool) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              var image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        guard isPreview else { return image }
        // T1 is stored unrotated and is often 4:3 with black bars: crop to the stored aspect, then rotate.
        if entry.width > 0, entry.height > 0 {
            let want = CGFloat(entry.width) / CGFloat(entry.height)
            let w = CGFloat(image.width), h = CGFloat(image.height)
            var rect = CGRect(x: 0, y: 0, width: w, height: h)
            if w / h > want + 0.02 { rect.size.width = h * want; rect.origin.x = (w - rect.width) / 2 }
            else if w / h < want - 0.02 { rect.size.height = w / want; rect.origin.y = (h - rect.height) / 2 }
            image = image.cropping(to: rect.integral) ?? image
        }
        return rotated(image, exifOrientation: Int(entry.orientation)) ?? image
    }

    /// The decoded pixels in a buffer the window server reads directly. A `CGImage` as layer contents is
    /// copied by Core Animation and the copy lives as long as the image: twice the memory for the cache.
    static func surface(_ image: CGImage) -> IOSurface? {
        guard let surface = IOSurface(properties: [
            .width: image.width, .height: image.height, .bytesPerElement: 4,
            .pixelFormat: kCVPixelFormatType_32BGRA,
        ]) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: surface.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: surface.bytesPerRow, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, space.copyPropertyList()!)
        return surface
    }

    /// Display aspect (width / height) from listing metadata; 1 when unknown.
    static func aspect(of e: FileEntry) -> CGFloat {
        guard e.width > 0, e.height > 0 else { return 1 }
        let a = CGFloat(e.width) / CGFloat(e.height)
        return (5...8).contains(e.orientation) ? 1 / a : a
    }

    private static func rotated(_ image: CGImage, exifOrientation: Int) -> CGImage? {
        let radians: CGFloat
        switch exifOrientation {
        case 3: radians = .pi
        case 6: radians = -.pi / 2   // 90 degrees clockwise on screen
        case 8: radians = .pi / 2
        default: return image
        }
        let swap = exifOrientation != 3
        let w = swap ? image.height : image.width, h = swap ? image.width : image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        ctx.rotate(by: radians)
        ctx.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
        return ctx.makeImage()
    }
}

/// SF Symbol shown when a file has no thumbnail (never an endless grey placeholder).
enum TypeIcon {
    static func symbol(for kind: Andmac_V1_FileKind) -> String {
        switch kind {
        case .directory: return "folder.fill"
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "music.note"
        case .document: return "doc.text"
        case .apk: return "app.badge"
        case .archive: return "doc.zipper"
        default: return "doc"
        }
    }
}
