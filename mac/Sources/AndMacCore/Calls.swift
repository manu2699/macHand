import Foundation

public typealias PhoneCall = Andmac_V1_PhoneCall
public typealias CallState = Andmac_V1_CallState
public typealias CallAction = Andmac_V1_CallAction

/// The calls ringing or under way on the phone (008). Pure bookkeeping, like `NotificationLog`: what is on, what just
/// changed. The app turns the changes into the call panel and the menu-bar text. Never saved: a call that was on
/// when the Mac quit is over by the time it starts again.
public struct CallLog: Equatable, Sendable {
    public struct Call: Equatable, Sendable, Identifiable {
        public var key: String
        public var state: CallState
        public var caller: String
        public var number: String
        public var packageName: String
        public var appName: String
        public var sinceMs: Int64
        public var canAnswer: Bool
        public var canDecline: Bool
        /// When this Mac first heard of it; the fallback when the phone's clock is not to be trusted.
        public var seenAt: Date
        public var id: String { key }

        init(_ c: PhoneCall, seenAt: Date) {
            key = c.key; state = c.state; caller = c.caller; number = c.number; packageName = c.packageName
            appName = c.appName; sinceMs = c.sinceMs; canAnswer = c.canAnswer; canDecline = c.canDecline; self.seenAt = seenAt
        }

        /// Who is calling: the name, else the number, else a plain word.
        public var title: String { !caller.isEmpty ? caller : !number.isEmpty ? number : "Unknown caller" }
        /// The number under the name, when it says something more.
        public var subtitle: String { !caller.isEmpty && !number.isEmpty && number != caller ? number : "" }

        /// When it started on the phone's clock, unless that is missing or ahead of this Mac's.
        public func started(now: Date = Date()) -> Date {
            guard sinceMs > 0 else { return seenAt }
            let phone = Date(timeIntervalSince1970: Double(sinceMs) / 1000)
            return phone > now.addingTimeInterval(5) ? seenAt : phone
        }

        public func elapsed(now: Date = Date()) -> TimeInterval { max(0, now.timeIntervalSince(started(now: now))) }
    }

    /// What applying news did, for the app to act on.
    public struct Change: Equatable, Sendable {
        /// New and ringing: the panel opens, with one sound.
        public var rang: [Call] = []
        /// Answered (or new and already under way): the panel collapses to the menu bar.
        public var connected: [Call] = []
        /// Over: the panel goes.
        public var ended: [Call] = []
        public var isEmpty: Bool { rang.isEmpty && connected.isEmpty && ended.isEmpty }
    }

    /// Ringing or ongoing, oldest first.
    public private(set) var calls: [Call] = []

    public init() {}

    public var ringing: Call? { calls.last { $0.state == .ringing } }
    public var ongoing: Call? { calls.first { $0.state == .ongoing } }
    public var isEmpty: Bool { calls.isEmpty }

    /// "2:13", or "1:02:13" after an hour.
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// News from the event stream.
    @discardableResult
    public mutating func apply(_ news: [PhoneCall], now: Date = Date()) -> Change {
        var change = Change()
        for n in news where !n.key.isEmpty {
            switch n.state {
            case .ended:
                if let at = calls.firstIndex(where: { $0.key == n.key }) { change.ended.append(calls.remove(at: at)) }
            case .ringing, .ongoing:
                var call = Call(n, seenAt: now)
                if let at = calls.firstIndex(where: { $0.key == n.key }) {
                    call.seenAt = calls[at].seenAt
                    let before = calls[at].state
                    calls[at] = call
                    if before == .ringing, call.state == .ongoing { change.connected.append(call) }
                } else {
                    calls.append(call)
                    if call.state == .ringing { change.rang.append(call) } else { change.connected.append(call) }
                }
            default: break
            }
        }
        return change
    }

    @discardableResult
    public mutating func apply(_ event: Andmac_V1_Event, now: Date = Date()) -> Change { apply(event.calls, now: now) }

    /// The phone's list on connect: what it no longer shows is over, what it shows and this Mac missed is news. A call
    /// already ringing on connect is shown (the owner may well still be looking at the phone ring).
    @discardableResult
    public mutating func reconcile(with active: [PhoneCall], now: Date = Date()) -> Change {
        let keys = Set(active.filter { $0.state == .ringing || $0.state == .ongoing }.map(\.key))
        var change = Change()
        change.ended = calls.filter { !keys.contains($0.key) }
        calls.removeAll { !keys.contains($0.key) }
        let more = apply(active, now: now)
        change.rang = more.rang; change.connected = more.connected
        return change
    }

    /// The phone went away: nothing can be said about its calls any more.
    @discardableResult
    public mutating func clear() -> Change {
        var change = Change()
        change.ended = calls
        calls = []
        return change
    }
}
