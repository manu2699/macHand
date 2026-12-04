import Foundation

/// Incremental decoder for `[uint32 big-endian length][payload]` frames (proto/andmac.proto header).
public struct FrameDecoder {
    private var buffer = Data()
    public init() {}

    public mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var frames: [Data] = []
        while buffer.count >= 4 {
            let len = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard buffer.count >= 4 + len else { break }
            frames.append(buffer.subdata(in: buffer.startIndex + 4 ..< buffer.startIndex + 4 + len))
            buffer.removeSubrange(buffer.startIndex ..< buffer.startIndex + 4 + len)
        }
        return frames
    }

    public var pendingBytes: Int { buffer.count }

    public static func encode(_ payload: Data) -> Data {
        var out = Data(capacity: 4 + payload.count)
        var n = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &n) { out.append(contentsOf: $0) }
        out.append(payload)
        return out
    }
}
