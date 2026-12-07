import Testing
import Foundation
import Security
import Network
@testable import AndMacCore

@Suite struct ProtoTests {
    @Test func fileEntryRoundTrip() throws {
        var e = FileEntry()
        e.id = "/storage/emulated/0/DCIM/Camera/IMG_1.jpg"; e.name = "IMG_1.jpg"; e.kind = .image
        e.size = 4_200_000; e.modifiedMs = 1_700_000_000_123; e.width = 4000; e.height = 3000
        e.orientation = 6; e.thumbVersion = "18bcfe-401640"; e.hasEmbeddedThumb_p = true
        let back = try FileEntry(serializedBytes: try e.serializedData())
        #expect(back == e)
        #expect(back.kind == .image)
    }

    @Test func listPageAndThumbFrameRoundTrip() throws {
        var p = ListDirPage()
        p.totalCount = 2; p.nextCursor = "500"
        for n in ["a", "b"] { var e = FileEntry(); e.id = n; e.name = n; p.entries.append(e) }
        #expect(try ListDirPage(serializedBytes: try p.serializedData()) == p)

        var f = ThumbFrame()
        f.id = "x"; f.format = .jpeg; f.payload = Data([0xFF, 0xD8, 0xFF, 0xD9]); f.fromCache = true; f.genMs = 17
        #expect(try ThumbFrame(serializedBytes: try f.serializedData()) == f)
    }

    /// Bytes produced by the Kotlin/Wire side must decode here (field numbers are the contract).
    @Test func decodesWireEncodedKotlinBytes() throws {
        // FileEntry{id="a" (1), name="b" (2), kind=IMAGE (3)=2, size=300 (4)}: hand-encoded protobuf.
        let bytes = Data([0x0A, 0x01, 0x61, 0x12, 0x01, 0x62, 0x18, 0x02, 0x20, 0xAC, 0x02])
        let e = try FileEntry(serializedBytes: bytes)
        #expect(e.id == "a" && e.name == "b" && e.kind == .image && e.size == 300)
    }
}

@Suite struct FrameTests {
    @Test func splitsAcrossArbitraryChunks() {
        let msgs = [Data([1, 2, 3]), Data(), Data(repeating: 7, count: 1000)]
        let wire = msgs.map(FrameDecoder.encode).reduce(Data(), +)
        var dec = FrameDecoder()
        var out: [Data] = []
        var i = 0
        while i < wire.count { let n = min(7, wire.count - i); out += dec.append(wire.subdata(in: i ..< i + n)); i += n }
        #expect(out == msgs)
        #expect(dec.pendingBytes == 0)
    }
}

@Suite struct PairingTests {
    @Test func parsesPayload() throws {
        let p = try PairingPayload.parse("andmac://pair?v=2&id=abc&fp=AABB&code=tok&addr=192.168.1.5%3A48484%2C10.0.0.2%3A48484&name=Pixel%208")
        #expect(p.deviceId == "abc" && p.fingerprint == "aabb" && p.code == "tok" && p.name == "Pixel 8")
        #expect(p.addresses == [.init(host: "192.168.1.5", port: 48484), .init(host: "10.0.0.2", port: 48484)])
    }
    @Test func rejectsGarbage() {
        #expect(throws: Error.self) { try PairingPayload.parse("https://example.com") }
        #expect(throws: Error.self) { try PairingPayload.parse("andmac://pair?v=2") }
        #expect(throws: Error.self) { try PairingPayload.parse("andmac://pair?v=1&id=a&fp=b&code=c") }   // static-token P0 QR
    }
}

@Suite struct ThumbCacheTests {
    func makeCache(cap: Int64 = 1_000_000) throws -> ThumbCache {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumbcache-\(UUID().uuidString)")
        return try ThumbCache(directory: dir, capBytes: cap)
    }

    @Test func putGetAndVersionKeying() throws {
        let c = try makeCache()
        let d = Data(repeating: 1, count: 100)
        try c.put(d, deviceId: "dev", fileId: "/a.jpg", version: "v1")
        #expect(c.get(deviceId: "dev", fileId: "/a.jpg", version: "v1") == d)
        #expect(c.get(deviceId: "dev", fileId: "/a.jpg", version: "v2") == nil)   // changed file → miss
        #expect(c.get(deviceId: "other", fileId: "/a.jpg", version: "v1") == nil) // per-device
        #expect(c.contains(deviceId: "dev", fileId: "/a.jpg", version: "v1"))
        #expect(c.count == 1 && c.totalBytes == 100)
    }

