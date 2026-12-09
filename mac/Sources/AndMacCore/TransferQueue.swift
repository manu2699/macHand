import Foundation
import CryptoKit
import GRDB

public struct UploadSpec: Sendable, Equatable {
    public let id: String          // chosen by the Mac; names the partial file on the phone
    public let directory: String
    public let name: String
    public let size: Int64
    public let modifiedMs: Int64
    public let sha256: String
    public let conflict: ConflictPolicy
}

public enum UploadStep: Sendable, Equatable {
    case more(Int64)                              // phone has this many bytes
    case done(path: String, skipped: Bool)
}

/// What a copy needs from the phone; the client, or a fake in tests.
public protocol TransferSource: RangeSource {
    func uploadOffset(_ spec: UploadSpec, channel: FileChannel) async throws -> Int64
    func uploadChunk(_ spec: UploadSpec, offset: Int64, data: Data, channel: FileChannel) async throws -> UploadStep
    func abortUpload(_ spec: UploadSpec) async throws
    /// Sets the date of a folder that was added to the phone.
    func setFolderDate(_ path: String, modifiedMs: Int64) async throws
    func fileHash(id: String) async throws -> (sha256: Data, size: Int64, modifiedMs: Int64)
}

extension AndMacClient: TransferSource {
    public func setFolderDate(_ path: String, modifiedMs: Int64) async throws {
        let url = path as NSString
        _ = try await makeFolder(in: url.deletingLastPathComponent, name: url.lastPathComponent, existingOk: true,
                                 modifiedMs: modifiedMs)
    }

    public func fileHash(id: String) async throws -> (sha256: Data, size: Int64, modifiedMs: Int64) {
        let h = try await hash(id: id)
        return (h.sha256, Int64(h.size), h.modifiedMs)
    }
}

/// What to do when the destination name is taken.
public enum ConflictPolicy: String, Codable, Sendable { case rename, replace, skip }

public struct Transfer: Codable, Identifiable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case queued, running, verifying
        case waiting        // lost the phone; retries by itself
        case paused, done, failed, cancelled
        public var finished: Bool { self == .done || self == .failed || self == .cancelled }
    }

    public let id: String
    public let deviceId: String
    public let fileId: String
    public let name: String
    public let size: Int64
    public let modifiedMs: Int64
    /// Where the copy should land; replaced by the name actually used when done.
    public var destination: String
    public let conflict: ConflictPolicy
    /// Mac → phone: `fileId` is the phone folder and `destination` the file on the Mac.
    public var isUpload = false
    /// A Transfer to Mac: the phone's original goes to its Trash once the copy is verified. nil in older records.
    public var moves: Bool?
    /// Upload: the path the phone gave the file, which differs from the name sent if that was taken.
    public var landed: String?
    /// Set when part of a folder copy, whose folder dates are set once all of it has arrived.
    public var group: String?
    public var state: State = .queued
    public var done: Int64 = 0
    public var error: String?
    public let created: Date
    /// Bytes per second over the last few seconds (not stored).
    public var speed: Double = 0

    public var remainingSeconds: Double? { speed > 0 && state == .running ? Double(size - done) / speed : nil }

    enum CodingKeys: String, CodingKey {
        case id, deviceId, fileId, name, size, modifiedMs, destination, conflict, isUpload, moves, landed, group, state, done, error, created
    }
}

/// One verified phone → Mac copy ("Already on Mac"). Kept when the transfer list is cleared.
public struct CopyRecord: Equatable, Sendable {
    public let deviceId: String
    public let fileId: String
    public let size: Int64
    public let modifiedMs: Int64
    /// Empty for copies made before the record was kept.
    public let sha256: Data
    public let path: String

    /// Whether the Mac still has that copy: same size, and either the date the copy was given or the same bytes.
    public func isPresent() -> Bool {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), (a[.size] as? Int64) == size else { return false }
        if let date = a[.modificationDate] as? Date, abs(date.timeIntervalSince1970 - Double(modifiedMs) / 1000) < 1.5 {
            return true
        }
        return !sha256.isEmpty && (try? TransferQueue.sha256(of: URL(fileURLWithPath: path))) == sha256
    }

    /// Still a copy of the file as the phone lists it now.
    public func matches(_ e: FileEntry) -> Bool { size == Int64(e.size) && modifiedMs == e.modifiedMs }
}

