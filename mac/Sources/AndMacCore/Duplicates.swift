import Foundation
import ImageIO
import CoreGraphics

/// Duplicate and near-duplicate detection (CLAUDE.md, "Cleanup tools"). Exact copies: same size, then same
/// SHA-256. Near ones: a perceptual hash of the grid thumbnail, plus how close in time the two were taken.
public enum Duplicates {
    public struct Group: Identifiable, Equatable, Sendable {
        public enum Kind: Sendable { case exact, similar }
        public let kind: Kind
        /// The suggested keeper first.
        public let files: [FileEntry]
        public var id: String { files[0].id }
        public var keeper: FileEntry { files[0] }
        /// What trashing all but the keeper would free.
        public var spare: UInt64 { files.dropFirst().reduce(0) { $0 + $1.size } }

        public init(kind: Kind, files: [FileEntry]) { self.kind = kind; self.files = files }
    }

    /// Files worth hashing: those whose size another file has.
    public static func sameSize(_ files: [FileEntry]) -> [FileEntry] {
        Dictionary(grouping: files.filter { $0.size > 0 }, by: \.size).values.filter { $0.count > 1 }
            .sorted { $0[0].size > $1[0].size }.flatMap { $0 }
    }

    /// `hashes` by file id; files without one are left alone.
    public static func exact(_ files: [FileEntry], hashes: [String: Data]) -> [Group] {
        var by: [Data: [FileEntry]] = [:]
        for f in files { if let h = hashes[f.id] { by[h, default: []].append(f) } }
        return by.values.filter { $0.count > 1 }
            .map { Group(kind: .exact, files: $0.sorted(by: preferred)) }
            .sorted { ($0.spare, $1.keeper.name) > ($1.spare, $0.keeper.name) }
    }

    // MARK: Near duplicates

    /// Hashes that differ in at most this many bits are the same picture whenever it was made (resized, re-saved).
    static let samePicture = 3
    /// Taken within `burstMs` of each other, this much difference is still the same shot.
    static let sameShot = 12
    static let burstMs: Int64 = 10_000

    /// A flat picture (a black frame, a blank page) hashes to almost nothing and would match any other.
    static func isTelling(_ hash: UInt64) -> Bool { (6...58).contains(hash.nonzeroBitCount) }

    public static func similar(_ files: [FileEntry], hashes: [String: UInt64]) -> [Group] {
        let items = files.compactMap { f in hashes[f.id].map { (file: f, hash: $0, at: f.takenMs > 0 ? f.takenMs : f.modifiedMs) } }
            .filter { isTelling($0.hash) }
            .sorted { $0.at < $1.at }
        var parent = Array(items.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        func join(_ a: Int, _ b: Int) { parent[root(a)] = root(b) }
        func distance(_ a: Int, _ b: Int) -> Int { (items[a].hash ^ items[b].hash).nonzeroBitCount }

        // Bursts: only neighbours in time need comparing.
        for i in items.indices {
            var j = i + 1
            while j < items.count, items[j].at - items[i].at <= burstMs {
                if distance(i, j) <= sameShot { join(i, j) }
                j += 1
            }
        }
        // The same picture at any time. Two hashes at most 3 bits apart agree on one of their four quarters, so
        // only files sharing a quarter are compared: a whole library would otherwise take a billion comparisons.
        for quarter in 0..<4 {
            var buckets: [UInt64: [Int]] = [:]
            for i in items.indices { buckets[(items[i].hash >> UInt64(quarter * 16)) & 0xFFFF, default: []].append(i) }
            for bucket in buckets.values where bucket.count > 1 {
                for (n, i) in bucket.enumerated() {
                    for j in bucket[(n + 1)...] where distance(i, j) <= samePicture { join(i, j) }
                }
            }
        }
        var groups: [Int: [FileEntry]] = [:]
        for i in items.indices { groups[root(i), default: []].append(items[i].file) }
        return groups.values.filter { $0.count > 1 }
            .map { Group(kind: .similar, files: $0.sorted(by: preferred)) }
            .sorted { ($0.spare, $1.keeper.name) > ($1.spare, $0.keeper.name) }
    }

    /// 9×8 grey, one bit per neighbouring pair: whether it gets brighter to the right ("dHash").
    public static func perceptualHash(_ jpeg: Data) -> UInt64? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 72)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            return true
        }
        guard drawn else { return nil }
        var hash: UInt64 = 0
        for row in 0..<8 {
            for column in 0..<8 { hash = hash << 1 | (pixels[row * 9 + column] < pixels[row * 9 + column + 1] ? 1 : 0) }
        }
        return hash
    }

    // MARK: Which one to keep

    /// Passed around or fetched copies rather than the original.
    private static func isSecondHand(_ f: FileEntry) -> Bool {
        let folders = Set(f.parent.lowercased().split(separator: "/").map(String.init))
        return !folders.isDisjoint(with: ["whatsapp", "whatsapp business", "com.whatsapp", "telegram", "signal",
                                          "messenger", "download", "downloads"])
    }

    /// "photo (1).jpg", "photo copy.jpg", "photo 2.jpg".
    private static func isNamedAsCopy(_ name: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        return stem.range(of: #"( \(\d+\)| copy( \d+)?| \d)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// True when `a` is the better one to keep: most pixels, then bytes; then the original over a passed-around or
    /// copied one, then the oldest.
    static func preferred(_ a: FileEntry, _ b: FileEntry) -> Bool {
        let pixels = { (f: FileEntry) in UInt64(f.width) * UInt64(f.height) }
        if pixels(a) != pixels(b), pixels(a) > 0, pixels(b) > 0 { return pixels(a) > pixels(b) }
        if a.size != b.size { return a.size > b.size }
        if isSecondHand(a) != isSecondHand(b) { return !isSecondHand(a) }
        if isNamedAsCopy(a.name) != isNamedAsCopy(b.name) { return !isNamedAsCopy(a.name) }
        if a.modifiedMs != b.modifiedMs { return a.modifiedMs < b.modifiedMs }
        if a.name.count != b.name.count { return a.name.count < b.name.count }
        return a.id < b.id
    }
}