    @Test func persistsAcrossInstances() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumbcache-\(UUID().uuidString)")
        try ThumbCache(directory: dir).put(Data([9]), deviceId: "d", fileId: "f", version: "v")
        #expect(try ThumbCache(directory: dir).get(deviceId: "d", fileId: "f", version: "v") == Data([9]))
    }

    @Test func evictsLeastRecentlyUsed() throws {
        let c = try makeCache(cap: 1000)
        for i in 0..<8 { try c.put(Data(repeating: UInt8(i), count: 100), deviceId: "d", fileId: "f\(i)", version: "v"); usleep(5_000) }
        #expect(c.totalBytes == 800)
        _ = c.get(deviceId: "d", fileId: "f0", version: "v")   // touch oldest → now most recent
        usleep(5_000)
        for i in 8..<12 { try c.put(Data(repeating: UInt8(i), count: 100), deviceId: "d", fileId: "f\(i)", version: "v"); usleep(5_000) }
        #expect(c.totalBytes <= 1000)                              // never above the cap after a put
        #expect(c.get(deviceId: "d", fileId: "f0", version: "v") != nil) // recently used survives
        #expect(c.get(deviceId: "d", fileId: "f1", version: "v") == nil) // oldest untouched evicted
    }
}

@Suite struct CredentialTests {
    func tempDir() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("creds-\(UUID().uuidString)") }

    @Test func identityIsCreatedOnceAndCanSign() throws {
        let dir = tempDir()
        let first = try FileCredentialStore(directory: dir).identity()
        let again = try FileCredentialStore(directory: dir).identity()   // reload from disk
        func der(_ i: SecIdentity) -> Data? {
            var c: SecCertificate?; SecIdentityCopyCertificate(i, &c); return c.map { SecCertificateCopyData($0) as Data }
        }
        #expect(der(first) != nil && der(first) == der(again))
        var key: SecKey?
        #expect(SecIdentityCopyPrivateKey(again, &key) == errSecSuccess)
        #expect(SecKeyCreateSignature(key!, .ecdsaSignatureMessageX962SHA256, Data("x".utf8) as CFData, nil) != nil)
    }

    @Test func pairedRecordsRoundTripAndRemove() throws {
        let s = try FileCredentialStore(directory: tempDir())
        let d = PairedDevice(deviceId: "d1", name: "Phone", fingerprint: "ab", addresses: [.init(host: "h", port: 1)])
        try s.save(d); try s.save(d)
        #expect(try s.devices() == [d])
        try s.remove(deviceId: "d1")
        #expect(try s.devices().isEmpty)
    }
}

/// Opt-in (ANDMAC_KEYCHAIN_TEST=1): touches the real login Keychain under a throw-away service name and
/// removes what it created.
@Suite struct KeychainTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ANDMAC_KEYCHAIN_TEST"] != nil))
    func keychainStoreRoundTrip() throws {
        let service = "app.andmac.test.\(UUID().uuidString)"
        let store = KeychainCredentialStore(service: service)
        let identity = try store.identity()
        var key: SecKey?
        #expect(SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess)
        defer {
            if let key { SecKeychainItemDelete(unsafeBitCast(key, to: SecKeychainItem.self)) }
            SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service + ".identity"] as CFDictionary)
        }
        #expect(SecKeyCreateSignature(key!, .ecdsaSignatureMessageX962SHA256, Data("x".utf8) as CFData, nil) != nil)
        _ = try KeychainCredentialStore(service: service).identity()     // reload, not regenerate
        let a = PairedDevice(deviceId: "a", name: "A", fingerprint: "aa", addresses: [.init(host: "h", port: 1)])
        let b = PairedDevice(deviceId: "b", name: "B", fingerprint: "bb", addresses: [])
        try store.save(a); try store.save(b); try store.save(a)
        #expect(try store.devices().sorted { $0.deviceId < $1.deviceId } == [a, b])
        try store.remove(deviceId: "a"); try store.remove(deviceId: "b")
        #expect(try store.devices().isEmpty)
    }
}

@Suite struct DiscoveryTests {
    @Test func discoveredAddressGoesFirstWithoutDuplicates() {
        let a = PairingPayload.Address(host: "10.0.0.1", port: 1), b = PairingPayload.Address(host: "10.0.0.2", port: 1)
        #expect(Connector.candidates(discovered: b, saved: [a, b]) == [b, a])
        #expect(Connector.candidates(discovered: nil, saved: [a]) == [a])
    }

    /// Real mDNS on this machine, under a test-only service type.
    @Test func findsAdvertisedServiceByDeviceId() async throws {
        let type = "_andmactest._tcp", id = UUID().uuidString
        let listener = try NWListener(using: .tcp)
        listener.service = NWListener.Service(name: "t-\(id.prefix(8))", type: type, txtRecord: NWTXTRecord(["id": id]))
        listener.newConnectionHandler = { $0.start(queue: .global()) }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: .global())
        defer { listener.cancel() }
        #expect(ready.wait(timeout: .now() + 5) == .success)
        let found = try await Discovery.find(deviceId: id, type: type, timeout: 8)
        #expect(found?.port == Int(listener.port!.rawValue))
        #expect(found?.host.split(separator: ".").count == 4)
        #expect(try await Discovery.find(deviceId: "someone-else", type: type, timeout: 1) == nil)
    }
}