/// Copies in both directions (CLAUDE.md "File operations"): a few at a time on their own connections, resumed
/// from the partial file after a disconnect or restart (Range / Content-Range, 001), verified by SHA-256 before
/// they take their final name, with the original modification time. State is kept in SQLite (002).
public actor TransferQueue {
    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var _done: Int64 = 0
        var done: Int64 {
            get { lock.lock(); defer { lock.unlock() }; return _done }
            set { lock.lock(); _done = newValue; lock.unlock() }
        }
    }
    /// The folder dates a folder copy still has to set.
    private struct Group: Codable {
        let id: String
        let deviceId: String
        let isUpload: Bool
        let stamps: [FolderStamp]
    }
    private var groups: [String: Group] = [:]
    /// By phone, then file id.
    private var copied: [String: [String: CopyRecord]] = [:]

    private struct Running {
        let task: Task<Void, Never>
        let slot: Int
        let progress: Progress
        var samples: [(at: Date, done: Int64)] = []
    }

    private let db: DatabaseQueue?
    private let concurrency: Int
    private let retryDelay: TimeInterval
    private static let maxAttempts = 60
    static let uploadChunkSize = 4 << 20

    private var transfers: [Transfer] = []
    private var running: [String: Running] = [:]
    private var attempts: [String: Int] = [:]
    private var deviceId = ""
    private var source: TransferSource?
    private var reconnect: (@Sendable () async -> TransferSource?)?
    private var waiters: [String: [CheckedContinuation<Transfer, Never>]] = [:]
    private var onChange: (@Sendable () -> Void)?

    public init(database: URL?, concurrency: Int = 2, retryDelay: TimeInterval = 1) throws {
        self.concurrency = concurrency
        self.retryDelay = retryDelay
        guard let database else { db = nil; return }
        try FileManager.default.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        let db = try DatabaseQueue(path: database.path)
        try db.write { db in
            try db.create(table: "transfers", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("json", .blob).notNull()
            }
            try db.create(table: "groups", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("json", .blob).notNull()
            }
            try db.create(table: "copies", ifNotExists: true) { t in
                t.column("deviceId", .text).notNull()
                t.column("fileId", .text).notNull()
                t.column("size", .integer).notNull()
                t.column("modifiedMs", .integer).notNull()
                t.column("sha256", .blob).notNull()
                t.column("path", .text).notNull()
                t.primaryKey(["deviceId", "fileId"])
            }
        }
        self.db = db
        let stored = try db.read { try Data.fetchAll($0, sql: "SELECT json FROM transfers") }
        for data in try db.read({ try Data.fetchAll($0, sql: "SELECT json FROM groups") }) {
            if let g = try? JSONDecoder().decode(Group.self, from: data) { groups[g.id] = g }
        }
        transfers = stored.compactMap { try? JSONDecoder().decode(Transfer.self, from: $0) }
            .sorted { $0.created < $1.created }
            .map { stored in
                var t = stored
                if !t.state.finished && t.state != .paused { t.state = .queued }
                // The partial file, not the last saved number, says how far it got.
                if !t.state.finished && !t.isUpload {
                    let attributes = try? FileManager.default.attributesOfItem(atPath: Self.partFile(t).path)
                    t.done = (attributes?[.size] as? Int64) ?? 0
                }
                return t
            }
        copied = try Self.loadCopies(db, finished: transfers)
    }

    private static func loadCopies(_ db: DatabaseQueue, finished: [Transfer]) throws -> [String: [String: CopyRecord]] {
        var out: [String: [String: CopyRecord]] = [:]
        for row in try db.read({ try Row.fetchAll($0, sql: "SELECT * FROM copies") }) {
            let r = CopyRecord(deviceId: row["deviceId"], fileId: row["fileId"], size: row["size"],
                               modifiedMs: row["modifiedMs"], sha256: row["sha256"], path: row["path"])
            out[r.deviceId, default: [:]][r.fileId] = r
        }
        // Finished downloads from before the record was kept.
        for t in finished where !t.isUpload && t.state == .done && out[t.deviceId]?[t.fileId] == nil {
            let r = CopyRecord(deviceId: t.deviceId, fileId: t.fileId, size: t.size, modifiedMs: t.modifiedMs,
                               sha256: Data(), path: t.destination)
            out[r.deviceId, default: [:]][r.fileId] = r
            try db.write { try write(r, to: $0) }
        }
        return out
    }

    /// Every file of this phone that has been copied to this Mac, by file id (the latest copy of each).
    public func copies(deviceId: String) -> [String: CopyRecord] { copied[deviceId] ?? [:] }

    private func remember(_ r: CopyRecord) {
        copied[r.deviceId, default: [:]][r.fileId] = r
        try? db?.write { try Self.write(r, to: $0) }
    }

    private static func write(_ r: CopyRecord, to db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO copies (deviceId, fileId, size, modifiedMs, sha256, path) VALUES (?, ?, ?, ?, ?, ?)",
                       arguments: [r.deviceId, r.fileId, r.size, r.modifiedMs, r.sha256, r.path])
    }

    public static func defaultDatabase() -> URL {
        if let d = ProcessInfo.processInfo.environment["ANDMAC_CACHE_DIR"] { return URL(fileURLWithPath: d + "-transfers/queue.sqlite") }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("and-mac/transfers.sqlite")
    }

    public func setChangeHandler(_ h: @escaping @Sendable () -> Void) { onChange = h }

    /// The phone is connected: its unfinished transfers continue. `reconnect` is asked for a fresh source
    /// when a transfer loses the connection.
    public func attach(deviceId: String, source: TransferSource,
                       reconnect: (@Sendable () async -> TransferSource?)? = nil) {
        self.deviceId = deviceId
        self.source = source
        self.reconnect = reconnect
        for id in Array(groups.keys) { settle(id) }
        pump()
    }

    /// Disconnected on purpose: stop, keeping partial files.
    public func detach() {
        source = nil
        reconnect = nil
        for (id, r) in running {
            r.task.cancel()
            update(id) { $0.state = .queued }
        }
        running = [:]
    }

    @discardableResult
    public func download(_ e: FileEntry, to destination: URL, conflict: ConflictPolicy = .rename) -> String {
        add([downloadOf(e, to: destination, conflict: conflict)])[0]
    }

    /// Many at once, as one write. `stamps` are Mac folders to date once all of them have arrived.
    @discardableResult
    public func download(_ files: [(entry: FileEntry, url: URL, conflict: ConflictPolicy)], stamps: [FolderStamp] = []) -> [String] {
        var added = files.map { downloadOf($0.entry, to: $0.url, conflict: $0.conflict) }
        let group = makeGroup(stamps, upload: false)
        for i in added.indices { added[i].group = group }
        let ids = add(added)
        if let group { settle(group) }              // an empty folder has nothing to wait for
        return ids
    }

    private func downloadOf(_ e: FileEntry, to destination: URL, conflict: ConflictPolicy) -> Transfer {
        Transfer(id: UUID().uuidString, deviceId: deviceId, fileId: e.id, name: e.name, size: Int64(e.size),
                 modifiedMs: e.modifiedMs, destination: destination.path, conflict: conflict, created: Date())
    }

    @discardableResult
    public func upload(_ file: URL, to directory: String, name: String? = nil,
                       conflict: ConflictPolicy = .rename) throws -> String {
        add([try uploadOf(file, to: directory, name: name, conflict: conflict)])[0]
    }

    /// Many at once. `stamps` are phone folders to date once all of them have arrived.
    @discardableResult
    public func upload(_ files: [(url: URL, directory: String, conflict: ConflictPolicy)],
                       stamps: [FolderStamp] = []) throws -> [String] {
        var added = try files.map { try uploadOf($0.url, to: $0.directory, name: nil, conflict: $0.conflict) }
        let group = makeGroup(stamps, upload: true)
        for i in added.indices { added[i].group = group }
        let ids = add(added)
        if let group { settle(group) }
        return ids
    }

    private func uploadOf(_ file: URL, to directory: String, name: String?, conflict: ConflictPolicy) throws -> Transfer {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw TransferError.notAFile }
        let modified = (attributes[.modificationDate] as? Date) ?? Date()
        var t = Transfer(id: UUID().uuidString, deviceId: deviceId, fileId: directory, name: name ?? file.lastPathComponent,
                         size: (attributes[.size] as? Int64) ?? 0, modifiedMs: Int64(modified.timeIntervalSince1970 * 1000),
                         destination: file.path, conflict: conflict, created: Date())
        t.isUpload = true
        return t
    }

    private func add(_ added: [Transfer]) -> [String] {
        transfers += added
        try? db?.write { db in
            for t in added { try Self.write(t, to: db) }
        }
        pump()
        onChange?()
        return added.map(\.id)
    }

    private func makeGroup(_ stamps: [FolderStamp], upload: Bool) -> String? {
        guard !stamps.isEmpty else { return nil }
        let group = Group(id: UUID().uuidString, deviceId: deviceId, isUpload: upload, stamps: stamps)
        groups[group.id] = group
        if let json = try? JSONEncoder().encode(group) {
            try? db?.write { try $0.execute(sql: "INSERT INTO groups (id, json) VALUES (?, ?)", arguments: [group.id, json]) }
        }
        return group.id
    }

    /// Sets a folder copy's dates once nothing of it is still on the way. A failed file may yet be resumed.
    private func settle(_ id: String) {
        guard let group = groups[id],
              !transfers.contains(where: { $0.group == id && $0.state != .done && $0.state != .cancelled }) else { return }
        if group.isUpload && (source == nil || group.deviceId != deviceId) { return }     // when the phone is back
        groups[id] = nil
        try? db?.write { try $0.execute(sql: "DELETE FROM groups WHERE id = ?", arguments: [id]) }
        let deepestFirst = group.stamps.filter { $0.modifiedMs > 0 }.sorted { $0.path.count > $1.path.count }
        if group.isUpload, let source {
            Task { for s in deepestFirst { try? await source.setFolderDate(s.path, modifiedMs: s.modifiedMs) } }
        } else {
            for s in deepestFirst {
                let date = Date(timeIntervalSince1970: Double(s.modifiedMs) / 1000)
                try? FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: s.path)
            }
        }
    }

    public func pause(_ id: String) {
        guard let t = transfer(id), !t.state.finished else { return }
        stop(id)
        update(id) { $0.state = .paused; $0.error = nil }
        pump()
    }

    /// Continues a paused, waiting or failed transfer.
    public func resume(_ id: String) {
        guard let t = transfer(id), [.paused, .waiting, .failed].contains(t.state) else { return }
        attempts[id] = 0
        update(id) { $0.state = .queued; $0.error = nil }
        pump()
    }

    public func pauseAll() {
        // Everything not yet started first, so a freed slot does not start one that is about to be paused.
        var changed: [Transfer] = []
        for i in transfers.indices where !transfers[i].state.finished && transfers[i].state != .paused {
            if let r = running.removeValue(forKey: transfers[i].id) {
                r.task.cancel()
                transfers[i].done = r.progress.done
            }
            transfers[i].state = .paused
            transfers[i].error = nil
            transfers[i].speed = 0
            changed.append(transfers[i])
        }
        saveAll(changed)
    }

    /// Continues what was paused. Failed ones are left for the user to look at.
    public func resumeAll() {
        var changed: [Transfer] = []
        for i in transfers.indices where transfers[i].state == .paused {
            attempts[transfers[i].id] = 0
            transfers[i].state = .queued
            changed.append(transfers[i])
        }
        saveAll(changed)
        pump()
    }

    /// One write for a whole folder's worth.
    private func saveAll(_ changed: [Transfer]) {
        guard !changed.isEmpty else { return }
        try? db?.write { db in
            for t in changed { try Self.write(t, to: db) }
        }
        onChange?()
    }

    public func cancel(_ id: String) {
        guard let t = transfer(id), !t.state.finished else { return }
        stop(id)
        if t.isUpload {
            if let source, t.deviceId == deviceId {
                let spec = Self.spec(t, sha256: "")
                Task { try? await source.abortUpload(spec) }
            }
        } else {
            try? FileManager.default.removeItem(at: Self.partFile(t))
        }
        update(id) { $0.state = .cancelled; $0.error = nil }
        pump()
    }

    public func clearFinished() {
        let gone = transfers.filter(\.state.finished).map(\.id)
        try? db?.write { db in
            for id in gone { try db.execute(sql: "DELETE FROM transfers WHERE id = ?", arguments: [id]) }
        }
        transfers.removeAll { $0.state.finished }
        onChange?()
    }

    public func snapshot() -> [Transfer] {
        let now = Date()
        for (id, var r) in running {
            let done = r.progress.done
            r.samples.append((now, done))
            r.samples.removeAll { now.timeIntervalSince($0.at) > 4 }
            running[id] = r
            if let i = transfers.firstIndex(where: { $0.id == id }) {
                transfers[i].done = done
                let first = r.samples[0], span = now.timeIntervalSince(first.at)
                if span > 0.3 { transfers[i].speed = max(0, Double(done - first.done) / span) }
            }
        }
        return transfers
    }

    /// Returns when the transfer finishes (done, failed or cancelled).
    public func wait(_ id: String) async -> Transfer? {
        guard let t = transfer(id) else { return nil }
        if t.state.finished { return t }
        return await withCheckedContinuation { waiters[id, default: []].append($0) }
    }

    // MARK: Moving off the phone

    /// A copy, then — only once that copy is verified and in place — `trash` for the original. Anything else
    /// (failed, cancelled, a changed file) leaves the phone as it was. `copied` hears how the copy ended.
    @discardableResult
    public func move(_ e: FileEntry, to destination: URL, conflict: ConflictPolicy = .rename,
                     copied: @Sendable (Transfer?) -> Void = { _ in },
                     trash: @Sendable (FileEntry) async -> Bool) async -> Bool {
        let id = download(e, to: destination, conflict: conflict)
        markMoves([id])
        let t = await wait(id)
        copied(t)
        // `done` means the SHA-256 matched the phone's; the file must also still be where it was put.
        guard let t, t.state == .done, t.size == Int64(e.size),
              (try? FileManager.default.attributesOfItem(atPath: t.destination)[.size] as? Int64) == t.size else { return false }
        return await trash(e)
    }

    private func markMoves(_ ids: [String]) { for id in ids { update(id) { $0.moves = true } } }

    /// False for temporary and app-private folders, where an app dropped on keeps its own passing copy.
    public static func isLastingPlace(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let library = home.path + "/Library/"
        if path.hasPrefix(library) {
            // iCloud Drive and the cloud storage folders are places people file things in.
            return ["Mobile Documents/", "CloudStorage/"].contains { path.hasPrefix(library + $0) }
        }
        return !["/private/var/", "/var/", "/private/tmp/", "/tmp/"].contains { path.hasPrefix($0) }
    }

    /// The same for a folder: only if every file of it is verified and in place does `trash` get them.
    @discardableResult
    public func move(_ folder: FolderDownload, copied: @Sendable (_ failed: Int) -> Void = { _ in },
                     trash: @Sendable ([FileEntry]) async -> Bool) async -> Bool {
        do { try folder.createFolders() } catch { copied(folder.files.count + 1); return false }
        let ids = download(folder.files.map { ($0.entry, $0.url, ConflictPolicy.rename) }, stamps: folder.folders)
        markMoves(ids)
        var failed = 0
        for (id, file) in zip(ids, folder.files) {
            let t = await wait(id)
            let kept = t.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.destination)[.size] as? Int64 }
            if t?.state != .done || t?.size != Int64(file.entry.size) || kept != t?.size { failed += 1 }
        }
        copied(failed)
        guard failed == 0 else { return false }
        return await trash(folder.files.map(\.entry))
    }

    // MARK: Running

    private func transfer(_ id: String) -> Transfer? { transfers.first { $0.id == id } }

    private func update(_ id: String, _ change: (inout Transfer) -> Void) {
        guard let i = transfers.firstIndex(where: { $0.id == id }) else { return }
        change(&transfers[i])
        if transfers[i].state != .running { transfers[i].speed = 0 }
        save(transfers[i])
        if transfers[i].state.finished {
            let t = transfers[i]
            if let group = t.group { settle(group) }
            waiters.removeValue(forKey: id)?.forEach { $0.resume(returning: t) }
        }
        onChange?()
    }

    private func save(_ t: Transfer) {
        try? db?.write { try Self.write(t, to: $0) }
    }

    private static func write(_ t: Transfer, to db: Database) throws {
        let json = try JSONEncoder().encode(t)
        try db.execute(sql: "INSERT OR REPLACE INTO transfers (id, json) VALUES (?, ?)", arguments: [t.id, json])
    }

    private func stop(_ id: String) {
        guard let r = running.removeValue(forKey: id) else { return }
        r.task.cancel()
        update(id) { $0.done = r.progress.done }
    }

    private func pump() {
        guard let source else { return }
        while running.count < concurrency {
            guard let t = transfers.first(where: { $0.state == .queued && $0.deviceId == deviceId }) else { break }
            let used = Set(running.values.map(\.slot))
            let slot = (0 ..< concurrency).first { !used.contains($0) } ?? 0
            let progress = Progress()
            progress.done = t.done
            update(t.id) { $0.state = .running; $0.error = nil }
            let task = Task {
                do {
                    let verifying = { @Sendable in await self.update(t.id) { $0.state = .verifying } }
                    let landed = t.isUpload
                        ? (path: try await Self.send(t, to: source, channel: .bulk(slot), progress: progress, verifying: verifying),
                           sha256: Data())
                        : try await Self.copy(t, from: source, channel: .bulk(slot), progress: progress, verifying: verifying)
                    self.finish(t.id, progress: progress, result: .success(landed))
                } catch {
                    self.finish(t.id, progress: progress, result: .failure(error))
                }
            }
            running[t.id] = Running(task: task, slot: slot, progress: progress)
        }
    }

    private func finish(_ id: String, progress: Progress, result: Result<(path: String, sha256: Data), Error>) {
        // Paused, cancelled or detached transfers have already been dealt with.
        guard let r = running[id], r.progress === progress else { return }
        running[id] = nil
        switch result {
        case .success(let (path, sha256)):
            attempts[id] = nil
            // Before the state changes: whoever hears "done" must already find the record.
            if let t = transfer(id), !t.isUpload {
                remember(CopyRecord(deviceId: t.deviceId, fileId: t.fileId, size: t.size, modifiedMs: t.modifiedMs,
                                    sha256: sha256, path: path))
            }
            update(id) { t in
                t.state = .done; t.done = t.size; t.error = nil
                if t.isUpload { t.landed = path } else { t.destination = path }
            }
        case .failure(let error):
            attempts[id, default: 0] += 1
            if Self.isTemporary(error), attempts[id]! < Self.maxAttempts {
                update(id) { $0.state = .waiting; $0.done = progress.done; $0.error = Self.describe(error) }
                retry(id, after: min(retryDelay * Double(attempts[id]!), retryDelay * 5))
            } else {
                update(id) { $0.state = .failed; $0.done = progress.done; $0.error = Self.describe(error) }
            }
        }
        pump()
    }

    private func retry(_ id: String, after delay: TimeInterval) {
        Task {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
            guard self.transfer(id)?.state == .waiting, self.source != nil else { return }
            if let reconnect = self.reconnect, let fresh = await reconnect() { self.source = fresh }
            guard self.transfer(id)?.state == .waiting else { return }
            self.update(id) { $0.state = .queued }
            self.pump()
        }
    }

    /// Worth retrying: the link dropped, as opposed to the phone saying no.
    static func isTemporary(_ error: Error) -> Bool {
        if error is URLError { return true }
        // The phone is still draining the request that was cut off, or has a different offset: ask again.
        if case ClientError.http(409) = error { return true }
        if case DownloadError.short = error { return true }
        return false
    }

    static func describe(_ error: Error) -> String {
        (error as? URLError)?.localizedDescription ?? (error as? CustomStringConvertible)?.description ?? error.localizedDescription
    }

    // MARK: One copy

    static func partFile(_ t: Transfer) -> URL {
        let destination = URL(fileURLWithPath: t.destination)
        return destination.deletingLastPathComponent().appendingPathComponent(".\(t.id.prefix(8)).andmac-part")
    }

    private static func copy(_ t: Transfer, from source: TransferSource, channel: FileChannel, progress: Progress,
                             verifying: @escaping @Sendable () async -> Void) async throws -> (path: String, sha256: Data) {
        let part = partFile(t)
        // The phone hashes while the bytes travel.
        async let expected = source.fileHash(id: t.fileId)
        try await Download.fill(part, from: source, id: t.fileId, size: t.size, channel: channel) { progress.done = $0 }
        await verifying()
        let phone = try await expected
        guard phone.size == t.size else {
            try? FileManager.default.removeItem(at: part)
            throw TransferError.changed
        }
        guard try sha256(of: part) == phone.sha256 else {
            try? FileManager.default.removeItem(at: part)
            progress.done = 0
            throw TransferError.corrupt
        }
        try Task.checkCancellation()
        let modified = Date(timeIntervalSince1970: Double(phone.modifiedMs) / 1000)
        try FileManager.default.setAttributes([.modificationDate: modified, .creationDate: modified], ofItemAtPath: part.path)
        return (try place(part, at: URL(fileURLWithPath: t.destination), conflict: t.conflict).path, phone.sha256)
    }

    private static func spec(_ t: Transfer, sha256: String) -> UploadSpec {
        UploadSpec(id: t.id, directory: t.fileId, name: t.name, size: t.size, modifiedMs: t.modifiedMs,
                   sha256: sha256, conflict: t.conflict)
    }

    /// One upload, in pieces so an interrupted one continues where the phone says it is.
    private static func send(_ t: Transfer, to target: TransferSource, channel: FileChannel, progress: Progress,
                             verifying: @escaping @Sendable () async -> Void) async throws -> String {
        let url = URL(fileURLWithPath: t.destination)
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? -1
        guard size == t.size else { throw TransferError.changedOnMac }
        let spec = spec(t, sha256: try sha256(of: url).map { String(format: "%02x", $0) }.joined())
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var offset = try await target.uploadOffset(spec, channel: channel)
        while true {
            try Task.checkCancellation()
            progress.done = offset
            try file.seek(toOffset: UInt64(offset))
            let chunk = try file.read(upToCount: uploadChunkSize) ?? Data()
            if offset + Int64(chunk.count) >= t.size { await verifying() }
            switch try await target.uploadChunk(spec, offset: offset, data: chunk, channel: channel) {
            case .done(let path, _): return path
            case .more(let next):
                guard next > offset else { throw URLError(.badServerResponse) }
                offset = next
            }
        }
    }

    static func sha256(of url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while true {
            let more = try autoreleasepool { () -> Bool in
                guard let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
                hash.update(data: chunk)
                return true
            }
            if !more { break }
        }
        return Data(hash.finalize())
    }

    /// Gives the verified file its name. `rename` never overwrites: "photo.jpg" becomes "photo 2.jpg".
    static func place(_ part: URL, at destination: URL, conflict: ConflictPolicy) throws -> URL {
        let fm = FileManager.default
        if conflict == .replace {
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: part)
            } else {
                try fm.moveItem(at: part, to: destination)
            }
            return destination
        }
        var url = destination
        var n = 1
        while true {
            do {
                try fm.moveItem(at: part, to: url)      // fails rather than overwriting
                return url
            } catch CocoaError.fileWriteFileExists {
                n += 1
                url = numbered(destination, n)
            }
        }
    }

    public static func numbered(_ url: URL, _ n: Int) -> URL {
        let ext = url.pathExtension, stem = url.deletingPathExtension().lastPathComponent
        let name = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
        return url.deletingLastPathComponent().appendingPathComponent(name)
    }
}

public enum TransferError: Error, CustomStringConvertible {
    case changed, corrupt, changedOnMac, notAFile
    public var description: String {
        switch self {
        case .changedOnMac: return "the file changed on the Mac during the copy"
        case .notAFile: return "that is not a file"
        case .changed: return "the file changed on the phone during the copy"
        case .corrupt: return "the copy does not match the phone's checksum"
        }
    }
}
