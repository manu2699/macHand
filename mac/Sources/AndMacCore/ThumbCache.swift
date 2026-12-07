import Foundation
import GRDB
import CryptoKit

/// Mac-side thumbnail cache (003): JPEG files on disk, indexed in SQLite (GRDB) by
/// (deviceId, fileId, thumbVersion, size), LRU eviction by last access, default cap 2 GB.
public final class ThumbCache: @unchecked Sendable {
    private let dir: URL
    private let db: DatabaseQueue
    public var capBytes: Int64

    public init(directory: URL, capBytes: Int64 = 2 * 1024 * 1024 * 1024) throws {
        self.dir = directory
        self.capBytes = capBytes
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("files"), withIntermediateDirectories: true)
        db = try DatabaseQueue(path: directory.appendingPathComponent("index.sqlite").path)
        try db.write { db in
            try db.create(table: "thumbs", ifNotExists: true) { t in
                t.column("deviceId", .text).notNull()
                t.column("fileId", .text).notNull()
                t.column("version", .text).notNull()
                t.column("size", .integer).notNull()
                t.column("file", .text).notNull()
                t.column("bytes", .integer).notNull()
                t.column("lastAccess", .double).notNull()
                t.primaryKey(["deviceId", "fileId", "version", "size"])
            }
            try db.create(index: "thumbs_lru", on: "thumbs", columns: ["lastAccess"], ifNotExists: true)
        }
    }

    private func fileName(_ deviceId: String, _ fileId: String, _ version: String, _ size: Int) -> String {
        let h = SHA256.hash(data: Data("\(deviceId)\u{0}\(fileId)\u{0}\(version)\u{0}\(size)".utf8))
        return h.map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    /// Cached bytes or nil. Touches lastAccess.
    public func get(deviceId: String, fileId: String, version: String, size: Int = 384) -> Data? {
        let now = Date().timeIntervalSince1970
        let name: String? = try? db.write { db in
            let row = try Row.fetchOne(db, sql: "SELECT file FROM thumbs WHERE deviceId=? AND fileId=? AND version=? AND size=?",
                                       arguments: [deviceId, fileId, version, size])
            guard let file: String = row?["file"] else { return nil }
            try db.execute(sql: "UPDATE thumbs SET lastAccess=? WHERE deviceId=? AND fileId=? AND version=? AND size=?",
                           arguments: [now, deviceId, fileId, version, size])
            return file
        }
        guard let name else { return nil }
        return try? Data(contentsOf: dir.appendingPathComponent("files/\(name)"))
    }

    public func contains(deviceId: String, fileId: String, version: String, size: Int = 384) -> Bool {
        (try? db.read { db in
            try Bool.fetchOne(db, sql: "SELECT 1 FROM thumbs WHERE deviceId=? AND fileId=? AND version=? AND size=?",
                              arguments: [deviceId, fileId, version, size]) ?? false
        }) ?? false
    }

    public func put(_ data: Data, deviceId: String, fileId: String, version: String, size: Int = 384) throws {
        let name = fileName(deviceId, fileId, version, size)
        try data.write(to: dir.appendingPathComponent("files/\(name)"), options: .atomic)
        try db.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO thumbs (deviceId, fileId, version, size, file, bytes, lastAccess) VALUES (?,?,?,?,?,?,?)
                """, arguments: [deviceId, fileId, version, size, name, data.count, Date().timeIntervalSince1970])
        }
        try evictIfNeeded()
    }

    public var totalBytes: Int64 {
        (try? db.read { try Int64.fetchOne($0, sql: "SELECT COALESCE(SUM(bytes),0) FROM thumbs") ?? 0 }) ?? 0
    }

    public var count: Int {
        (try? db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM thumbs") ?? 0 }) ?? 0
    }

    /// Drop least-recently-used entries until under 90% of the cap.
    public func evictIfNeeded() throws {
        var total = totalBytes
        guard total > capBytes else { return }
        let target = capBytes / 10 * 9
        let rows = try db.read { try Row.fetchAll($0, sql: "SELECT deviceId,fileId,version,size,file,bytes FROM thumbs ORDER BY lastAccess ASC") }
        for r in rows where total > target {
            let file: String = r["file"]; let bytes: Int64 = r["bytes"]
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("files/\(file)"))
            try db.write { db in
                try db.execute(sql: "DELETE FROM thumbs WHERE deviceId=? AND fileId=? AND version=? AND size=?",
                               arguments: [r["deviceId"] as String, r["fileId"] as String, r["version"] as String, r["size"] as Int])
            }
            total -= bytes
        }
    }

    public static func defaultDirectory() -> URL {
        // Dev aid: measure cold-cache runs without touching the real cache.
        if let d = ProcessInfo.processInfo.environment["ANDMAC_CACHE_DIR"] { return URL(fileURLWithPath: d) }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("and-mac/thumbs")
    }
}
