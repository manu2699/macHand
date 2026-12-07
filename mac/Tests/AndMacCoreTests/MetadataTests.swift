import Foundation
import Testing
@testable import AndMacCore

@Suite struct MetadataTests {
    @Test func photoText() {
        #expect(PhotoText.camera(make: "samsung", model: "SM-S911B") == "Samsung SM-S911B")
        #expect(PhotoText.camera(make: "Canon", model: "Canon EOS R5") == "Canon EOS R5")
        #expect(PhotoText.camera(make: "", model: "") == "")
        #expect(PhotoText.exposure(1.0 / 120) == "1/120 s")
        #expect(PhotoText.exposure(2) == "2 s")
        #expect(PhotoText.exposure(0) == nil)
        #expect(PhotoText.aperture(1.8) == "ƒ/1.8")
        #expect(PhotoText.focalLength(23) == "23 mm")
        #expect(PhotoText.place(latitude: -33.5, longitude: 151.25) == "33.50000° S, 151.25000° E")
    }

    @Test func infoIsKeptUntilTheFileChanges() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var e = FileEntry(); e.id = "m:1:2"; e.size = 10; e.modifiedMs = 1000
        var info = FileInfo(); info.cameraModel = "X"
        try InfoCache(directory: dir).put(info, for: e, deviceId: "a")

        let cache = try InfoCache(directory: dir)
        #expect(cache.get(e, deviceId: "a")?.cameraModel == "X")
        #expect(cache.get(e, deviceId: "b") == nil)
        e.size = 11
        #expect(cache.get(e, deviceId: "a") == nil)
    }
}
