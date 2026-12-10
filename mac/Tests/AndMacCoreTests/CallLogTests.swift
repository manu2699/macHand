import Testing
import Foundation
@testable import AndMacCore

@Suite struct CallLogTests {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    private func call(_ key: String, _ state: CallState, caller: String = "Ann", number: String = "", since: Int64 = 0) -> PhoneCall {
        var c = PhoneCall(); c.key = key; c.state = state; c.caller = caller; c.number = number; c.sinceMs = since
        c.canAnswer = state == .ringing; c.canDecline = true
        return c
    }

    @Test func aRingIsNews() {
        var log = CallLog()
        let change = log.apply([call("a", .ringing)], now: now)
        #expect(change.rang.map(\.key) == ["a"])
        #expect(log.ringing?.key == "a")
        #expect(log.ongoing == nil)
    }

    @Test func aRepeatOfTheSameRingIsNotNewsAgain() {
        var log = CallLog()
        log.apply([call("a", .ringing)], now: now)
        let again = log.apply([call("a", .ringing)], now: now.addingTimeInterval(1))
        #expect(again.isEmpty)
        #expect(log.calls.count == 1)
        #expect(log.calls[0].seenAt == now, "first heard of stays")
    }

    @Test func answeringCollapsesAndEndingRemoves() {
        var log = CallLog()
        log.apply([call("a", .ringing)], now: now)
        let answered = log.apply([call("a", .ongoing)], now: now)
        #expect(answered.connected.map(\.key) == ["a"])
        #expect(log.ringing == nil)
        #expect(log.ongoing?.key == "a")
        let over = log.apply([call("a", .ended)], now: now)
        #expect(over.ended.map(\.key) == ["a"])
        #expect(log.isEmpty)
    }

    @Test func endedForACallNeverSeenIsNothing() {
        var log = CallLog()
        #expect(log.apply([call("zzz", .ended)], now: now).isEmpty)
    }

    @Test func unknownStateIsIgnored() {
        var log = CallLog()
        #expect(log.apply([call("a", .unknown)], now: now).isEmpty)
        #expect(log.isEmpty)
    }

    @Test func aCallAlreadyUnderWayOnConnectIsConnectedNotRinging() {
        var log = CallLog()
        let change = log.reconcile(with: [call("a", .ongoing)], now: now)
        #expect(change.rang.isEmpty)
        #expect(change.connected.map(\.key) == ["a"])
    }

    @Test func reconcileEndsWhatThePhoneNoLongerShows() {
        var log = CallLog()
        log.apply([call("old", .ringing)], now: now)
        let change = log.reconcile(with: [call("new", .ringing)], now: now)
        #expect(change.ended.map(\.key) == ["old"])
        #expect(change.rang.map(\.key) == ["new"])
        #expect(log.calls.map(\.key) == ["new"])
    }

    @Test func clearEndsEverything() {
        var log = CallLog()
        log.apply([call("a", .ringing), call("b", .ongoing)], now: now)
        #expect(log.clear().ended.count == 2)
        #expect(log.isEmpty)
    }

    @Test func titleFallsBackToTheNumberThenAWord() {
        var log = CallLog()
        log.apply([call("a", .ringing, caller: "", number: "+49 30 1234"), call("b", .ringing, caller: "", number: "")], now: now)
        #expect(log.calls[0].title == "+49 30 1234")
        #expect(log.calls[1].title == "Unknown caller")
        log.apply([call("c", .ringing, caller: "Ann", number: "+49 30 1234")], now: now)
        #expect(log.calls[2].subtitle == "+49 30 1234")
    }

    @Test func elapsedUsesThePhonesClockUnlessItIsAhead() {
        var log = CallLog()
        let since = Int64((now.timeIntervalSince1970 - 133) * 1000)
        log.apply([call("a", .ongoing, since: since)], now: now)
        #expect(Int(log.calls[0].elapsed(now: now)) == 133)
        // A phone clock a minute fast would show a negative or huge time: first-seen is used instead.
        var fast = CallLog()
        fast.apply([call("b", .ongoing, since: Int64((now.timeIntervalSince1970 + 60) * 1000))], now: now)
        #expect(Int(fast.calls[0].elapsed(now: now.addingTimeInterval(7))) == 7)
    }

    @Test func clockFormat() {
        #expect(CallLog.clock(133) == "2:13")
        #expect(CallLog.clock(5) == "0:05")
        #expect(CallLog.clock(3723) == "1:02:03")
        #expect(CallLog.clock(-4) == "0:00")
    }
}
