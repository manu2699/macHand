import Testing
import Foundation
import CryptoKit
@testable import AndMacCore

/// A phone holding one file; the link can be told to drop after some bytes.
private final class FakePhone: TransferSource, @unchecked Sendable {
    private let lock = NSLock()
    var content: Data
    var modifiedMs: Int64 = 1_600_000_000_123
    var dropAfter: [Int] = []          // one entry per request: bytes to send before failing
    var wrongHash = false
    var stall = false
    private(set) var offsets: [Int64] = []

    init(_ content: Data) { self.content = content }

    func fileBytes(id: String, offset: Int64, channel: FileChannel) -> AsyncThrowingStream<Data, Error> {
        lock.lock(); defer { lock.unlock() }
        offsets.append(offset)
        let rest = content.subdata(in: Int(offset) ..< content.count)
        let drop = dropAfter.isEmpty ? nil : dropAfter.removeFirst()
        let stall = stall
        return AsyncThrowingStream { cont in
            let send = drop.map { rest.prefix($0) } ?? rest[...]
            var sent = send.startIndex
            while sent < send.endIndex {
                let end = min(sent + 1000, send.endIndex)
                cont.yield(Data(send[sent ..< end]))
                sent = end
                if stall { return }
            }
            if drop != nil { cont.finish(throwing: URLError(.networkConnectionLost)) } else { cont.finish() }
        }
    }

    func fileHash(id: String) async throws -> (sha256: Data, size: Int64, modifiedMs: Int64) {
        (wrongHash ? Data(count: 32) : Data(SHA256.hash(data: content)), Int64(content.count), modifiedMs)
    }
}

private func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("xfer-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

private func entry(_ data: Data, name: String = "v.mp4") -> FileEntry {
    var e = FileEntry(); e.id = "/p/\(name)"; e.name = name; e.size = UInt64(data.count); e.modifiedMs = 1_600_000_000_000; return e
}

private let content = Data((0 ..< 50_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

@Suite struct TransferQueueTests {
    private func queue(_ phone: FakePhone, database: URL? = nil) async throws -> TransferQueue {
        let q = try TransferQueue(database: database, retryDelay: 0.01)
        await q.attach(deviceId: "d", source: phone)
        return q
    }

    @Test func resumesAfterDroppedConnectionsAndKeepsTheDate() async throws {
        let phone = FakePhone(content), dir = tempDir()
        phone.dropAfter = [20_000, 15_000]
        let q = try await queue(phone)
        let id = await q.download(entry(content), to: dir.appendingPathComponent("v.mp4"))
        let t = try #require(await q.wait(id))
        #expect(t.state == .done)
        #expect(phone.offsets == [0, 20_000, 35_000])          // continued, not restarted
        let url = dir.appendingPathComponent("v.mp4")
        #expect(try Data(contentsOf: url) == content)
        let modified = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as! Date
        #expect(abs(modified.timeIntervalSince1970 - 1_600_000_000.123) < 0.01)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["v.mp4"])
    }

    @Test func wrongChecksumFailsAndLeavesNothingBehind() async throws {
        let phone = FakePhone(content), dir = tempDir()
        phone.wrongHash = true
        let q = try await queue(phone)
        let id = await q.download(entry(content), to: dir.appendingPathComponent("v.mp4"))
        #expect(await q.wait(id)?.state == .failed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func conflictsRenameOrReplace() async throws {
        let phone = FakePhone(content), dir = tempDir()
        let target = dir.appendingPathComponent("v.mp4")
        try Data("mine".utf8).write(to: target)
        let q = try await queue(phone)
        let a = await q.wait(await q.download(entry(content), to: target))
        #expect(a?.destination.hasSuffix("v 2.mp4") == true)
        #expect(try Data(contentsOf: target) == Data("mine".utf8))
        let b = await q.wait(await q.download(entry(content), to: target, conflict: .replace))
        #expect(b?.destination == target.path)
        #expect(try Data(contentsOf: target) == content)
    }

    @Test func pausedTransferSurvivesARestartAndContinues() async throws {
        let phone = FakePhone(content), dir = tempDir(), db = dir.appendingPathComponent("q.sqlite")
        phone.stall = true
        var q: TransferQueue? = try await queue(phone, database: db)
        let id = await q!.download(entry(content), to: dir.appendingPathComponent("v.mp4"))
        while await q!.snapshot().first?.done != 1000 { try await Task.sleep(nanoseconds: 5_000_000) }
        await q!.pause(id)
        q = nil
        phone.stall = false
        let again = try await queue(phone, database: db)
        #expect(await again.snapshot().first?.state == .paused)
        await again.resume(id)
        #expect(await again.wait(id)?.state == .done)
        #expect(phone.offsets.last == 1000)
    }

    @Test func progressAfterACrashComesFromThePartialFile() async throws {
        let phone = FakePhone(content), dir = tempDir(), db = dir.appendingPathComponent("q.sqlite")
        phone.stall = true
        let q = try await queue(phone, database: db)       // never told to stop: as if the app died
        _ = await q.download(entry(content), to: dir.appendingPathComponent("v.mp4"))
        while await q.snapshot().first?.done != 1000 { try await Task.sleep(nanoseconds: 5_000_000) }
        let after = try TransferQueue(database: db)
        #expect(await after.snapshot().first?.done == 1000)
        #expect(await after.snapshot().first?.state == .queued)
        await q.detach()
    }

    @Test func cancelRemovesThePartialFile() async throws {
        let phone = FakePhone(content), dir = tempDir()
        phone.stall = true
        let q = try await queue(phone)
        let id = await q.download(entry(content), to: dir.appendingPathComponent("v.mp4"))
        while await q.snapshot().first?.done != 1000 { try await Task.sleep(nanoseconds: 5_000_000) }
        await q.cancel(id)
        #expect(await q.snapshot().first?.state == .cancelled)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func waitsForItsOwnPhone() async throws {
        let q = try TransferQueue(database: nil)
        await q.attach(deviceId: "other", source: FakePhone(content))
        await q.detach()
        let id = await q.download(entry(content), to: tempDir().appendingPathComponent("v.mp4"))
        await q.attach(deviceId: "d2", source: FakePhone(content))
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await q.snapshot().first?.state == .queued)
        await q.cancel(id)
    }
}
