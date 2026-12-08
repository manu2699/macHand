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

    // Upload side: what the phone has received, and what it ended up with.
    var received = Data()
    var uploadDrops: [Int] = []        // one entry per chunk: bytes kept before the link fails
    private(set) var uploadOffsets: [Int64] = []
    private(set) var finishedSpec: UploadSpec?
    private(set) var aborted = false

    func uploadOffset(_ spec: UploadSpec, channel: FileChannel) async throws -> Int64 { Int64(received.count) }

    func uploadChunk(_ spec: UploadSpec, offset: Int64, data: Data, channel: FileChannel) async throws -> UploadStep {
        if stall { try await Task.sleep(nanoseconds: 60_000_000_000) }
        uploadOffsets.append(offset)
        guard offset == Int64(received.count) else { throw ClientError.http(409) }
        if !uploadDrops.isEmpty {
            received.append(data.prefix(uploadDrops.removeFirst()))
            throw URLError(.networkConnectionLost)
        }
        received.append(data)
        if Int64(received.count) < spec.size { return .more(Int64(received.count)) }
        finishedSpec = spec
        return .done(path: spec.directory + "/" + spec.name, skipped: false)
    }

    func abortUpload(_ spec: UploadSpec) async throws { aborted = true }

    private(set) var folderDates: [String: Int64] = [:]
    func setFolderDate(_ path: String, modifiedMs: Int64) async throws { folderDates[path] = modifiedMs }

    func fileHash(id: String) async throws -> (sha256: Data, size: Int64, modifiedMs: Int64) {
        (wrongHash ? Data(count: 32) : Data(SHA256.hash(data: content)), Int64(content.count), modifiedMs)
    }
}

