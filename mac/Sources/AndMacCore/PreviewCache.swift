import Foundation
import CryptoKit

/// Temp copies of phone files for preview (originals for images, documents for Quick Look). Keyed by the
/// file's id and version, kept under their real name so macOS picks the right renderer, LRU capped.
public actor PreviewCache {
    private let dir: URL
    private let capBytes: Int64
    private var running: [String: (task: Task<URL, Error>, waiters: Int)] = [:]

    public init(directory: URL, capBytes: Int64 = 1024 * 1024 * 1024) throws {
        dir = directory
        self.capBytes = capBytes
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func defaultDirectory() -> URL {
        if let d = ProcessInfo.processInfo.environment["ANDMAC_CACHE_DIR"] { return URL(fileURLWithPath: d + "-previews") }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("and-mac/previews")
    }

    private static func key(_ deviceId: String, _ e: FileEntry) -> String {
        let h = SHA256.hash(data: Data("\(deviceId)\u{0}\(e.id)\u{0}\(e.size)\u{0}\(e.modifiedMs)".utf8))
        return h.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The local copy, downloading it if needed. Cancelling every caller cancels the download; the
    /// partial file is kept and continued next time.
    public func file(for e: FileEntry, deviceId: String, from source: RangeSource) async throws -> URL {
        let key = Self.key(deviceId, e)
        let folder = dir.appendingPathComponent(key)
        let final = folder.appendingPathComponent(Self.safeName(e.name))
        if FileManager.default.fileExists(atPath: final.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
            return final
        }
        let task: Task<URL, Error>
        if let r = running[key], !r.task.isCancelled {
            task = r.task
            running[key]!.waiters += 1
        } else {
            let size = Int64(e.size), id = e.id
            task = Task {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let part = folder.appendingPathComponent(".part")
                try await Download.fill(part, from: source, id: id, size: size, channel: .media)
                try FileManager.default.moveItem(at: part, to: final)
                return final
            }
            running[key] = (task, 1)
        }
        defer { leave(key, task) }
        let url = try await withTaskCancellationHandler { try await task.value } onCancel: {
            Task { await self.abandon(key, task) }
        }
        trim(keeping: key)
        return url
    }

    private func abandon(_ key: String, _ task: Task<URL, Error>) {
        guard let r = running[key], r.task == task, r.waiters <= 1 else { return }
        task.cancel()
    }

    private func leave(_ key: String, _ task: Task<URL, Error>) {
        guard var r = running[key], r.task == task else { return }
        r.waiters -= 1
        if r.waiters <= 0 { running[key] = nil } else { running[key] = r }
    }

    /// A phone file name used as a local one: no path separators, no hidden or empty names.
    public static func safeName(_ name: String) -> String {
        var n = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        while n.hasPrefix(".") { n.removeFirst() }
        return n.isEmpty ? "file" : n
    }

    private func trim(keeping: String) {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var sized = folders.map { f -> (URL, Date, Int64) in
            let files = (try? fm.contentsOfDirectory(at: f, includingPropertiesForKeys: [.fileSizeKey], options: [])) ?? []
            let bytes = files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            let used = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (f, used, bytes)
        }
        var total = sized.reduce(0) { $0 + $1.2 }
        sized.sort { $0.1 < $1.1 }
        for (f, _, bytes) in sized where total > capBytes {
            let key = f.lastPathComponent
            if key == keeping || running[key] != nil { continue }
            try? fm.removeItem(at: f)
            total -= bytes
        }
    }
}
