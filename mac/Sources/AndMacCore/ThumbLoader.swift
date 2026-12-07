import Foundation

/// Where thumbnails come from; the phone client, or a fake in tests.
public protocol ThumbSource: Sendable {
    func thumbs(items: [(id: String, priority: Int)], tier: Andmac_V1_ThumbTier) -> AsyncThrowingStream<ThumbFrame, Error>
}

extension AndMacClient: ThumbSource {}

/// Schedules thumbnail requests for a folder (003): visible cells, then prefetch, then folder warm-up.
///
/// The grid describes what it needs with `setViewport`, which replaces the previous description: anything
/// scrolled past is dropped from the queue, and a running batch with nothing left that anyone wants is
/// cancelled by closing its stream. Warm-up only fills the disk cache; it never delivers (or decodes) images.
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
        public var cancelledBatches = 0
    }

    private struct Key: Hashable { let id: String; let preview: Bool }
    private enum Level: Int, Comparable {
        case visible = 0, ahead = 1, warmUp = 2
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }
    private struct Batch { var task: Task<Void, Never>; var keys: Set<Key>; let warmUp: Bool }

    /// Cache `size` key for the T1 tier (embedded EXIF bytes); T2 uses 384.
    static let t1Size = 160
    private static let batchSize = 24

    private let client: ThumbSource
    private let cache: ThumbCache
    private let deviceId: String
    private var entries: [String: FileEntry] = [:]
    private var wanted: [Key: (level: Level, order: Int)] = [:]
    private var warm: [FileEntry] = []
    private var warmNext = 0
    private var batches: [Int: Batch] = [:]
    private var nextBatch = 0
    private var delivered = Set<Key>()      // given to the handler and still wanted
    private var failedIds = Set<String>()   // T2 refused by the phone: do not ask again
    private var noPreview = Set<String>()
    private var attempts: [Key: Int] = [:]  // failed requests per key
    private let retryDelay: TimeInterval
    private var started = Date()
    private var viewportGeneration = 0
    public private(set) var stats = Stats()

    private var onThumb: (@Sendable (_ id: String, _ jpeg: Data, _ isPreview: Bool) -> Void)?
    private var onFail: (@Sendable (String) -> Void)?

    public init(client: ThumbSource, cache: ThumbCache, deviceId: String, retryDelay: TimeInterval = 1) {
        self.client = client; self.cache = cache; self.deviceId = deviceId; self.retryDelay = retryDelay
    }

    public func setHandler(_ h: @escaping @Sendable (String, Data, Bool) -> Void) { onThumb = h }
    /// Called when a T2 request ends without a thumbnail, so the cell can stop waiting and show a type icon.
    public func setFailureHandler(_ h: @escaping @Sendable (String) -> Void) { onFail = h }

    public func reset() {
        viewportGeneration += 1
        for b in batches.values { b.task.cancel() }
        batches = [:]; wanted = [:]; warm = []; warmNext = 0; entries = [:]
        delivered = []; failedIds = []; noPreview = []; attempts = [:]
        stats = Stats(); started = Date()
    }

    /// What the grid shows now and what it expects to show next. Replaces the previous call.
    public func setViewport(visible: [FileEntry], ahead: [FileEntry]) {
        var next: [Key: (level: Level, order: Int)] = [:]
        var order = 0
        for (level, list) in [(Level.visible, visible), (Level.ahead, ahead)] {
            for e in list where !e.thumbVersion.isEmpty && !failedIds.contains(e.id) {
                order += 1
                entries[e.id] = e
                let full = Key(id: e.id, preview: false)
                if next[full] != nil { continue }
                if delivered.contains(full) { next[full] = (level, order); continue }
                if let data = cache.get(deviceId: deviceId, fileId: e.id, version: e.thumbVersion) {
                    next[full] = (level, order)
                    stats.cacheHits += 1
                    deliver(full, data)
                    continue
                }
                next[full] = (level, order)
                let preview = Key(id: e.id, preview: true)
                guard Self.mayHaveEmbedded(e), !noPreview.contains(e.id) else { continue }
                next[preview] = (level, order)
                if !delivered.contains(preview),
                   let data = cache.get(deviceId: deviceId, fileId: e.id, version: e.thumbVersion, size: Self.t1Size) {
                    deliver(preview, data)
                }
            }
        }
        viewportGeneration += 1
        wanted = next
        delivered = delivered.filter { next[$0] != nil }
        cancelUnwanted()
        pump()
    }

    /// Fill the disk cache for the whole folder at low priority (003: folder warm-up).
    public func warmUp(_ list: [FileEntry]) {
        warm = list.filter { !$0.thumbVersion.isEmpty }
        warmNext = 0
        for e in warm { entries[e.id] = e }
        pump()
    }

    /// Only JPEGs reliably carry an embedded EXIF thumbnail (measured: 0 of 1787 HEIC on SM-S911B).
    private static func mayHaveEmbedded(_ e: FileEntry) -> Bool {
        let n = e.name.lowercased()
        return n.hasSuffix(".jpg") || n.hasSuffix(".jpeg")
    }

    private func deliver(_ key: Key, _ data: Data) {
        delivered.insert(key)
        if stats.firstThumbSeconds == nil { stats.firstThumbSeconds = Date().timeIntervalSince(started) }
        onThumb?(key.id, data, key.preview)
    }

    private func cancelUnwanted() {
        for (n, b) in batches where !b.warmUp && !b.keys.contains(where: { wanted[$0] != nil }) {
            b.task.cancel()
            batches[n] = nil
            stats.cancelledBatches += 1
        }
    }

    /// Wanted keys not yet delivered or in flight, most urgent first; previews before full at equal urgency.
    private func queued() -> [Key] {
        let inFlight = batches.values.reduce(into: Set<Key>()) { $0.formUnion($1.keys) }
        return wanted.filter { !delivered.contains($0.key) && !inFlight.contains($0.key) }
            .sorted { a, b in
                if a.value.level != b.value.level { return a.value.level < b.value.level }
                if a.key.preview != b.key.preview { return a.key.preview }
                return a.value.order < b.value.order
            }
            .map(\.key)
    }

    private func pump() {
        // Two streams normally; a third is reserved so visible cells never wait behind prefetch or warm-up.
        while true {
            let q = queued()
            guard let first = q.first else { break }
            let limit = wanted[first]?.level == .visible ? 3 : 2
            guard batches.count < limit else { return }
            start(Array(q.filter { $0.preview == first.preview && wanted[$0]?.level == wanted[first]?.level }
                .prefix(Self.batchSize)), warmUp: false)
        }
        guard batches.isEmpty else { return }
        var batch: [Key] = []
        while warmNext < warm.count, batch.count < Self.batchSize {
            let e = warm[warmNext]; warmNext += 1
            let key = Key(id: e.id, preview: false)
            if wanted[key] != nil || failedIds.contains(e.id) { continue }
            if cache.contains(deviceId: deviceId, fileId: e.id, version: e.thumbVersion) { continue }
            batch.append(key)
        }
        if !batch.isEmpty { start(batch, warmUp: true) }
    }

    private func start(_ keys: [Key], warmUp: Bool) {
        nextBatch += 1
        let n = nextBatch
        let priority = warmUp ? 5 : (keys.first.flatMap { wanted[$0]?.level.rawValue } ?? 0)
        let preview = keys.first?.preview ?? false
        let task = Task { await self.fetch(n, keys, preview: preview, priority: priority) }
        batches[n] = Batch(task: task, keys: Set(keys), warmUp: warmUp)
    }

    private func fetch(_ n: Int, _ keys: [Key], preview: Bool, priority: Int) async {
        let versions = Dictionary(keys.compactMap { k in entries[k.id].map { (k.id, $0.thumbVersion) } },
                                  uniquingKeysWith: { a, _ in a })
        var failedRequest = false
        do {
            for try await f in client.thumbs(items: keys.map { ($0.id, priority) }, tier: preview ? .t1Micro : .t2Grid) {
                guard batches[n] != nil else { break }
                let key = Key(id: f.id, preview: preview)
                batches[n]?.keys.remove(key)
                guard f.format == .jpeg, let version = versions[f.id] else {
                    if preview {
                        stats.t1Misses += 1; noPreview.insert(f.id); wanted[key] = nil
                    } else {
                        stats.failed += 1; stats.errors[f.error, default: 0] += 1
                        failedIds.insert(f.id); wanted[key] = nil
                        onFail?(f.id)
                    }
                    continue
                }
                let full = Key(id: f.id, preview: false)
                try? cache.put(f.payload, deviceId: deviceId, fileId: f.id, version: version,
                               size: preview ? Self.t1Size : 384)
                if preview {
                    stats.t1Fetched += 1
                    // Never replace a final thumbnail with a preview that lost the race.
                    if wanted[key] != nil && !delivered.contains(full) { deliver(key, f.payload) }
                    continue
                }
                stats.fetched += 1; stats.bytesFetched += f.payload.count
                stats.phoneGenMsTotal += Int(f.genMs)
                if f.fromCache { stats.phoneFromCache += 1 }
                if wanted[full] != nil { deliver(full, f.payload) }
            }
        } catch {
            failedRequest = true
            if ProcessInfo.processInfo.environment["ANDMAC_DEBUG"] != nil { print("thumb batch error: \(error)") }
        }
        guard batches.removeValue(forKey: n) != nil else { return }   // cancelled: already replaced
        if failedRequest { retry(keys) }
        pump()
    }

    /// A failed request (timeout, dropped link) is retried after a pause, a few times: a screen that has
    /// stopped scrolling gets no viewport change to retry it.
    private func retry(_ keys: [Key]) {
        var again: [(Key, (level: Level, order: Int))] = []
        for k in keys where !delivered.contains(k) {
            guard let w = wanted.removeValue(forKey: k) else { continue }
            attempts[k, default: 0] += 1
            if attempts[k]! < 3 { again.append((k, w)) }
        }
        guard !again.isEmpty else { return }
        let generation = viewportGeneration
        Task {
            try? await Task.sleep(nanoseconds: UInt64(retryDelay * 1e9))
            self.requeue(again, ifStill: generation)
        }
    }

    private func requeue(_ keys: [(Key, (level: Level, order: Int))], ifStill generation: Int) {
        guard generation == viewportGeneration else { return }   // a newer viewport has asked for itself
        for (k, w) in keys where wanted[k] == nil { wanted[k] = w }
        pump()
    }

    /// Wait until all outstanding work finishes (used by the probe and tests).
    public func waitUntilIdle() async {
        while !batches.isEmpty {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
