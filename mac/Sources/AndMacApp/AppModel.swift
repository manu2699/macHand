import SwiftUI
import AppKit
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
    /// Bumped whenever a thumbnail lands so cells re-read the image cache.
    @Published var thumbTick = 0
    @Published var statsLine = ""

    private var store: CredentialStore?
    private var conn: Connector.Result?
    private var loader: ThumbLoader?
    private var cache: ThumbCache?
    private var rootPath = ""
    private let images = NSCache<NSString, NSImage>()
    private var failed = Set<String>()
    private var pendingVisible: [String: FileEntry] = [:]
    private var flushScheduled = false
    private var listStart = Date()
    private var listTask: Task<Void, Never>?

    init() {
        UserDefaults.standard.removeObject(forKey: "payload")   // P0 kept the bearer token here
        do {
            store = try Credentials.standard()
            pairedDevices = try store?.devices() ?? []
        } catch { self.error = "\(error)" }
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
                await l.setHandler { [weak self] id, data in
                    guard let img = NSImage(data: data) else { return }
                    Task { @MainActor in self?.thumbArrived(id: id, image: img) }
                }
                await l.setFailureHandler { [weak self] id in
                    Task { @MainActor in self?.failed.insert(id); self?.thumbTick &+= 1 }
                }
                loader = l
                deviceName = c.hello.device.name
                endpoint = "\(c.transport.rawValue) · \(c.endpoint)"
                rootPath = c.hello.volumes.first?.rootPath ?? "/"
                state = .connected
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
        conn = nil; loader = nil; entries = []; state = .disconnected
    }

    func open(_ newPath: String) {
        guard let conn, let loader else { return }
        listTask?.cancel()
        path = newPath
        entries = []
        images.removeAllObjects()
        failed = []
        pendingVisible = [:]
        loading = true
        listStart = Date()
        listTask = Task {
            await loader.reset()
            var all: [FileEntry] = []
            do {
                for try await page in conn.client.list(id: newPath) {
                    if !page.error.isEmpty { self.error = page.error; break }
                    all += page.entries
                    self.entries = all
                }
            } catch { if !Task.isCancelled { self.error = "\(error)" } }
            self.loading = false
            self.protocolName = conn.client.negotiatedProtocols.joined(separator: ",")
            // Folder warm-up (003): after visible cells are requested, fetch the rest at low priority.
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { await loader.request(all, priority: 5) }
        }
    }

    func up() {
        guard path != rootPath, path != "/" else { return }
        open((path as NSString).deletingLastPathComponent)
    }

    func thumbFailed(_ id: String) -> Bool { failed.contains(id) }

    func image(for id: String) -> NSImage? { images.object(forKey: id as NSString) }

    private func thumbArrived(id: String, image: NSImage) {
        images.setObject(image, forKey: id as NSString)
        thumbTick &+= 1
        Task {
            if let s = await loader?.stats {
                statsLine = "thumbs: \(s.fetched) fetched, \(s.cacheHits) cached, first in \(Int((s.firstThumbSeconds ?? 0) * 1000)) ms"
            }
        }
    }

    /// Called by grid cells as they appear; batches them (debounced) into one high-priority request.
    func cellAppeared(_ e: FileEntry) {
        guard !e.thumbVersion.isEmpty, images.object(forKey: e.id as NSString) == nil else { return }
        pendingVisible[e.id] = e
        guard !flushScheduled else { return }
        flushScheduled = true
        Task {
            try? await Task.sleep(nanoseconds: 40_000_000)
            flushScheduled = false
            let batch = Array(pendingVisible.values); pendingVisible = [:]
            await loader?.request(batch, priority: 0)
        }
    }
}