private final class Trashed: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var ids: [String] = []
    private(set) var copy: Data?
    func add(_ id: String, copyThen: Data? = nil) { lock.lock(); ids.append(id); copy = copyThen; lock.unlock() }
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

    @Test func pauseAllHoldsEverythingAcrossARestartUntilResumeAll() async throws {
        let phone = FakePhone(content), dir = tempDir(), db = dir.appendingPathComponent("q.sqlite")
        phone.stall = true
        var q: TransferQueue? = try await queue(phone, database: db)
        let ids = await q!.download((0 ..< 5).map { (entry: entry(content, name: "\($0).bin"),
                                                    url: dir.appendingPathComponent("\($0).bin"), conflict: ConflictPolicy.rename) })
        while phone.offsets.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        await q!.pauseAll()
        #expect(await q!.snapshot().allSatisfy { $0.state == .paused })
        #expect(phone.offsets.count == 2)           // pausing started nothing new
        q = nil
        phone.stall = false
        let again = try await queue(phone, database: db)
        #expect(await again.snapshot().map(\.state) == Array(repeating: .paused, count: 5))
        await again.resumeAll()
        for id in ids { #expect(await again.wait(id)?.state == .done) }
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

    @Test func uploadContinuesWhereThePhoneSaysItIs() async throws {
        let big = Data((0 ..< (TransferQueue.uploadChunkSize + 5000)).map { UInt8(truncatingIfNeeded: $0 &* 13) })
        let phone = FakePhone(Data()), file = tempDir().appendingPathComponent("up.mp4")
        try big.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: file.path)
        phone.uploadDrops = [3000]
        let q = try await queue(phone)
        let id = try await q.upload(file, to: "/p/dir", conflict: .replace)
        #expect(await q.wait(id)?.state == .done)
        #expect(phone.received == big)
        #expect(phone.uploadOffsets == [0, 3000, 3000 + Int64(TransferQueue.uploadChunkSize)])
        let spec = try #require(phone.finishedSpec)
        #expect(spec.modifiedMs == 1_500_000_000_000)
        #expect(spec.sha256 == SHA256.hash(data: big).map { String(format: "%02x", $0) }.joined())
        #expect(spec.conflict == .replace)
    }

    @Test func cancellingAnUploadTellsThePhone() async throws {
        let phone = FakePhone(Data()), file = tempDir().appendingPathComponent("up.bin")
        try content.write(to: file)
        phone.stall = true
        let q = try await queue(phone)
        let id = try await q.upload(file, to: "/p/dir")
        await q.cancel(id)
        while !phone.aborted { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(await q.snapshot().first?.state == .cancelled)
        #expect(FileManager.default.fileExists(atPath: file.path))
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

    // MARK: Moving: the original only goes after a verified copy

    @Test func moveTrashesTheOriginalOnlyAfterTheVerifiedCopyIsInPlace() async throws {
        let phone = FakePhone(content), dir = tempDir(), target = dir.appendingPathComponent("v.mp4")
        phone.dropAfter = [20_000]                              // a dropped link does not count as done
        let q = try await queue(phone)
        let trashed = Trashed()
        let moved = await q.move(entry(content), to: target) { e in
            trashed.add(e.id, copyThen: try? Data(contentsOf: target))
            return true
        }
        #expect(moved)
        #expect(trashed.ids == ["/p/v.mp4"])
        #expect(trashed.copy == content)
    }

    @Test func moveKeepsTheOriginalWhenTheCopyDoesNotMatch() async throws {
        let phone = FakePhone(content), dir = tempDir()
        phone.wrongHash = true
        let q = try await queue(phone)
        let trashed = Trashed()
        let moved = await q.move(entry(content), to: dir.appendingPathComponent("v.mp4")) { e in trashed.add(e.id); return true }
        #expect(!moved)
        #expect(trashed.ids.isEmpty)
    }

    @Test func moveKeepsTheOriginalWhenTheFileChangedOrCannotBeWritten() async throws {
        let q = try await queue(FakePhone(content))
        let trashed = Trashed()
        var stale = entry(content); stale.size += 1              // listed with another size
        let changed = await q.move(stale, to: tempDir().appendingPathComponent("v.mp4")) { e in trashed.add(e.id); return true }
        let nowhere = await q.move(entry(content), to: URL(fileURLWithPath: "/nonexistent-\(UUID())/v.mp4")) { e in
            trashed.add(e.id); return true
        }
        #expect(!changed && !nowhere)
        #expect(trashed.ids.isEmpty)
    }

    @Test func moveKeepsTheOriginalWhenCancelled() async throws {
        let phone = FakePhone(content), dir = tempDir()
        phone.stall = true
        let q = try await queue(phone)
        let trashed = Trashed()
        let e = entry(content)
        let move = Task { await q.move(e, to: dir.appendingPathComponent("v.mp4")) { e in trashed.add(e.id); return true } }
        while await q.snapshot().first?.done != 1000 { try await Task.sleep(nanoseconds: 5_000_000) }
        await q.cancel(await q.snapshot()[0].id)
        #expect(await move.value == false)
        #expect(trashed.ids.isEmpty)
    }

    @Test func droppingOnAnotherAppsScratchFolderIsNotAMove() {
        let home = URL(fileURLWithPath: "/Users/someone")
        func lasting(_ p: String) -> Bool { TransferQueue.isLastingPlace(URL(fileURLWithPath: p), home: home) }
        #expect(lasting("/Users/someone/Desktop/a.jpg"))
        #expect(lasting("/Volumes/Disk/a.jpg"))
        #expect(lasting("/Users/someone/Library/Mobile Documents/com~apple~CloudDocs/a.jpg"))
        #expect(!lasting("/Users/someone/Library/Containers/com.apple.mail/a.jpg"))
        #expect(!lasting("/private/var/folders/xy/T/a.jpg"))
        #expect(!lasting("/tmp/a.jpg"))
    }

    @Test func onMacRecordSurvivesClearingAndARestart() async throws {
        let phone = FakePhone(content), dir = tempDir()
        let database = dir.appendingPathComponent("q.sqlite"), url = dir.appendingPathComponent("v.mp4")
        let q = try await queue(phone, database: database)
        let e = entry(content)
        _ = await q.wait(await q.download(e, to: url))
        await q.clearFinished()

        let again = try await queue(phone, database: database)
        let record = try #require(await again.copies(deviceId: "d")[e.id])
        #expect(record.matches(e) && record.isPresent())
        #expect(record.sha256 == Data(SHA256.hash(data: content)))
        #expect(await again.copies(deviceId: "other").isEmpty)

        // Touched but unchanged: still the copy. Edited or gone: not.
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        #expect(record.isPresent())
        try Data(content.reversed()).write(to: url)
        #expect(!record.isPresent())
        try FileManager.default.removeItem(at: url)
        #expect(!record.isPresent())
        var changed = e; changed.size += 1
        #expect(!record.matches(changed))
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

@Suite struct DragOutTests {
    @Test func moveByDefaultAndOptionCopies() {
        #expect(DragOut.moves(byDefault: true, option: false, command: false))
        #expect(!DragOut.moves(byDefault: true, option: true, command: false))
        #expect(DragOut.moves(byDefault: true, option: false, command: true))
    }

    @Test func copyByDefaultAndCommandMoves() {
        #expect(!DragOut.moves(byDefault: false, option: false, command: false))
        #expect(DragOut.moves(byDefault: false, option: false, command: true))
        #expect(!DragOut.moves(byDefault: false, option: true, command: false))
    }

    @Test func optionLetGoWithTheDropStillCopies() {
        var keys = DragKeys()
        keys.sample(option: true, command: false, buttonDown: true)
        keys.sample(option: false, command: false, buttonDown: false)       // button and key up together
        #expect(!keys.moves(byDefault: true, optionNow: false, commandNow: false))
    }

    @Test func aKeyLetGoBeforeTheDropDoesNotCount() {
        var keys = DragKeys()
        keys.sample(option: true, command: false, buttonDown: true)
        keys.sample(option: false, command: false, buttonDown: true)
        #expect(keys.moves(byDefault: true, optionNow: false, commandNow: false))
    }

    @Test func optionWinsOverCommand() {
        #expect(!DragOut.moves(byDefault: true, option: true, command: true))
        #expect(!DragOut.moves(byDefault: false, option: true, command: true))
    }
}

@Suite struct OpenedFilesTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("opened-\(UUID().uuidString)")

    private func setUp() throws -> (OpenedFiles, URL, FileEntry) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source")
        try Data("from the phone".utf8).write(to: source)
        var e = FileEntry()
        e.id = "7"; e.name = "Notes.docx"; e.size = 14; e.modifiedMs = 1_700_000_000_000
        return (OpenedFiles(directory: root.appendingPathComponent("opened")), source, e)
    }

    @Test func copyKeepsTheNameAndIsQuarantined() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (files, source, e) = try setUp()
        let copy = try files.place(source, e, deviceId: "phone", folder: "/d")
        #expect(copy.lastPathComponent == "Notes.docx")
        #expect(try copy.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
    }

    @Test func savedChangesSurviveReopeningAndPruning() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (files, source, e) = try setUp()
        let copy = try files.place(source, e, deviceId: "phone", folder: "/d")
        try Data("edited on the Mac".utf8).write(to: copy)
        #expect(try files.place(source, e, deviceId: "phone", folder: "/d") == copy)
        files.prune(olderThan: 60, now: Date().addingTimeInterval(3600))
        #expect(try String(contentsOf: copy, encoding: .utf8) == "edited on the Mac")
    }

    @Test func untouchedCopyIsPrunedOnlyWhenOld() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (files, source, e) = try setUp()
        let copy = try files.place(source, e, deviceId: "phone", folder: "/d")
        files.prune(olderThan: 60)
        #expect(FileManager.default.fileExists(atPath: copy.path))
        files.prune(olderThan: 60, now: Date().addingTimeInterval(3600))
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    @Test func aSaveIsOfferedUntilSentOrDeclined() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        var (files, source, e) = try setUp()
        let copy = try files.place(source, e, deviceId: "phone", folder: "/d")
        #expect(files.edits(deviceId: "phone").isEmpty)

        try Data("edited on the Mac".utf8).write(to: copy, options: .atomic)     // as most apps save
        let edit = try #require(files.edits(deviceId: "phone").first)
        #expect(edit.record.folder == "/d" && edit.record.name == "Notes.docx" && edit.record.matches(e))
        #expect(files.edits(deviceId: "another").isEmpty)
        files.decline(edit)
        #expect(files.edits(deviceId: "phone").isEmpty)

        try Data("and edited again".utf8 + [33]).write(to: copy)
        let again = try #require(files.edits(deviceId: "phone").first)
        let still = try files.snapshot(again)
        #expect(try Data(contentsOf: still) == Data(contentsOf: copy))
        var now = e
        now.size = 17; now.modifiedMs += 5000
        files.sent(again, as: now)
        #expect(files.edits(deviceId: "phone").isEmpty)

        // The phone went back to the old version: a copy with nothing unsent is remade from it.
        e.name = "Notes.docx"
        #expect(try String(contentsOf: files.place(source, e, deviceId: "phone", folder: "/d"), encoding: .utf8) == "from the phone")
    }

    @Test func thingsThatRunAreNeverHandedOver() {
        for name in ["a.command", "a.sh", "a.py", "a.pkg", "a.dmg", "a.app", "a.webloc", "a.terminal", "a.scpt", "a.jar"] {
            #expect(OpenedFiles.isRunnable(name), "\(name)")
        }
        for name in ["a.docx", "a.pdf", "a.jpg", "a.mp4", "a.txt", "a.zip", "a.apk", "noextension"] {
            #expect(!OpenedFiles.isRunnable(name), "\(name)")
        }
    }
}

