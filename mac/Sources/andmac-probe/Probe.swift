import Foundation
import AndMacCore

// andmac-probe: headless P0 smoke test + measurements.
//   andmac-probe --offer [--adb]      (show a code for the phone to scan)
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
        // Pairing state lives in --state-dir (never the Keychain): --payload pairs once, later runs reuse it.
        let stateDir = arg("--state-dir") ?? NSHomeDirectory() + "/.andmac-probe"
        let store = try FileCredentialStore(directory: URL(fileURLWithPath: stateDir))
        let transport: Transport = flag("--adb") ? .adb : .wifi
        if flag("--offer") {      // print the Mac's code and wait for a phone to scan it
            let offer = try PairingOffer(store: store, name: "andmac-probe")
            print(offer.url); fflush(stdout)
            let d = try await Connector.awaitScan(offer, store: store, via: [transport], clientName: "andmac-probe")
            print("paired with \(d.name) at \(d.addresses.first.map { "\($0.host):\($0.port)" } ?? "USB")")
        }
        if let text = arg("--payload") {
            let d = try await Connector.pair(try PairingPayload.parse(text), store: store, via: transport, clientName: "andmac-probe")
            print("paired with \(d.name)")
        }
        guard let device = try store.devices().first else {
            print("usage: andmac-probe [--offer | --payload <andmac://pair?...>] [--state-dir D] [--adb] [--unpair] [--path P] [--limit N] [--cache-dir D] [--download ID]")
            exit(2)
        }
        if flag("--unpair") {
            print("unpaired; phone informed: \(try await Connector.unpair(device, store: store, via: transport))")
            return
        }
        let conn = try await Connector.connect(device, store: store, via: transport)
        print("connected via \(transport.rawValue) to \(conn.endpoint)\(conn.discovered ? " (Bonjour)" : "") in \(ms(conn.connectSeconds))")
        print("device: \(conn.hello.device.name) android \(conn.hello.device.androidRelease) (sdk \(conn.hello.device.sdkInt)), protocol v\(conn.hello.protocolVersion)")
        print("protocol negotiated: \(conn.client.negotiatedProtocols)")
        for v in conn.hello.volumes { print("volume \(v.id): \(v.rootPath) free \(v.freeBytes / 1_000_000) MB of \(v.totalBytes / 1_000_000) MB") }

        // --upload <file> --to <phone dir> [--conflict rename|replace|skip]
        if let file = arg("--upload") {
            return try await Copy.upload(conn: conn, device: device, file: file, directory: arg("--to") ?? "",
                                         conflict: ConflictPolicy(rawValue: arg("--conflict") ?? "") ?? .rename, state: stateDir)
        }
        // --mkdir <name> --to <phone dir>
        if let name = arg("--mkdir") {
            let r = try await conn.client.makeFolder(in: arg("--to") ?? "", name: name, existingOk: true)
            print("mkdir \(r.path): error=\(r.error)")
            return
        }
        // --trash <id> | --trash-list | --restore <trash id> | --trash-delete <trash id>
        if let id = arg("--trash") {
            let t = Date()
            let r = try await conn.client.trash([try await conn.client.stat(id: id)])
            print("trash \(id): id=\(r[0].trashID) error=\(r[0].error) (\(ms(Date().timeIntervalSince(t))))")
            return
        }
        if flag("--trash-list") {
            for i in try await conn.client.trashList() {
                print("\(i.trashID) \(i.originalPath) \(i.size) B, \((i.expiresMs / 1000 - Int64(Date().timeIntervalSince1970)) / 86400) days left")
            }
            return
        }
        if let id = arg("--trash-delete") {
            let r = try await conn.client.deleteFromTrash([id])
            print("delete \(id): error=\(r[0].error)")
            return
        }
        if let id = arg("--restore") {
            let r = try await conn.client.restore([id])
            print("restore \(id): path=\(r[0].path) error=\(r[0].error)")
            return
        }

        // --copy <id> --to <dir> [--wait-only] runs one copy through the app's transfer queue.
        if let id = arg("--copy") {
            return try await Copy.run(conn: conn, device: device, store: store, transport: transport, id: id,
                                      directory: arg("--to") ?? NSTemporaryDirectory(), state: stateDir)
        }

        if let video = arg("--play") { return try await Playback.run(client: conn.client, path: video) }

        if let big = arg("--ranges") { return try await Playback.ranges(client: conn.client, path: big) }

        // Read-only timings. --storage <folder id>; --collection <name>|all (counts by folder, no file names).
        if let folder = arg("--storage") {
            let t = Date(); var first: Double?; var last = Andmac_V1_StorageReport()
            for try await report in conn.client.storage(id: folder) {
                if first == nil { first = Date().timeIntervalSince(t) }
                last = report
            }
            print("storage \(folder): \(last.fileCount) files, \(last.totalBytes / 1_000_000) MB, done \(last.done) \(last.error), first \(ms(first ?? 0)), all \(ms(Date().timeIntervalSince(t)))")
            for k in last.kinds { print("  \(k.kind): \(k.fileCount) files, \(k.bytes / 1_000_000) MB") }
            for i in last.items.prefix(12) where i.folder { print("  folder \(i.name): \(i.fileCount) files, \(i.bytes / 1_000_000) MB") }
            return
        }
        if let name = arg("--collection") {
            for c in SmartCollection.allCases where name == "all" || name == c.rawValue {
                let t = Date(); var first: Double?; var found: [FileEntry] = []; var whole = false; var error = ""
                for try await page in conn.client.search("", limit: 100_000, narrowedBy: c.query()) {
                    if first == nil, !page.entries.isEmpty { first = Date().timeIntervalSince(t) }
                    found += page.entries; whole = page.nextCursor.isEmpty; error += page.error
                }
                print("collection \(c.rawValue): \(found.count) files (\(Set(found.map(\.id)).count) ids), \(found.reduce(0) { $0 + $1.size } / 1_000_000) MB, whole \(whole) \(error), first \(ms(first ?? 0)), all \(ms(Date().timeIntervalSince(t)))")
                let folders = Dictionary(grouping: found, by: \.parent).mapValues(\.count).sorted { $0.value > $1.value }
                for (folder, n) in folders.prefix(8) { print("  \(n) in \(folder)") }
                if folders.count > 8 { print("  and \(folders.count - 8) more folders") }
            }
            return
        }

        let path = arg("--path") ?? conn.hello.volumes.first?.rootPath ?? "/"
        let t0 = Date()
        var entries: [FileEntry] = []
        var firstPage: Double?
        var early = "none"
        for try await page in conn.client.list(id: path) {
            if !page.error.isEmpty { throw ClientError.server(page.error) }
            if page.provisional {
                early = "\(page.entries.count) of \(page.totalCount) at \(ms(Date().timeIntervalSince(t0)))"
                continue
            }
            if firstPage == nil { firstPage = Date().timeIntervalSince(t0) }
            entries += page.entries
        }
        print("list \(path): \(entries.count) entries, early page \(early), first full page \(ms(firstPage ?? 0)), all \(ms(Date().timeIntervalSince(t0)))")

        if flag("--ids") { for e in entries { print("id \(e.id) name=\(e.name) v=\(e.thumbVersion)") } }

        let cacheDir = URL(fileURLWithPath: arg("--cache-dir") ?? NSTemporaryDirectory() + "andmac-probe-cache")
        let cache = try ThumbCache(directory: cacheDir)
        let limit = Int(arg("--limit") ?? "") ?? Int.max
        let skip = Int(arg("--skip") ?? "") ?? 0
        let thumbable = Array(entries.filter { !$0.thumbVersion.isEmpty }.dropFirst(skip).prefix(limit))
        if flag("--t1") {
            // Experiment: raw embedded thumbnails (T1) for the same set, 2 concurrent batches of 48.
            let start = Date(); var got = 0, bytes = 0, missing = 0; var first: Double?
            var reasons: [String: Int] = [:]
            let batches = stride(from: 0, to: thumbable.count, by: 48).map { Array(thumbable[$0 ..< min($0 + 48, thumbable.count)]) }
            await withTaskGroup(of: (Int, Int, Int, Double?, [String: Int]).self) { group in
                var next = 0
                func add() { guard next < batches.count else { return }; let b = batches[next]; next += 1
                    group.addTask {
                        var g = 0, by = 0, m = 0; var f: Double?; var r: [String: Int] = [:]
                        do { for try await fr in conn.client.thumbs(items: b.map { ($0.id, 0) }, tier: .t1Micro) {
                            if fr.format == .jpeg { g += 1; by += fr.payload.count; if f == nil { f = Date().timeIntervalSince(start) } } else { m += 1; r[fr.error, default: 0] += 1 } } } catch {}
                        return (g, by, m, f, r) } }
                add(); add()
                for await (g, by, m, f, r) in group { got += g; bytes += by; missing += m; if first == nil { first = f }; for (k, v) in r { reasons[k, default: 0] += v }; add() }
            }
            print("T1 embedded: \(thumbable.count) requested, got \(got) (\(bytes / 1024) KB, avg \(got > 0 ? bytes / got : 0) B), none \(missing) \(reasons), first \(ms(first ?? 0)), total \(ms(Date().timeIntervalSince(start)))")
            return
        }
        for pass in 1...2 {
            let loader = ThumbLoader(client: conn.client, cache: cache, deviceId: device.deviceId)
            await loader.reset()
            let start = Date()
            await loader.setViewport(visible: thumbable, ahead: [])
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
