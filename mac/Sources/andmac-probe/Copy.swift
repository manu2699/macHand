import Foundation
import AndMacCore

/// Drives one phone → Mac copy through `TransferQueue`, printing progress. The queue is persisted in the
/// state directory, so killing the probe and running it again with the same arguments resumes.
enum Copy {
    static func upload(conn: Connector.Result, device: PairedDevice, file: String, directory: String,
                       conflict: ConflictPolicy, state: String) async throws {
        let queue = try TransferQueue(database: nil)
        let client = conn.client
        await queue.attach(deviceId: device.deviceId, source: client) { client }
        let start = Date()
        let key = try await queue.upload(URL(fileURLWithPath: file), to: directory, conflict: conflict)
        guard let t = await queue.wait(key) else { return }
        let seconds = Date().timeIntervalSince(start)
        print(String(format: "upload %@: %@ %.1f MB in %.2f s = %.1f MB/s %@", t.state.rawValue, t.name,
                     Double(t.size) / 1e6, seconds, Double(t.size) / 1e6 / seconds, t.error ?? ""))
    }

    static func run(conn: Connector.Result, device: PairedDevice, store: CredentialStore, transport: Transport,
                    id: String, directory: String, state: String) async throws {
        let queue = try TransferQueue(database: URL(fileURLWithPath: state + "/transfers.sqlite"))
        let entry = try await conn.client.stat(id: id)
        let client = conn.client
        await queue.attach(deviceId: device.deviceId, source: client) {
            if (try? await client.hello(timeout: 3)) != nil { return client }
            return try? await Connector.connect(device, store: store, via: transport).client
        }
        let pending = await queue.snapshot().first { $0.fileId == entry.id && !$0.state.finished }
        let key: String
        if let pending {
            key = pending.id
            print("resuming the stored transfer at \(pending.done) bytes")
        } else {
            key = await queue.download(entry, to: URL(fileURLWithPath: directory).appendingPathComponent(entry.name))
        }
        let start = Date()
        var last = "", fetched: Date?, first: Int64?
        while true {
            guard let t = await queue.snapshot().first(where: { $0.id == key }) else { break }
            if first == nil, t.done > 0 { first = t.done }
            let line = "\(t.state.rawValue) \(t.done / 1_000_000) of \(t.size / 1_000_000) MB" +
                (t.speed > 0 ? String(format: " %.1f MB/s eta %.0f s", t.speed / 1e6, t.remainingSeconds ?? 0) : "") +
                (t.error.map { " (\($0))" } ?? "")
            if line.prefix(9) != last.prefix(9) || Int(Date().timeIntervalSince(start) * 2) % 10 == 0 {
                print(String(format: "%6.1f s  ", Date().timeIntervalSince(start)) + line)
                fflush(stdout)
                last = line
            }
            if t.state == .verifying, fetched == nil { fetched = Date() }
            if t.state.finished {
                let total = Date().timeIntervalSince(start)
                let url = URL(fileURLWithPath: t.destination)
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let modified = (attrs?[.modificationDate] as? Date).map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }
                print(String(format: "%@: %@ in %.1f s = %.1f MB/s overall (bytes arrived by %.1f s)", t.state.rawValue, url.lastPathComponent,
                             total, Double(t.size) / 1e6 / total, fetched?.timeIntervalSince(start) ?? total))
                print("mac size \(attrs?[.size] as? Int64 ?? -1), mac mtime \(modified ?? -1), phone mtime \(entry.modifiedMs)")
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
