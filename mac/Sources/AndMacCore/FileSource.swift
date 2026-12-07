import Foundation

/// Which connection file bytes travel on (001: a small pool beside the control connection).
public enum FileChannel: Hashable, Sendable {
    case media              // previews: playback and originals
    case bulk(Int)          // copies, one connection per concurrent transfer
}

/// File bytes from an offset; the phone client, or a fake in tests.
public protocol RangeSource: Sendable {
    func fileBytes(id: String, offset: Int64, channel: FileChannel) -> AsyncThrowingStream<Data, Error>
}

extension AndMacClient: RangeSource {
    public func fileBytes(id: String, offset: Int64, channel: FileChannel) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { cont in
            let task = openFile(id: id, offset: offset, channel: channel,
                                onData: { cont.yield($0) },
                                onDone: { if let e = $0 { cont.finish(throwing: e) } else { cont.finish() } })
            cont.onTermination = { _ in task.cancel() }
        }
    }
}

public enum DownloadError: Error, CustomStringConvertible {
    case short(got: Int64, expected: Int64)
    case long(expected: Int64)
    public var description: String {
        switch self {
        case .short(let g, let e): return "connection ended early (\(g) of \(e) bytes)"
        case .long(let e): return "the phone sent more than \(e) bytes: the file changed"
        }
    }
}

public enum Download {
    /// Completes `part` to `size` bytes, continuing from whatever it already holds. Throws if the stream
    /// ends early (the partial file stays, so a later call resumes) or if the file turns out to be longer.
    public static func fill(_ part: URL, from source: RangeSource, id: String, size: Int64, channel: FileChannel,
                            progress: (@Sendable (_ done: Int64) -> Void)? = nil) async throws {
        if !FileManager.default.fileExists(atPath: part.path) {
            guard FileManager.default.createFile(atPath: part.path, contents: nil) else {
                throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: part.path])
            }
        }
        let out = try FileHandle(forWritingTo: part)
        defer { try? out.close() }
        var done = Int64(try out.seekToEnd())
        if done > size { try out.truncate(atOffset: 0); done = 0 }
        progress?(done)
        if done == size { return }
        for try await chunk in source.fileBytes(id: id, offset: done, channel: channel) {
            try Task.checkCancellation()
            if done + Int64(chunk.count) > size { try out.truncate(atOffset: 0); throw DownloadError.long(expected: size) }
            try out.write(contentsOf: chunk)
            done += Int64(chunk.count)
            progress?(done)
        }
        try Task.checkCancellation()
        if done != size { throw DownloadError.short(got: done, expected: size) }
    }
}
