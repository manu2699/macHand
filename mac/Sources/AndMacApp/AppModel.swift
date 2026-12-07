import SwiftUI
import AppKit
import IOSurface
import AndMacCore

@MainActor
final class AppModel: ObservableObject {
    enum State { case disconnected, connecting, connected }

    @Published var payloadText: String = ""
    @Published var pairedDevices: [PairedDevice] = []
    @Published var transport: Transport = ProcessInfo.processInfo.environment["ANDMAC_TRANSPORT"] == "adb" ? .adb : .wifi
    @Published var state: State = .disconnected
    @Published var error: String?
    @Published var deviceName = ""
    @Published var endpoint = ""
    @Published var protocolName = ""

    @Published var path = ""
    @Published var entries: [FileEntry] = []
    @Published var loading = false
    /// Bumped on every folder open so the grid knows to start over.
    private(set) var listingRevision = 0
    /// Bumped whenever `entries` is replaced, even with as many items.
    private(set) var entriesRevision = 0
    @Published var statsLine = ""

    @Published var transfers: [Transfer] = []
    /// "Moved 3 files to the phone's trash", with the ids Undo restores.
    @Published var notice = ""
    @Published var undoable: [String] = []
    @Published var showingTrash = false
    @Published var trashed: [Andmac_V1_TrashItem] = []
    private var seenUploads = Set<String>()
    private var queue: TransferQueue?
    private var transferTimer: Task<Void, Never>?
    let promiser = DragPromiser()
    /// Grid hook: what is selected right now.
    var selection: () -> [FileEntry] = { [] }

    private var store: CredentialStore?
    private var conn: Connector.Result?
    private var loader: ThumbLoader?
    private var cache: ThumbCache?
    private var rootPath = ""
    /// Decoded thumbnails (003: memory cache bounded by cost).
    private var images = CostLRU<String, IOSurface>(limit: 256 * 1024 * 1024)
    private(set) var peakImageBytes = 0
    private(set) var previewContext: PreviewContext?
    /// Grid hook: a thumbnail (or failure) arrived for this id.
    var onThumb: ((String) -> Void)?
    private var visible: [FileEntry] = []
    private var byId: [String: FileEntry] = [:]
    private let metadata = MetadataBox()
    private(set) var listSeconds: Double?
    private(set) var entriesSeconds: Double?   // first cells on screen
    private(set) var firstThumbSeconds: Double?
    private(set) var firstScreenSeconds: Double?
    private var statsScheduled = false
    private var failed = Set<String>()
    private var listStart = Date()
    private var listTask: Task<Void, Never>?

    init() {
        UserDefaults.standard.removeObject(forKey: "payload")   // P0 kept the bearer token here
        do {
            store = try Credentials.standard()
            pairedDevices = try store?.devices() ?? []
            let q = try TransferQueue(database: TransferQueue.defaultDatabase())
            queue = q
            Task {
                await q.setChangeHandler { [weak self] in Task { @MainActor in self?.watchTransfers() } }
                self.watchTransfers()
            }
        } catch { self.error = "\(error)" }
        promiser.copy = { [weak self] e, url, done in self?.fulfil(e, at: url, done: done) }
        let env = ProcessInfo.processInfo.environment   // dev aids
        DispatchQueue.main.async {
            if let p = env["ANDMAC_PAIR"] { self.payloadText = p; self.pair() }
            else if env["ANDMAC_AUTOCONNECT"] != nil, let d = self.pairedDevices.first { self.connect(d) }
        }
    }

    /// Redeem the pasted one-time pairing payload, then connect.
    func pair() {
        guard let store else { return }
        error = nil
        state = .connecting
        Task {
            do {
                let device = try await Connector.pair(try PairingPayload.parse(payloadText), store: store, via: transport)
                payloadText = ""
                pairedDevices = try store.devices()
                connect(device)
            } catch {
                self.error = "\(error)"
                state = .disconnected
            }
        }
    }

