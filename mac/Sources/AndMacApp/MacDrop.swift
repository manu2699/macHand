import SwiftUI
import AppKit
import AndMacCore
import MacDropShared

/// macDrop on the Mac (009). Receiving: offers from the phone arrive on the event stream; files are pulled with the
/// normal verified copy into the Received folder, text goes to the clipboard, links wait behind a banner.
/// Sending: the Share menu's extension hands a `DropBatch` over `machand://drop`; files go to the phone's
/// `Download/MacHand` with the normal upload, text and links as one small request.
@MainActor
final class MacDrop: ObservableObject {
    private weak var model: AppModel?
    private var client: AndMacClient?
    @Published private(set) var capable = false

    /// One thing that moved, names and times only (never contents). The last 50 are kept.
    struct Entry: Codable, Identifiable, Equatable {
        enum State: String, Codable { case waiting, sent, received, failed }
        var id: String
        var name: String
        var fromPhone: Bool
        var kind: String
        var at: Date
        var state: State
        var path: String?
    }
    @Published private(set) var history: [Entry] = MacDrop.loadHistory()
    private static let historyKey = "macDropHistory"
    private static func loadHistory() -> [Entry] {
        (UserDefaults.standard.data(forKey: historyKey).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) }) ?? []
    }
    private func change(_ edit: (inout [Entry]) -> Void) {
        var h = history
        edit(&h)
        h = Array(h.sorted { $0.at > $1.at }.prefix(50))
        history = h
        if let d = try? JSONEncoder().encode(h) { UserDefaults.standard.set(d, forKey: Self.historyKey) }
    }
    func record(_ e: Entry) { change { h in h.removeAll { $0.id == e.id }; h.append(e) } }
    func clearHistory() { change { $0 = [] } }
    private var seen = Set<String>()
    /// Offers of one share that have been dealt with, so one banner can speak for all of them.
    private struct Arrival { var expected: Int; var paths: [String] = []; var failed = 0 }
    private var arrivals: [String: Arrival] = [:]
    /// Sends that wait for a phone, for this long.
    private var waiting: [(batch: DropBatch, since: Date)] = []
    static let waitSeconds: TimeInterval = 15 * 60
    /// An offer is refused unless the volume keeps this much free after it.
    static let spare: Int64 = 1 << 30

    private var notes: PhoneNotifications? { model?.notifications }

    // MARK: Connection

    func attach(_ model: AppModel, client: AndMacClient, capabilities: Set<String>) {
        self.model = model
        self.client = client
        capable = capabilities.contains("macdrop")
        let due = waiting.filter { Date().timeIntervalSince($0.since) < Self.waitSeconds }
        waiting = []
        for w in due { send(w.batch) }
    }

    func detach() {
        client = nil
        capable = false
    }

    // MARK: Phone → Mac

    func apply(_ event: Andmac_V1_Event) {
        for offer in event.dropsOffered where seen.insert(offer.id).inserted {
            if offer.batchCount > 0, arrivals[offer.batch] == nil { arrivals[offer.batch] = Arrival(expected: Int(offer.batchCount)) }
            Task { await receive(offer) }
        }
    }

    private var phoneName: String { model?.deviceName.isEmpty == false ? model!.deviceName : "your phone" }

    private func receive(_ offer: Andmac_V1_DropOffer) async {
        guard let client else { return }
        switch offer.kind {
        case .text:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(offer.text, forType: .string)
            try? await client.dropAck(ids: [offer.id], status: .received)
            record(Entry(id: offer.id, name: "Text", fromPhone: true, kind: "text", at: Date(), state: .received, path: nil))
            notes?.postDrop(title: "Text from \(phoneName)", body: "Copied to the clipboard", category: nil, info: [:])
        case .url:
            try? await client.dropAck(ids: [offer.id], status: .received)
            record(Entry(id: offer.id, name: offer.text, fromPhone: true, kind: "link", at: Date(), state: .received, path: nil))
            notes?.postDrop(title: "Link from \(phoneName)", body: offer.text, category: "drop.link", info: ["url": offer.text])
        case .file:
            await receiveFile(offer, client: client)
        default:
            try? await client.dropAck(ids: [offer.id], status: .declined, detail: "this Mac does not know that kind of item")
        }
    }

    private func receiveFile(_ offer: Andmac_V1_DropOffer, client: AndMacClient) async {
        guard let queue = model?.queue else { return }
        let folder = Prefs.dropDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? Int64.max
        guard free >= Int64(offer.size) + Self.spare else {
            try? await client.dropAck(ids: [offer.id], status: .failed, detail: "your Mac has not got room for it")
            return finish(offer, path: nil, error: "Not enough free space for “\(offer.name)”.")
        }
        var entry = Andmac_V1_FileEntry()
        entry.id = offer.id; entry.name = offer.name; entry.size = offer.size; entry.modifiedMs = offer.modifiedMs; entry.mime = offer.mime
        let id = await queue.download(entry, to: folder.appendingPathComponent(offer.name), conflict: .rename)
        model?.showingTransfers = true
        let t = await queue.wait(id)
        if let t, t.state == .done {
            try? await client.dropAck(ids: [offer.id], status: .received)
            // The name it was saved under: a clash gets " 2" and so on.
            let saved = t.destination.isEmpty ? offer.name : (t.destination as NSString).lastPathComponent
            record(Entry(id: offer.id, name: saved, fromPhone: true, kind: "file", at: Date(), state: .received, path: t.destination))
            finish(offer, path: t.destination, error: nil)
        } else {
            let why = t?.error ?? "the copy did not finish"
            try? await client.dropAck(ids: [offer.id], status: .failed, detail: why)
            record(Entry(id: offer.id, name: offer.name, fromPhone: true, kind: "file", at: Date(), state: .failed, path: nil))
            finish(offer, path: nil, error: "“\(offer.name)”: \(why)")
        }
    }

    /// One banner per share, once every item of it has been dealt with.
    private func finish(_ offer: Andmac_V1_DropOffer, path: String?, error: String?) {
        var a = arrivals[offer.batch] ?? Arrival(expected: 1)
        if let path { a.paths.append(path) } else { a.failed += 1 }
        let done = a.paths.count + a.failed
        guard done >= a.expected else { arrivals[offer.batch] = a; return }
        arrivals[offer.batch] = nil
        if a.paths.isEmpty {
            notes?.postDrop(title: "Could not receive from \(phoneName)", body: error ?? "Nothing arrived.", category: nil, info: [:])
            return
        }
        let name = a.paths.count == 1 ? (a.paths[0] as NSString).lastPathComponent : "\(a.paths.count) files"
        let tail = a.failed > 0 ? " (\(a.failed) failed)" : ""
        notes?.postDrop(title: "From \(phoneName)", body: name + tail, category: "drop.file", info: ["path": a.paths[0]])
    }

    /// A banner was clicked or one of its buttons pressed.
    static func respond(to info: [AnyHashable: Any], action: String) {
        if action == "drop.reveal", let path = info["path"] as? String {
            return NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        if let url = (info["url"] as? String).flatMap(URL.init(string:)), url.scheme == "http" || url.scheme == "https" {
            return void(NSWorkspace.shared.open(url))
        }
        if let path = info["path"] as? String { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
    }

    private static func void(_: Bool) {}

    // MARK: Mac → phone

    /// `machand://drop?b=…` from the Share menu's extension.
    func handle(url: URL) {
        guard let batch = DropBatch(url: url) else { return }
        send(batch)
    }

    func send(_ batch: DropBatch) {
        guard let client, capable, let model, model.state == .connected else {
            if client != nil, !capable {
                notes?.postDrop(title: "Cannot send", body: "Update the MacHands app on your phone to use macDrop.", category: nil, info: [:])
            } else {
                waiting.append((batch, Date()))
                record(batch: batch, .waiting)
                notes?.postDrop(title: "Waiting for your phone", body: "MacHands will send it when your phone is connected.",
                                category: nil, info: [:])
            }
            return
        }
        Task { await run(batch, client: client, model: model) }
    }

    private func run(_ batch: DropBatch, client: AndMacClient, model: AppModel) async {
        let from = Host.current().localizedName ?? "your Mac"
        record(batch: batch, .waiting)
        do {
            let staged = try stage(batch)
            // Text and links first: one small request each.
            for item in batch.items where item.kind == .link { try await client.dropText(item.value, isURL: true, from: from) }
            for item in staged.texts { try await client.dropText(item, isURL: false, from: from) }
            guard !staged.files.isEmpty, let queue = model.queue else {
                if !staged.skipped.isEmpty { notes?.postDrop(title: "Folders are not sent", body: staged.skipped.joined(separator: ", "), category: nil, info: [:]) }
                return
            }
            let root = model.volumes.first?.rootPath ?? "/storage/emulated/0"
            let parent = try await client.makeFolder(in: root, name: "Download", existingOk: true)
            let made = try await client.makeFolder(in: parent.path.isEmpty ? root + "/Download" : parent.path,
                                                   name: "MacHand", existingOk: true)
            guard made.error.isEmpty else { throw ClientError.server(made.error) }
            let ids = try await queue.upload(staged.files.map { (url: $0, directory: made.path, conflict: ConflictPolicy.rename) })
            model.showingTransfers = true
            var landed: [(path: String, name: String, size: Int64)] = []
            var failure: String?
            for id in ids {
                guard let t = await queue.wait(id) else { continue }
                if t.state == .done, let path = t.landed { landed.append((path, (path as NSString).lastPathComponent, t.size)) }
                else { failure = t.error ?? "the copy did not finish" }
            }
            for url in staged.temporary { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            if !landed.isEmpty { try await client.dropReceived(landed, from: from) }
            record(batch: batch, failure == nil ? .sent : .failed)
            if let failure { notes?.postDrop(title: "Not everything was sent", body: failure, category: nil, info: [:]) }
            else if !staged.skipped.isEmpty {
                notes?.postDrop(title: "Folders are not sent", body: staged.skipped.joined(separator: ", "), category: nil, info: [:])
            }
        } catch {
            record(batch: batch, .failed)
            notes?.postDrop(title: "Could not send to \(phoneName)", body: Plain.message(error), category: nil, info: [:])
        }
    }

    /// Notes (or updates) the batch's items in the history; one row per item, keyed by batch and position.
    private func record(batch: DropBatch, _ state: Entry.State) {
        for (i, item) in batch.items.enumerated() {
            let name = item.kind == .link ? item.value : item.kind == .text ? "Text" : (item.name ?? (item.value as NSString).lastPathComponent)
            let id = "\(batch.id)-\(i)"
            let at = history.first { $0.id == id }?.at ?? Date()
            record(Entry(id: id, name: name, fromPhone: false, kind: item.kind == .file ? "file" : item.kind == .link ? "link" : "text",
                         at: at, state: state, path: nil))
        }
    }

    private struct Staged { var files: [URL] = []; var texts: [String] = []; var temporary: [URL] = []; var skipped: [String] = [] }

    /// Files the extension made for this batch are moved out of its temp folder (the system may clear that), and
    /// text files are read.
    private func stage(_ batch: DropBatch) throws -> Staged {
        var s = Staged()
        let outbox = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("macHand/Outbox/\(batch.id)")
        for item in batch.items {
            switch item.kind {
            case .link: continue
            case .text:
                let url = URL(fileURLWithPath: item.value)
                if let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty { s.texts.append(text) }
                // Only the extension's own temp folder is cleared: a path from anywhere else is left alone.
                if item.temporary { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            case .file:
                var url = URL(fileURLWithPath: item.value)
                var isFolder: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
                if isFolder.boolValue { s.skipped.append(url.lastPathComponent); continue }
                if item.temporary {
                    try FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
                    let kept = outbox.appendingPathComponent(item.name ?? url.lastPathComponent)
                    try FileManager.default.moveItem(at: url, to: kept)
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                    url = kept
                    s.temporary.append(kept)
                }
                s.files.append(url)
            }
        }
        if s.files.isEmpty, s.texts.isEmpty, s.skipped.isEmpty, !batch.items.contains(where: { $0.kind == .link }) {
            throw DropBatch.Failure.nothing
        }
        return s
    }
}
