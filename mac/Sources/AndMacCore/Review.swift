import Foundation

/// A cull of photos and videos (CLAUDE.md, "Review mode"): one at a time, each kept, rejected or skipped, any
/// step undone. Nothing happens to a file until a batch action is chosen at the end.
public struct ReviewSession: Equatable, Sendable {
    public enum Decision: Sendable, Equatable { case keep, reject, skip }

    public private(set) var items: [FileEntry]
    /// `items.count` once everything has been looked at.
    public private(set) var index: Int
    public private(set) var decisions: [String: Decision] = [:]
    private var history: [(index: Int, id: String, before: Decision?)] = []

    public init(_ items: [FileEntry], startingAt id: String? = nil) {
        self.items = items
        index = items.firstIndex { $0.id == id } ?? 0
    }

    public static func == (a: ReviewSession, b: ReviewSession) -> Bool {
        a.items == b.items && a.index == b.index && a.decisions == b.decisions
    }

    public var current: FileEntry? { items.indices.contains(index) ? items[index] : nil }
    public var atEnd: Bool { index >= items.count }
    public var canUndo: Bool { !history.isEmpty }

    public mutating func decide(_ decision: Decision) {
        guard let e = current else { return }
        history.append((index, e.id, decisions[e.id]))
        // Skipping is leaving it as it is, so it takes back an earlier choice.
        decisions[e.id] = decision
        index += 1
    }

    /// Back to the last file decided on, as it was before.
    public mutating func undo() {
        guard let step = history.popLast() else { return }
        decisions[step.id] = step.before
        index = step.index
    }

    /// Look back or ahead without deciding.
    public mutating func move(_ by: Int) {
        index = min(max(index + by, 0), items.count)
    }

    public func chosen(_ decision: Decision) -> [FileEntry] { items.filter { decisions[$0.id] == decision } }

    /// Files a batch action has dealt with leave the review; its history cannot bring them back.
    public mutating func remove(_ ids: Set<String>) {
        let before = items.prefix(index).filter { !ids.contains($0.id) }.count
        items.removeAll { ids.contains($0.id) }
        index = before
        for id in ids { decisions[id] = nil }
        history = []
    }
}
