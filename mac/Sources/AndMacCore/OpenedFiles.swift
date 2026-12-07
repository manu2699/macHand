import Foundation
import CoreServices
import CryptoKit
import UniformTypeIdentifiers

/// Copies of phone files handed to other apps on this Mac. Kept apart from the preview cache because an app may
/// save into its copy: a changed copy is never overwritten or thrown away.
public struct OpenedFiles: Sendable {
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
    public func place(_ source: URL, _ e: FileEntry, deviceId: String) throws -> URL {
        let fm = FileManager.default
        let hash = SHA256.hash(data: Data("\(deviceId)\u{0}\(e.id)\u{0}\(e.size)\u{0}\(e.modifiedMs)".utf8))
        let folder = directory.appendingPathComponent(hash.prefix(16).map { String(format: "%02x", $0) }.joined())
        let copy = folder.appendingPathComponent(PreviewCache.safeName(e.name))
        if !fm.fileExists(atPath: copy.path) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: copy)
            let modified = e.modifiedMs > 0 ? Date(timeIntervalSince1970: Double(e.modifiedMs / 1000)) : Date()
            try fm.setAttributes([.modificationDate: modified, .posixPermissions: 0o644], ofItemAtPath: copy.path)
            var marked = copy
            var values = URLResourceValues()
            values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
            try marked.setResourceValues(values)
            try Data(Self.stamp(copy).utf8).write(to: folder.appendingPathComponent(".original"))
        }
        try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
        return copy
    }

    /// Size and date, to tell whether an app has saved into the copy since it was made.
    private static func stamp(_ file: URL) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: file.path)
        let size = (a?[.size] as? Int64) ?? -1
        let date = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
        return "\(size) \(Int(date))"
    }

    /// Removes copies not opened for `age` that are exactly as they were made.
    public func prune(olderThan age: TimeInterval, now: Date = Date()) {
        let fm = FileManager.default
        for folder in (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            guard let used = (try? fm.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date,
                  now.timeIntervalSince(used) > age,
                  let made = try? String(contentsOf: folder.appendingPathComponent(".original"), encoding: .utf8),
                  let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                          options: .skipsHiddenFiles),
                  // Anything else in there was put there by an app (a "Save As", a backup): keep it all.
                  files.count == 1, Self.stamp(files[0]) == made
            else { continue }
            try? fm.removeItem(at: folder)
        }
    }
}
