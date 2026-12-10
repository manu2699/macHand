import Foundation

public typealias ClipItem = Andmac_V1_ClipItem

/// What may cross between the Mac's pasteboard and the phone (007).
public enum ClipboardPolicy {
    /// Pasteboard types that password managers and apps put next to a secret or a one-off value
    /// (http://nspasteboard.org): such a copy is never shared and never remembered.
    public static let concealedType = "org.nspasteboard.ConcealedType"
    public static let transientType = "org.nspasteboard.TransientType"

    public static let maxTextCharacters = 1_000_000
    public static let maxImageBytes = 8 * 1024 * 1024

    /// Whether a pasteboard holding these types must be left alone.
    public static func isSensitive(types: [String]) -> Bool {
        types.contains(concealedType) || types.contains(transientType)
    }

    /// Why this clip is not worth sending, or nil.
    public static func refusal(_ item: ClipItem) -> String? {
        switch item.kind {
        case .text:
            if item.text.isEmpty { return "empty" }
            return item.text.count > maxTextCharacters ? "too large" : nil
        case .image:
            if item.image.isEmpty { return "empty" }
            if item.image.count > maxImageBytes { return "too large" }
            return item.mime == "image/png" || item.mime == "image/jpeg" ? nil : "unsupported image"
        case .UNRECOGNIZED: return "unsupported"
        }
    }
}

/// What moved over the clipboard lately, newest first. Kept in memory; the app saves it only when the owner has
/// turned history on, and then only the text (an image's bytes are never written to disk).
public struct ClipboardHistory: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var fromPhone: Bool
        public var isImage: Bool
        public var text: String
        public var width: Int
        public var height: Int
        public var at: Date
        /// In memory only.
        public var image: Data?

        enum CodingKeys: String, CodingKey { case id, fromPhone, isImage, text, width, height, at }

        public init(id: String = UUID().uuidString, fromPhone: Bool, text: String = "", image: Data? = nil,
                    width: Int = 0, height: Int = 0, at: Date = Date()) {
            self.id = id; self.fromPhone = fromPhone; self.text = text; self.image = image
            self.isImage = image != nil; self.width = width; self.height = height; self.at = at
        }

        public var isLink: Bool {
            guard !isImage, !text.contains(where: \.isWhitespace), let url = URL(string: text) else { return false }
            return url.scheme == "http" || url.scheme == "https"
        }
    }

    public static let limit = 50
    public static let lifetime: TimeInterval = 24 * 3600

    public private(set) var entries: [Entry] = []

    public init() {}

    /// Adds an entry unless the same id is already there; returns whether it was new.
    @discardableResult
    public mutating func add(_ entry: Entry, now: Date = Date()) -> Bool {
        guard !entries.contains(where: { $0.id == entry.id }) else { return false }
        entries.insert(entry, at: 0)
        prune(now: now)
        return true
    }

    public mutating func prune(now: Date = Date()) {
        entries.removeAll { now.timeIntervalSince($0.at) > Self.lifetime }
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }

    public mutating func clear() { entries = [] }

    public static func load(from url: URL, now: Date = Date()) -> ClipboardHistory {
        var h = (try? JSONDecoder().decode(ClipboardHistory.self, from: Data(contentsOf: url))) ?? ClipboardHistory()
        h.prune(now: now)
        return h
    }

    /// Text and a note that an image existed; never an image's bytes.
    public func save(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