    func unpair(_ device: PairedDevice) {
        guard let store else { return }
        error = nil
        Task {
            do {
                if try await !Connector.unpair(device, store: store, via: transport) {
                    self.error = "Forgotten on this Mac. The phone was unreachable: also remove this Mac there."
                }
                pairedDevices = try store.devices()
            } catch { self.error = "\(error)" }
        }
    }

    func connect(_ device: PairedDevice) {
        guard let store else { return }
        error = nil
        state = .connecting
        Task {
            do {
                let c = try await Connector.connect(device, store: store, via: transport)
                conn = c
                cache = try ThumbCache(directory: ThumbCache.defaultDirectory())
                let l = ThumbLoader(client: c.client, cache: cache!, deviceId: device.deviceId)
                let metadata = self.metadata
                await l.setHandler { [weak self] id, data, isPreview in
                    guard let entry = metadata[id], let cg = ThumbImage.decode(data, entry: entry, isPreview: isPreview),
                          let surface = ThumbImage.surface(cg) else { return }
                    Task { @MainActor in self?.thumbArrived(id: id, image: surface) }
                }
                await l.setFailureHandler { [weak self] id in
                    Task { @MainActor in self?.failed.insert(id); self?.onThumb?(id); self?.checkFirstScreen() }
                }
                loader = l
                previewContext = PreviewContext(client: c.client, deviceId: device.deviceId,
                                                cache: try PreviewCache(directory: PreviewCache.defaultDirectory()))
                deviceName = c.hello.device.name
                endpoint = "\(c.transport.rawValue) · \(c.endpoint)\(c.discovered ? " (Bonjour)" : "")"
                pairedDevices = (try? store.devices()) ?? pairedDevices   // the saved address may have moved
                rootPath = c.hello.volumes.first?.rootPath ?? "/"
                state = .connected
                let client = c.client, transport = transport
                await queue?.attach(deviceId: device.deviceId, source: client) {
                    // Same address first; otherwise find the phone again (new IP, replugged cable).
                    if (try? await client.hello(timeout: 3)) != nil { return client }
                    return try? await Connector.connect(device, store: store, via: transport).client
                }
                open(ProcessInfo.processInfo.environment["ANDMAC_START_PATH"] ?? rootPath)   // env: dev aid
            } catch {
                self.error = "\(error)"
                state = .disconnected
            }
        }
    }

    func disconnect() {
        listTask?.cancel()
        Task { await loader?.reset() }
        let old = conn?.client
        Task { await queue?.detach(); old?.invalidate() }
        conn = nil; loader = nil; previewContext = nil; entries = []; state = .disconnected
    }

    // MARK: Phone → Mac copies

    func copyToFolder(_ chosen: [FileEntry]) {
        let files = chosen.filter { $0.kind != .directory }
        guard let queue else { return }
        error = files.count < chosen.count ? "Folders are not copied yet: open one and select its files." : nil
        guard !files.isEmpty, let folder = CopyPanel.chooseFolder() else { return }
        let plan = CopyPanel.plan(files, into: folder)
        Task { for (e, url, conflict) in plan { await queue.download(e, to: url, conflict: conflict) } }
    }

    private func fulfil(_ e: FileEntry, at url: URL, done: @escaping (Error?) -> Void) {
        guard let queue else { return done(CocoaError(.fileWriteUnknown)) }
        Task.detached {
            let t = await queue.wait(await queue.download(e, to: url))
            done(t?.state == .done ? nil : CocoaError(t?.state == .cancelled ? .userCancelled : .fileWriteUnknown))
        }
    }

    // MARK: Mac → phone

