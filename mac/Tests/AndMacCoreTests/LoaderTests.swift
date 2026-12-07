import Testing
import Foundation
@testable import AndMacCore

/// Records every batch the loader opens; the test decides what each one answers.
private final class FakeThumbSource: ThumbSource, @unchecked Sendable {
    final class Batch: @unchecked Sendable {
        let ids: [String]
        let priorities: [Int]
        let tier: Andmac_V1_ThumbTier
        private let cont: AsyncThrowingStream<ThumbFrame, Error>.Continuation
        private let lock = NSLock()
        private var _cancelled = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }

        init(_ items: [(id: String, priority: Int)], _ tier: Andmac_V1_ThumbTier,
             _ cont: AsyncThrowingStream<ThumbFrame, Error>.Continuation) {
            ids = items.map(\.id); priorities = items.map(\.priority); self.tier = tier; self.cont = cont
            cont.onTermination = { [weak self] reason in
                guard case .cancelled = reason, let self else { return }
                self.lock.lock(); self._cancelled = true; self.lock.unlock()
            }
        }
        func answer(_ id: String) {
            var f = ThumbFrame(); f.id = id; f.format = .jpeg; f.payload = Data(id.utf8)
            cont.yield(f)
        }
        func finish() { ids.forEach(answer); cont.finish() }
        func fail() { cont.finish(throwing: URLError(.networkConnectionLost)) }
    }

    private let lock = NSLock()
    private var _batches: [Batch] = []
    var batches: [Batch] { lock.lock(); defer { lock.unlock() }; return _batches }

    func thumbs(items: [(id: String, priority: Int)], tier: Andmac_V1_ThumbTier) -> AsyncThrowingStream<ThumbFrame, Error> {
        AsyncThrowingStream { cont in
            let batch = Batch(items, tier, cont)
            lock.lock(); _batches.append(batch); lock.unlock()
        }
    }
}

private final class Delivered: @unchecked Sendable {
    private let lock = NSLock()
    private var _ids: [String] = []
    var ids: [String] { lock.lock(); defer { lock.unlock() }; return _ids }
    func add(_ id: String) { lock.lock(); _ids.append(id); lock.unlock() }
}

private func entries(_ range: Range<Int>) -> [FileEntry] {
    range.map { var e = FileEntry(); e.id = "f\($0)"; e.name = "f\($0).heic"; e.kind = .image; e.thumbVersion = "v"; return e }
}

private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0 ..< 500 where !condition() { try? await Task.sleep(nanoseconds: 4_000_000) }
    return condition()
}

@Suite struct ThumbLoaderTests {
    private func make(retryDelay: TimeInterval = 0.02) async throws -> (ThumbLoader, FakeThumbSource, Delivered) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loader-\(UUID().uuidString)")
        let source = FakeThumbSource(), delivered = Delivered()
        let loader = ThumbLoader(client: source, cache: try ThumbCache(directory: dir), deviceId: "d", retryDelay: retryDelay)
        await loader.setHandler { id, _, _ in delivered.add(id) }
        return (loader, source, delivered)
    }

    @Test func visibleGoesFirstWithItsOwnPriority() async throws {
        let (loader, source, _) = try await make()
        await loader.setViewport(visible: entries(0 ..< 4), ahead: entries(4 ..< 8))
        #expect(await eventually { source.batches.count == 2 })
        let byPriority = source.batches.sorted { $0.priorities[0] < $1.priorities[0] }
        #expect(byPriority[0].ids == ["f0", "f1", "f2", "f3"])
        #expect(byPriority[0].priorities == [0, 0, 0, 0])
        #expect(byPriority[1].priorities == [1, 1, 1, 1])
        await loader.reset()
    }

    @Test func scrollingAwayCancelsAndRequestsTheNewScreenAtOnce() async throws {
        let (loader, source, delivered) = try await make()
        await loader.setViewport(visible: entries(0 ..< 4), ahead: entries(4 ..< 8))
        #expect(await eventually { source.batches.count == 2 })
        let old = source.batches
        await loader.setViewport(visible: entries(100 ..< 104), ahead: [])
        #expect(await eventually { old.allSatisfy(\.cancelled) })
        #expect(await eventually { source.batches.count == 3 })
        #expect(source.batches[2].ids == ["f100", "f101", "f102", "f103"])
        old.forEach { $0.finish() }          // late answers for cancelled batches
        source.batches[2].finish()
        await loader.waitUntilIdle()
        #expect(delivered.ids.sorted() == ["f100", "f101", "f102", "f103"])
        #expect(await loader.stats.cancelledBatches == 2)
    }

    @Test func aBatchStillPartlyWantedKeepsRunning() async throws {
        let (loader, source, delivered) = try await make()
        await loader.setViewport(visible: entries(0 ..< 4), ahead: [])
        #expect(await eventually { source.batches.count == 1 })
        await loader.setViewport(visible: entries(2 ..< 6), ahead: [])
        #expect(await eventually { source.batches.count == 2 })
        #expect(source.batches[0].cancelled == false)
        #expect(source.batches[1].ids == ["f4", "f5"])          // nothing is asked for twice
        source.batches[0].finish(); source.batches[1].finish()
        await loader.waitUntilIdle()
        #expect(delivered.ids.sorted() == ["f2", "f3", "f4", "f5"])
    }

    @Test func failedRequestIsRetriedWithoutAViewportChange() async throws {
        let (loader, source, delivered) = try await make()
        await loader.setViewport(visible: entries(0 ..< 2), ahead: [])
        for attempt in 1 ... 3 {
            #expect(await eventually { source.batches.count == attempt })
            source.batches[attempt - 1].fail()
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(source.batches.count == 3)                      // gives up, no loop
        #expect(delivered.ids.isEmpty)
    }

    @Test func warmUpYieldsToVisibleCells() async throws {
        let (loader, source, _) = try await make()
        await loader.warmUp(entries(0 ..< 100))
        #expect(await eventually { source.batches.count == 1 })
        #expect(source.batches[0].priorities.allSatisfy { $0 == 5 })
        await loader.setViewport(visible: entries(200 ..< 203), ahead: [])
        #expect(await eventually { source.batches.count == 2 })   // does not wait for warm-up to finish
        #expect(source.batches[1].priorities == [0, 0, 0])
        await loader.reset()
    }
}

@Suite struct CostLRUTests {
    @Test func neverExceedsTheLimitAndKeepsWhatWasUsed() {
        var c = CostLRU<Int, Int>(limit: 1000)
        for i in 0 ..< 10 { c.insert(i, cost: 100, for: i) }
        _ = c.value(for: 0)
        for i in 10 ..< 40 { c.insert(i, cost: 100, for: i); #expect(c.totalCost <= 1000); if i < 15 { _ = c.value(for: 0) } }
        #expect(c.value(for: 39) == 39 && c.value(for: 1) == nil)
        c.insert(1, cost: 2000, for: 99)                       // larger than the cache: not kept
        #expect(c.value(for: 99) == nil && c.totalCost <= 1000)
        c.insert(2, cost: 50, for: 39)                         // replacing adjusts the total
        c.removeAll()
        #expect(c.totalCost == 0 && c.count == 0)
    }
}
