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
        public let discovered: Bool     // the address came from Bonjour
    }

    private static func endpoints(_ addresses: [PairingPayload.Address], _ transport: Transport) throws -> [(String, Int)] {
        switch transport {
        case .adb: return [("127.0.0.1", try Adb.forward(local: 0, remote: addresses.first?.port ?? 48484))]
        case .wifi: return addresses.map { ($0.host, $0.port) }
        }
    }

    /// 001 order: what Bonjour says now, then the last address that worked, then the others from the QR.
    static func candidates(discovered: PairingPayload.Address?, saved: [PairingPayload.Address]) -> [PairingPayload.Address] {
        guard let discovered else { return saved }
        return [discovered] + saved.filter { $0 != discovered }
    }

    public static func connect(_ d: PairedDevice, store: CredentialStore, via transport: Transport) async throws -> Result {
        let t0 = Date()
        let identity = try store.identity()
        var found: PairingPayload.Address?
        var lastError: Error = ClientError.server("phone not found: is its server running on this network?")
        if transport == .wifi {
            do { found = try await Discovery.find(deviceId: d.deviceId) } catch { lastError = error }
        }
        let addresses = candidates(discovered: found, saved: d.addresses)
        for (host, port) in try endpoints(addresses, transport) {
            let client = AndMacClient(host: host, port: port, fingerprint: d.fingerprint, identity: identity)
            do {
                let hello = try await client.hello(timeout: 5)
                if transport == .wifi {      // remember what worked, for networks without Bonjour
                    let ordered = candidates(discovered: .init(host: host, port: port), saved: d.addresses)
                    if ordered != d.addresses { var updated = d; updated.addresses = ordered; try? store.save(updated) }
                }
                return Result(client: client, hello: hello, transport: transport, endpoint: "\(host):\(port)",
                              connectSeconds: Date().timeIntervalSince(t0),
                              discovered: found == PairingPayload.Address(host: host, port: port))
            } catch { lastError = readable(error, refused: "the phone does not recognise this Mac: pair again") }
        }
        throw lastError
    }

    /// First-time pairing: send the one-time code over a connection pinned to the QR's fingerprint,
    /// then remember the phone.
    public static func pair(_ p: PairingPayload, store: CredentialStore, via transport: Transport,
                            clientName: String = Host.current().localizedName ?? "Mac") async throws -> PairedDevice {
        let identity = try store.identity()
        var lastError: Error = ClientError.server("no address to try")
        for (host, port) in try endpoints(p.addresses, transport) {
            let client = AndMacClient(host: host, port: port, fingerprint: p.fingerprint, identity: identity)
            do {
                try await client.pair(code: p.code, clientName: clientName)
                let device = PairedDevice(deviceId: p.deviceId, name: p.name, fingerprint: p.fingerprint, addresses: p.addresses)
                try store.save(device)
                return device
            } catch ClientError.http(403) {
                throw ClientError.server("pairing code rejected (expired or already used): show a new QR on the phone")
            } catch { lastError = readable(error, refused: "the phone is not accepting pairing: show a new QR on the phone") }
        }
        throw lastError
    }

    /// TLS failures surface as opaque URL errors: -1205 = our certificate was refused; -999 = we cancelled
    /// the handshake because the phone's certificate did not match the pin.
    private static func readable(_ error: Error, refused: String) -> Error {
        switch (error as? URLError)?.code {
        case .clientCertificateRejected: return ClientError.server(refused)
        case .cancelled: return ClientError.pinMismatch
        default: return error
        }
    }

    /// Forget the phone locally; also tell the phone if it is reachable. Returns false if only local.
    @discardableResult
    public static func unpair(_ d: PairedDevice, store: CredentialStore, via transport: Transport) async throws -> Bool {
        var told = false
        if let c = try? await connect(d, store: store, via: transport) { told = (try? await c.client.unpair()) != nil }
        try store.remove(deviceId: d.deviceId)
        return told
    }
}
