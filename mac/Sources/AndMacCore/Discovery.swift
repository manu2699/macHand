import Foundation
import Network

/// Bonjour lookup of a paired phone (001, layer 2). The answer is only an address to try: identity is still
/// decided by the certificate pin, so a spoofed advertisement can at worst waste one attempt.
public enum Discovery {
    public static let serviceType = "_andmac._tcp"

    public struct LocalNetworkDenied: Error, CustomStringConvertible {
        public var description: String { "Local Network access is off for and-mac (System Settings, Privacy & Security, Local Network)" }
    }

    /// IPv4 address of the advertisement whose TXT `id` is `deviceId`; nil if none appears within `timeout`.
    public static func find(deviceId: String, type: String = serviceType, timeout: TimeInterval = 2.5) async throws -> PairingPayload.Address? {
        let search = Search(deviceId: deviceId, type: type)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { search.start(timeout: timeout, $0) }
        } onCancel: { search.finish(.success(nil)) }
    }

    /// All state is confined to `queue`.
    private final class Search: @unchecked Sendable {
        private let deviceId: String
        private let browser: NWBrowser
        private let queue = DispatchQueue(label: "app.andmac.discovery")
        private var connections: [NWEndpoint: NWConnection] = [:]
        private var continuation: CheckedContinuation<PairingPayload.Address?, Error>?
        private var done = false

        init(deviceId: String, type: String) {
            self.deviceId = deviceId
            browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: .tcp)
        }

        func start(timeout: TimeInterval, _ c: CheckedContinuation<PairingPayload.Address?, Error>) {
            queue.async {
                guard !self.done else { c.resume(returning: nil); return }
                self.continuation = c
                self.browser.browseResultsChangedHandler = { [unowned self] results, _ in
                    for r in results {
                        if case .bonjour(let txt) = r.metadata, txt["id"] == deviceId { resolve(r.endpoint) }
                    }
                }
                self.browser.stateUpdateHandler = { [unowned self] state in
                    switch state {
                    case .waiting(let e), .failed(let e):
                        if case .dns(let code) = e, code == -65570 { complete(.failure(LocalNetworkDenied())) }   // kDNSServiceErr_PolicyDenied
                    default: break
                    }
                }
                self.browser.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + timeout) { self.complete(.success(nil)) }
            }
        }

        /// A short TCP connection is the supported way to turn a service endpoint into an address and port.
        private func resolve(_ endpoint: NWEndpoint) {
            guard connections[endpoint] == nil, !done else { return }
            let parameters = NWParameters.tcp
            (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
            let c = NWConnection(to: endpoint, using: parameters)
            connections[endpoint] = c
            c.stateUpdateHandler = { [unowned self, unowned c] state in
                guard case .ready = state, case .hostPort(let host, let port) = c.currentPath?.remoteEndpoint else { return }
                let address = "\(host)".split(separator: "%")[0]   // drop the interface suffix
                complete(.success(PairingPayload.Address(host: String(address), port: Int(port.rawValue))))
            }
            c.start(queue: queue)
        }

        func finish(_ result: Result<PairingPayload.Address?, Error>) { queue.async { self.complete(result) } }

        private func complete(_ result: Result<PairingPayload.Address?, Error>) {
            guard !done else { return }
            done = true
            browser.cancel()
            for c in connections.values { c.cancel() }
            connections = [:]
            continuation?.resume(with: result)
            continuation = nil
        }
    }
}
