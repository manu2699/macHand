import Testing
import Foundation
@testable import AndMacCore

@Suite struct IdleLivenessTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func probeIsDueFourMinutesAfterTheLastFrame() {
        let l = IdleLiveness(now: t0)
        #expect(l.probeAt == t0.addingTimeInterval(240))
        #expect(!l.probeDue(now: t0.addingTimeInterval(239.9)))
        #expect(l.probeDue(now: t0.addingTimeInterval(240)))
    }

    @Test func aFramePushesTheProbeOut() {
        var l = IdleLiveness(now: t0)
        l.frameSeen(at: t0.addingTimeInterval(200))
        #expect(!l.probeDue(now: t0.addingTimeInterval(300)))
        #expect(l.probeAt == t0.addingTimeInterval(440))
    }

    @Test func anAnsweredProbeKeepsTheStreamAndRestartsTheClock() {
        var l = IdleLiveness(now: t0)
        let at = t0.addingTimeInterval(245)
        #expect(l.probeFinished(succeeded: true, now: at) == .keep)
        #expect(l.probeAt == at.addingTimeInterval(240))
        #expect(!l.probeDue(now: at.addingTimeInterval(1)))
    }

    @Test func aProbeWithoutAnswerMeansReconnect() {
        var l = IdleLiveness(now: t0)
        #expect(l.probeFinished(succeeded: false, now: t0.addingTimeInterval(255)) == .reconnect)
    }

    @Test func probeTimeoutIsShortAgainstTheInterval() {
        #expect(IdleLiveness.probeTimeout == 15)
        #expect(IdleLiveness.probeTimeout < IdleLiveness.probeAfter)
    }
}
