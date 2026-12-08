import Foundation

/// The cleanup collections (CLAUDE.md, "Smart collections"): each is a search the phone can answer from its media
/// index, followed by a walk for what the index does not have.
public enum SmartCollection: String, CaseIterable, Sendable {
    case largest, largeVideos, screenshots, screenRecordings, messaging, downloads, oldApks

    public var title: String {
        switch self {
        case .largest: return "Largest Files"
        case .largeVideos: return "Large Videos"
        case .screenshots: return "Screenshots"
        case .screenRecordings: return "Screen Recordings"
        case .messaging: return "Messaging Media"
        case .downloads: return "Downloads"
        case .oldApks: return "Old APKs"
        }
    }

    /// What is in it, for the empty state and the sidebar's tooltip.
    public var explanation: String {
        switch self {
        case .largest: return "Files over 50 MB."
        case .largeVideos: return "Videos over 100 MB."
        case .screenshots: return "Pictures in Screenshots folders."
        case .screenRecordings: return "Videos in screen recording folders."
        case .messaging: return "Media and documents from WhatsApp, Telegram, Signal and other messaging apps."
        case .downloads: return "Everything in Download folders."
        case .oldApks: return "Android app installers more than 30 days old."
        }
    }

    public struct Query: Equatable, Sendable {
        public var kinds: [Andmac_V1_FileKind] = []
        public var minSize: Int64 = 0
        public var modifiedBeforeMs: Int64 = 0
        public var folders: [String] = []

        public init(kinds: [Andmac_V1_FileKind] = [], minSize: Int64 = 0, modifiedBeforeMs: Int64 = 0, folders: [String] = []) {
            self.kinds = kinds; self.minSize = minSize; self.modifiedBeforeMs = modifiedBeforeMs; self.folders = folders
        }
    }

    public func query(now: Date = Date()) -> Query {
        switch self {
        case .largest: return Query(minSize: 50_000_000)
        case .largeVideos: return Query(kinds: [.video], minSize: 100_000_000)
        case .screenshots: return Query(kinds: [.image], folders: ["Screenshots"])
        case .screenRecordings:
            return Query(kinds: [.video], folders: ["Screen recordings", "ScreenRecords", "ScreenRecorder", "Screen Recorder"])
        case .messaging:
            return Query(kinds: [.image, .video, .audio, .document], folders: [
                "WhatsApp", "WhatsApp Business", "com.whatsapp", "com.whatsapp.w4b", "Telegram", "org.telegram.messenger",
                "Signal", "org.thoughtcrime.securesms", "Messenger", "Viber", "Snapchat", "Instagram",
            ])
        case .downloads: return Query(folders: ["Download", "Downloads"])
        case .oldApks:
            return Query(kinds: [.apk], modifiedBeforeMs: Int64((now.timeIntervalSince1970 - 30 * 86400) * 1000))
        }
    }

    /// The order it opens in: by size where size is the point, otherwise newest first.
    public var sortsBySize: Bool { self == .largest || self == .largeVideos }
}
