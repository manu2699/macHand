import Foundation
import AndMacCore

// andmac-probe: headless P0 smoke test + measurements.
//   andmac-probe --payload 'andmac://pair?...' [--adb] [--path <dir id>] [--limit N] [--cache-dir D] [--download <file id>]
func arg(_ name: String) -> String? {
    guard let i = CommandLine.arguments.firstIndex(of: name), i + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[i + 1]
}
func flag(_ name: String) -> Bool { CommandLine.arguments.contains(name) }
func ms(_ s: Double) -> String { String(format: "%.0f ms", s * 1000) }

@main struct Probe {
    static func main() async {
        do { try await run() } catch { print("FAILED: \(error)"); exit(1) }
    }

    static func run() async throws {
        guard let payloadText = arg("--payload") else {
            print("usage: andmac-probe --payload <andmac://pair?...> [--adb] [--path P] [--limit N] [--cache-dir D] [--download ID]")
            exit(2)
        }
        let payload = try PairingPayload.parse(payloadText)
        let transport: Transport = flag("--adb") ? .adb : .wifi
        let conn = try await Connector.connect(payload, via: transport)
        print("connected via \(transport.rawValue) to \(conn.endpoint) in \(ms(conn.connectSeconds))")
        print("device: \(conn.hello.device.name) android \(conn.hello.device.androidRelease) (sdk \(conn.hello.device.sdkInt)), protocol v\(conn.hello.protocolVersion)")
        print("protocol negotiated: \(conn.client.negotiatedProtocols)")
        for v in conn.hello.volumes { print("volume \(v.id): \(v.rootPath) free \(v.freeBytes / 1_000_000) MB of \(v.totalBytes / 1_000_000) MB") }

        let path = arg("--path") ?? conn.hello.volumes.first?.rootPath ?? "/"
        let t0 = Date()
        var entries: [FileEntry] = []
        var firstPage: Double?
        for try await page in conn.client.list(id: path) {
            if !page.error.isEmpty { throw ClientError.server(page.error) }
            if firstPage == nil { firstPage = Date().timeIntervalSince(t0) }
            entries += page.entries
        }
        print("list \(path): \(entries.count) entries, first page \(ms(firstPage ?? 0)), all \(ms(Date().timeIntervalSince(t0)))")

        let cacheDir = URL(fileURLWithPath: arg("--cache-dir") ?? NSTemporaryDirectory() + "andmac-probe-cache")
        let cache = try ThumbCache(directory: cacheDir)
        let limit = Int(arg("--limit") ?? "") ?? Int.max
        let skip = Int(arg("--skip") ?? "") ?? 0
        let thumbable = Array(entries.filter { !$0.thumbVersion.isEmpty }.dropFirst(skip).prefix(limit))
        for pass in 1...2 {
            let loader = ThumbLoader(client: conn.client, cache: cache, deviceId: payload.deviceId)
            await loader.reset()
            let start = Date()
            await loader.request(thumbable, priority: 0)
            await loader.waitUntilIdle()
            let s = await loader.stats
            if !s.errors.isEmpty { print("  failure reasons: \(s.errors)") }
            print("thumbs pass \(pass): \(thumbable.count) requested, fetched \(s.fetched) (\(s.bytesFetched / 1024) KB), cache hits \(s.cacheHits), failed \(s.failed), " +
                  "first \(ms(s.firstThumbSeconds ?? 0)), total \(ms(Date().timeIntervalSince(start))), phone-cached \(s.phoneFromCache), avg phone gen \(s.fetched > 0 ? s.phoneGenMsTotal / max(1, s.fetched - s.phoneFromCache) : 0) ms")
        }
        print("cache: \(cache.count) thumbs, \(cache.totalBytes / 1024) KB")

        if let dl = arg("--download") {
            let t = Date()
            let data = try await conn.client.readFile(id: dl)
            let sec = Date().timeIntervalSince(t)
            print("download \(dl): \(data.count / 1_000_000) MB in \(ms(sec)) = \(String(format: "%.1f", Double(data.count) / 1_000_000 / sec)) MB/s")
            let part = try await conn.client.readFile(id: dl, range: 100..<200)
            print("range 100..<200 -> \(part.count) bytes")
        }
        print("protocol negotiated (end): \(conn.client.negotiatedProtocols)")
    }
}
