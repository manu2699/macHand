import Foundation

/// A folder's modification date, to be set once everything inside it is in place (writing a file changes it).
public struct FolderStamp: Codable, Equatable, Sendable {
    public var path: String
    public var modifiedMs: Int64
    public init(path: String, modifiedMs: Int64) { self.path = path; self.modifiedMs = modifiedMs }
}

/// What copying a phone folder to the Mac consists of.
public struct FolderDownload: Sendable {
    /// Parents before children, the folder itself first.
    public var folders: [FolderStamp]
    public var files: [(entry: FileEntry, url: URL)]

    /// `tree` is everything under `folder` (each entry naming its parent), to be written at `destination`.
    public init(_ folder: FileEntry, tree: [FileEntry], at destination: URL) {
        folders = [FolderStamp(path: destination.path, modifiedMs: folder.modifiedMs)]
        files = []
        // The phone gives full paths; the shortest parent is the folder itself.
        let root = tree.map(\.parent).min { $0.count < $1.count } ?? ""
        for e in tree {
            var url = destination
            for part in e.parent.dropFirst(root.count).split(separator: "/") { url.appendPathComponent(Self.safe(String(part))) }
            url.appendPathComponent(Self.safe(e.name))
            if e.kind == .directory { folders.append(FolderStamp(path: url.path, modifiedMs: e.modifiedMs)) }
            else { files.append((e, url)) }
        }
        folders.sort { $0.path.split(separator: "/").count < $1.path.split(separator: "/").count }
    }

    /// A name that cannot leave its folder. Dot files keep their dot: the copy should be the folder as it is.
    static func safe(_ name: String) -> String {
        let n = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return n.isEmpty || n == "." || n == ".." ? "_" : n
    }

    public func createFolders() throws {
        for folder in folders {
            try FileManager.default.createDirectory(atPath: folder.path, withIntermediateDirectories: true)
        }
    }
}

/// What a Mac folder holds, for adding it to the phone. Links and Finder's own bookkeeping are left out.
public struct LocalTree: Sendable {
    public struct Folder: Equatable, Sendable {
        public var path: [String]            // from the folder being added, which is [name]
        public var modifiedMs: Int64
    }
    public struct File: Equatable, Sendable {
        public var url: URL
        public var path: [String]            // the folder it is in
    }
    /// Parents before children.
    public var folders: [Folder] = []
    public var files: [File] = []

    public init(_ top: URL) throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .contentModificationDateKey]
        var pending: [(URL, [String])] = [(top, [top.lastPathComponent])]
        while !pending.isEmpty {
            let (url, path) = pending.removeFirst()
            let modified = try url.resourceValues(forKeys: keys).contentModificationDate ?? Date()
            folders.append(Folder(path: path, modifiedMs: Int64(modified.timeIntervalSince1970 * 1000)))
            let children = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for child in children {
                let values = try child.resourceValues(forKeys: keys)
                if values.isSymbolicLink == true || child.lastPathComponent == ".DS_Store" { continue }
                if values.isDirectory == true { pending.append((child, path + [child.lastPathComponent])) }
                else if values.isRegularFile == true { files.append(File(url: child, path: path)) }
            }
        }
    }
}
