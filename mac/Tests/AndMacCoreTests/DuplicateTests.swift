import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import AndMacCore

private func file(_ name: String, size: UInt64 = 100, at: Int64 = 1_000_000, parent: String = "/s/DCIM") -> FileEntry {
    var e = FileEntry()
    e.id = parent + "/" + name; e.name = name; e.size = size; e.modifiedMs = at; e.parent = parent
    return e
}

/// Left-to-right bands, so the hash has something to say; `shift` moves them.
private func picture(_ seed: Int, shift: Int = 0, side: Int = 384) -> Data {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    var x = UInt64(seed) &* 0x9E3779B97F4A7C15
    for i in 0..<40 {
        x = x &* 6364136223846793005 &+ 1
        context.setFillColor(gray: CGFloat((x >> 33) % 256) / 255, alpha: 1)
        let w = side / 8
        context.fill(CGRect(x: (i % 8) * w + shift * side / 384, y: (i / 8) * side / 5, width: w, height: side / 5))
    }
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return out as Data
}

@Suite struct DuplicateTests {
    @Test func exactCopiesNeedTheSameSizeAndHash() {
        let files = [file("a.jpg"), file("a (1).jpg"), file("b.jpg"), file("c.jpg", size: 7), file("empty", size: 0)]
        #expect(Set(Duplicates.sameSize(files).map(\.name)) == ["a.jpg", "a (1).jpg", "b.jpg"])
        let hashes = ["/s/DCIM/a.jpg": Data([1]), "/s/DCIM/a (1).jpg": Data([1]), "/s/DCIM/b.jpg": Data([2])]
        let groups = Duplicates.exact(files, hashes: hashes)
        #expect(groups.map { $0.files.map(\.name) } == [["a.jpg", "a (1).jpg"]])
        #expect(groups.first?.spare == 100)
    }

    @Test func keepsTheOriginalOverThePassedAroundCopy() {
        let original = file("IMG.jpg", at: 2_000_000), forwarded = file("IMG.jpg", at: 1_000, parent: "/s/WhatsApp/Media")
        #expect(Duplicates.preferred(original, forwarded))
        #expect(Duplicates.preferred(file("x.jpg", size: 200, parent: "/s/Download"), file("x.jpg")))   // more of it wins
    }

    @Test func perceptualHashSeesThroughSizeButNotThroughADifferentPicture() throws {
        let a = try #require(Duplicates.perceptualHash(picture(1)))
        let small = try #require(Duplicates.perceptualHash(picture(1, side: 192)))
        let other = try #require(Duplicates.perceptualHash(picture(2)))
        #expect((a ^ small).nonzeroBitCount <= Duplicates.samePicture)
        #expect((a ^ other).nonzeroBitCount > Duplicates.sameShot)
        #expect(Duplicates.perceptualHash(Data([1, 2, 3])) == nil)
    }

    @Test func burstsGroupByTimeAndCopiesByPicture() {
        let base: UInt64 = 0x0F0F_3355_00FF_A5A5
        let nearly = base ^ 0b1, shot = base ^ 0xFF
        let files = [file("1", at: 0), file("2", at: 3_000), file("3", at: 9_000_000), file("4", at: 20_000_000),
                     file("black", at: 0), file("black2", at: 0)]
        let hashes = ["/s/DCIM/1": base, "/s/DCIM/2": shot, "/s/DCIM/3": nearly, "/s/DCIM/4": shot ^ 0xFF00_0000,
                      "/s/DCIM/black": 0, "/s/DCIM/black2": 0]
        let groups = Duplicates.similar(files, hashes: hashes)
        // 1+2 are a burst, 3 is the same picture as 1 hours later; 4 and the flat frames match nothing.
        #expect(groups.map { Set($0.files.map(\.name)) } == [["1", "2", "3"]])
    }
}
