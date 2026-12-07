import Foundation
import CryptoKit
import Security
import SwiftProtobuf

public typealias FileEntry = Andmac_V1_FileEntry
public typealias ListDirPage = Andmac_V1_ListDirPage
public typealias ThumbFrame = Andmac_V1_ThumbFrame
public typealias HelloResponse = Andmac_V1_HelloResponse

public enum ClientError: Error, CustomStringConvertible {
    case http(Int)
    case server(String)
    case pinMismatch
    public var description: String {
        switch self {
        case .http(let c): return "HTTP \(c)"
        case .server(let m): return "server error: \(m)"
        case .pinMismatch: return "certificate pin mismatch"
        }
    }
}

/// Client for one phone endpoint (host:port) with certificate pinning (001: no CA, pin SHA-256 of leaf).
public final class AndMacClient: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    public let host: String
    public let port: Int
    private let pin: String
    private let identity: SecIdentity
    private var session: URLSession!
    private let lock = NSLock()
    private var streams: [Int: StreamState] = [:]
    private var _protocols: [String] = []

    private final class StreamState {
        var decoder = FrameDecoder()
        let onFrame: (Data) -> Void
        let onDone: (Error?) -> Void
        var status = 200
        init(onFrame: @escaping (Data) -> Void, onDone: @escaping (Error?) -> Void) {
            self.onFrame = onFrame; self.onDone = onDone
        }
    }

    public init(host: String, port: Int, fingerprint: String, identity: SecIdentity) {
        self.host = host; self.port = port; self.pin = fingerprint.lowercased(); self.identity = identity
        super.init()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 30
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// Negotiated protocols seen so far, e.g. ["h2"]. P0 check: must be h2.
    public var negotiatedProtocols: [String] { lock.lock(); defer { lock.unlock() }; return _protocols }

    // MARK: Pinning

    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodClientCertificate {
            completionHandler(.useCredential, URLCredential(identity: identity, certificates: nil, persistence: .forSession))
            return
        }
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        let der = SecCertificateCopyData(leaf) as Data
        if Self.fingerprint(der: der) == pin {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    public static func fingerprint(der: Data) -> String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Requests

    private func request(_ path: String, method: String = "GET", body: Data? = nil) -> URLRequest {
        var c = URLComponents(); c.scheme = "https"; c.host = host; c.port = port
        let (p, q) = path.split(separator: "?", maxSplits: 1).map(String.init).splitPair()
        c.path = p; c.percentEncodedQuery = q
        var r = URLRequest(url: c.url!)
        r.httpMethod = method
        r.httpBody = body
        if body != nil { r.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type") }
        return r
    }

    private func unary(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await session.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw ClientError.http(h.statusCode) }
        return data
    }

    /// `timeout` is short while probing candidate addresses: a stale one must not stall the connect.
    public func hello(timeout: TimeInterval = 30) async throws -> HelloResponse {
        var r = request("/hello")
        r.timeoutInterval = timeout
        return try HelloResponse(serializedBytes: try await unary(r))
    }

    /// Redeem the one-time code from the phone's QR; the phone then pins this client's certificate.
    public func pair(code: String, clientName: String) async throws {
        var r = Andmac_V1_PairRequest(); r.code = code; r.clientName = clientName
        _ = try await unary(request("/pair", method: "POST", body: try r.serializedData()))
    }

    /// Ask the phone to forget this Mac.
    public func unpair() async throws {
        _ = try await unary(request("/unpair", method: "POST"))
    }

    public func stat(id: String) async throws -> FileEntry {
        var r = Andmac_V1_StatRequest(); r.id = id
        return try FileEntry(serializedBytes: try await unary(request("/stat", method: "POST", body: try r.serializedData())))
    }

    /// Streamed, paged directory listing: yields one page per server frame.
    public func list(id: String, pageSize: Int = 500, sort: Andmac_V1_SortKey = .name,
                     descending: Bool = false, directoriesFirst: Bool = true) -> AsyncThrowingStream<ListDirPage, Error> {
        var r = Andmac_V1_ListDirRequest()
        r.id = id; r.pageSize = UInt32(pageSize); r.sort = sort; r.descending = descending; r.directoriesFirst = directoriesFirst
        let body = try! r.serializedData()
        return frameStream(request("/list", method: "POST", body: body)) { try ListDirPage(serializedBytes: $0) }
    }

    /// Streamed thumbnail batch, frames in completion order. Cancel the consuming task to cancel the batch.
    public func thumbs(items: [(id: String, priority: Int)], tier: Andmac_V1_ThumbTier = .t2Grid) -> AsyncThrowingStream<ThumbFrame, Error> {
        var r = Andmac_V1_ThumbBatchRequest()
        r.items = items.map { var t = Andmac_V1_ThumbItem(); t.id = $0.id; t.priority = UInt32(max(0, $0.priority)); t.tier = tier; return t }
        let body = try! r.serializedData()
        return frameStream(request("/thumbs", method: "POST", body: body)) { try ThumbFrame(serializedBytes: $0) }
    }

    /// Ranged read of file bytes (plain HTTP, 001). `range` nil = whole file.
    public func readFile(id: String, range: Range<Int>? = nil) async throws -> Data {
        var req = request("/file?id=" + id.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)
        if let range { req.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range") }
        return try await unary(req)
    }

    private func frameStream<T>(_ req: URLRequest, decode: @escaping (Data) throws -> T) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { cont in
            let task = session.dataTask(with: req)
            let state = StreamState(
                onFrame: { frame in
                    do { cont.yield(try decode(frame)) } catch { cont.finish(throwing: error); task.cancel() }
                },
                onDone: { err in
                    if let err = err as? URLError, err.code == .cancelled { cont.finish() }
                    else if let err { cont.finish(throwing: err) } else { cont.finish() }
                })
            lock.lock(); streams[task.taskIdentifier] = state; lock.unlock()
            cont.onTermination = { _ in task.cancel() }
            task.resume()
        }
    }

    // MARK: URLSessionDataDelegate

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let h = response as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            lock.lock(); streams[dataTask.taskIdentifier]?.status = h.statusCode; lock.unlock()
        }
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock(); let s = streams[dataTask.taskIdentifier]; lock.unlock()
        guard let s, s.status < 300 else { return }
        for f in s.decoder.append(data) { s.onFrame(f) }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let s = streams.removeValue(forKey: task.taskIdentifier); lock.unlock()
        guard let s else { return }
        s.onDone(s.status >= 300 ? ClientError.http(s.status) : error)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let p = metrics.transactionMetrics.last?.networkProtocolName else { return }
        lock.lock(); if !_protocols.contains(p) { _protocols.append(p) }; lock.unlock()
    }
}

private extension Array where Element == String {
    func splitPair() -> (String, String?) { (self.first ?? "", self.count > 1 ? self[1] : nil) }
}
