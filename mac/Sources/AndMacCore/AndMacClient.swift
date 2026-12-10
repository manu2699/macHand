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
    /// The phone answered, but disconnected this Mac for a few minutes.
    case turnedAway
    /// The owner turned File sharing off on the phone: every file call is refused until they turn it back on.
    case fileSharingOff
    public var description: String {
        switch self {
        case .fileSharingOff: return "file sharing is off on the phone"
        case .http(let c): return "HTTP \(c)"
        case .server(let m): return "server error: \(m)"
        case .pinMismatch: return "certificate pin mismatch"
        case .turnedAway: return "disconnected by the phone"
        }
    }
}

/// Client for one phone endpoint (host:port) with certificate pinning (001: no CA, pin SHA-256 of leaf).
public final class AndMacClient: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    public let host: String
    public let port: Int
    /// nil only while confirming a scanned QR, where `scanned(clientName:)` checks the certificate afterwards.
    private let pin: String?
    private var _serverFingerprint: String?
    private let identity: SecIdentity
    /// 001: one connection for control and thumbnails, separate ones for file bytes so large copies
    /// never starve browsing. Each `URLSession` keeps its own HTTP/2 connection.
    private var session: URLSession!
    private var fileSessions: [FileChannel: URLSession] = [:]
    private let lock = NSLock()
    /// Called (on any thread) when the phone refuses a file call because File sharing is off.
    public var onFileSharingOff: (@Sendable () -> Void)?
    private var streams: [TaskKey: StreamState] = [:]
    private var _protocols: [String] = []

    private struct TaskKey: Hashable {
        let session: ObjectIdentifier
        let task: Int
        init(_ session: URLSession, _ task: URLSessionTask) { self.session = ObjectIdentifier(session); self.task = task.taskIdentifier }
    }

    private final class StreamState {
        let onData: (Data) -> Void
        let onDone: (Error?) -> Void
        /// Only these statuses are a success; anything else delivers no data.
        let accepts: (Int) -> Bool
        var status = 200
        var refused = false
        var sharingOff = false
        init(accepts: @escaping (Int) -> Bool = { (200..<300).contains($0) },
             onData: @escaping (Data) -> Void, onDone: @escaping (Error?) -> Void) {
            self.accepts = accepts; self.onData = onData; self.onDone = onDone
        }
    }

    public init(host: String, port: Int, fingerprint: String, identity: SecIdentity) {
        self.host = host; self.port = port; self.pin = fingerprint.lowercased(); self.identity = identity
        super.init()
        session = makeSession()
    }

    /// A phone not yet known. Good for `scanned(clientName:)` and nothing else.
    init(unpinnedHost host: String, port: Int, identity: SecIdentity) {
        self.host = host; self.port = port; self.pin = nil; self.identity = identity
        super.init()
        session = makeSession()
    }

    private func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 30
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    /// The sessions retain this delegate; call when the client is no longer wanted.
    public func invalidate() {
        lock.lock(); let all = [session!] + fileSessions.values; fileSessions = [:]; lock.unlock()
        all.forEach { $0.invalidateAndCancel() }
    }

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
        let seen = Self.fingerprint(der: der)
        lock.lock()
        let expected = pin ?? _serverFingerprint ?? seen   // unpinned: still the same phone on every connection
        _serverFingerprint = expected
        lock.unlock()
        if seen == expected {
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

    /// 403 with `File-Sharing: off` is the owner's switch, not a disconnect; anything else is just the status.
    private func failure(_ h: HTTPURLResponse) -> ClientError {
        guard h.statusCode == 403, h.value(forHTTPHeaderField: "File-Sharing") == "off" else { return .http(h.statusCode) }
        onFileSharingOff?()
        return .fileSharingOff
    }

    private func unary(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await session.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw failure(h) }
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

    /// Ask the phone that scanned this Mac's QR to prove it. Returns what the phone says about itself, its
    /// proof, and the certificate it presented; nothing here is to be trusted until the proof has been checked.
    func scanned(clientName: String, timeout: TimeInterval = 5) async throws
        -> (device: Andmac_V1_DeviceInfo, proof: String, fingerprint: String) {
        var r = Andmac_V1_PairRequest(); r.clientName = clientName
        var req = request("/pair/scanned", method: "POST", body: try r.serializedData())
        req.timeoutInterval = timeout
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let proof = http.value(forHTTPHeaderField: "Pair-Proof") else {
            throw ClientError.http((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let seen = lock.withLock { _serverFingerprint }
        guard let seen else { throw ClientError.pinMismatch }
        return (try Andmac_V1_PairResponse(serializedBytes: data).device, proof, seen)
    }

    /// Ask the phone to forget this Mac.
    public func unpair() async throws {
        _ = try await unary(request("/unpair", method: "POST"))
    }

    public func stat(id: String) async throws -> FileEntry {
        var r = Andmac_V1_StatRequest(); r.id = id
        return try FileEntry(serializedBytes: try await unary(request("/stat", method: "POST", body: try r.serializedData())))
    }

    public func hash(id: String) async throws -> Andmac_V1_HashResponse {
        var r = Andmac_V1_HashRequest(); r.id = id
        var req = request("/hash", method: "POST", body: try r.serializedData())
        req.timeoutInterval = 600          // the phone reads the whole file before answering
        return try Andmac_V1_HashResponse(serializedBytes: try await unary(req))
    }

    // MARK: Trash (004)

    private static func target(_ e: FileEntry) -> Andmac_V1_TrashTarget {
        var t = Andmac_V1_TrashTarget(); t.id = e.id; t.size = e.size
        return t
    }

    /// Moves files and folders to the phone's recoverable trash. `size` guards against acting on a changed file.
    /// `only`, per folder id, limits that folder to these files (what a move has copied).
    public func trash(_ items: [FileEntry], only: [String: [FileEntry]] = [:]) async throws -> [Andmac_V1_ItemResult] {
        var r = Andmac_V1_TrashRequest()
        r.items = items.map { e in
            var t = Self.target(e)
            t.only = (only[e.id] ?? []).map(Self.target)
            return t
        }
        var req = request("/trash", method: "POST", body: try r.serializedData())
        req.timeoutInterval = 3600
        return try Andmac_V1_ItemResults(serializedBytes: try await unary(req)).results
    }

    public func trashList() async throws -> [Andmac_V1_TrashItem] {
        try Andmac_V1_TrashList(serializedBytes: try await unary(request("/trash/list", method: "POST", body: Data()))).items
    }

    /// What the trash holds: files, and the storage they still take.
    public func trashSummary() async throws -> Andmac_V1_TrashSummary {
        try Andmac_V1_TrashSummary(serializedBytes: try await unary(request("/trash/summary", method: "POST", body: Data())))
    }

    /// Removes items already in the trash for good. There is no way back.
    public func deleteFromTrash(_ trashIds: [String]) async throws -> [Andmac_V1_ItemResult] {
        var r = Andmac_V1_TrashDeleteRequest(); r.trashIds = trashIds
        var req = request("/trash/delete", method: "POST", body: try r.serializedData())
        req.timeoutInterval = 300
        return try Andmac_V1_ItemResults(serializedBytes: try await unary(req)).results
    }

    public func restore(_ trashIds: [String]) async throws -> [Andmac_V1_ItemResult] {
        var r = Andmac_V1_RestoreRequest(); r.trashIds = trashIds
        var req = request("/trash/restore", method: "POST", body: try r.serializedData())
        req.timeoutInterval = 300
        return try Andmac_V1_ItemResults(serializedBytes: try await unary(req)).results
    }

    // MARK: File operations on the phone

    private func send<M: SwiftProtobuf.Message>(_ path: String, _ message: M, timeout: TimeInterval = 300) async throws -> Data {
        var req = request(path, method: "POST", body: try message.serializedData())
        req.timeoutInterval = timeout
        return try await unary(req)
    }

    public func rename(id: String, to name: String) async throws -> Andmac_V1_ItemResult {
        var r = Andmac_V1_RenameRequest(); r.id = id; r.name = name
        return try Andmac_V1_ItemResult(serializedBytes: try await send("/rename", r))
    }

    public func makeFolder(in dir: String, name: String, existingOk: Bool = false,
                           modifiedMs: Int64 = 0) async throws -> Andmac_V1_ItemResult {
        var r = Andmac_V1_MakeFolderRequest()
        r.dir = dir; r.name = name; r.existingOk = existingOk; r.modifiedMs = modifiedMs
        return try Andmac_V1_ItemResult(serializedBytes: try await send("/mkdir", r))
    }

    /// `conflict` nil: a taken name comes back as `exists`, with nothing moved.
    public func move(ids: [String], to dir: String, conflict: ConflictPolicy? = nil) async throws -> [Andmac_V1_ItemResult] {
        var r = Andmac_V1_MoveRequest()
        r.ids = ids; r.dir = dir; r.conflict = conflict?.rawValue ?? ""
        return try Andmac_V1_ItemResults(serializedBytes: try await send("/move", r, timeout: 3600)).results
    }

    // MARK: Upload (001: PUT with Content-Range, HEAD to resume)

    private func uploadRequest(_ spec: UploadSpec, method: String, all: Bool) -> URLRequest {
        func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }
        var query = "dir=\(escape(spec.directory))&upload=\(spec.id)&size=\(spec.size)"
        if all {
            query += "&name=\(escape(spec.name))&modified=\(spec.modifiedMs)&sha256=\(spec.sha256)&conflict=\(spec.conflict.rawValue)"
        }
        return request("/upload?" + query, method: method)
    }

    private func upload(_ req: URLRequest, from data: Data, channel: FileChannel) async throws -> (Data, HTTPURLResponse) {
        let (body, response) = try await fileSession(channel).upload(for: req, from: data)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else { throw failure(http) }
        return (body, http)
    }

    public func uploadOffset(_ spec: UploadSpec, channel: FileChannel) async throws -> Int64 {
        let (_, response) = try await fileSession(channel).data(for: uploadRequest(spec, method: "HEAD", all: false))
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200, let offset = http.value(forHTTPHeaderField: "Upload-Offset").flatMap({ Int64($0) }) else {
            throw ClientError.http(http.statusCode)
        }
        return offset
    }

    public func uploadChunk(_ spec: UploadSpec, offset: Int64, data: Data, channel: FileChannel) async throws -> UploadStep {
        var req = uploadRequest(spec, method: "PUT", all: true)
        req.setValue("bytes \(offset)-\(offset + Int64(data.count) - 1)/\(spec.size)", forHTTPHeaderField: "Content-Range")
        req.timeoutInterval = 600          // the last one waits for the phone to verify and index the file
        let (body, http) = try await upload(req, from: data, channel: channel)
        if http.statusCode == 202 {
            guard let next = http.value(forHTTPHeaderField: "Upload-Offset").flatMap({ Int64($0) }) else { throw URLError(.badServerResponse) }
            return .more(next)
        }
        let result = try Andmac_V1_UploadResult(serializedBytes: body)
        return .done(path: result.path, skipped: result.skipped)
    }

    public func abortUpload(_ spec: UploadSpec) async throws {
        _ = try await unary(uploadRequest(spec, method: "DELETE", all: false))
    }

    /// Everything under a folder. Throws rather than return part of it.
    public func tree(id: String) async throws -> [FileEntry] {
        var r = Andmac_V1_TreeRequest(); r.id = id
        var req = request("/tree", method: "POST", body: try r.serializedData())
        req.timeoutInterval = 600
        var all: [FileEntry] = []
        var whole = false
        for try await page in frameStream(req, decode: { try ListDirPage(serializedBytes: $0) }) {
            if !page.error.isEmpty { throw ClientError.server(page.error) }
            all += page.entries
            whole = page.nextCursor.isEmpty
        }
        guard whole else { throw URLError(.networkConnectionLost) }
        return all
    }

    /// Names containing `query` under `scope` (empty: all storage), as they are found. The last page has an empty
    /// cursor and says whether there was more; a stream that ends without it was cut.
    public func search(_ query: String, scope: String = "", kinds: [Andmac_V1_FileKind] = [], limit: Int = 0,
                       narrowedBy filter: SmartCollection.Query = .init()) -> AsyncThrowingStream<ListDirPage, Error> {
        var r = Andmac_V1_SearchRequest()
        r.query = query; r.scope = scope; r.kinds = kinds.isEmpty ? filter.kinds : kinds; r.limit = UInt32(max(0, limit))
        r.minSize = UInt64(max(0, filter.minSize)); r.modifiedBeforeMs = filter.modifiedBeforeMs; r.folders = filter.folders
        var req = request("/search", method: "POST", body: try! r.serializedData())
        req.timeoutInterval = 60
        return frameStream(req) { try ListDirPage(serializedBytes: $0) }
    }

    /// What a folder's space goes on, as the phone adds it up: each report replaces the one before.
    public func storage(id: String) -> AsyncThrowingStream<Andmac_V1_StorageReport, Error> {
        var r = Andmac_V1_StorageRequest(); r.id = id
        var req = request("/storage", method: "POST", body: try! r.serializedData())
        req.timeoutInterval = 120
        return frameStream(req) { try Andmac_V1_StorageReport(serializedBytes: $0) }
    }

    /// Metadata read from the files themselves, one answer per id as the phone gets to it.
    public func info(ids: [String]) -> AsyncThrowingStream<FileInfo, Error> {
        var r = Andmac_V1_InfoRequest(); r.ids = ids
        var req = request("/info", method: "POST", body: try! r.serializedData())
        req.timeoutInterval = 300
        return frameStream(req) { try FileInfo(serializedBytes: $0) }
    }

    /// An idle stream has no silence timeout to speak of (008): the phone's heartbeat is best-effort while it
    /// sleeps, so the Mac probes with `hello` instead (`IdleLiveness`). Seven days is the session's own limit.
    public static let idleStreamTimeout: TimeInterval = 7 * 24 * 3600

    /// Changes on the phone while the stream is open; `watch` is the folder on screen. The first one says how
    /// things stand. An active stream hears something at least every ten seconds, so silence means the phone is
    /// gone; an idle one (008: no `watch`) gets a best-effort heartbeat every 90 s and is kept honest by `IdleLiveness` probes. `mode` nil is how a phone without the
    /// `background` capability is asked: it knows nothing of modes and treats every stream as active.
    public func events(watch: String, mode: PowerMode? = nil) -> AsyncThrowingStream<Andmac_V1_Event, Error> {
        var query: [String] = []
        if mode != .idle || !watch.isEmpty { query.append("watch=" + watch.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!) }
        if let mode { query.append("mode=" + mode.rawValue) }
        var req = request("/events" + (query.isEmpty ? "" : "?" + query.joined(separator: "&")))
        req.timeoutInterval = mode == .idle ? Self.idleStreamTimeout : 25
        return frameStream(req) { try Andmac_V1_Event(serializedBytes: $0) }
    }

    // MARK: Clipboard (007)

    /// Puts a clip on the phone's clipboard.
    public func clipboardSet(_ item: Andmac_V1_ClipItem) async throws -> Andmac_V1_ClipResult {
        try Andmac_V1_ClipResult(serializedBytes: try await send("/clipboard/set", item, timeout: 30))
    }

    /// The phone's own clipboard switches.
    public func clipboardState() async throws -> Andmac_V1_ClipboardState {
        try Andmac_V1_ClipboardState(serializedBytes: try await unary(request("/clipboard/state", method: "POST", body: Data())))
    }

    // MARK: Notifications mirror (006)

    /// What the phone's shade holds now and whether it may read it.
    public func notificationState() async throws -> Andmac_V1_NotificationState {
        try Andmac_V1_NotificationState(serializedBytes: try await unary(request("/notifications/list", method: "POST", body: Data())))
    }

    /// Dismisses, replies to or opens notifications on the phone; one result per key.
    @discardableResult
    public func notificationAct(_ kind: Andmac_V1_NotificationActionKind, keys: [String], text: String = "")
        async throws -> [Andmac_V1_ItemResult] {
        var r = Andmac_V1_NotificationActionRequest(); r.kind = kind; r.keys = keys; r.text = text
        return try Andmac_V1_ItemResults(serializedBytes: try await send("/notifications/action", r, timeout: 20)).results
    }

    public func notificationApps() async throws -> Andmac_V1_NotificationAppList {
        try Andmac_V1_NotificationAppList(serializedBytes: try await send("/notifications/apps", Andmac_V1_NotificationPrefsRequest(), timeout: 20))
    }

    /// Changes only what is named: mirroring on or off (`mirror`), the apps in `rules`, whether apps without a rule are
    /// mirrored (`newAppsOn`) and whether calls are shown (`callsEnabled`, 008).
    @discardableResult
    public func notificationPrefs(mirror: Bool? = nil, rules: [(package: String, enabled: Bool)] = [],
                                  newAppsOn: Bool? = nil, callsEnabled: Bool? = nil) async throws -> Andmac_V1_NotificationAppList {
        var r = Andmac_V1_NotificationPrefsRequest()
        if let mirror { r.setMirrorEnabled = true; r.mirrorEnabled = mirror }
        if let newAppsOn { r.setNewAppsOn = true; r.newAppsOn = newAppsOn }
        if let callsEnabled { r.setCallsEnabled = true; r.callsEnabled = callsEnabled }
        r.rules = rules.map { var a = Andmac_V1_NotificationApp(); a.packageName = $0.package; a.enabled = $0.enabled; return a }
        return try Andmac_V1_NotificationAppList(serializedBytes: try await send("/notifications/prefs", r, timeout: 20))
    }

    // MARK: Calls (008)

    /// Answers, declines or hangs up a call, on the phone. A non-empty `error` means nothing happened.
    public func callAction(key: String, _ action: CallAction) async throws -> Andmac_V1_ItemResult {
        var r = Andmac_V1_CallActionRequest(); r.key = key; r.action = action
        return try Andmac_V1_ItemResult(serializedBytes: try await send("/calls/action", r, timeout: 10))
    }

    /// Has the phone post a notification the owner can tap to turn Notification Access back on.
    public func notificationAccessPrompt() async throws {
        _ = try await send("/notifications/access", Andmac_V1_NotificationPrefsRequest(), timeout: 20)
    }

    // MARK: macDrop (009)

    /// Tells the phone what became of offers it made: it removes its staged copies and says so to its owner.
    public func dropAck(ids: [String], status: Andmac_V1_DropStatus, detail: String = "") async throws {
        var r = Andmac_V1_DropAck(); r.ids = ids; r.status = status; r.detail = detail
        _ = try await send("/drop/ack", r, timeout: 20)
    }

    /// A text or link for the phone's owner.
    public func dropText(_ text: String, isURL: Bool, from: String) async throws {
        var r = Andmac_V1_DropText(); r.text = text; r.isURL = isURL; r.from = from
        _ = try await send("/drop/text", r, timeout: 20)
    }

    /// Files that finished uploading into the phone's macDrop folder; the phone shows its notification.
    public func dropReceived(_ files: [(path: String, name: String, size: Int64)], from: String) async throws {
        var r = Andmac_V1_DropReceived(); r.from = from
        r.files = files.map { var f = Andmac_V1_DropFile(); f.path = $0.path; f.name = $0.name; f.size = UInt64($0.size); return f }
        _ = try await send("/drop/received", r, timeout: 20)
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

    // MARK: File bytes (plain HTTP with Range, 001)

    private func fileRequest(_ id: String, offset: Int64, length: Int64?) -> URLRequest {
        var req = request("/file?id=" + id.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)
        if offset > 0 || length != nil {
            let end = length.map { String(offset + $0 - 1) } ?? ""
            req.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
        }
        return req
    }

    private func fileSession(_ channel: FileChannel) -> URLSession {
        lock.lock(); defer { lock.unlock() }
        if let s = fileSessions[channel] { return s }
        let s = makeSession()
        fileSessions[channel] = s
        return s
    }

    /// Starts a ranged read; `onData` and `onDone` run on the session's delegate queue, in order.
    @discardableResult
    public func openFile(id: String, offset: Int64 = 0, length: Int64? = nil, channel: FileChannel,
                         onData: @escaping (Data) -> Void, onDone: @escaping (Error?) -> Void) -> URLSessionDataTask {
        let session = fileSession(channel)
        let task = session.dataTask(with: fileRequest(id, offset: offset, length: length))
        // A 200 to a ranged request would be the whole file written at the wrong offset.
        let partial = offset > 0
        let state = StreamState(accepts: { partial ? $0 == 206 : (200..<300).contains($0) }, onData: onData, onDone: onDone)
        lock.lock(); streams[TaskKey(session, task)] = state; lock.unlock()
        task.resume()
        return task
    }

    /// Ranged read of file bytes into memory. `range` nil = whole file.
    public func readFile(id: String, range: Range<Int>? = nil) async throws -> Data {
        try await unary(fileRequest(id, offset: Int64(range?.lowerBound ?? 0), length: range.map { Int64($0.count) }))
    }

    private func frameStream<T>(_ req: URLRequest, decode: @escaping (Data) throws -> T) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { cont in
            let task = session.dataTask(with: req)
            var decoder = FrameDecoder()
            let state = StreamState(
                onData: { data in
                    for frame in decoder.append(data) {
                        do { cont.yield(try decode(frame)) } catch { cont.finish(throwing: error); task.cancel() }
                    }
                },
                onDone: { err in
                    if let err = err as? URLError, err.code == .cancelled { cont.finish() }
                    else if let err { cont.finish(throwing: err) } else { cont.finish() }
                })
            lock.lock(); streams[TaskKey(session, task)] = state; lock.unlock()
            cont.onTermination = { _ in task.cancel() }
            task.resume()
        }
    }

    // MARK: URLSessionDataDelegate

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let h = response as? HTTPURLResponse {
            lock.lock()
            if let s = streams[TaskKey(session, dataTask)] {
                s.status = h.statusCode; s.refused = !s.accepts(h.statusCode)
                s.sharingOff = h.statusCode == 403 && h.value(forHTTPHeaderField: "File-Sharing") == "off"
            }
            lock.unlock()
        }
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock(); let s = streams[TaskKey(session, dataTask)]; lock.unlock()
        guard let s, !s.refused else { return }
        s.onData(data)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let s = streams.removeValue(forKey: TaskKey(session, task)); lock.unlock()
        guard let s else { return }
        if s.refused && s.sharingOff { onFileSharingOff?() }
        s.onDone(s.refused ? (s.sharingOff ? ClientError.fileSharingOff : ClientError.http(s.status)) : error)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let p = metrics.transactionMetrics.last?.networkProtocolName else { return }
        lock.lock(); if !_protocols.contains(p) { _protocols.append(p) }; lock.unlock()
    }
}

private extension Array where Element == String {
    func splitPair() -> (String, String?) { (self.first ?? "", self.count > 1 ? self[1] : nil) }
}
