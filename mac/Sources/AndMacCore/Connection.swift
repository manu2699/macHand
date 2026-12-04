import Foundation

public enum Transport: String, CaseIterable, Sendable { case wifi = "Wi-Fi", adb = "USB (adb)" }

/// Connects to a paired phone over Wi-Fi (trying each advertised address) or via adb forward.
public enum Connector {
    public struct Result {
        public let client: AndMacClient
        public let hello: HelloResponse
        public let transport: Transport
        public let endpoint: String
        public let connectSeconds: Double
    }

    public static func connect(_ p: PairingPayload, via transport: Transport) async throws -> Result {
        let t0 = Date()
        var endpoints: [(String, Int)] = []
        switch transport {
        case .adb:
            let remote = p.addresses.first?.port ?? 48484
            let local = try Adb.forward(local: 0, remote: remote)
            endpoints = [("127.0.0.1", local)]
        case .wifi:
            endpoints = p.addresses.map { ($0.host, $0.port) }
        }
        var lastError: Error = ClientError.server("no address to try")
        for (host, port) in endpoints {
            let client = AndMacClient(host: host, port: port, fingerprint: p.fingerprint, token: p.token)
            do {
                let hello = try await client.hello()
                return Result(client: client, hello: hello, transport: transport, endpoint: "\(host):\(port)",
                              connectSeconds: Date().timeIntervalSince(t0))
            } catch { lastError = error }
        }
        throw lastError
    }
}