@Suite struct FolderCopyTests {
    private func item(_ name: String, in parent: String, folder: Bool = false, data: Data = Data(), ms: Int64 = 1_500_000_000_000) -> FileEntry {
        var e = FileEntry(); e.id = parent + "/" + name; e.name = name; e.parent = parent; e.modifiedMs = ms
        e.kind = folder ? .directory : .other; e.size = UInt64(data.count)
        return e
    }

    @Test func copiesTheLayoutAndDatesFoldersLast() async throws {
        let phone = FakePhone(content), dir = tempDir()
        var album = FileEntry(); album.id = "/s/album"; album.name = "album"; album.kind = .directory
        album.modifiedMs = 1_400_000_000_000
        let tree = [item("inner", in: "/s/album", folder: true), item("a.bin", in: "/s/album", data: content),
                    item(".nomedia", in: "/s/album/inner", data: content), item("empty", in: "/s/album/inner", folder: true)]
        let plan = FolderDownload(album, tree: tree, at: dir.appendingPathComponent("album"))
        let q = try TransferQueue(database: nil, retryDelay: 0.01)
        await q.attach(deviceId: "d", source: phone)
        let trashed = Trashed()
        let moved = await q.move(plan, trash: { files in files.forEach { trashed.add($0.id) }; return true })
        #expect(moved)
        #expect(trashed.ids.sorted() == ["/s/album/a.bin", "/s/album/inner/.nomedia"])
        let top = dir.appendingPathComponent("album")
        #expect(try Data(contentsOf: top.appendingPathComponent("inner/.nomedia")) == content)
        #expect(FileManager.default.fileExists(atPath: top.appendingPathComponent("inner/empty").path))
        let date = try FileManager.default.attributesOfItem(atPath: top.path)[.modificationDate] as! Date
        #expect(abs(date.timeIntervalSince1970 - 1_400_000_000) < 0.01)
    }

