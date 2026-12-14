import SwiftUI
import AppKit
import UserNotifications
import AndMacCore

/// Clipboard sharing with the phone (007).
///
/// Mac to phone is automatic: a copy here goes to the phone's clipboard. Phone to Mac arrives because the owner sent
/// it (Android will not let an app read its clipboard in the background): by default it waits behind a banner with a
/// Copy button, and "Apply items from the phone automatically" puts it on the pasteboard at once. A copy marked
/// concealed or transient (password managers) is never read. History is kept in memory and written to disk only
/// when the owner turns history on.
@MainActor
final class PhoneClipboard: ObservableObject {
    enum Pref {
        static let enabled = "clip.enabled"
        static let toPhone = "clip.toPhone"
        static let fromPhone = "clip.fromPhone"
        static let autoApply = "clip.autoApply"
        static let history = "clip.history"
    }

    static func register() {
        UserDefaults.standard.register(defaults: [Pref.enabled: true, Pref.toPhone: true, Pref.fromPhone: true,
                                                  Pref.autoApply: false, Pref.history: false])
    }

    @Published private(set) var history: ClipboardHistory
    @Published private(set) var capable = false
    /// The phone's own switch for taking the Mac's clipboard; nil until asked.
    @Published private(set) var phoneApplies: Bool?
    /// What the phone's clipboard was last known to hold: the last item sent there, or received from it.
    @Published private var onPhone: ClipItem?
    /// A send is on its way, so the pasteboard is not called unsent while the answer is out.
    @Published private var sending = false
    /// An item from the phone waiting for Copy.
    @Published var pending: ClipboardHistory.Entry?
    @Published var problem = ""
    @Published private(set) var lastSharedAt: Date?
    /// What is on this Mac's pasteboard now, as it would be sent; nil for nothing, a secret, or a file copy.
    @Published private(set) var current: ClipItem?

    private var client: AndMacClient?
    private let file: URL
    private var timer: Timer?
    private var lastChange = NSPasteboard.general.changeCount
    /// The change this app made itself, so it is not sent back.
    private var ownChange = -1
    private var fixture = false
    var openPanel: () -> Void = {}

    init() {
        file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("macHand/clipboard.json")
        // Without history on, nothing from an earlier run is read: whatever is on disk is stale.
        if UserDefaults.standard.bool(forKey: Pref.history) { history = ClipboardHistory.load(from: file) }
        else { history = ClipboardHistory(); try? FileManager.default.removeItem(at: file) }
    }

    private var defaults: UserDefaults { .standard }
    var enabled: Bool { defaults.bool(forKey: Pref.enabled) }
    var sendsToPhone: Bool { enabled && defaults.bool(forKey: Pref.toPhone) }
    var takesFromPhone: Bool { enabled && defaults.bool(forKey: Pref.fromPhone) }
    var autoApply: Bool { defaults.bool(forKey: Pref.autoApply) }
    var keepsHistory: Bool { defaults.bool(forKey: Pref.history) }
    /// The window's indicator: sharing is on and a phone that can do it is connected.
    var active: Bool { capable && enabled }

    // MARK: Connection

    func attach(_ client: AndMacClient, capabilities: Set<String>) {
        self.client = client
        capable = capabilities.contains("clipboard")
        guard capable else { return }
        lastChange = NSPasteboard.general.changeCount   // what was copied before the connection is not news
        startWatching()
        refreshCurrent()
        Task { phoneApplies = (try? await client.clipboardState())?.applyFromMac }
    }

    func detach() {
        client = nil
        capable = false
        phoneApplies = nil
        pending = nil
        timer?.invalidate(); timer = nil
    }

    /// 008: the pasteboard has no change notification, so it is looked at: every 0.5 s while the window is open and
    /// every second otherwise, on a timer that lets the system gather its wakeups with others (50% tolerance).
    private var interval = 1.0

    func setMode(_ mode: PowerMode) {
        let wanted = mode == .active ? 0.5 : 1.0
        guard wanted != interval else { return }
        interval = wanted
        if timer != nil { startWatching() }
    }

    private func startWatching() {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = interval * 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: Mac to phone

    private func tick() {
        let pb = NSPasteboard.general
        let now = pb.changeCount
        guard now != lastChange else { return }
        lastChange = now
        refreshCurrent()
        guard now != ownChange, sendsToPhone, client != nil else { return }
        guard let item = current else { return }
        send(item)
    }

    private func refreshCurrent() { current = enabled ? Self.read(.general) : nil }

    /// What is on the pasteboard and not on the phone: the only time there is something to send by hand.
    var unsent: ClipItem? {
        guard let item = current, !sending else { return nil }
        if let there = onPhone, there.kind == item.kind, there.text == item.text, there.image == item.image { return nil }
        return item
    }

    /// The pasteboard as a clip, or nil for a secret, a file copy, or nothing worth sending.
    static func read(_ pb: NSPasteboard) -> ClipItem? {
        let types = (pb.types ?? []).map(\.rawValue)
        if ClipboardPolicy.isSensitive(types: types) { return nil }
        if types.contains("public.file-url") { return nil }
        var item = ClipItem()
        item.id = UUID().uuidString
        item.createdMs = Int64(Date().timeIntervalSince1970 * 1000)
        item.source = "mac"
        if let text = pb.string(forType: .string), !text.isEmpty {
            item.kind = .text; item.text = text
        } else if let png = pngData(pb) {
            item.kind = .image; item.image = png.data; item.mime = "image/png"
            item.width = UInt32(png.size.width); item.height = UInt32(png.size.height)
        } else { return nil }
        return ClipboardPolicy.refusal(item) == nil ? item : nil
    }

    private static func pngData(_ pb: NSPasteboard) -> (data: Data, size: NSSize)? {
        guard let source = pb.data(forType: .png) ?? pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: source) else { return nil }
        let size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        if let png = pb.data(forType: .png) { return (png, size) }
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return (png, size)
    }

