import Foundation
import Network

/// 008: how a lost phone is looked for again. The wait grows 2, 4, 8 … 60 s, and starts over at once when something
/// says the phone may be reachable now (the network changed, the Mac woke up, the phone's advertisement appeared).
public struct Backoff: Sendable, Equatable {
    public let first: TimeInterval
    public let cap: TimeInterval
    private var upcoming: TimeInterval

    public init(first: TimeInterval = 2, cap: TimeInterval = 60) {
        self.first = first; self.cap = cap; upcoming = first
    }

    /// The wait before the next attempt; the one after is twice as long, up to `cap`.
    public mutating func advance() -> TimeInterval {
        let now = upcoming
        upcoming = min(upcoming * 2, cap)
        return now
    }

    public mutating func reset() { upcoming = first }
}

/// Waits between attempts. `wait()` sleeps the next backoff step, or returns early on `kick()` (which also starts the
/// backoff over). A kick that arrives while no one waits makes the next wait return at once.
public final class ReconnectGate: @unchecked Sendable {
    private let lock = NSLock()
    private var backoff: Backoff
    private var waiter: CheckedContinuation<Void, Never>?
    private var generation = 0
    private var kicked = false

    public init(_ backoff: Backoff = Backoff()) { self.backoff = backoff }

    public func wait() async {
        let delay: TimeInterval? = lock.withLock {
            if kicked { kicked = false; backoff.reset(); return nil }
            return backoff.advance()
        }
        guard let delay else { return }
        let mine = lock.withLock { () -> Int in generation += 1; return generation }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let early = lock.withLock { () -> Bool in
                    if kicked { kicked = false; backoff.reset(); return true }
                    waiter = c
                    return false
                }
                if early { return c.resume() }
                Task { [self] in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
                    release(generation: mine, reset: false)
                }
            }
        } onCancel: { [self] in release(generation: mine, reset: false) }
    }

    /// Try now, and start the backoff over.
    public func kick() {
        if !release(generation: nil, reset: true) { lock.withLock { kicked = true } }
    }

    /// Connected: forget the failures.
    public func reset() { lock.withLock { backoff.reset(); kicked = false } }

    /// Resumes the waiter (of `generation`, when given). False when no one was waiting.
    @discardableResult
    private func release(generation g: Int?, reset: Bool) -> Bool {
        let w: CheckedContinuation<Void, Never>? = lock.withLock {
            guard let w = waiter, g == nil || g == generation else { return nil }
            waiter = nil
            if reset { backoff.reset() }
            return w
        }
        w?.resume()
        return w != nil
    }
}

/// What an `NWPath` says that matters here.
public struct PathSignature: Equatable, Sendable {
    public var satisfied: Bool
    public var interfaces: [String]

    public init(satisfied: Bool, interfaces: [String]) { self.satisfied = satisfied; self.interfaces = interfaces }
    init(_ path: NWPath) { self.init(satisfied: path.status == .satisfied, interfaces: path.availableInterfaces.map(\.name).sorted()) }

    /// A reason to try again: the network came back, or it is a different one. Losing it is no reason.
    public static func isNews(from old: PathSignature?, to new: PathSignature) -> Bool {
        guard new.satisfied else { return false }
        guard let old else { return false }          // the first report is how things stand, not a change
        return !old.satisfied || old.interfaces != new.interfaces
    }
}

/// Calls `onChange` when the network path changes to one that could reach the phone.
public final class LinkWatch: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "app.andmac.linkwatch", qos: .utility)
    private var last: PathSignature?

    public init(onChange: @escaping @Sendable () -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let now = PathSignature(path)
            let news = PathSignature.isNews(from: last, to: now)
            last = now
            if news { onChange() }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}

/// A long-lived Bonjour browse for one phone: calls `onSeen` whenever its advertisement appears or changes (the phone
/// re-registers it when its Wi-Fi changes). The answer is only a reason to try; the pin still decides who it is.
public final class PhoneWatch: @unchecked Sendable {
    private let browser: NWBrowser
    private let queue = DispatchQueue(label: "app.andmac.phonewatch", qos: .utility)

    public init(deviceId: String, onSeen: @escaping @Sendable () -> Void) {
        browser = NWBrowser(for: .bonjourWithTXTRecord(type: Discovery.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { _, changes in
            for change in changes {
                switch change {
                case .added(let r), .changed(old: _, new: let r, flags: _):
                    if Self.matches(r, deviceId) { onSeen() }
                default: break
                }
            }
        }
        browser.start(queue: queue)
    }

    static func matches(_ result: NWBrowser.Result, _ deviceId: String) -> Bool {
        if case .bonjour(let txt) = result.metadata { return txt["id"] == deviceId }
        return false
    }

    public func cancel() { browser.cancel() }
    deinit { browser.cancel() }
}
