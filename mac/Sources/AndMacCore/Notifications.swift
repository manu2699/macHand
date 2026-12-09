import Foundation

public typealias PhoneNotification = Andmac_V1_PhoneNotification
public typealias NotificationAccess = Andmac_V1_NotificationAccess

/// The notifications the phone has shown this Mac, newest first (006). Pure bookkeeping: what is on screen, what is
/// unread, what was dismissed here. The app turns the changes it reports into banners.
public struct NotificationLog: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var key: String
        public var packageName: String
        public var appName: String
        public var title: String
        public var text: String
        public var postedMs: Int64
        public var category: String
        public var canReply: Bool
        public var replyLabel: String
        public var canOpen: Bool
        public var groupKey: String
        public var unread: Bool
        public var id: String { key }
        public var posted: Date { Date(timeIntervalSince1970: Double(postedMs) / 1000) }

        public init(_ n: PhoneNotification, unread: Bool = true) {
            key = n.key; packageName = n.packageName; appName = n.appName; title = n.title; text = n.text
            postedMs = n.postedMs; category = n.category; canReply = n.canReply; replyLabel = n.replyLabel
            canOpen = n.canOpen; groupKey = n.groupKey; self.unread = unread
        }
    }

    /// What applying news did, for the app to act on.
    public struct Change: Equatable, Sendable {
        /// Worth a banner: new here, or changed since the Mac last showed it.
        public var banners: [Item] = []
        /// Gone from the phone: their banners go too.
        public var removed: [String] = []
    }

    public private(set) var items: [Item] = []
    /// Dismissed here, as key and content: a late replay or listing must not bring them back, but the phone posting
    /// the same key again with something new (the next message of a chat) is news.
    private var dismissed: [String] = []

    private static func signature(_ key: String, _ title: String, _ text: String) -> String { "\(key)\n\(title)\n\(text)" }
    /// How many are kept, and how many dismissed keys are remembered.
    public static let limit = 200

    public init() {}

    public var unread: Int { items.reduce(0) { $0 + ($1.unread ? 1 : 0) } }

    public mutating func markAllRead() {
        for i in items.indices { items[i].unread = false }
    }

    /// New or updated notifications from the phone's event stream.
    @discardableResult
    public mutating func post(_ notes: [PhoneNotification], quiet: Bool = false) -> [Item] {
        var shown: [Item] = []
        for n in notes where !n.key.isEmpty && !dismissed.contains(Self.signature(n.key, n.title, n.text)) {
            var item = Item(n)
            if let at = items.firstIndex(where: { $0.key == n.key }) {
                // The phone updates a notification as it changes (a chat grows); only a change is news.
                let same = items[at].title == item.title && items[at].text == item.text
                item.unread = same ? items[at].unread : true
                items.remove(at: at)
                if same { items.insert(item, at: 0); continue }
            }
            if quiet { item.unread = false }
            items.insert(item, at: 0)
            if !quiet { shown.append(item) }
        }
        items.sort { $0.postedMs > $1.postedMs }
        if items.count > Self.limit { items.removeLast(items.count - Self.limit) }
        return shown
    }

    @discardableResult
    public mutating func remove(_ keys: [String]) -> [String] {
        let gone = items.filter { keys.contains($0.key) }.map(\.key)
        items.removeAll { keys.contains($0.key) }
        return gone
    }

    /// Dismissed on this Mac.
    public mutating func dismiss(_ keys: [String]) {
        dismissed.append(contentsOf: items.filter { keys.contains($0.key) }.map { Self.signature($0.key, $0.title, $0.text) })
        remove(keys)
        if dismissed.count > 500 { dismissed.removeFirst(dismissed.count - 500) }
    }

    /// The phone's shade, listed on connect: drops what the phone no longer shows and adds what this Mac never saw
    /// (shown as new, unless `quiet`: the first look at a phone's shade is not news). Returns the keys dropped and
    /// the items added.
    public mutating func reconcile(with active: [PhoneNotification], quiet: Bool = false) -> (gone: [String], found: [Item]) {
        let keys = Set(active.map(\.key))
        let gone = items.filter { !keys.contains($0.key) }.map(\.key)
        items.removeAll { !keys.contains($0.key) }
        let known = Set(items.map(\.key))
        let found = post(active.filter { !known.contains($0.key) }, quiet: quiet)
        return (gone, found)
    }

    public mutating func apply(_ event: Andmac_V1_Event) -> Change {
        var change = Change()
        if !event.notificationsPosted.isEmpty { change.banners = post(event.notificationsPosted) }
        if !event.notificationsRemoved.isEmpty { change.removed = remove(event.notificationsRemoved) }
        return change
    }

    /// Kept between runs so the panel still has something to show while the phone is away.
    public static func load(from url: URL) -> NotificationLog {
        (try? JSONDecoder().decode(NotificationLog.self, from: Data(contentsOf: url))) ?? NotificationLog()
    }

    public func save(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
