import Foundation

/// 008: what the Mac asks of the phone. Idle keeps only clipboard, chosen notifications and calls in sync; Active is
/// the file explorer as it always was.
public enum PowerMode: String, Sendable, Equatable {
    case idle, active
}

/// Decides the mode from what the Mac is doing. Going to Active is immediate; going back to Idle waits `grace`
/// seconds after the last reason to be Active ended, so closing and reopening the window does not churn.
/// Pure: the caller passes the time and schedules a second look at `idleAt`.
public struct ModeGovernor: Sendable {
    public static let defaultGrace: TimeInterval = 30

    public let grace: TimeInterval
    public private(set) var mode: PowerMode = .idle
    /// Active, but nothing needs it any more since this moment.
    private var quietSince: Date?

    public init(grace: TimeInterval = ModeGovernor.defaultGrace) { self.grace = grace }

    /// The mode after looking at `wantsActive` at `now`.
    @discardableResult
    public mutating func update(wantsActive: Bool, now: Date = Date()) -> PowerMode {
        if wantsActive {
            quietSince = nil
            mode = .active
        } else if mode == .active {
            let since = quietSince ?? now
            quietSince = since
            if now.timeIntervalSince(since) >= grace {
                mode = .idle
                quietSince = nil
            }
        }
        return mode
    }

    /// When to look again: while the grace period runs, the moment it ends.
    public var idleAt: Date? { quietSince.map { $0.addingTimeInterval(grace) } }

    /// Back to Idle with no grace (the connection went away).
    public mutating func reset() { mode = .idle; quietSince = nil }
}
