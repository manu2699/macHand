import Foundation
import GRDB

public typealias FileInfo = Andmac_V1_FileInfo

/// What the phone read out of a file, kept so it is asked once (the file's date and size say when to ask again).
/// Folder totals are not kept: they change without the folder saying so.
public final class InfoCache: @unchecked Sendable {
    private let db: DatabaseQueue

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseQueue(path: directory.appendingPathComponent("info.sqlite").path)
        try db.write { db in
            try db.create(table: "info", ifNotExists: true) { t in
                t.column("deviceId", .text).notNull()
                t.column("fileId", .text).notNull()
                t.column("version", .text).notNull()
                t.column("value", .blob).notNull()
                t.primaryKey(["deviceId", "fileId"])
            }
        }
    }

    static func version(_ e: FileEntry) -> String { "\(e.modifiedMs)-\(e.size)" }

    public func get(_ e: FileEntry, deviceId: String) -> FileInfo? {
        let data: Data? = try? db.read { db in
            try Data.fetchOne(db, sql: "SELECT value FROM info WHERE deviceId = ? AND fileId = ? AND version = ?",
                              arguments: [deviceId, e.id, Self.version(e)])
        }
        return data.flatMap { try? FileInfo(serializedBytes: $0) }
    }

    public func put(_ info: FileInfo, for e: FileEntry, deviceId: String) {
        guard e.kind != .directory, info.error.isEmpty, let data = try? info.serializedData() else { return }
        try? db.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO info VALUES (?, ?, ?, ?)",
                           arguments: [deviceId, e.id, Self.version(e), data])
        }
    }
}

/// Camera data the way photo apps write it.
public enum PhotoText {
    /// "samsung" + "SM-S911B" reads as both; "Canon" + "Canon EOS R5" would say Canon twice.
    public static func camera(make: String, model: String) -> String {
        if make.isEmpty || model.lowercased().hasPrefix(make.lowercased()) { return model }
        let brand = make == make.lowercased() ? make.prefix(1).uppercased() + make.dropFirst() : make
        return model.isEmpty ? brand : "\(brand) \(model)"
    }

    public static func exposure(_ seconds: Double) -> String? {
        guard seconds > 0 else { return nil }
        if seconds < 0.5 { return "1/\(Int((1 / seconds).rounded())) s" }
        return "\(number(seconds)) s"
    }

    public static func aperture(_ f: Double) -> String? { f > 0 ? "ƒ/\(number(f))" : nil }
    public static func focalLength(_ mm: Double) -> String? { mm > 0 ? "\(number(mm)) mm" : nil }

    public static func place(latitude: Double, longitude: Double) -> String {
        String(format: "%.5f° %@, %.5f° %@", abs(latitude), latitude < 0 ? "S" : "N",
               abs(longitude), longitude < 0 ? "W" : "E")
    }

    private static func number(_ x: Double) -> String {
        let text = String(format: "%.1f", x)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }
}
