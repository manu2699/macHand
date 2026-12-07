import Foundation
import Security
import CryptoKit
import X509
import SwiftASN1

/// A phone this Mac has paired with. The pinned certificate fingerprint is its identity (001), never the IP.
public struct PairedDevice: Codable, Equatable, Sendable {
    public var deviceId: String
    public var name: String
    public var fingerprint: String
    public var addresses: [PairingPayload.Address]
    public init(deviceId: String, name: String, fingerprint: String, addresses: [PairingPayload.Address]) {
        self.deviceId = deviceId; self.name = name; self.fingerprint = fingerprint; self.addresses = addresses
    }
}

public enum CredentialError: Error, CustomStringConvertible {
    case security(String, OSStatus)
    public var description: String {
        switch self {
        case .security(let what, let s):
            return "\(what) failed: \(SecCopyErrorMessageString(s, nil) as String? ?? "status \(s)")"
        }
    }
}

/// Where this Mac keeps its private key, certificate and paired-phone records.
public protocol CredentialStore {
    /// The client identity for mutual TLS, generated on first use.
    func identity() throws -> SecIdentity
    func devices() throws -> [PairedDevice]
    func save(_ device: PairedDevice) throws
    func remove(deviceId: String) throws
}

/// SecItemImport only accepts EC keys as SEC1 ("EC PRIVATE KEY") PEM, not the PKCS#8 that CryptoKit emits.
private func sec1PEM(_ k: P256.Signing.PrivateKey) -> Data {
    // ECPrivateKey ::= SEQ { 1, OCTET STRING d, [0] OID prime256v1, [1] BIT STRING publicKey } (RFC 5915)
    var der: [UInt8] = [0x30, 0x77, 0x02, 0x01, 0x01, 0x04, 0x20] + [UInt8](k.rawRepresentation)
    der += [0xA0, 0x0A, 0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0xA1, 0x44, 0x03, 0x42, 0x00]
    der += [UInt8](k.publicKey.x963Representation)
    let body = Data(der).base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
    return Data("-----BEGIN EC PRIVATE KEY-----\n\(body)\n-----END EC PRIVATE KEY-----\n".utf8)
}

/// Fresh P-256 key and self-signed certificate.
func generateClientCredentials() throws -> (keyPEM: Data, certDER: Data) {
    let raw = P256.Signing.PrivateKey()
    let key = Certificate.PrivateKey(raw)
    let name = try DistinguishedName { CommonName("and-mac client \(UUID().uuidString.prefix(8))") }
    let now = Date()
    let cert = try Certificate(
        version: .v3, serialNumber: Certificate.SerialNumber(), publicKey: key.publicKey,
        notValidBefore: now.addingTimeInterval(-86_400), notValidAfter: now.addingTimeInterval(3650 * 86_400),
        issuer: name, subject: name, signatureAlgorithm: .ecdsaWithSHA256,
        extensions: try Certificate.Extensions {
            Critical(BasicConstraints.notCertificateAuthority)
            try ExtendedKeyUsage([.clientAuth])
        },
        issuerPrivateKey: key)
    var der = DER.Serializer()
    try der.serialize(cert)
    return (sec1PEM(raw), Data(der.serializedBytes))
}

private func importPrivateKey(_ pem: Data, into keychain: SecKeychain) throws {
    var format = SecExternalFormat.formatOpenSSL
    var type = SecExternalItemType.itemTypePrivateKey
    var items: CFArray?
    var params = SecItemImportExportKeyParameters()
    params.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
    let status = SecItemImport(pem as CFData, nil, &format, &type, [], &params, keychain, &items)
    guard status == errSecSuccess || status == errSecDuplicateItem else { throw CredentialError.security("key import", status) }
}

private func makeIdentity(certDER: Data, keychain: SecKeychain) throws -> SecIdentity {
    guard let cert = SecCertificateCreateWithData(nil, certDER as CFData) else {
        throw CredentialError.security("certificate decode", errSecDecode)
    }
    var identity: SecIdentity?
    let status = SecIdentityCreateWithCertificate(keychain, cert, &identity)
    guard status == errSecSuccess, let identity else { throw CredentialError.security("identity lookup", status) }
    return identity
}

/// Default store: the user's login Keychain (private key imported there; certificate and paired phones as
/// generic password items).
public final class KeychainCredentialStore: CredentialStore {
    private let service: String
    public init(service: String = "app.andmac") { self.service = service }

    private var certService: String { service + ".identity" }
    private var deviceService: String { service + ".paired" }

