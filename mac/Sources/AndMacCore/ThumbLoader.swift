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
        public var t1Fetched = 0                 // embedded-EXIF previews shown ahead of T2
        public var t1Misses = 0                  // files with no embedded thumbnail (expected, not failures)
    }

    private let client: AndMacClient
    private let cache: ThumbCache
    private let deviceId: String
    private var inFlight = Set<String>()
    private var inFlightT1 = Set<String>()
    /// Cache `size` key for the T1 tier (embedded EXIF bytes); T2 uses 384.
    static let t1Size = 160
    private var tasks: [Task<Void, Never>] = []
    /// Batches waiting for a slot; lowest priority value first (003: visible > warm-up).
    private var queue: [(priority: Int, tier: Andmac_V1_ThumbTier, batch: [FileEntry])] = []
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
    /// Called when a T2 request ends without a thumbnail, so the cell can stop waiting and show a type icon.
    private var onFail: (@Sendable (String) -> Void)?
    public func setFailureHandler(_ h: @escaping @Sendable (String) -> Void) { onFail = h }

    public func reset() {
        for t in tasks { t.cancel() }
        tasks = []; inFlight = []; inFlightT1 = []; queue = []; stats = Stats(); started = Date()
    }

    public func cancelPending() {
        for t in tasks { t.cancel() }
        tasks = []; inFlight = []; inFlightT1 = []; queue = []
    }

    /// Only JPEGs reliably carry an embedded EXIF thumbnail (measured: 0 of 1787 HEIC on SM-S911B).
    private static func mayHaveEmbedded(_ e: FileEntry) -> Bool {
        let n = e.name.lowercased()
        return n.hasSuffix(".jpg") || n.hasSuffix(".jpeg")
    }

    /// Request thumbnails. Cached ones are delivered immediately; the rest are fetched in batches.
    /// Cold JPEGs first get the T1 embedded preview (cheap, no decode on the phone), then the T2 grid thumbnail
    /// replaces it. Anything else goes straight to T2.
    public func request(_ entries: [FileEntry], priority: Int, batchSize: Int = 48) {
        var missing: [FileEntry] = []
        var wantT1: [FileEntry] = []
        for e in entries where !e.thumbVersion.isEmpty && !inFlight.contains(e.id) {
            if let data = cache.get(deviceId: deviceId, fileId: e.id, version: e.thumbVersion) {
                stats.cacheHits += 1
                markFirst()
                onThumb?(e.id, data)
                continue
            }
            missing.append(e)
            guard Self.mayHaveEmbedded(e), !inFlightT1.contains(e.id) else { continue }
            if let data = cache.get(deviceId: deviceId, fileId: e.id, version: e.thumbVersion, size: Self.t1Size) {
                markFirst()
                onThumb?(e.id, data)   // preview from an earlier session; T2 still queued below
            } else {
                wantT1.append(e)
            }
        }
        enqueue(wantT1, tier: .t1Micro, priority: priority - 1, batchSize: batchSize * 2)
        enqueue(missing, tier: .t2Grid, priority: priority, batchSize: batchSize)
        queue.sort { $0.priority < $1.priority }   // stable enough: equal priorities keep arrival order
        pump()
    }

    private func enqueue(_ list: [FileEntry], tier: Andmac_V1_ThumbTier, priority: Int, batchSize: Int) {
        var i = 0
        while i < list.count {
            let batch = Array(list[i ..< min(i + batchSize, list.count)])
            i += batchSize
            for e in batch { if tier == .t1Micro { inFlightT1.insert(e.id) } else { inFlight.insert(e.id) } }
            queue.append((priority, tier, batch))
        }
    }

    private func pump() {
        while running < maxConcurrentBatches, !queue.isEmpty {
            let next = queue.removeFirst()
            running += 1
            let t = Task {
                await self.fetch(next.batch, priority: next.priority, tier: next.tier)
                self.batchDone()
            }
            tasks.append(t)
        }
    }

    private func batchDone() { running -= 1; pump() }

    private func markFirst() {
        if stats.firstThumbSeconds == nil { stats.firstThumbSeconds = Date().timeIntervalSince(started) }
    }

    private func fetch(_ batch: [FileEntry], priority: Int, tier: Andmac_V1_ThumbTier) async {
        let isT1 = tier == .t1Micro
        let versions = Dictionary(uniqueKeysWithValues: batch.map { ($0.id, $0.thumbVersion) })
        do {
            for try await f in client.thumbs(items: batch.map { ($0.id, priority) }, tier: tier) {
                if isT1 { inFlightT1.remove(f.id) } else { inFlight.remove(f.id) }
                guard f.format == .jpeg, let version = versions[f.id] else {
                    if isT1 { stats.t1Misses += 1 } else { stats.failed += 1; stats.errors[f.error, default: 0] += 1; onFail?(f.id) }
                    continue
                }
                let data = f.payload
                if isT1 {
                    // T2 may have won the race; never replace a final thumbnail with a preview.
                    try? cache.put(data, deviceId: deviceId, fileId: f.id, version: version, size: Self.t1Size)
                    if !cache.contains(deviceId: deviceId, fileId: f.id, version: version) {
                        stats.t1Fetched += 1
                        markFirst()
                        onThumb?(f.id, data)
                    }
                    continue
                }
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
        for e in batch { if isT1 { inFlightT1.remove(e.id) } else { inFlight.remove(e.id) } }
    }

    /// Wait until all outstanding batches finish (used by the probe and tests).
    public func waitUntilIdle() async {
        while running > 0 || !queue.isEmpty {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
