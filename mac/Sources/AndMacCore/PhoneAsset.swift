import AVFoundation
import UniformTypeIdentifiers

/// Plays a file straight off the phone (001/002): AVFoundation asks for byte ranges through a resource
/// loader, which serves them over the pinned mutual-TLS client. Nothing is copied to disk and no local
/// port is opened. Keep this object alive as long as the player.
public final class PhoneAsset: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    public let asset: AVURLAsset
    private let client: AndMacClient
    private let id: String
    private let size: Int64
    private let contentType: String
    private let queue = DispatchQueue(label: "app.andmac.media-loader")
    private var feeds: [ObjectIdentifier: Feed] = [:]   // queue-confined
    private var cancelled = false
    private var _bytes: Int64 = 0
    private var _requests = 0

    /// A request is served in slices, two in flight. One long response would leave megabytes queued on the
    /// shared connection when the player seeks and cancels it (about a second of Wi-Fi), ahead of the new one.
    private static let slice: Int64 = 384 * 1024
    private static let depth = 2

    private final class Slice {
        var task: URLSessionDataTask?
        var waiting: [Data] = []      // arrived before the slices ahead of it finished
        var done = false
        let length: Int64
        var received: Int64 = 0
        init(length: Int64) { self.length = length }
    }

    private final class Feed {
        let request: AVAssetResourceLoadingRequest
        var next: Int64
        let end: Int64
        var slices: [Slice] = []
        init(_ request: AVAssetResourceLoadingRequest, next: Int64, end: Int64) {
            self.request = request; self.next = next; self.end = end
        }
    }
    /// Bytes fetched and range requests made so far (measurements).
    public var traffic: (bytes: Int64, requests: Int) { queue.sync { (_bytes, _requests) } }

    public init(client: AndMacClient, entry: FileEntry) {
        self.client = client
        id = entry.id
        size = Int64(entry.size)
        let ext = (entry.name as NSString).pathExtension
        contentType = (UTType(mimeType: entry.mime) ?? UTType(filenameExtension: ext) ?? .data).identifier
        var url = URLComponents()
        url.scheme = "andmac-media"
        url.host = "phone"
        // Unique per instance: AVFoundation may reuse what it knows about a URL it has seen.
        url.path = "/\(UUID().uuidString)" + (ext.isEmpty ? "" : ".\(ext)")
        asset = AVURLAsset(url: url.url!)
        super.init()
        asset.resourceLoader.setDelegate(self, queue: queue)
    }

    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                               shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if cancelled { return false }
        if let info = request.contentInformationRequest {
            info.contentType = contentType
            info.contentLength = size
            info.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else { request.finishLoading(); return true }
        let offset = data.currentOffset
        let end = data.requestsAllDataToEndOfResource ? size : min(size, data.requestedOffset + Int64(data.requestedLength))
        guard end > offset else { request.finishLoading(); return true }
        let key = ObjectIdentifier(request)
        _requests += 1
        let feed = Feed(request, next: offset, end: end)
        feeds[key] = feed
        fill(feed, key)
        return true
    }

    private func fill(_ feed: Feed, _ key: ObjectIdentifier) {
        while feed.slices.count < Self.depth, feed.next < feed.end {
            let slice = Slice(length: min(Self.slice, feed.end - feed.next))
            feed.slices.append(slice)
            slice.task = client.openFile(id: id, offset: feed.next, length: slice.length, channel: .media, onData: { [weak self] chunk in
                self?.queue.async {
                    guard let self, self.feeds[key] === feed else { return }
                    self._bytes += Int64(chunk.count)
                    slice.received += Int64(chunk.count)
                    if feed.slices.first === slice { feed.request.dataRequest?.respond(with: chunk) } else { slice.waiting.append(chunk) }
                }
            }, onDone: { [weak self] error in
                self?.queue.async {
                    guard let self, self.feeds[key] === feed else { return }   // cancelled
                    if let error = error ?? (slice.received == slice.length ? nil : URLError(.networkConnectionLost)) {
                        self.stop(key)
                        feed.request.finishLoading(with: error)
                        return
                    }
                    slice.done = true
                    self.advance(feed, key)
                }
            })
            feed.next += slice.length
        }
    }

    private func advance(_ feed: Feed, _ key: ObjectIdentifier) {
        while let head = feed.slices.first, head.done {
            feed.slices.removeFirst()
            if let now = feed.slices.first {
                now.waiting.forEach { feed.request.dataRequest?.respond(with: $0) }
                now.waiting = []
            }
        }
        fill(feed, key)
        if feed.slices.isEmpty {
            feeds[key] = nil
            feed.request.finishLoading()
        }
    }

    private func stop(_ key: ObjectIdentifier) {
        feeds.removeValue(forKey: key)?.slices.forEach { $0.task?.cancel() }
    }

    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        stop(ObjectIdentifier(request))
    }

    /// Stops all transfers for good (the preview moved on). Requests the player makes afterwards, from
    /// buffering that is still winding down, are refused.
    public func cancel() {
        asset.cancelLoading()
        queue.async {
            self.cancelled = true
            Array(self.feeds.keys).forEach(self.stop)   // `cancelLoading` has already ended the requests
        }
    }
}