    private func query(_ service: String, _ account: String? = nil) -> [CFString: Any] {
        var q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service]
        if let account { q[kSecAttrAccount] = account }
        return q
    }

    private func read(_ service: String, _ account: String) throws -> Data? {
        var q = query(service, account)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CredentialError.security("keychain read", status) }
        return out as? Data
    }

    private func write(_ data: Data, _ service: String, _ account: String) throws {
        let update = SecItemUpdate(query(service, account) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if update == errSecSuccess { return }
        var q = query(service, account)
        q[kSecValueData] = data
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw CredentialError.security("keychain write", status) }
    }

    private func defaultKeychain() throws -> SecKeychain {
        var kc: SecKeychain?
        let status = SecKeychainCopyDefault(&kc)
        guard status == errSecSuccess, let kc else { throw CredentialError.security("default keychain", status) }
        return kc
    }

    public func identity() throws -> SecIdentity {
        let keychain = try defaultKeychain()
        if let der = try read(certService, "certificate") { return try makeIdentity(certDER: der, keychain: keychain) }
        let (key, cert) = try generateClientCredentials()
        try importPrivateKey(key, into: keychain)
        try write(cert, certService, "certificate")
        return try makeIdentity(certDER: cert, keychain: keychain)
    }

    public func devices() throws -> [PairedDevice] {
        var q = query(deviceService)
        q[kSecReturnAttributes] = true
        q[kSecMatchLimit] = kSecMatchLimitAll
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let rows = out as? [[String: Any]] else {
            throw CredentialError.security("keychain list", status)
        }
        // Data cannot be returned with kSecMatchLimitAll for passwords, so read each item.
        return try rows.compactMap { row in
            guard let account = row[kSecAttrAccount as String] as? String, let data = try read(deviceService, account) else { return nil }
            return try? JSONDecoder().decode(PairedDevice.self, from: data)
        }
    }

    public func save(_ device: PairedDevice) throws {
        try write(try JSONEncoder().encode(device), deviceService, device.deviceId)
    }

    public func remove(deviceId: String) throws {
        let status = SecItemDelete(query(deviceService, deviceId) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CredentialError.security("keychain delete", status) }
    }
}

/// For tests, the probe and dev runs only: files (0600) in a directory, with the key imported into a
/// throw-away keychain. Avoids Keychain access prompts every time an unsigned dev binary is rebuilt.
public final class FileCredentialStore: CredentialStore {
    private let dir: URL
    private var cached: SecIdentity?

    public init(directory: URL) throws {
        dir = directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private func writePrivate(_ data: Data, _ name: String) throws {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func identity() throws -> SecIdentity {
        if let cached { return cached }
        let keyURL = dir.appendingPathComponent("client.key.pem"), certURL = dir.appendingPathComponent("client.cert.der")
        if !FileManager.default.fileExists(atPath: certURL.path) {
            let (key, cert) = try generateClientCredentials()
            try writePrivate(key, "client.key.pem")
            try writePrivate(cert, "client.cert.der")
        }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("andmac-\(UUID().uuidString).keychain").path
        let password = UUID().uuidString
        var keychain: SecKeychain?
        let status = SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &keychain)
        guard status == errSecSuccess, let keychain else { throw CredentialError.security("temporary keychain", status) }
        try importPrivateKey(try Data(contentsOf: keyURL), into: keychain)
        let identity = try makeIdentity(certDER: try Data(contentsOf: certURL), keychain: keychain)
        cached = identity
        return identity
    }

    public func devices() throws -> [PairedDevice] {
        let url = dir.appendingPathComponent("paired.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([PairedDevice].self, from: try Data(contentsOf: url))
    }

    public func save(_ device: PairedDevice) throws {
        try writePrivate(try JSONEncoder().encode(try devices().filter { $0.deviceId != device.deviceId } + [device]), "paired.json")
    }

    public func remove(deviceId: String) throws {
        try writePrivate(try JSONEncoder().encode(try devices().filter { $0.deviceId != deviceId }), "paired.json")
    }
}

public enum Credentials {
    /// Keychain, unless ANDMAC_STATE_DIR points tests / dev runs at a directory.
    public static func standard() throws -> CredentialStore {
        if let dir = ProcessInfo.processInfo.environment["ANDMAC_STATE_DIR"] {
            return try FileCredentialStore(directory: URL(fileURLWithPath: dir))
        }
        return KeychainCredentialStore()
    }
}