    func chooseUpload() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Upload"
        if panel.runModal() == .OK { upload(panel.urls) }
    }

    /// Into the folder on screen. Names already there are asked about (Android storage ignores case).
    func upload(_ urls: [URL]) {
        guard let queue, state == .connected else { return }
        let files = urls.filter { !$0.hasDirectoryPath }
        error = files.count < urls.count ? "Folders are not uploaded yet: choose files." : nil
        let taken = Set(entries.map { $0.name.lowercased() })
        let folder = path
        let plan = ConflictPrompt.plan(files, taken: { taken.contains($0.lastPathComponent.lowercased()) },
                                       where: (folder as NSString).lastPathComponent,
                                       note: "Replace moves the old file to the phone's trash.")
        Task {
            for (url, conflict) in plan {
                do { try await queue.upload(url, to: folder, conflict: conflict) } catch { self.error = "\(error)" }
            }
        }
    }

    // MARK: Delete (004: always to a recoverable trash)

    func moveToTrash(_ chosen: [FileEntry]) {
        let files = chosen.filter { $0.kind != .directory }
        guard let conn else { return }
        error = files.count < chosen.count ? "Folders are not deleted yet: open one and select its files." : nil
        guard !files.isEmpty else { return }
        let folder = path
        Task {
            do {
                let results = try await conn.client.trash(files)
                let done = results.filter { $0.error.isEmpty }
                let gone = Set(done.map(\.id))
                if folder == path { show(entries.filter { !gone.contains($0.id) }) }
                undoable = done.map(\.trashID)
                notice = done.isEmpty ? "" : "Moved \(done.count) file\(done.count == 1 ? "" : "s") to the phone's trash"
                if let failed = results.first(where: { !$0.error.isEmpty }) {
                    error = "\(results.count - done.count) not deleted: \(failed.error)"
                }
            } catch { self.error = "\(error)" }
        }
    }

    func restore(_ trashIds: [String]) {
        guard let conn, !trashIds.isEmpty else { return }
        Task {
            do {
                let results = try await conn.client.restore(trashIds)
                undoable.removeAll { trashIds.contains($0) }
                let done = results.filter { $0.error.isEmpty }.count
                notice = "Restored \(done) file\(done == 1 ? "" : "s")"
                if let failed = results.first(where: { !$0.error.isEmpty }) { error = "not restored: \(failed.error)" }
                if showingTrash { trashed = try await conn.client.trashList() }
                refresh()
            } catch { self.error = "\(error)" }
        }
    }

    func openTrash() {
        guard let conn else { return }
        Task {
            do { trashed = try await conn.client.trashList(); showingTrash = true } catch { self.error = "\(error)" }
        }
    }

    /// Re-lists the folder on screen, keeping the thumbnails and the scroll position.
    func refresh() {
        guard let conn, !loading else { return }
        let folder = path
        Task {
            var all: [FileEntry] = []
            do {
                for try await page in conn.client.list(id: folder) where !page.provisional { all += page.entries }
            } catch { return }
            guard folder == path else { return }
            byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            metadata.add(all)
            show(all)
        }
    }

    private func apply(_ list: [Transfer]) {
        if list != transfers { transfers = list }
        let uploaded = list.filter { $0.isUpload && $0.state == .done && !seenUploads.contains($0.id) }
        seenUploads.formUnion(uploaded.map(\.id))
        if state == .connected, uploaded.contains(where: { $0.fileId == path }) { refresh() }
    }

    func transferAction(_ action: @escaping (TransferQueue) async -> Void) {
        guard let queue else { return }
        Task { await action(queue) }
    }

    func clearFinishedTransfers() { transferAction { await $0.clearFinished() } }

    /// Refreshes the panel, twice a second while something is moving.
    private func watchTransfers() {
        guard transferTimer == nil, let queue else { return }
        transferTimer = Task {
            while true {
                let list = await queue.snapshot()
                apply(list)
                if !list.contains(where: { $0.state == .running || $0.state == .verifying }) { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            transferTimer = nil
            apply(await queue.snapshot())
        }
    }

    func open(_ newPath: String) {
        guard let conn, let loader else { return }
        listTask?.cancel()
        path = newPath
        notice = ""; undoable = []
        entries = []
        images.removeAll()
        failed = []
        visible = []; byId = [:]; metadata.clear()
        listSeconds = nil; firstThumbSeconds = nil; firstScreenSeconds = nil; entriesSeconds = nil
        peakImageBytes = 0
        listingRevision += 1
        loading = true
        listStart = Date()
        listTask = Task {
            await loader.reset()
            var all: [FileEntry] = []
            var provisional = 0      // entries on screen from the index-only first page
            do {
                for try await page in conn.client.list(id: newPath) {
                    if !page.error.isEmpty { self.error = page.error; break }
                    for e in page.entries { self.byId[e.id] = e }
                    metadata.add(page.entries)
                    if page.provisional {
                        provisional = page.entries.count
                        self.show(page.entries)
                        continue
                    }
                    all += page.entries
                    // Do not shrink the grid while the real pages catch up with the early one.
                    if all.count >= provisional || page.nextCursor.isEmpty { self.show(all) }
                }
            } catch { if !Task.isCancelled { self.error = "\(error)" } }
            self.loading = false
            self.entriesRevision += 1
            self.listSeconds = Date().timeIntervalSince(self.listStart)
            self.protocolName = conn.client.negotiatedProtocols.joined(separator: ",")
            // Folder warm-up (003): after visible cells are requested, fetch the rest at low priority.
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { await loader.warmUp(all) }
        }
    }

    private func show(_ list: [FileEntry]) {
        entriesRevision += 1
        entries = list
        if entriesSeconds == nil && !list.isEmpty { entriesSeconds = Date().timeIntervalSince(listStart) }
    }

    func up() {
        guard path != rootPath, path != "/" else { return }
        open((path as NSString).deletingLastPathComponent)
    }

    func thumbFailed(_ id: String) -> Bool { failed.contains(id) }

    func image(for id: String) -> IOSurface? { images.value(for: id) }

    /// The grid's visible cells plus what it expects next; replaces the previous call.
    func viewport(visible: [FileEntry], ahead: [FileEntry]) {
        self.visible = visible
        Task { await loader?.setViewport(visible: visible, ahead: ahead) }
        checkFirstScreen()
    }

    /// True when every visible cell shows its final state (image, folder / type icon).
    var viewportFilled: Bool {
        !visible.isEmpty && visible.allSatisfy { $0.thumbVersion.isEmpty || failed.contains($0.id) || image(for: $0.id) != nil }
    }

    private func checkFirstScreen() {
        if firstScreenSeconds == nil && viewportFilled { firstScreenSeconds = Date().timeIntervalSince(listStart) }
    }

    func loaderSummary() async -> String {
        guard let s = await loader?.stats else { return "" }
        return "fetched=\(s.fetched) cacheHits=\(s.cacheHits) t1=\(s.t1Fetched) failed=\(s.failed) cancelledBatches=\(s.cancelledBatches)"
    }

    private func thumbArrived(id: String, image: IOSurface) {
        guard byId[id] != nil else { return }   // left that folder
        images.insert(image, cost: image.allocationSize, for: id)
        peakImageBytes = max(peakImageBytes, images.totalCost)
        if firstThumbSeconds == nil { firstThumbSeconds = Date().timeIntervalSince(listStart) }
        onThumb?(id)
        checkFirstScreen()
        guard !statsScheduled else { return }   // throttled: each update re-renders SwiftUI
        statsScheduled = true
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            statsScheduled = false
            if let s = await loader?.stats {
                statsLine = "thumbs: \(s.fetched) fetched, \(s.cacheHits) cached, first in \(Int((firstThumbSeconds ?? 0) * 1000)) ms"
            }
        }
    }
}

/// Listing metadata readable from the decode path, which runs off the main actor.
final class MetadataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var map: [String: FileEntry] = [:]
    func add(_ list: [FileEntry]) { lock.lock(); defer { lock.unlock() }; for e in list { map[e.id] = e } }
    func clear() { lock.lock(); defer { lock.unlock() }; map = [:] }
    subscript(id: String) -> FileEntry? { lock.lock(); defer { lock.unlock() }; return map[id] }
}