    /// "Send to phone" on the current-clipboard card.
    func sendCurrent() {
        guard let item = Self.read(.general) else { problem = "There is nothing on the clipboard to send, or it is marked private."; return }
        send(item)
    }

    func resend(_ entry: ClipboardHistory.Entry) {
        var item = ClipItem()
        item.id = UUID().uuidString
        item.createdMs = Int64(Date().timeIntervalSince1970 * 1000)
        item.source = "mac"
        if entry.isImage, let data = entry.image { item.kind = .image; item.image = data; item.mime = "image/png"
            item.width = UInt32(entry.width); item.height = UInt32(entry.height) }
        else { item.kind = .text; item.text = entry.text }
        send(item)
    }

    private func send(_ item: ClipItem) {
        guard let client else { return }
        problem = ""
        sending = true
        Task {
            defer { sending = false }
            do {
                let r = try await client.clipboardSet(item)
                if r.ok {
                    phoneApplies = true
                    onPhone = item
                    lastSharedAt = Date()
                    record(ClipboardHistory.Entry(id: item.id, fromPhone: false, text: item.kind == .text ? item.text : "",
                                                  image: item.kind == .image ? item.image : nil,
                                                  width: Int(item.width), height: Int(item.height)))
                } else if r.error == "off" {
                    phoneApplies = false
                } else { problem = "The phone did not take it: \(r.error)." }
            } catch { problem = Plain.message(error) }
        }
    }

    // MARK: Phone to Mac

    /// News from the event stream.
    func apply(_ event: Andmac_V1_Event) {
        guard !event.clipboard.isEmpty, takesFromPhone else { return }
        for item in event.clipboard {
            guard ClipboardPolicy.refusal(item) == nil, !history.entries.contains(where: { $0.id == item.id }) else { continue }
            let entry = ClipboardHistory.Entry(id: item.id, fromPhone: true, text: item.kind == .text ? item.text : "",
                                               image: item.kind == .image ? item.image : nil,
                                               width: Int(item.width), height: Int(item.height))
            record(entry)
            onPhone = item
            lastSharedAt = Date()
            if autoApply { copy(entry) } else { pending = entry; banner(entry) }
        }
    }

    /// Puts an entry on the Mac's pasteboard.
    func copy(_ entry: ClipboardHistory.Entry) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if entry.isImage, let data = entry.image {
            pb.setData(data, forType: .png)
            if let image = NSImage(data: data), let tiff = image.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        } else { pb.setString(entry.text, forType: .string) }
        ownChange = pb.changeCount
        lastChange = pb.changeCount
        refreshCurrent()
        if pending?.id == entry.id { pending = nil }
        Self.clearBanner(entry.id)
    }

    func dismissPending() {
        if let p = pending { Self.clearBanner(p.id) }
        pending = nil
    }

    // MARK: History

    private func record(_ entry: ClipboardHistory.Entry) {
        history.add(entry)
        save()
    }

    func clearHistory() {
        history.clear()
        try? FileManager.default.removeItem(at: file)
    }

    private func save() { if keepsHistory, !fixture { history.save(to: file) } }

    func setKeepsHistory(_ on: Bool) {
        defaults.set(on, forKey: Pref.history)
        if on { save() } else { try? FileManager.default.removeItem(at: file) }
        objectWillChange.send()
    }

    func setEnabled(_ on: Bool) {
        defaults.set(on, forKey: Pref.enabled)
        lastChange = NSPasteboard.general.changeCount
        if !on { dismissPending() }
        refreshCurrent()
        objectWillChange.send()
    }

    // MARK: Banners

    /// Shows banners; set by the app model.
    weak var notifier: PhoneNotifications?

    private func banner(_ entry: ClipboardHistory.Entry) {
        let body = entry.isImage ? "Image · \(entry.width) × \(entry.height)" : String(entry.text.prefix(200))
        notifier?.showClip(id: entry.id, body: body)
    }

    static func clearBanner(_ id: String) { PhoneNotifications.clearBanner("clip-" + id) }

    /// A tap on the banner or its Copy button.
    func bannerAction(_ id: String, _ action: String) {
        guard let entry = history.entries.first(where: { $0.id == id }) else { return }
        if action == "copy" { copy(entry) } else { openPanel() }
    }

    // MARK: Screenshots

    /// The board's sample history; nothing of it is kept.
    func loadFixture() {
        fixture = true
        var h = ClipboardHistory()
        let now = Date()
        h.add(.init(id: "4", fromPhone: false, text: "Another snippet", at: now.addingTimeInterval(-3600)), now: now)
        h.add(.init(id: "3", fromPhone: true, image: Data(), width: 1080, height: 2400, at: now.addingTimeInterval(-1200)), now: now)
        h.add(.init(id: "2", fromPhone: true, text: "https://example.com/some/long/link/that/was/shared", at: now.addingTimeInterval(-240)), now: now)
        h.add(.init(id: "1", fromPhone: false, text: "Copied text snippet from the Mac, cut at one line…", at: now.addingTimeInterval(-60)), now: now)
        history = h
        var item = ClipItem()
        item.kind = .text; item.text = "Meeting notes: ship the clipboard screen on Friday"
        current = item
        capable = true
        phoneApplies = true
    }
}
