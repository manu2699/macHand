import Foundation

/// A least-recently-used cache with a hard cost limit (003: decoded images bounded by cost).
/// `NSCache` treats its limit as advice; this one never holds more than `limit`. Not thread-safe.
public struct CostLRU<Key: Hashable, Value> {
    public let limit: Int
    public private(set) var totalCost = 0
    private var items: [Key: (value: Value, cost: Int, used: Int)] = [:]
    private var clock = 0

    public init(limit: Int) { self.limit = limit }

    public var count: Int { items.count }

    public mutating func value(for key: Key) -> Value? {
        guard let item = items[key] else { return nil }
        clock += 1
        items[key]?.used = clock
        return item.value
    }

    public mutating func insert(_ value: Value, cost: Int, for key: Key) {
        remove(key)
        guard cost <= limit else { return }
        if totalCost + cost > limit { evict(downTo: min(limit / 10 * 9, limit - cost)) }
        clock += 1
        items[key] = (value, cost, clock)
        totalCost += cost
    }

    public mutating func remove(_ key: Key) {
        if let old = items.removeValue(forKey: key) { totalCost -= old.cost }
    }

    public mutating func removeAll() { items = [:]; totalCost = 0 }

    /// Evicts in a batch, so a full cache is not re-sorted on every insert.
    private mutating func evict(downTo target: Int) {
        for (key, _) in items.sorted(by: { $0.value.used < $1.value.used }) {
            if totalCost <= target { return }
            remove(key)
        }
    }
}
