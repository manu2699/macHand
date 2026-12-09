import Testing
import Foundation
@testable import AndMacCore

@Suite struct ReconnectTests {
    @Test func backoffDoublesUpToTheCapAndResets() {
        var b = Backoff()
        #expect((0..<8).map { _ in b.advance() } == [2, 4, 8, 16, 32, 60, 60, 60])
        b.reset()
        #expect(b.advance() == 2)
    }

    @Test func gateWaitsTheBackoffStep() async {
        let gate = ReconnectGate(Backoff(first: 0.05, cap: 0.2))
        let t0 = Date()
        await gate.wait()
        #expect(Date().timeIntervalSince(t0) >= 0.045)
    }

    @Test func kickWakesAWaiterAtOnceAndRestartsTheBackoff() async {
        let gate = ReconnectGate(Backoff(first: 30, cap: 60))
        let t0 = Date()
        let waiting = Task { await gate.wait() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        gate.kick()
        await waiting.value
        #expect(Date().timeIntervalSince(t0) < 5)
    }

    @Test func kickBeforeTheWaitMakesItReturnAtOnce() async {
        let gate = ReconnectGate(Backoff(first: 30, cap: 60))
        gate.kick()
        let t0 = Date()
        await gate.wait()
        #expect(Date().timeIntervalSince(t0) < 5)
    }

    @Test func cancellingEndsTheWait() async {
        let gate = ReconnectGate(Backoff(first: 30, cap: 60))
        let t0 = Date()
        let waiting = Task { await gate.wait() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        waiting.cancel()
        await waiting.value
        #expect(Date().timeIntervalSince(t0) < 5)
    }

    @Test func aKickRestartsTheStepsAfterwards() async {
        let gate = ReconnectGate(Backoff(first: 0.05, cap: 0.4))
        await gate.wait(); await gate.wait(); await gate.wait()      // 0.05 + 0.1 + 0.2
        gate.kick()
        await gate.wait()                                              // returns at once, backoff reset
        let t0 = Date()
        await gate.wait()
        #expect(Date().timeIntervalSince(t0) < 0.09, "back to the first step, not the fourth")
    }

    @Test func pathChangesThatAreNews() {
        let wifi = PathSignature(satisfied: true, interfaces: ["en0"])
        let down = PathSignature(satisfied: false, interfaces: [])
        let both = PathSignature(satisfied: true, interfaces: ["en0", "en7"])
        #expect(!PathSignature.isNews(from: nil, to: wifi), "first report")
        #expect(!PathSignature.isNews(from: wifi, to: wifi))
        #expect(!PathSignature.isNews(from: wifi, to: down), "losing the network is no reason to try")
        #expect(PathSignature.isNews(from: down, to: wifi))
        #expect(PathSignature.isNews(from: wifi, to: both), "another interface")
    }
}
