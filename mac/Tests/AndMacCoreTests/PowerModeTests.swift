import Testing
import Foundation
@testable import AndMacCore

@Suite struct PowerModeTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func startsIdleAndStaysIdleWithNothingToDo() {
        var g = ModeGovernor()
        #expect(g.mode == .idle)
        #expect(g.update(wantsActive: false, now: t0) == .idle)
        #expect(g.idleAt == nil)
    }

    @Test func activeIsImmediate() {
        var g = ModeGovernor()
        #expect(g.update(wantsActive: true, now: t0) == .active)
        #expect(g.idleAt == nil)
    }

    @Test func idleWaitsOutTheGracePeriod() {
        var g = ModeGovernor()
        g.update(wantsActive: true, now: t0)
        #expect(g.update(wantsActive: false, now: t0.addingTimeInterval(1)) == .active)
        #expect(g.idleAt == t0.addingTimeInterval(31), "30 s counted from the first quiet look")
        #expect(g.update(wantsActive: false, now: t0.addingTimeInterval(30.9)) == .active)
        #expect(g.update(wantsActive: false, now: t0.addingTimeInterval(31)) == .idle)
        #expect(g.idleAt == nil)
    }

    @Test func reopeningInsideTheGraceKeepsActiveAndRestartsTheClock() {
        var g = ModeGovernor()
        g.update(wantsActive: true, now: t0)
        g.update(wantsActive: false, now: t0.addingTimeInterval(5))
        #expect(g.update(wantsActive: true, now: t0.addingTimeInterval(20)) == .active)
        #expect(g.idleAt == nil)
        g.update(wantsActive: false, now: t0.addingTimeInterval(40))
        #expect(g.update(wantsActive: false, now: t0.addingTimeInterval(69)) == .active, "30 s from 40, not from 5")
        #expect(g.update(wantsActive: false, now: t0.addingTimeInterval(70)) == .idle)
    }

    @Test func resetGoesIdleAtOnce() {
        var g = ModeGovernor()
        g.update(wantsActive: true, now: t0)
        g.reset()
        #expect(g.mode == .idle)
        #expect(g.idleAt == nil)
    }
}
