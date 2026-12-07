import Foundation
import CryptoKit
import Security

/// Parsed `andmac://pair?...` payload the phone can show instead of scanning (see android Pairing.kt).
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

/// What the Mac's QR says (001): this Mac's certificate and a one-time code. The code never travels over the
/// network; the phone proves it saw it by keying a MAC over both certificates with it.
public struct PairingOffer: Equatable, Sendable {
    public let macFingerprint: String
    public let code: String
    public let name: String
    public let expires: Date

    public static let lifetime: TimeInterval = 120

    public init(store: CredentialStore, name: String = Host.current().localizedName ?? "Mac") throws {
        var certificate: SecCertificate?
        let status = SecIdentityCopyCertificate(try store.identity(), &certificate)
        guard status == errSecSuccess, let certificate else { throw CredentialError.security("certificate", status) }
        self.init(macFingerprint: AndMacClient.fingerprint(der: SecCertificateCopyData(certificate) as Data),
                  code: SymmetricKey(size: .bits128).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() },
                  name: name, expires: Date().addingTimeInterval(Self.lifetime))
    }

    init(macFingerprint: String, code: String, name: String, expires: Date) {
        self.macFingerprint = macFingerprint; self.code = code; self.name = name; self.expires = expires
    }

    /// `andmac://mac?v=3&fp=<sha256 hex>&code=<hex>&name=<mac name>`, parsed by `MacCode` on the phone.
    public var url: String {
        let name = name.prefix(64).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "Mac"
        return "andmac://mac?v=3&fp=\(macFingerprint)&code=\(code)&name=\(name)"
    }

    /// True if `proof` was made by someone holding this code, for the phone certificate we actually reached.
    public func accepts(proof: String, phone: String, mac: String) -> Bool {
        var hex = proof[...]
        var bytes: [UInt8] = []
        while !hex.isEmpty {
            guard let b = UInt8(hex.prefix(2), radix: 16) else { return false }
            bytes.append(b); hex = hex.dropFirst(2)
        }
        return HMAC<SHA256>.isValidAuthenticationCode(bytes, authenticating: Data("andmac-pair-v3\n\(phone)\n\(mac)".utf8),
                                                      using: SymmetricKey(data: Data(code.utf8)))
    }
}