    @Test func nothingIsTrashedWhenOneFileFails() async throws {
        let phone = FakePhone(content), dir = tempDir()
        phone.wrongHash = true
        var album = FileEntry(); album.id = "/s/a"; album.name = "a"; album.kind = .directory
        let q = try TransferQueue(database: nil, retryDelay: 0.01)
        await q.attach(deviceId: "d", source: phone)
        let trashed = Trashed()
        let plan = FolderDownload(album, tree: [item("x", in: "/s/a", data: content)], at: dir.appendingPathComponent("a"))
        let moved = await q.move(plan, trash: { files in files.forEach { trashed.add($0.id) }; return true })
        #expect(!moved)
        #expect(trashed.ids.isEmpty)
    }

    @Test func namesFromThePhoneCannotLeaveTheFolder() {
        var f = FileEntry(); f.name = "a"; f.kind = .directory
        let plan = FolderDownload(f, tree: [item("..", in: "/s/a")], at: URL(fileURLWithPath: "/tmp/a"))
        #expect(plan.files[0].url.path == "/tmp/a/_")
    }

    @Test func uploadedFoldersGetTheirDatesAfterTheFiles() async throws {
        let phone = FakePhone(content), dir = tempDir()
        let top = dir.appendingPathComponent("up")
        try FileManager.default.createDirectory(at: top.appendingPathComponent("in"), withIntermediateDirectories: true)
        try content.write(to: top.appendingPathComponent("in/f.bin"))
        try Data().write(to: top.appendingPathComponent(".DS_Store"))
        try FileManager.default.createSymbolicLink(at: top.appendingPathComponent("link"), withDestinationURL: dir)
        let tree = try LocalTree(top)
        #expect(tree.folders.map(\.path) == [["up"], ["up", "in"]])
        #expect(tree.files.map(\.url.lastPathComponent) == ["f.bin"])
        let q = try TransferQueue(database: nil, retryDelay: 0.01)
        await q.attach(deviceId: "d", source: phone)
        let ids = try await q.upload([(url: tree.files[0].url, directory: "/s/up/in", conflict: .rename)],
                                     stamps: [FolderStamp(path: "/s/up", modifiedMs: 5), FolderStamp(path: "/s/up/in", modifiedMs: 7)])
        _ = await q.wait(ids[0])
        while phone.folderDates.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(phone.folderDates == ["/s/up": 5, "/s/up/in": 7])
    }
}
