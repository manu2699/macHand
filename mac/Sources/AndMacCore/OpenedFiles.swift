import Foundation
import CoreServices
import CryptoKit
import UniformTypeIdentifiers

/// Copies of phone files handed to other apps on this Mac. Kept apart from the preview cache because an app may
/// save into its copy: a changed copy is never overwritten or thrown away, and can be sent back to the phone.
public struct OpenedFiles: Sendable {
    /// Kept beside a copy: which phone file it is of.
    public struct Record: Codable, Equatable, Sendable {
        public let deviceId: String
        public var folder: String       // phone folder id
        public var name: String         // name on the phone
        public var size: Int64          // the phone's version this copy last matched
        public var modifiedMs: Int64
        var saved: String               // the copy's stamp when it last matched the phone
        var declined: String?           // a stamp the user chose not to send
        var copyName: String            // the file here; keeps its name if the phone's changes

        /// Whether the phone still has the version this copy came from. If not, sending must not replace it.
        public func matches(_ phone: FileEntry) -> Bool { Int64(phone.size) == size && phone.modifiedMs == modifiedMs }
    }

    /// A copy an app has saved into since.
    public struct Edit: Equatable, Sendable {
        public let copy: URL
        public let stamp: String        // changes with every further save
        public let record: Record
    }

    public let directory: URL

    public init(directory: URL = OpenedFiles.defaultDirectory()) { self.directory = directory }

    public static func defaultDirectory() -> URL {
        if let d = ProcessInfo.processInfo.environment["ANDMAC_CACHE_DIR"] { return URL(fileURLWithPath: d + "-opened") }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("and-mac/opened")
    }

    /// Files that would run, install or send the user somewhere when opened. These are previewed, never handed
    /// to an app: a phone's storage holds whatever any app or website put there.
    public static func isRunnable(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        if launchers.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .executable) || type.conforms(to: .script) || type.conforms(to: .application)
    }

    private static let launchers: Set<String> = [
        "action", "app", "applescript", "bundle", "command", "dmg", "fileloc", "inetloc", "iso", "jar", "kext",
        "mobileconfig", "mpkg", "osax", "pkg", "plugin", "prefpane", "provisionprofile", "qlgenerator", "saver",
        "scpt", "scptd", "service", "shortcut", "terminal", "tool", "url", "webloc", "wdgt", "workflow",
    ]

    /// The copy to open, made from `source` unless this version of the file was opened before. It carries the
    /// quarantine mark of a download, so macOS applies its usual checks.
    public func place(_ source: URL, _ e: FileEntry, deviceId: String, folder phoneFolder: String) throws -> URL {
        let fm = FileManager.default
        let hash = SHA256.hash(data: Data("\(deviceId)\u{0}\(e.id)\u{0}\(e.size)\u{0}\(e.modifiedMs)".utf8))
        let folder = directory.appendingPathComponent(hash.prefix(16).map { String(format: "%02x", $0) }.joined())
        let copy = folder.appendingPathComponent(PreviewCache.safeName(e.name))
        var record = Self.record(in: folder)
        // After sending, this folder holds a newer version than the one asked for; remake it unless edited again.
        if let r = record, !r.matches(e), Self.stamp(copy) == r.saved { try? fm.removeItem(at: copy) }
        if !fm.fileExists(atPath: copy.path) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: copy)
            let modified = e.modifiedMs > 0 ? Date(timeIntervalSince1970: Double(e.modifiedMs / 1000)) : Date()
            try fm.setAttributes([.modificationDate: modified, .posixPermissions: 0o644], ofItemAtPath: copy.path)
            var marked = copy
            var values = URLResourceValues()
            values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
            try marked.setResourceValues(values)
            record = Record(deviceId: deviceId, folder: phoneFolder, name: e.name, size: Int64(e.size),
                            modifiedMs: e.modifiedMs, saved: Self.stamp(copy), copyName: copy.lastPathComponent)
        }
        if var r = record {
            r.folder = phoneFolder
            r.declined = nil        // opened again: offer to send once more
            try Self.write(r, in: folder)
        }
        try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
        return copy
    }

    /// Copies of this phone's files that were saved into and not sent back or declined.
    public func edits(deviceId: String) -> [Edit] {
        folders().compactMap { folder in
            guard let r = Self.record(in: folder), r.deviceId == deviceId,
                  !r.name.hasPrefix("."),                       // the phone refuses hidden names
                  let copy = Self.files(in: folder).first(where: { $0.lastPathComponent == r.copyName })
            else { return nil }
            let stamp = Self.stamp(copy)
            return stamp == r.saved || stamp == r.declined ? nil : Edit(copy: copy, stamp: stamp, record: r)
        }
        .sorted { $0.copy.path < $1.copy.path }
    }

    public func decline(_ edit: Edit) {
        change(edit) { $0.declined = edit.stamp }
    }

    /// A still copy to upload, so a save during the upload cannot spoil it.
    public func snapshot(_ edit: Edit) throws -> URL {
        let folder = edit.copy.deletingLastPathComponent().appendingPathComponent(".sending/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let still = folder.appendingPathComponent(edit.copy.lastPathComponent)
        try FileManager.default.copyItem(at: edit.copy, to: still)
        return still
    }

    /// The phone now has the edit, as `phone`.
    public func sent(_ edit: Edit, as phone: FileEntry) {
        change(edit) {
            $0.name = phone.name; $0.size = Int64(phone.size); $0.modifiedMs = phone.modifiedMs
            $0.saved = edit.stamp; $0.declined = nil
        }
    }

    private func change(_ edit: Edit, _ body: (inout Record) -> Void) {
        let folder = edit.copy.deletingLastPathComponent()
        guard var r = Self.record(in: folder) else { return }
        body(&r)
        try? Self.write(r, in: folder)
    }

    private func folders() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    }

    private static func files(in folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                      options: .skipsHiddenFiles)) ?? []
    }

    private static func record(in folder: URL) -> Record? {
        (try? Data(contentsOf: folder.appendingPathComponent(".record")))
            .flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    private static func write(_ r: Record, in folder: URL) throws {
        try JSONEncoder().encode(r).write(to: folder.appendingPathComponent(".record"), options: .atomic)
    }

    /// Size and date, to tell whether an app has saved into the copy.
    private static func stamp(_ file: URL) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: file.path)
        let size = (a?[.size] as? Int64) ?? -1
        let date = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
        return "\(size) \(Int(date * 1000))"
    }

    /// Removes copies not opened for `age` that hold nothing the phone does not.
    public func prune(olderThan age: TimeInterval, now: Date = Date()) {
        let fm = FileManager.default
        for folder in folders() {
            guard let used = (try? fm.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date,
                  now.timeIntervalSince(used) > age,
                  let record = Self.record(in: folder),
                  // Anything else in there was put there by an app (a "Save As", a backup): keep it all.
                  let copy = Self.files(in: folder).only, Self.stamp(copy) == record.saved
            else { continue }
            try? fm.removeItem(at: folder)
        }
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
