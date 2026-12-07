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

/// Files (0600) in a private directory, with the key imported into a throw-away keychain for as long as
/// the process runs. Not the login Keychain: without an Apple signing identity macOS asks for the password
/// again after every build. The cost: any program running as this user can read the key.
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
        removeStaleKeychains()
        let path = dir.appendingPathComponent("session-\(getpid())-\(UUID().uuidString).keychain").path
        let password = UUID().uuidString
        var keychain: SecKeychain?
        let status = SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &keychain)
        guard status == errSecSuccess, let keychain else { throw CredentialError.security("temporary keychain", status) }
        // Never lock it (on sleep or after a while): that would ask the user for a password they cannot know.
        var settings = SecKeychainSettings(version: UInt32(SEC_KEYCHAIN_SETTINGS_VERS1), lockOnSleep: false,
                                           useLockInterval: false, lockInterval: UInt32(Int32.max))
        SecKeychainSetSettings(keychain, &settings)
        try importPrivateKey(try Data(contentsOf: keyURL), into: keychain)
        let identity = try makeIdentity(certDER: try Data(contentsOf: certURL), keychain: keychain)
        cached = identity
        return identity
    }

    /// Session keychains left by processes that have exited.
    private func removeStaleKeychains() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasPrefix("session-") {
            guard let pid = pid_t(name.split(separator: "-")[1]), kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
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
    /// ~/Library/Application Support/and-mac, unless ANDMAC_STATE_DIR points tests / dev runs elsewhere.
    public static func standard() throws -> CredentialStore {
        if let dir = ProcessInfo.processInfo.environment["ANDMAC_STATE_DIR"] {
            return try FileCredentialStore(directory: URL(fileURLWithPath: dir))
        }
        let dir = URL.applicationSupportDirectory.appendingPathComponent("and-mac", isDirectory: true)
        let store = try FileCredentialStore(directory: dir)
        // The folder may already exist (the transfer queue lives there too) with wider permissions.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        return store
    }
}
