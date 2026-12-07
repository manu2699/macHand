import Foundation
import AVFoundation
import AndMacCore

/// `--play <path>`: time to first frame and seek latency of a phone video through the resource loader.
enum Playback {
    static func run(client: AndMacClient, path: String) async throws {
        let entry = try await client.stat(id: path)
        print("play \(entry.name): \(entry.size / 1_000_000) MB, \(entry.durationMs / 1000) s, \(entry.width)x\(entry.height) \(entry.mime)")
        for run in 1 ... 3 {
            let t0 = Date()
            let source = PhoneAsset(client: client, entry: entry)
            let item = AVPlayerItem(asset: source.asset)
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
            item.add(output)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.play()
            let first = try await wait(item, since: t0) { output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) != nil }
            print(String(format: "  run %d: first frame %.0f ms (%.1f MB, %d requests)", run, first * 1000,
                         Double(source.traffic.bytes) / 1e6, source.traffic.requests))
            let duration = try await source.asset.load(.duration).seconds
            for fraction in [0.5, 0.9, 0.1, 0.7] {
                let target = CMTime(seconds: duration * fraction, preferredTimescale: 600)
                let before = source.traffic.bytes
                let start = Date()
                await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                let shown = try await wait(item, since: start) { output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) != nil }
                let moving = try await wait(item, since: start) { item.currentTime().seconds > target.seconds + 0.2 }
                print(String(format: "    exact seek to %2.0f%%: frame %.0f ms, playing again %.0f ms (%.1f MB)",
                             fraction * 100, shown * 1000, moving * 1000 - 200, Double(source.traffic.bytes - before) / 1e6))
            }
            player.pause()
            source.cancel()
            player.replaceCurrentItem(with: nil)
        }
    }

    /// `--ranges <path>`: latency of small ranged reads and throughput of one large one.
    static func ranges(client: AndMacClient, path: String) async throws {
        let size = Int64(try await client.stat(id: path).size)
        for (o, n) in [(Int(size) - 6452, 6452), (Int(size) - 137524, 137524), (Int(size) - 6452, 6452)] {
            let t = Date()
            let data = try await client.readFile(id: path, range: o ..< o + n)
            print(String(format: "tail range %d+%d: %d bytes in %.0f ms", o, n, data.count, Date().timeIntervalSince(t) * 1000))
        }
        for (i, offset) in [0, size / 2, size - 70_000, size / 4].enumerated() {
            let t = Date()
            let data = try await client.readFile(id: path, range: Int(offset) ..< Int(offset) + 65_536)
            print(String(format: "range %d: 64 KB at %lld in %.0f ms (%d bytes)", i, offset, Date().timeIntervalSince(t) * 1000, data.count))
        }
        let t = Date()
        var got = 0, first = 0.0
        for try await chunk in client.fileBytes(id: path, offset: 0, channel: .media) {
            if got == 0 { first = Date().timeIntervalSince(t) }
            got += chunk.count
            if got >= 100_000_000 { break }
        }
        print(String(format: "stream: %d MB, first byte %.0f ms, %.1f MB/s", got / 1_000_000, first * 1000,
                     Double(got) / 1e6 / Date().timeIntervalSince(t)))
        let t2 = Date()
        let after = try await client.readFile(id: path, range: 0 ..< 65_536)
        print(String(format: "64 KB after a cancelled stream: %.0f ms (%d)", Date().timeIntervalSince(t2) * 1000, after.count))
    }

    private static func wait(_ item: AVPlayerItem, since: Date, until: () -> Bool) async throws -> TimeInterval {
        while !until() {
            if item.status == .failed { throw item.error ?? ClientError.server("player failed") }
            if Date().timeIntervalSince(since) > 30 { throw ClientError.server("timed out waiting for the player") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        return Date().timeIntervalSince(since)
    }
}
