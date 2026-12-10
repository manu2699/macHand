import Foundation

/// What the share extension hands to the app (009). Only paths and links travel: the extension is sandboxed and
/// short-lived, the app is not, so files stay where they are and the app reads them from there.
public struct DropBatch: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case file    // `value` is a path
            case text    // `value` is the path of a file holding the text (so it can be long)
            case link    // `value` is the URL
        }
        public var kind: Kind
        public var value: String
        /// Name to send a data-backed file under (a screenshot has no name on disk).
        public var name: String?
        /// The file was made for this batch (in the extension's temp folder): the app takes it and deletes it.
        public var temporary: Bool

        public init(kind: Kind, value: String, name: String? = nil, temporary: Bool = false) {
            self.kind = kind; self.value = value; self.name = name; self.temporary = temporary
        }
    }

    public var id: String
    public var items: [Item]

    public init(id: String = UUID().uuidString, items: [Item]) { self.id = id; self.items = items }

    public static let scheme = "machand"
    public static let host = "drop"
    /// The bigger a URL gets the less LaunchServices likes it; a share is a handful of paths.
    static let maxPayload = 64 * 1024

    /// `machand://drop?b=<base64url of the JSON>`
    public func url() throws -> URL {
        let json = try JSONEncoder().encode(self)
        let b64 = json.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        guard b64.utf8.count <= Self.maxPayload else { throw Failure.tooBig }
        var c = URLComponents(); c.scheme = Self.scheme; c.host = Self.host
        c.queryItems = [URLQueryItem(name: "b", value: b64)]
        return c.url!
    }

    public init?(url: URL) {
        guard url.scheme == Self.scheme, url.host == Self.host,
              let b = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "b" })?.value
        else { return nil }
        var s = b.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let data = Data(base64Encoded: s), let batch = try? JSONDecoder().decode(DropBatch.self, from: data) else { return nil }
        self = batch
    }

    public enum Failure: Error, CustomStringConvertible {
        case tooBig, nothing
        public var description: String {
            switch self {
            case .tooBig: "That is too many items for one send. Send fewer at a time."
            case .nothing: "There was nothing to send."
            }
        }
    }
}
