import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import AndMacCore

private func file(_ name: String, size: UInt64 = 100, at: Int64 = 1_000_000, taken: Int64 = 0,
                  parent: String = "/s/DCIM") -> FileEntry {
    var e = FileEntry()
    e.id = parent + "/" + name; e.name = name; e.size = size; e.modifiedMs = at; e.takenMs = taken; e.parent = parent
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

    @Test func burstsGroupByCameraTimeAndCopiesByPicture() {
        let base: UInt64 = 0x0F0F_3355_00FF_A5A5
        let shot = base ^ 0xFF
        let files = [file("1", taken: 1_000), file("2", taken: 4_000), file("3"), file("4", taken: 20_000_000),
                     file("5"), file("black", taken: 1_000), file("black2", taken: 1_000)]
        let other: UInt64 = 0x3C3C_0FF0_5A5A_C3C3
        let hashes = ["/s/DCIM/1": base, "/s/DCIM/2": shot, "/s/DCIM/3": other, "/s/DCIM/4": other ^ 1,
                      "/s/DCIM/5": shot ^ 0xFF00_0000, "/s/DCIM/black": 0, "/s/DCIM/black2": 0]
        let groups = Duplicates.similar(files, hashes: hashes)
        // 1+2 are a burst; 3+4 are one picture whenever made; 5 and the flat frames match nothing.
        #expect(Set(groups.map { Set($0.files.map(\.name)) }) == [["1", "2"], ["3", "4"]])
    }

    @Test func aChainOfLikenessesIsNotOneGroup() {
        let a: UInt64 = 0x0F0F_3355_00FF_A5A5
        let b = a ^ 0b111, c = b ^ 0b111000          // a~b and b~c, but a and c are 6 bits apart
        let files = [file("a"), file("b"), file("c")]
        let groups = Duplicates.similar(files, hashes: ["/s/DCIM/a": a, "/s/DCIM/b": b, "/s/DCIM/c": c])
        #expect(groups.map { $0.files.count } == [2])
    }

    @Test func fileDatesAreNotABurstAndStickersAreLeftOut() {
        let a: UInt64 = 0x0F0F_3355_00FF_A5A5
        let received = [file("x"), file("y")]                    // same file date, no camera time
        #expect(Duplicates.similar(received, hashes: ["/s/DCIM/x": a, "/s/DCIM/y": a ^ 0xFF]).isEmpty)
        let stickers = [file("s", parent: "/s/WhatsApp Stickers"), file("t", parent: "/s/WhatsApp Stickers")]
        #expect(Duplicates.similar(stickers, hashes: ["/s/WhatsApp Stickers/s": a, "/s/WhatsApp Stickers/t": a]).isEmpty)
    }

    @Test func aDifferentShapeIsADifferentPicture() {
        var wide = file("wide"), tall = file("tall"), square = file("square")
        wide.width = 4000; wide.height = 3000; tall.width = 300; tall.height = 400; square.width = 500; square.height = 500
        let h: UInt64 = 0x0F0F_3355_00FF_A5A5
        let groups = Duplicates.similar([wide, tall, square], hashes: ["/s/DCIM/wide": h, "/s/DCIM/tall": h, "/s/DCIM/square": h])
        #expect(groups.map { Set($0.files.map(\.name)) } == [["wide", "tall"]])
    }
}
