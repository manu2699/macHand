import Foundation

/// 008: how the Mac tells that an idle phone is still there. The phone holds no wake lock in Idle, so its 90 s
/// heartbeat is best-effort (its timer does not run while the CPU sleeps) and silence on the stream proves nothing.
/// The Mac is plugged in and an incoming packet wakes the phone, so the Mac asks instead: when nothing has been
/// heard for `probeAfter` seconds it sends one `hello` on the same client. An answer keeps the stream as it is, no
/// reopen and no re-sync; no answer means the connection is gone and the usual reconnect takes over.
/// Pure: the caller passes the time and does the waiting and the request.
public struct IdleLiveness: Sendable, Equatable {
    /// Quiet this long, then ask.
    public static let probeAfter: TimeInterval = 240
    /// How long the `hello` may take before the phone counts as gone.
    public static let probeTimeout: TimeInterval = 15

    public enum Verdict: Sendable, Equatable { case keep, reconnect }

    /// The last time the phone was heard from: a frame on the stream or an answer to a probe.
    public private(set) var lastSign: Date

    public init(now: Date = Date()) { lastSign = now }

    /// A frame arrived (or the stream was just opened).
    public mutating func frameSeen(at now: Date = Date()) { lastSign = now }

    /// When the next probe is due, if nothing more is heard.
    public var probeAt: Date { lastSign.addingTimeInterval(Self.probeAfter) }

    public func probeDue(now: Date = Date()) -> Bool { now >= probeAt }

    /// The probe is over. An answer counts as a sign of life and pushes the next probe out; none means reconnect.
    public mutating func probeFinished(succeeded: Bool, now: Date = Date()) -> Verdict {
        guard succeeded else { return .reconnect }
        lastSign = now
        return .keep
    }
}
