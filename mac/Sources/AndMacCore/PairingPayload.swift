import Foundation

/// Parsed `andmac://pair?...` payload shown as a QR by the phone (see android Pairing.kt).
public struct PairingPayload: Equatable, Codable {
    public struct Address: Equatable, Codable { public var host: String; public var port: Int }
    public var deviceId: String
    public var name: String
    public var fingerprint: String   // lowercase hex SHA-256 of the DER certificate
    public var code: String        // one-time pairing code (short TTL, single use)
    public var addresses: [Address]

    public init(deviceId: String, name: String, fingerprint: String, code: String, addresses: [Address]) {
        self.deviceId = deviceId; self.name = name; self.fingerprint = fingerprint
        self.code = code; self.addresses = addresses
    }

    public enum ParseError: Error { case notAPairingURL, missing(String), unsupportedVersion }

    public static func parse(_ text: String) throws -> PairingPayload {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed), comps.scheme == "andmac", comps.host == "pair" else {
            throw ParseError.notAPairingURL
        }
        func q(_ n: String) -> String? { comps.queryItems?.first { $0.name == n }?.value }
        guard q("v") == "2" else { throw ParseError.unsupportedVersion }
        guard let id = q("id") else { throw ParseError.missing("id") }
        guard let fp = q("fp") else { throw ParseError.missing("fp") }
        guard let code = q("code") else { throw ParseError.missing("code") }
        let addrs: [Address] = (q("addr") ?? "").split(separator: ",").compactMap { s in
            guard let i = s.lastIndex(of: ":"), let port = Int(s[s.index(after: i)...]) else { return nil }
            return Address(host: String(s[..<i]), port: port)
        }
        return PairingPayload(deviceId: id, name: q("name") ?? "Android", fingerprint: fp.lowercased(), code: code, addresses: addrs)
    }
}
