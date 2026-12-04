import Foundation

/// Schedules thumbnail requests for a folder (003): visible first, then folder warm-up at low priority.
/// Cache hits never touch the network; in-flight ids are deduplicated; batches stream in completion order.
public actor ThumbLoader {
    public struct Stats: Sendable {
        public var cacheHits = 0
        public var fetched = 0
        public var failed = 0
        public var bytesFetched = 0
        public var firstThumbSeconds: Double?   // since reset()
        public var phoneFromCache = 0
        public var phoneGenMsTotal = 0
        public var errors: [String: Int] = [:]   // server-reported failure reasons
    }

    private let client: AndMacClient
    private let cache: ThumbCache
    private let deviceId: String
    private var inFlight = Set<String>()
    private var tasks: [Task<Void, Never>] = []
    /// Batches waiting for a slot; lowest priority value first (003: visible > warm-up).
    private var queue: [(priority: Int, batch: [FileEntry])] = []
    private var running = 0
    /// Concurrent streams. The phone has few workers; flooding it starves latency and trips request timeouts.
    public var maxConcurrentBatches = 2
    private var started = Date()
    public private(set) var stats = Stats()
    /// Called for every thumbnail that becomes available (from cache or network), with JPEG bytes.
    private var onThumb: (@Sendable (String, Data) -> Void)?

    public init(client: AndMacClient, cache: ThumbCache, deviceId: String) {
        self.client = client; self.cache = cache; self.deviceId = deviceId
    }

    public func setHandler(_ h: @escaping @Sendable (String, Data) -> Void) { onThumb = h }

    public func reset() {
        for t in tasks { t.cancel() }
        tasks = []; inFlight = []; queue = []; stats = Stats(); started = Date()
    }

    public func cancelPending() {
        for t in tasks { t.cancel() }
        tasks = []; inFlight = []; queue = []
    }

    /// Request thumbnails. Cached ones are delivered immediately; the rest are fetched in batches.
    public func request(_ entries: [FileEntry], priority: Int, batchSize: Int = 48) {
        var missing: [FileEntry] = []
        for e in entries where !e.thumbVersion.isEmpty && !inFlight.contains(e.id) {
            if let data = cache.get(deviceId: deviceId, fileId: e.id, version: e.thumbVersion) {
                stats.cacheHits += 1
                markFirst()
                onThumb?(e.id, data)
            } else {
                missing.append(e)
            }
        }
        var i = 0
        while i < missing.count {
            let batch = Array(missing[i ..< min(i + batchSize, missing.count)])
            i += batchSize
            for e in batch { inFlight.insert(e.id) }
            queue.append((priority, batch))
        }
        queue.sort { $0.priority < $1.priority }   // stable enough: equal priorities keep arrival order
        pump()
    }

    private func pump() {
        while running < maxConcurrentBatches, !queue.isEmpty {
            let next = queue.removeFirst()
            running += 1
            let t = Task {
                await self.fetch(next.batch, priority: next.priority)
                self.batchDone()
            }
            tasks.append(t)
        }
    }

    private func batchDone() { running -= 1; pump() }

    private func markFirst() {
        if stats.firstThumbSeconds == nil { stats.firstThumbSeconds = Date().timeIntervalSince(started) }
    }

    private func fetch(_ batch: [FileEntry], priority: Int) async {
        let versions = Dictionary(uniqueKeysWithValues: batch.map { ($0.id, $0.thumbVersion) })
        do {
            for try await f in client.thumbs(items: batch.map { ($0.id, priority) }) {
                inFlight.remove(f.id)
                guard f.format == .jpeg, let version = versions[f.id] else { stats.failed += 1; stats.errors[f.error, default: 0] += 1; continue }
                let data = f.payload
                stats.fetched += 1; stats.bytesFetched += data.count
                stats.phoneGenMsTotal += Int(f.genMs)
                if f.fromCache { stats.phoneFromCache += 1 }
                try? cache.put(data, deviceId: deviceId, fileId: f.id, version: version)
                markFirst()
                onThumb?(f.id, data)
            }
        } catch {
            if ProcessInfo.processInfo.environment["ANDMAC_DEBUG"] != nil { print("thumb batch error: \(error)") }
        }
        for e in batch { inFlight.remove(e.id) }
    }

    /// Wait until all outstanding batches finish (used by the probe and tests).
    public func waitUntilIdle() async {
        while running > 0 || !queue.isEmpty {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
