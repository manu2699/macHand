import SwiftUI
import AppKit
import IOSurface
import Darwin.malloc
import AndMacCore

@MainActor
final class AppModel: ObservableObject {
    /// One model for the whole app: the window, the menu bar and the call panel all look at it.
    static let shared = AppModel()
    enum State { case disconnected, connecting, connected }
    enum Location: Hashable { case folder(String), trash, collection(SmartCollection), storage, duplicates, notifications, clipboard, macDrop, collections }
    enum ViewMode: String { case icons, list, gallery, timeline }
    enum GroupBy: String, CaseIterable { case none = "None", kind = "Kind", date = "Date Modified" }
    /// "Show only" (CLAUDE.md, Explore: filter by type).
    enum Filter: String, CaseIterable {
        case all = "All Items", images = "Images", videos = "Videos", audio = "Audio",
             documents = "Documents", apps = "Android Apps", archives = "Archives"
        var kind: Andmac_V1_FileKind? {
            switch self {
            case .all: return nil
            case .images: return .image
            case .videos: return .video
            case .audio: return .audio
            case .documents: return .document
            case .apps: return .apk
            case .archives: return .archive
            }
        }
    }
    enum Sort: String, CaseIterable {
        case name = "Name", modified = "Date Modified", size = "Size", kind = "Kind"
    }

    @Published var payloadText: String = ""
    /// The code on screen for a phone to scan.
    @Published private(set) var offer: PairingOffer?
    private var offerTask: Task<Void, Never>?
    @Published var pairedDevices: [PairedDevice] = []
    @Published var state: State = .disconnected { didSet { if state != oldValue { watchForPhone() } } }
    @Published var error: String? { didSet { if error != oldValue { announceError() } } }
    @Published var deviceName = ""
    /// 1–100 as the phone last said; 0 when it did not say.
    @Published var batteryPercent = 0
    /// "Wi-Fi" or "USB cable".
    @Published var linkName = ""
    @Published var volumes: [Andmac_V1_Volume] = []
    /// The owner's File sharing switch on the phone. Off: no file list, no volumes; the rest keeps working.
    @Published private(set) var filesShared = true
    /// Whether the screen on show is made of the phone's files (not Notifications, Clipboard or macDrop).
    var showsFiles: Bool { location != .notifications && location != .clipboard && location != .macDrop && location != .collections }
    /// File sharing is off and the window is on a files screen: it shows the calm explanation instead.
    var filesOff: Bool { !filesShared && showsFiles }
    @Published var favorites: [Favorite] = []

    @Published var location: Location = .folder("")
    @Published var path = ""
    /// What the window shows: the folder's contents, searched and sorted.
    @Published var entries: [FileEntry] = []
    var all: [FileEntry] = []
    @Published var loading = false
    /// Loading has taken long enough to say so.
    @Published var slow = false
    @Published var filter = Filter.all { didSet { if filter != oldValue { present() } } }
    /// Files of this phone with a verified copy on this Mac, by id (kept when transfers are cleared).
    private var copies: [String: CopyRecord] = [:]
    private var copiesTask: Task<Void, Never>?
    @Published var trashSelection = Set<String>()
    @Published private(set) var stayDisconnected = false { didSet { watchForPhone() } }
    /// Bumped to put the cursor in the toolbar's search field.
    @Published var searchFocusTick = 0
    @Published var search = "" { didSet { if search != oldValue { searchChanged() } } }
    @Published var searchScope = SearchScope(rawValue: UserDefaults.standard.string(forKey: "searchScope") ?? "") ?? .phone {
        didSet {
            guard searchScope != oldValue else { return }
            UserDefaults.standard.set(searchScope.rawValue, forKey: "searchScope")
            searchChanged(clearing: true)
        }
    }
    @Published var searching = false
    @Published var searchTruncated = false
    var found: [FileEntry] = []
    var searchTask: Task<Void, Never>?
    /// Starts as the default view from Settings; switching in the window does not change the default.
    @Published var viewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: Prefs.view) ?? "") ?? .icons {
        didSet { if viewMode != oldValue { viewModeChanged(from: oldValue) } }
    }
    @Published var groupBy = GroupBy(rawValue: UserDefaults.standard.string(forKey: "groupBy") ?? "") ?? .none {
        didSet { UserDefaults.standard.set(groupBy.rawValue, forKey: "groupBy"); present() }
    }
    @Published var timelinePeriod = Grouping.Period(rawValue: UserDefaults.standard.string(forKey: "timelinePeriod") ?? "") ?? .day {
        didSet { UserDefaults.standard.set(timelinePeriod.rawValue, forKey: "timelinePeriod"); present() }
    }
    /// How `entries` is divided, in the same order; empty when it is not.
    private(set) var groups: [FileGroup] = []
    var timelineItems: [FileEntry] = []
    var timelineTask: Task<Void, Never>?
    @Published var timelineLoading = false
    /// Names starting with a dot are hidden, as in Finder.
    @Published var showHidden = UserDefaults.standard.bool(forKey: Prefs.showHidden) {
        didSet { UserDefaults.standard.set(showHidden, forKey: Prefs.showHidden); present() }
    }
    /// Newest first by default: on a phone the thing wanted is usually the last one made.
    @Published var sort = Sort(rawValue: UserDefaults.standard.string(forKey: "sort") ?? "") ?? .modified
    @Published var ascending = UserDefaults.standard.bool(forKey: "ascending")
    @Published var selectionCount = 0
    private var history: [Location] = []
    private var future: [Location] = []
    /// The folder just left on the way up, for the content view to select.
    var cameFrom: String?
    /// Bumped on every folder open so the grid knows to start over.
    private(set) var listingRevision = 0
    /// Bumped whenever `entries` is replaced, even with as many items.
    private(set) var entriesRevision = 0

    @Published var transfers: [Transfer] = []
    @Published var showingTransfers = false
    /// "Moved 3 files to Trash", with the ids Undo restores.
    @Published var notice = "" { didSet { dismissNoticeLater() } }
    @Published var undoable: [String] = []
    /// Undo for what is not a delete (a move on the phone).
    var undoStep: (() -> Void)?
    var canUndo: Bool { !undoable.isEmpty || undoStep != nil }
    /// Files copied with ⌘C, for Move Items Here.
    @Published var clipboard: [FileEntry] = []
    /// Names the content view should select once they are listed; `renaming` starts editing the first.
    var reveal: (names: [String], renaming: Bool)?
    /// What is being dragged within the window.
    var dragging: [FileEntry] = []
    var beginRename: () -> Void = {}
    @Published var trashed: [Andmac_V1_TrashItem] = []
    /// Storage the phone's trash still takes.
    @Published var trashSize: Int64 = 0
    private var seenUploads = Set<String>()
    private var savedCount = 0
    var queue: TransferQueue?
    var transferQueue: TransferQueue? { queue }
    /// The full-screen cull, while one is open.
    var review: ReviewController? { didSet { evaluateMode() } }
    private var transferTimer: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    // 008: Idle / Active.
    /// Idle: clipboard, chosen notifications and calls only. Active: the explorer, while a window is open.
    @Published private(set) var mode = PowerMode.idle
    private var governor = ModeGovernor()
    private var modeTask: Task<Void, Never>?
    private var activateTask: Task<Void, Never>?
    /// A main window is on screen (set from the window's own notifications).
    var windowVisible = false { didSet { if windowVisible != oldValue { evaluateMode() } } }
    /// Where the window was when it went to Idle, for the next Activate.
    private var resume: (location: Location, path: String)?
    /// Asked for while Idle (a banner tapped): shown once the explorer wakes.
    private var wanted: Location?
    private(set) var device: PairedDevice?
    let mainWindow = WindowWatch()
    // 008: looking for the phone again.
    private let gate = ReconnectGate()
    private var linkWatch: LinkWatch?
    private var phoneWatch: PhoneWatch?
    /// The Mac is asleep: the connection was closed on purpose and nothing is retried until it wakes.
    private var sleeping = false
    /// Another app was handed a copy of a phone file: its saves are looked for until then, even in Idle.
    private var watchEditsUntil = Date.distantPast
    private var editTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    let promiser = DragPromiser()
    /// Content view hooks: what is selected right now, and Quick Look on it.
    var selection: () -> [FileEntry] = { [] }
    var quickLook: () -> Void = {}
    var openSelection: () -> Void = {}
    var selectNamed: ([String]) -> Void = { _ in }
    var popUpMenu: () -> Void = {}
    var share: () -> Void = {}
    /// Content view hook: the "on this Mac" marks changed.
    var onMarks: (() -> Void)?
    private var errorTask: Task<Void, Never>?
    /// The open smart collection's files, as the phone finds them.
    var collected: [FileEntry] = []
    @Published var hubStats: [SmartCollection: HubStat] = [:]
    var hubTask: Task<Void, Never>?
    var reviewWhenLoaded = false
    private(set) var capabilities: Set<String> = []
    /// The phone's notifications (006).
    let notifications = PhoneNotifications()
    /// Clipboard sharing (007).
    let phoneClip = PhoneClipboard()
    let drop = MacDrop()
    /// Calls (008).
    let calls = PhoneCalls()

    /// False, saying why, when the phone's app is too old. An old one ignores what narrows a search, so
    /// "Screenshots" would list every picture on the phone as one.
    func phoneCan(_ capability: String) -> Bool {
        if capabilities.contains(capability) { return true }
        error = "Update MacHands on your phone to use this."
        return false
    }
    var collectionTask: Task<Void, Never>?
    @Published var collecting = false
    /// The storage view: the folder being added up and the latest numbers.
    @Published var storagePath = ""
    @Published var storageReport: Andmac_V1_StorageReport?
    var storageTask: Task<Void, Never>?
    /// "Opening “x”…" while a file is on its way to another app.
    @Published var opening: String?
    private var openTask: Task<Void, Never>?
    /// A file saved in another app, offered for sending back to the phone.
    @Published var edited: OpenedFiles.Edit?
    private var editStamps: [URL: String] = [:]
    private var sending = Set<URL>()
    /// Closes the preview popup; false when there is none.
    var closePreview: () -> Bool = { false }
    /// Deletes the file shown in the preview popup; false when there is none.
    var deleteInPreview: () -> Bool = { false }

    private var store: CredentialStore?
    var conn: Connector.Result?
    private var loader: ThumbLoader?
    var infos: [String: FileInfo] = [:]
    var infoAsked = Set<String>()
    var infoCache: InfoCache?
    /// Content view hook: metadata arrived.
    var onInfo: (() -> Void)?
    var eventTask: Task<Void, Never>?
    /// Idle only (008): asks the phone with `hello` when its stream has been quiet for a while.
    var probeTask: Task<Void, Never>?
    var lastTrash: Andmac_V1_TrashSummary?
    var showDetail: (String, Bool) -> Void = { _, _ in }      // for the dev driver
    private var cache: ThumbCache?
    var thumbCache: ThumbCache? { cache }
    let duplicates = DuplicateScan()
    private var rootPath = ""
    /// Decoded thumbnails (003: memory cache bounded by cost).
    private var images = CostLRU<String, IOSurface>(limit: 256 * 1024 * 1024)
    private(set) var peakImageBytes = 0
    private(set) var previewContext: PreviewContext?
    /// Grid hook: a thumbnail (or failure) arrived for this id.
    var onThumb: ((String) -> Void)?
    private var visible: [FileEntry] = []
    var byId: [String: FileEntry] = [:]
    let metadata = MetadataBox()
    private(set) var listSeconds: Double?
    private(set) var entriesSeconds: Double?   // first cells on screen
    private(set) var firstThumbSeconds: Double?
    private(set) var firstScreenSeconds: Double?
    private var failed = Set<String>()
    private var listStart = Date()
    var listTask: Task<Void, Never>?

    init() {
        mainWindow.onChange = { [weak self] in self?.windowVisible = $0 }
        notifications.panelVisible = { [weak self] in NSApp.isActive && self?.location == .notifications }
        notifications.openPanel = { [weak self] in self?.show(.notifications) }
        FallbackBanner.onClick = { [weak self] in self?.show(.notifications) }
        phoneClip.notifier = notifications
        phoneClip.openPanel = { [weak self] in self?.show(.clipboard) }
        notifications.callsSnapshot = { [weak self] in self?.calls.reconcile($0) }
        notifications.clipAction = { [weak self] id, action in self?.phoneClip.bannerAction(id, action) }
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
        } catch { self.error = Plain.message(error) }
        promiser.copy = { [weak self] promise, url, done in self?.fulfil(promise, at: url, done: done) }
        // A copy may have been moved or deleted in Finder meanwhile.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) {
            [weak self] _ in Task { @MainActor in self?.updateCopies() }
        }
        Task.detached(priority: .background) { OpenedFiles().prune(olderThan: 7 * 86400) }
        Trace.trimIfLarge()
        Trace.note("launch")
        watchReachability()
        let env = ProcessInfo.processInfo.environment   // dev aids
        DispatchQueue.main.async {
            if let p = env["ANDMAC_PAIR"] { self.payloadText = p; self.pair() }
            else if let d = self.pairedDevices.first { self.connect(d) }   // a paired phone reconnects by itself
        }
    }

    // MARK: Window actions

    func forgetPhone() {
        if let d = pairedDevices.first { forget(d) }
    }

    /// The user's own Disconnect: stay away until asked back (a lost connection keeps looking instead).
    func disconnectByChoice() {
        disconnect()
        error = nil
        stayDisconnected = true
    }

    func focusSearch() { searchFocusTick += 1 }

    /// ⌘I: the selection, or the folder on screen.
    func getInfo() {
        let chosen = selection()
        if chosen.isEmpty {
            var folder = FileEntry()
            folder.id = path; folder.name = name(of: path); folder.kind = .directory
            InfoPanel.show(folder, model: self)
        } else {
            for e in chosen.prefix(8) { InfoPanel.show(e, model: self) }
        }
    }

    /// Dev aid, see `DevDriver`.
    func drive(_ command: String, _ argument: String) {
        let root = volumes.first?.rootPath ?? ""
        switch command {
        case "pair": payloadText = argument; pair()
        // The phone's debug build posts a test notification (TestNotifyReceiver); these act on that one only.
        case "notify-reply", "notify-dismiss":
            guard let item = notifications.log.items.first(where: { $0.packageName == "app.machand.companion" }) else {
                print("NOTIFY none"); fflush(stdout); return
            }
            if command == "notify-dismiss" { notifications.dismiss([item.key]); print("NOTIFY dismissed") }
            else { Task { print("NOTIFY reply result: \(await notifications.reply(item.key, argument) ?? "ok")"); fflush(stdout) } }
            fflush(stdout)
        case "call":   // call ring [name] | answer | end: a call as the phone would announce it (008)
            let parts = argument.split(separator: " ", maxSplits: 1).map(String.init)
            calls.inject(parts.first ?? "end", parts.count > 1 ? parts[1] : "")
        case "clip-send": phoneClip.sendCurrent()
        case "clip-open": go(.clipboard)
        case "drop-open": go(.macDrop)
        case "clip-test":   // puts a test string on the pasteboard, as a copy in another app would
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(argument, forType: .string)
        case "clip-secret":   // the same, marked as a password manager marks its copies
            NSPasteboard.general.clearContents()
            NSPasteboard.general.declareTypes([.string, NSPasteboard.PasteboardType(ClipboardPolicy.concealedType)], owner: nil)
            NSPasteboard.general.setString(argument, forType: .string)
            NSPasteboard.general.setData(Data(), forType: NSPasteboard.PasteboardType(ClipboardPolicy.concealedType))
        case "clip-state":
            let h = phoneClip.history.entries
            // Only test strings ("machand-test-…") are ever echoed: the real clipboard stays out of logs.
            func safe(_ t: String) -> String { t.hasPrefix("machand-test-") ? t : "<redacted>" }
            let newest = h.first.map { "\($0.fromPhone ? "from" : "to"):\($0.isImage ? "<image>" : safe($0.text))" } ?? "none"
            let pending = phoneClip.pending.map { $0.isImage ? "<image>" : safe($0.text) } ?? "none"
            print("CLIP entries=\(h.count) newest=\(newest) pending=\(pending) phoneApplies=\(String(describing: phoneClip.phoneApplies)) pbIsTest=\(NSPasteboard.general.string(forType: .string)?.hasPrefix("machand-test-") == true)")
            fflush(stdout)
        case "clip-copy-pending": if let p = phoneClip.pending { phoneClip.copy(p) }
        case "open": open(argument.isEmpty ? root : argument.hasPrefix("/") ? argument : root + "/" + argument)
        case "mode": if let m = ViewMode(rawValue: argument) { viewMode = m }
        case "sort": if let s = Sort(rawValue: argument) { sort(by: s, ascending: s == .name || s == .kind) }
        case "search": search = argument
        case "group": if let g = GroupBy(rawValue: argument) { groupBy = g }
        case "period": if let p = Grouping.Period(rawValue: argument) { timelinePeriod = p }
        case "scope": if let s = SearchScope(rawValue: argument) { searchScope = s }
        case "enclosing": if let e = selection().first { showInEnclosingFolder(e) }
        case "select": selectNamed(argument.split(separator: "|").map(String.init))
        case "menu": popUpMenu()
        case "trashview": openTrash()
        case "collection": if let c = SmartCollection(rawValue: argument) { openCollection(c) }
        case "review": startReview()
        case "duplicates": openDuplicates(); duplicates.scan(scope: argument.isEmpty ? "" : root + "/" + argument, model: self)
        case "dupgroups":
            for g in duplicates.groups {
                print("DUP \(g.kind) " + g.files.map { "\(duplicates.marked.contains($0.id) ? "x" : "-") \(place(of: $0))/\($0.name)" }.joined(separator: " | "))
            }
            print("DUPS \(duplicates.groups.count) running=\(duplicates.running)"); fflush(stdout)
        case "duptrash": trashDuplicates()
        case "reviewdo": if argument == "move" { review?.moveKept() } else if argument == "trash" { review?.trashRejected() }
        case "reviewstate":
            if let s = review?.state.session {
                print("REVIEW at=\(s.current?.name ?? "-") kept=\(s.chosen(.keep).map(\.name).joined(separator: "|")) rejected=\(s.chosen(.reject).map(\.name).joined(separator: "|")) summing=\(review?.state.summing == true)")
            } else { print("REVIEW closed") }
            fflush(stdout)
        case "storage": openStorage(); if !argument.isEmpty { loadStorage(argument.hasPrefix("/") ? argument : root + "/" + argument) }
        case "list": print("LIST \(entries.map(\.name).joined(separator: "|")) STATUS \(statusText)"); fflush(stdout)
        case "emptytrash": emptyTrash()
        case "trashselect": trashSelection = Set(trashed.filter { argument.isEmpty || $0.name == argument }.map(\.trashID))
        case "trash": moveToTrash(selection())
        case "transfers": showingTransfers.toggle()
        case "clear": clearFinishedTransfers()
        case "onmac": print("ONMAC \(entries.filter(isOnMac).map(\.name).joined(separator: "|"))"); fflush(stdout)
        case "pauseall": pauseAllTransfers()
        case "resumeall": resumeAllTransfers()
        case "upload": upload(argument.split(separator: "|").map { URL(fileURLWithPath: String($0)) })
        case "save": copyToFolder(selection())
        case "transfer": transferToFolder(selection())
        case "forget": if let d = pairedDevices.first { forget(d) }
        case "filter": if let f = Filter(rawValue: argument) { filter = f }
        case "info": getInfo()
        case "column": showDetail(argument, true)
        case "share": share()
        case "find": focusSearch()
        case "notice": notice = argument; undoable = ["x"]
        case "sendback": if let e = edited { sendBack(e) }
        case "notnow": if let e = edited { notNow(e) }
        case "disconnect": disconnectByChoice()
        case "rename": if let e = selection().first { rename(e, to: argument) }
        case "editname": beginRename()
        case "newfolder": newFolder()
        case "copy": clipboard = selection()
        case "movehere": moveItemsHere()
        case "moveto": move(selection(), to: argument.hasPrefix("/") ? argument : root + "/" + argument)
        case "undo": undo()
        case "lose": lostConnection()
        case "error": error = argument
        default: NSLog("drive: unknown command %@", command)
        }
    }

    /// USB first when a cable is there (001: prefer the fastest link), otherwise Wi-Fi. The user never chooses.
    private static var transports: [Transport] {
        switch ProcessInfo.processInfo.environment["ANDMAC_TRANSPORT"] {   // dev aid
        case "adb": return [.adb]
        case "wifi": return [.wifi]
        default: return Adb.locate() == nil ? [.wifi] : [.adb, .wifi]
        }
    }

    private static func overBestLink<T>(_ work: (Transport) async throws -> T) async throws -> T {
        var last: Error = ClientError.server("no connection to try")
        var turnedAway: Error?
        // The Wi-Fi error is the one worth reporting, so it comes last.
        for transport in transports {
            do { return try await work(transport) } catch {
                // A phone that answered "no" is the story, not a link that did not answer at all.
                if case ClientError.turnedAway = error { turnedAway = error }
                last = error
            }
        }
        throw turnedAway ?? last
    }

    /// Show a code and wait for the phone that scans it; a new code when the old one runs out.
    func offerCode() {
        offerTask?.cancel()
        guard let store else { return }
        offerTask = Task {
            while !Task.isCancelled {
                do {
                    let offer = try PairingOffer(store: store)
                    self.offer = offer
                    if ProcessInfo.processInfo.environment["ANDMAC_DRIVE"] != nil { print("OFFER \(offer.url)"); fflush(stdout) }
                    let device = try await Connector.awaitScan(offer, store: store, via: Self.transports)
                    self.offer = nil
                    pairedDevices = try store.devices()
                    if state == .connected { disconnect() }
                    connect(device)
                    return
                } catch is CancellationError {
                    return
                } catch {
                    if Task.isCancelled { return }
                    // An unused code simply runs out; anything else is worth saying.
                    if let offer, Date() >= offer.expires { continue }
                    self.error = Plain.message(error)
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }

    func withdrawCode() {
        offerTask?.cancel()
        offer = nil
    }

    /// Redeem the one-time code pasted from the phone, then connect.
    func pair() {
        guard let store, state != .connecting else { return }
        error = nil
        state = .connecting
        retryTask?.cancel()
        let text = payloadText
        Task {
            do {
                let payload = try PairingPayload.parse(text)
                let device = try await Self.overBestLink { try await Connector.pair(payload, store: store, via: $0) }
                payloadText = ""
                pairedDevices = try store.devices()
                state = .disconnected
                connect(device)
            } catch {
                self.error = Plain.message(error)
                state = .disconnected
            }
        }
    }

    /// Forget the phone (after asking).
    func forget(_ device: PairedDevice) {
        guard let store else { return }
        let alert = NSAlert()
        alert.messageText = "Forget “\(device.name)”?"
        alert.informativeText = "To use it with this Mac again you will need to pair them again."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Forget").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        retryTask?.cancel()
        if state == .connected { disconnect() }
        error = nil
        Task {
            do {
                var told = false
                if let c = try? await Self.overBestLink({ try await Connector.connect(device, store: store, via: $0) }) {
                    told = (try? await c.client.unpair()) != nil
                }
                try store.remove(deviceId: device.deviceId)
                if !told { self.error = "Removed from this Mac. Also remove this Mac in MacHands on your phone." }
                pairedDevices = try store.devices()
            } catch { self.error = Plain.message(error) }
        }
    }

    /// `connectIdle` (008): hello, the idle event stream, notifications, clipboard. The explorer's parts wake in `activate`.
    func connect(_ device: PairedDevice, quietly: Bool = false) {
        guard let store, state == .disconnected else { return }
        retryTask?.cancel()
        if !quietly { error = nil }
        stayDisconnected = false
        state = .connecting
        Task {
            do {
                let c = try await Self.overBestLink { try await Connector.connect(device, store: store, via: $0) }
                error = nil
                conn = c
                self.device = device
                deviceName = c.hello.device.name
                batteryPercent = Int(c.hello.device.batteryPercent)
                linkName = c.transport == .adb ? "USB" : "Wi-Fi"
                volumes = c.hello.volumes
                filesShared = c.hello.fileSharing != .fileSharingOff
                c.client.onFileSharingOff = { [weak self] in Task { @MainActor in self?.fileSharingChanged(false) } }
                capabilities = Set(c.hello.capabilities)
                pairedDevices = (try? store.devices()) ?? pairedDevices   // the saved address may have moved
                rootPath = c.hello.volumes.first?.rootPath ?? "/"
                state = .connected
                Trace.note("connected: \(c.endpoint) over \(linkName), caps=\(capabilities.sorted().joined(separator: ","))")
                gate.reset()
                LoginItem.offerOnce()
                notifications.attach(c.client, capabilities: capabilities)
                phoneClip.attach(c.client, capabilities: capabilities)
                calls.attach(c.client, capabilities: capabilities)
                drop.attach(self, client: c.client, capabilities: capabilities)
                history = []; future = []
                governor.reset()
                listen()                // the idle stream; `activate` replaces it when the window wants more
                evaluateMode()
            } catch {
                // The sentence on screen hides which failure it was; the log keeps the raw error so an outage can be told apart
                // (refused = server off, timed out = wrong address or network, -1200/-1205 = TLS refused, -1009 = Local Network).
                let ns = error as NSError
                Trace.note("connect failed: \(Plain.message(error)) [\(ns.domain) \(ns.code) \(ns.localizedDescription)] saved=\(device.addresses.map { "\($0.host):\($0.port)" }.joined(separator: ","))")
                self.error = Plain.message(error)
                state = .disconnected
                retry(device)
            }
        }
    }

    // MARK: Idle and Active (008)

    /// The driver's say-so, for tests without a window to open and close.
    private var devMode: PowerMode?

    private var wantsActive: Bool {
        if let devMode { return devMode == .active }
        return windowVisible || review != nil || transfersBusy
    }

    func drivePower(_ what: String) {
        switch what {
        case "active": devMode = .active; evaluateMode()
        case "idle":
            devMode = .idle
            if governor.mode == .active { governor.reset(); modeTask?.cancel(); deactivate() }
        default: devMode = nil; evaluateMode()
        }
    }

    private var transfersBusy: Bool {
        transfers.contains { $0.state == .queued || $0.state == .running || $0.state == .verifying }
    }

    /// Looks at what the Mac is doing and moves between the modes: up at once, down after the grace period.
    func evaluateMode() {
        guard state == .connected else { governor.reset(); modeTask?.cancel(); return }
        let before = governor.mode
        let after = governor.update(wantsActive: wantsActive)
        modeTask?.cancel()
        if let due = governor.idleAt {
            modeTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, due.timeIntervalSinceNow + 0.05) * 1e9))
                if !Task.isCancelled { self?.evaluateMode() }
            }
        }
        guard after != before else { return }
        if after == .active { activate() } else { deactivate() }
    }

    /// Idle → Active: everything the explorer needs, then the last place (or the first favorite).
    private func activate() {
        guard let c = conn, let device else { return }
        let client0 = c.client
        mode = .active
        Trace.note("mode: active window=\(windowVisible) review=\(review != nil) transfers=\(transfersBusy)")
        phoneClip.setMode(.active)
        do {
            cache = try ThumbCache(directory: ThumbCache.defaultDirectory())
            infoCache = try InfoCache(directory: ThumbCache.defaultDirectory())
            let l = ThumbLoader(client: c.client, cache: cache!, deviceId: device.deviceId)
            previewContext = PreviewContext(client: c.client, deviceId: device.deviceId,
                                            cache: try PreviewCache(directory: PreviewCache.defaultDirectory()),
                                            openExternally: { [weak self] e, app in
                                                // A full-screen review would hide the app that opens.
                                                self?.review?.close()
                                                self?.openInApps([e], with: app) { _ in }
                                            })
            let metadata = self.metadata
            activateTask?.cancel()
            activateTask = Task { [weak self] in
                await l.setHandler { [weak self] id, data, isPreview in
                    guard let entry = metadata[id], let cg = ThumbImage.decode(data, entry: entry, isPreview: isPreview),
                          let surface = ThumbImage.surface(cg) else { return }
                    Task { @MainActor in self?.thumbArrived(id: id, image: surface) }
                }
                await l.setFailureHandler { [weak self] id in
                    Task { @MainActor in self?.failed.insert(id); self?.onThumb?(id); self?.checkFirstScreen() }
                }
                guard let self, !Task.isCancelled, self.conn?.client === client0 else { return }
                self.loader = l
                self.favorites = self.filesShared ? await Favorite.present(root: self.rootPath, client: c.client) : Favorite.guesses(root: self.rootPath)
                guard !Task.isCancelled, self.mode == .active, self.conn?.client === client0 else { return }
                self.updateCopies()
                self.refreshTrashSize()
                self.updateEditWatch()
                let client = c.client, transport = c.transport, store = self.store
                await self.queue?.attach(deviceId: device.deviceId, source: client) {
                    // Same address first; otherwise find the phone again (new IP, replugged cable).
                    if (try? await client.hello(timeout: 3)) != nil { return client }
                    guard let store else { return nil }
                    return try? await Connector.connect(device, store: store, via: transport).client
                }
                guard !Task.isCancelled, self.mode == .active, self.conn?.client === client0 else { return }
                guard self.filesShared else { return }     // nothing to list; coming back on starts this again
                let back = self.resume
                self.resume = nil
                let start = ProcessInfo.processInfo.environment["ANDMAC_START_PATH"]   // env: dev aid
                self.open(back?.path ?? start ?? self.favorites.first?.path ?? self.rootPath, remember: false)
                if let target = self.wanted ?? back.map(\.location), target != .folder(back?.path ?? "") { self.go(target, remember: false) }
                self.wanted = nil
            }
        } catch {
            self.error = Plain.message(error)
        }
    }

    /// The owner flipped File sharing on the phone (the event stream says so, or a file call was refused).
    /// Off: let go of the listing and show the explanation. On: wake the explorer again where the Mac left off.
    func fileSharingChanged(_ on: Bool) {
        guard on != filesShared else { return }
        filesShared = on
        Trace.note("file sharing: \(on ? "on" : "off")")
        guard mode == .active else { return }
        deactivate()
        activate()
    }

    /// Active → Idle: let go of everything the explorer holds, keeping the place for next time.
    private func deactivate() {
        mode = .idle
        Trace.note("mode: idle")
        phoneClip.setMode(.idle)
        activateTask?.cancel(); activateTask = nil
        resume = (location, path)
        listTask?.cancel(); searchTask?.cancel(); timelineTask?.cancel(); collectionTask?.cancel()
        hubTask?.cancel(); storageTask?.cancel(); openTask?.cancel(); copiesTask?.cancel()
        let old = loader
        Task { await old?.reset() }
        let queue = self.queue
        Task { await queue?.detach() }
        loader = nil; cache = nil; infoCache = nil; previewContext = nil
        images.removeAll()
        all = []; entries = []; found = []; collected = []; timelineItems = []; groups = []
        byId = [:]; metadata.clear(); infos = [:]; infoAsked = []; failed = []; visible = []
        trashed = []; hubStats = [:]; copies = [:]; favorites = []
        loading = false; slow = false; collecting = false; opening = nil; selectionCount = 0
        duplicates.reset()
        entriesRevision += 1
        listen()                    // the idle stream
        updateEditWatch()
        // What was freed is not all handed back to the system: ask for it once the views have let go.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard self?.mode == .idle else { return }
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// Opens the window on `target`: at once if the explorer is awake, otherwise once it wakes.
    func show(_ target: Location) {
        openMainWindow()
        if mode == .active { go(target) } else { wanted = target }
    }

    var openMainWindow: () -> Void = { Lifecycle.openMain() }

    // MARK: Opened copies

    /// 2 s while the explorer is awake; in Idle only for an hour after a file was handed to another app.
    private func updateEditWatch() {
        guard editTask == nil, mode == .active || Date() < watchEditsUntil else { return }
        editTask = Task { [weak self] in
            while !Task.isCancelled, let model = self {
                await model.lookForEdits()
                guard model.mode == .active || Date() < model.watchEditsUntil else { break }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            self?.editTask = nil
            self?.edited = nil
        }
    }

    /// Keeps looking for a paired phone, so turning it on is all it takes: 2, 4, 8 … 60 s apart, and at once when
    /// the network changes, the Mac wakes, or the phone's advertisement shows up (008).
    private func retry(_ device: PairedDevice) {
        retryTask?.cancel()
        guard !sleeping else { return }
        retryTask = Task { [weak self] in
            await self?.gate.wait()
            guard let self, !Task.isCancelled else { return }
            self.retryTask = nil
            self.connect(device, quietly: true)
        }
    }

    /// Something says the phone may be reachable now.
    private func reconnectNow() {
        guard !sleeping, !stayDisconnected, state == .disconnected, let device = pairedDevices.first else { return }
        if retryTask != nil { gate.kick() } else { gate.reset(); connect(device, quietly: true) }
    }

    private func watchReachability() {
        linkWatch = LinkWatch { [weak self] in Task { @MainActor in self?.networkChanged() } }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSleep() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
    }

    private func networkChanged() {
        if state == .connected {
            // A new network may have taken the phone away without the connection saying so.
            guard let client = conn?.client else { return }
            Task { if (try? await client.hello(timeout: 4)) == nil, conn?.client === client { lostConnection() } }
        } else { reconnectNow() }
    }

    /// The connection is closed before sleep, not left to time out after it.
    private func willSleep() {
        Trace.note("sleep")
        sleeping = true
        retryTask?.cancel(); retryTask = nil
        if state == .connected || state == .connecting { disconnect() }
        if state == .connecting { state = .disconnected }
    }

    private func didWake() {
        Trace.note("wake")
        sleeping = false
        gate.kick()
        reconnectNow()
    }

    /// A long-lived Bonjour browse for the paired phone while it is missing, so its coming up is noticed at once.
    /// (Only while missing: with a connection there is nothing to find.)
    private func watchForPhone() {
        phoneWatch?.cancel(); phoneWatch = nil
        guard state == .disconnected, !stayDisconnected, !sleeping, let id = pairedDevices.first?.deviceId else { return }
        phoneWatch = PhoneWatch(deviceId: id) { [weak self] in Task { @MainActor in self?.reconnectNow() } }
    }

    func disconnect() {
        retryTask?.cancel()
        listTask?.cancel()
        eventTask?.cancel(); probeTask?.cancel(); lastTrash = nil
        batteryPercent = 0
        modeTask?.cancel(); activateTask?.cancel(); governor.reset(); mode = .idle
        phoneClip.setMode(.idle)
        notifications.detach()
        phoneClip.detach()
        drop.detach()
        calls.detach()
        Task { await loader?.reset() }
        let old = conn?.client
        Task { await queue?.detach(); old?.invalidate() }
        conn = nil; loader = nil; cache = nil; infoCache = nil; previewContext = nil; all = []; entries = []; state = .disconnected
        resume = nil; wanted = nil; favorites = []
        collectionTask?.cancel(); hubTask?.cancel(); hubStats = [:]; collected = []; collecting = false; storageTask?.cancel()
        review?.close()
        duplicates.reset()
        search = ""; filter = .all; location = .folder(""); path = ""; notice = ""; undoable = []; clipboard = []; reveal = nil; trashSize = 0
    }

    func lostConnection() {
        guard state == .connected, let device = pairedDevices.first else { return }
        Trace.note("connection lost")
        disconnect()
        error = "Lost the connection to your phone."
        retry(device)
    }

    // MARK: Moving around

    var canGoBack: Bool { !history.isEmpty }
    var canGoForward: Bool { !future.isEmpty }
    var inFolder: Bool { if case .folder = location { return true }; return false }
    var collection: SmartCollection? { if case .collection(let c) = location { return c }; return nil }
    /// Files from all over the phone, not one folder's: they say where they are and nothing can be dropped on them.
    var showsResults: Bool { isSearching || collection != nil }
    /// A view of its own covers the files.
    var coversFiles: Bool { location == .trash || location == .storage || location == .duplicates || location == .notifications || location == .clipboard || location == .macDrop || location == .collections }
    var canGoUp: Bool { inFolder && !path.isEmpty && !volumes.contains { $0.rootPath == path } }

    /// Back always means "what I was looking at before": a preview first, then folders and Trash alike.
    func back() {
        if closePreview() { return }
        guard let previous = history.popLast() else { return }
        future.append(location)
        go(previous, remember: false)
    }

    func forward() {
        _ = closePreview()
        guard let next = future.popLast() else { return }
        history.append(location)
        go(next, remember: false)
    }

    func up() {
        if canGoUp { open((path as NSString).deletingLastPathComponent) }
    }

    func go(_ target: Location, remember: Bool = true) {
        // File sharing off: a files screen is only a place to say so; nothing is asked of the phone.
        if !filesShared, target != .notifications, target != .clipboard, target != .macDrop {
            record(leavingFor: target, remember)
            location = target
            if case .folder(let p) = target { path = p }
            return
        }
        switch target {
        case .trash: openTrash(remember: remember)
        case .folder(let p): open(p, remember: remember)
        case .collection(let c): openCollection(c, remember: remember)
        case .storage: openStorage(remember: remember)
        case .duplicates: openDuplicates(remember: remember)
        case .notifications: openNotifications(remember: remember)
        case .clipboard: openClipboard(remember: remember)
        case .macDrop: openMacDrop(remember: remember)
        case .collections: openCollections(remember: remember)
        }
    }

    func record(leavingFor target: Location, _ remember: Bool) {
        guard remember, location != target, location != .folder("") else { return }
        history.append(location)
        future = []
    }

    /// Like Finder, the window says where you are: the phone, then the folder.
    var title: String {
        if state != .connected { return pairedDevices.first?.name ?? "Add Phone" }
        let here = location == .trash ? "Trash" : location == .storage ? "Storage"
            : location == .duplicates ? "Duplicates" : location == .notifications ? "Notifications"
            : location == .clipboard ? "Clipboard" : location == .macDrop ? "macDrop" : location == .collections ? "Overview"
            : collection?.title ?? name(of: path)
        return here == deviceName || here.isEmpty ? deviceName : "\(deviceName) ▸ \(here)"
    }

    /// The toolbar's title on screens that are not a folder of files: just the screen's name.
    var screenTitle: String {
        location == .trash ? "Trash" : location == .storage ? "Storage" : location == .duplicates ? "Duplicates"
            : location == .notifications ? "Notifications" : location == .clipboard ? "Clipboard" : location == .macDrop ? "macDrop"
            : location == .collections ? "Overview" : title
    }

    func name(of folder: String) -> String {
        if let v = volumes.first(where: { $0.rootPath == folder }) { return v.removable ? v.label : deviceName }
        return (folder as NSString).lastPathComponent
    }

    /// Path bar: the volume, then each folder down to the one shown.
    var crumbs: [(name: String, path: String)] {
        guard let volume = volumes.first(where: { path == $0.rootPath || path.hasPrefix($0.rootPath + "/") }) else {
            return path.isEmpty ? [] : [(name(of: path), path)]
        }
        var at = volume.rootPath
        var out = [(name: name(of: at), path: at)]
        for part in path.dropFirst(at.count).split(separator: "/") {
            at += "/" + part
            out.append((String(part), at))
        }
        return out
    }

    var volume: Andmac_V1_Volume? { volumes.first { path == $0.rootPath || path.hasPrefix($0.rootPath + "/") } }

    /// "12.4 GB in Trash, still using phone storage"; empty when the trash holds nothing.
    var trashText: String { trashSize > 0 ? "\(Format.bytes(trashSize)) in Trash, still using phone storage" : "" }

    func refreshTrashSize() {
        guard let client = conn?.client else { return }
        Task { if let s = try? await client.trashSummary() { trashSize = Int64(s.bytes) } }
    }

    var statusText: String {
        if location == .trash {
            let count = trashSelection.isEmpty ? Format.count(trashed.count, "item")
                : "\(trashSelection.count) of \(Format.count(trashed.count, "item")) selected"
            return trashText.isEmpty ? count : "\(count), \(trashText)"
        }
        var text = selectionCount > 0 ? "\(selectionCount.formatted()) of \(Format.count(entries.count, "item")) selected"
                                      : Format.count(entries.count, "item")
        if collection != nil {
            text += entries.isEmpty ? "" : ", \(Format.bytes(entries.reduce(0) { $0 + $1.size }))"
            return collecting ? text + ". Still looking…" : text
        }
        if location == .storage { return storageStatus }
        if location == .duplicates { return "" }
        if isSearching { return searchTruncated ? text + ". Only the first matches are shown; type more to narrow them." : text }
        // A volume that reports no size says nothing about free space.
        if let v = volume, v.totalBytes > 0 { text += ", \(Format.bytes(v.freeBytes)) available" }
        if trashSize > 0 { text += ", \(Format.bytes(trashSize)) in Trash" }
        return text
    }

    /// Bytes per second over everything being copied right now.
    var transferSpeed: Double { transfers.filter { $0.state == .running }.reduce(0) { $0 + $1.speed } }

    // MARK: Search and sort

    func sort(by key: Sort, ascending up: Bool) {
        guard key != sort || up != ascending else { return }
        sort = key; ascending = up
        UserDefaults.standard.set(key.rawValue, forKey: "sort")
        UserDefaults.standard.set(up, forKey: "ascending")
        present()
    }

    func present() {
        let timeline = viewMode == .timeline
        var list = collection != nil ? collected.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
            : isSearching ? found.filter { $0.name.localizedStandardContains(search) } : timeline ? timelineItems : all
        if !showHidden { list = list.filter { !$0.name.hasPrefix(".") && !$0.parent.contains("/.") } }
        if let kind = filter.kind { list = list.filter { $0.kind == kind } }
        if timeline {
            groups = Grouping.timeline(list.filter { $0.kind == .image || $0.kind == .video }, by: timelinePeriod)
            entriesRevision += 1
            entries = groups.flatMap(\.items)
            return
        }
        list.sort { a, b in
            let folders = (a.kind == .directory, b.kind == .directory)
            if folders.0 != folders.1 { return folders.0 }        // folders stay on top
            let order: ComparisonResult
            switch sort {
            case .name: order = .orderedSame
            case .modified: order = compare(a.modifiedMs, b.modifiedMs)
            case .size: order = compare(a.size, b.size)
            case .kind: order = compare(a.kind.rawValue, b.kind.rawValue)
            }
            let result = order == .orderedSame ? a.name.localizedStandardCompare(b.name) : order
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
        switch viewMode == .gallery ? .none : groupBy {
        case .none: groups = []
        case .kind: groups = Grouping.byKind(list, name: FileIcon.kind(of:))
        case .date: groups = Grouping.byDate(list)
        }
        if !groups.isEmpty { list = groups.flatMap(\.items) }
        entriesRevision += 1
        entries = list
    }

    private func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }

    // MARK: Phone → Mac copies

    /// Returns the folder's name when something is being saved. `quietly` leaves the transfer list closed.
    @discardableResult
    func copyToFolder(_ chosen: [FileEntry], quietly: Bool = false) -> String? {
        guard let queue, !chosen.isEmpty, let folder = CopyPanel.chooseFolder() else { return nil }
        let files = chosen.filter { $0.kind != .directory }
        let plan = CopyPanel.plan(files, into: folder)
        // A folder whose name is taken is kept beside it, skipped, or merged into it.
        let trees = chosen.filter { $0.kind == .directory }.map { ($0, folder.appendingPathComponent(PreviewCache.safeName($0.name))) }
        let folders = ConflictPrompt.plan(trees, taken: { FileManager.default.fileExists(atPath: $0.1.path) },
                                          name: { $0.0.name }, where: folder.lastPathComponent, replace: "Merge")
        guard !plan.isEmpty || !folders.isEmpty else { return nil }
        showingTransfers = !quietly
        Task { await queue.download(plan.map { (entry: $0.0, url: $0.1, conflict: $0.2) }) }
        for ((e, wanted), policy) in folders {
            var url = wanted, n = 1
            while policy == .rename, FileManager.default.fileExists(atPath: url.path) {
                n += 1
                url = TransferQueue.numbered(wanted, n)
            }
            save(e, at: url)
        }
        return folder.lastPathComponent
    }

    /// Transfer to Mac: a copy that is verified, then the phone's original goes to its Trash. Like a drag to
    /// Finder that moves, but to a folder chosen here.
    func transferToFolder(_ chosen: [FileEntry]) {
        guard let queue, let client = conn?.client, let phone = previewContext?.deviceId, !chosen.isEmpty,
              let folder = CopyPanel.chooseFolder(transfer: true) else { return }
        let batch = DragBatch()
        batch.decide(move: true)
        let files = chosen.filter { $0.kind != .directory }
        let plan = CopyPanel.plan(files, into: folder)
        let trees = chosen.filter { $0.kind == .directory }.map { ($0, folder.appendingPathComponent(PreviewCache.safeName($0.name))) }
        let folders = ConflictPrompt.plan(trees, taken: { FileManager.default.fileExists(atPath: $0.1.path) },
                                          name: { $0.0.name }, where: folder.lastPathComponent, replace: "Merge")
        guard !plan.isEmpty || !folders.isEmpty else { return }
        showingTransfers = true
        for (e, url, policy) in plan {
            Task {
                await queue.move(e, to: url, conflict: policy, trash: { [weak self] entry in
                    await self?.trashMoved(entry, droppedAt: url, from: phone, batch: batch) ?? false
                })
            }
        }
        for ((e, wanted), policy) in folders {
            var url = wanted, n = 1
            while policy == .rename, FileManager.default.fileExists(atPath: url.path) {
                n += 1
                url = TransferQueue.numbered(wanted, n)
            }
            let target = url
            Task {
                do {
                    let download = FolderDownload(e, tree: try await client.tree(id: e.id), at: target)
                    await queue.move(download, trash: { [weak self] files in
                        await self?.trashMoved(e, only: files, droppedAt: target, from: phone, batch: batch) ?? false
                    })
                } catch { self.error = "Couldn’t transfer “\(e.name)”: " + Plain.message(error) }
            }
        }
    }

    /// Lists a phone folder and queues everything in it.
    private func save(_ folder: FileEntry, at url: URL) {
        guard let client = conn?.client, let queue else { return }
        Task {
            do {
                let download = FolderDownload(folder, tree: try await client.tree(id: folder.id), at: url)
                // Merging: files already there are asked about like any others.
                let planned = ConflictPrompt.plan(download.files.map { ($0.entry, $0.url) },
                                                  taken: { FileManager.default.fileExists(atPath: $0.1.path) },
                                                  name: { $0.1.lastPathComponent }, where: url.lastPathComponent)
                try download.createFolders()
                await queue.download(planned.map { (entry: $0.0.0, url: $0.0.1, conflict: $0.1) }, stamps: download.folders)
            } catch { self.error = "Couldn’t copy “\(folder.name)”: " + Plain.message(error) }
        }
    }

    /// A file dragged out: copy it, and for a move put the phone's original in its trash once the copy is verified.
    private func fulfil(_ promise: DragPromise, at url: URL, done: @escaping (Error?) -> Void) {
        guard let queue, let phone = previewContext?.deviceId, let client = conn?.client else {
            return done(CocoaError(.fileWriteUnknown))
        }
        let e = promise.entry
        let failure: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in self?.error = "“\(e.name)” wasn’t copied. It is still on the phone." }
        }
        Task.detached { [weak self] in
            if e.kind == .directory {
                guard let tree = try? await client.tree(id: e.id) else {
                    done(CocoaError(.fileWriteUnknown))
                    return failure()
                }
                await queue.move(FolderDownload(e, tree: tree, at: url), copied: { failed in
                    done(failed == 0 ? nil : CocoaError(.fileWriteUnknown))
                    if failed > 0 { failure() }
                }, trash: { [weak self] files in
                    await self?.trashMoved(e, only: files, droppedAt: url, from: phone, batch: promise.batch) ?? false
                })
            } else {
                await queue.move(e, to: url, copied: { t in
                    done(t?.state == .done ? nil : CocoaError(t?.state == .cancelled ? .userCancelled : .fileWriteUnknown))
                    if t?.state != .done { failure() }
                }, trash: { [weak self] entry in
                    await self?.trashMoved(entry, droppedAt: url, from: phone, batch: promise.batch) ?? false
                })
            }
        }
    }

    private func trashMoved(_ e: FileEntry, only: [FileEntry] = [], droppedAt url: URL, from phone: String,
                            batch: DragBatch) async -> Bool {
        guard await batch.isMove() else { return false }
        // Dropped on another app (Mail, a browser): what it got is its own scratch copy, not a place to move to.
        guard TransferQueue.isLastingPlace(url) else {
            undoable = []
            notice = "Copied. The original stays on the phone."
            return false
        }
        let kept = "Copied “\(e.name)”, but it is still on the phone"
        guard previewContext?.deviceId == phone else { error = kept + "."; return false }
        do {
            let result = try await sendToTrash([e], only: only.isEmpty ? [:] : [e.id: only]).first
            guard let result, result.error.isEmpty else {
                error = kept + (result.map { ": \($0.error)" } ?? ".")
                return false
            }
            batch.trashIds.append(result.trashID)
            undoable = batch.trashIds
            notice = "Transferred \(Format.count(batch.trashIds.count, "item")) to this Mac. Originals are in the phone’s Trash."
            if !result.warning.isEmpty { error = result.warning }
            return true
        } catch {
            self.error = kept + ": " + Plain.message(error)
            return false
        }
    }

    // MARK: Open in an app on this Mac

    /// Double-click and ⌘O: a copy of each file opens in its app, as in Finder. A file no app takes, or one
    /// that would run, is previewed instead. `with` is the choice from Open With.
    func openInApps(_ files: [FileEntry], with chosen: URL? = nil, preview: (FileEntry) -> Void) {
        guard let context = previewContext, let first = files.first else { return }
        if files.count > 10 { error = "Opening the first 10 files only." }
        let wanted: [(FileEntry, URL)] = files.prefix(10).compactMap { e in
            guard !OpenedFiles.isRunnable(e.name), let app = chosen ?? Handoff.defaultApp(for: e) else { return nil }
            return (e, app)
        }
        guard !wanted.isEmpty else {
            if OpenedFiles.isRunnable(first.name) {
                undoable = []
                notice = "This file could run on your Mac, so it is only previewed."
            }
            return preview(first)
        }
        openTask?.cancel()
        let folder = path
        opening = wanted.count == 1 ? "Opening “\(wanted[0].0.name)” in \(Handoff.name(wanted[0].1))…"
            : "Opening \(Format.count(wanted.count, "file"))…"
        openTask = Task {
            do {
                for (e, app) in wanted {
                    let cached = try await context.cache.file(for: e, deviceId: context.deviceId, from: context.client)
                    try Task.checkCancellation()
                    let copy = try OpenedFiles().place(cached, e, deviceId: context.deviceId, folder: folder)
                    watchEditsUntil = Date().addingTimeInterval(3600)
                    Handoff.launch(copy, with: app) { self.error = Plain.message($0) }
                }
                opening = nil
                // Only where somebody might type into it.
                if wanted.contains(where: { ![.image, .video, .audio].contains($0.0.kind) }) {
                    undoable = []
                    notice = "Opened a copy. After you save, you can send it back to the phone."
                }
            } catch {
                guard !Task.isCancelled else { return }
                opening = nil
                self.error = Plain.message(error)
            }
        }
    }

    func cancelOpening() {
        openTask?.cancel()
        opening = nil
    }

    // MARK: Saved in another app → back to the phone

    /// Offers a save once it has stayed the same between two looks, so a file still being written is left alone.
    private func lookForEdits() async {
        guard state == .connected, let phone = device?.deviceId else { edited = nil; return }
        let found = await Task.detached(priority: .utility) { OpenedFiles().edits(deviceId: phone) }.value
        let ready = found.first { editStamps[$0.copy] == $0.stamp && !sending.contains($0.copy) }
        editStamps = Dictionary(found.map { ($0.copy, $0.stamp) }, uniquingKeysWith: { a, _ in a })
        if edited != ready { edited = ready }
    }

    func notNow(_ edit: OpenedFiles.Edit) {
        OpenedFiles().decline(edit)
        edited = nil
    }

    /// Replaces the phone's file, which goes to its Trash. If that file changed or left in the meantime, the
    /// edit is added beside it instead, so nothing on the phone is lost.
    func sendBack(_ edit: OpenedFiles.Edit) {
        guard let queue, let client = conn?.client, device?.deviceId == edit.record.deviceId else { return }
        sending.insert(edit.copy)
        edited = nil
        let record = edit.record
        Task {
            defer { sending.remove(edit.copy) }
            do {
                func listed(_ name: String) async throws -> FileEntry? {
                    var found: FileEntry?
                    for try await page in client.list(id: record.folder) where !page.provisional {
                        found = found ?? page.entries.first { $0.name == name }
                    }
                    return found
                }
                let still = try OpenedFiles().snapshot(edit)
                let phone = try await listed(record.name)
                let unchanged = phone.map(record.matches) ?? false
                let id = try await queue.upload(still, to: record.folder, name: record.name,
                                                conflict: unchanged ? .replace : .rename)
                let t = await queue.wait(id)
                // A failed one stays in the transfer list, where Resume needs the snapshot.
                guard let t, t.state == .done, let landed = t.landed else {
                    if t?.state == .failed { error = "“\(record.name)” was not sent: \(t?.error ?? "unknown error")" }
                    return
                }
                try? FileManager.default.removeItem(at: still.deletingLastPathComponent())
                let name = (landed as NSString).lastPathComponent
                if let entry = try await listed(name) { OpenedFiles().sent(edit, as: entry) }
                undoable = []
                notice = unchanged ? "Sent “\(name)” to the phone. The old version is in its Trash."
                    : phone == nil ? "The file had left that folder, so yours was added as “\(name)”."
                    : "The phone’s file had changed, so yours was added as “\(name)”."
                if record.folder == path { refresh() }
            } catch {
                self.error = Plain.message(error)
            }
        }
    }

    // MARK: Mac → phone

    func chooseUpload() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "Add to Phone"
        if panel.runModal() == .OK { upload(panel.urls) }
    }

    /// Into the folder on screen, or `into`. Names already there are asked about (Android storage ignores case).
    func upload(_ urls: [URL], into target: String? = nil) {
        guard let queue, let client = conn?.client, state == .connected, target != nil || inFolder else { return }
        let folder = target ?? path
        Task {
            do {
                // The folder on screen is known; another one has to be asked what it holds.
                var present = all.map(\.name)
                if folder != path {
                    present = []
                    for try await page in client.list(id: folder) where !page.provisional { present += page.entries.map(\.name) }
                }
                let taken = Set(present.map { $0.lowercased() })
                let isTaken = { (url: URL) in taken.contains(url.lastPathComponent.lowercased()) }
                let isFolder = { (url: URL) in (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
                let files = urls.filter { !isFolder($0) }
                let plan = ConflictPrompt.plan(files, taken: isTaken, where: name(of: folder),
                                               note: "Replace moves the old file to Trash.")
                let folders = ConflictPrompt.plan(urls.filter(isFolder), taken: isTaken, name: \.lastPathComponent,
                                                  where: name(of: folder), replace: "Merge")
                guard !plan.isEmpty || !folders.isEmpty else { return }
                showingTransfers = true
                try await queue.upload(plan.map { (url: $0.0, directory: folder, conflict: $0.1) })
                var used = present
                for (url, policy) in folders {
                    var name = url.lastPathComponent
                    if policy == .rename { name = Names.free(name, taken: used) }
                    used.append(name)
                    try await add(url, to: folder, as: name, merging: policy == .replace)
                }
                if !folders.isEmpty, folder == path { refresh() }
            } catch { self.error = Plain.message(error) }
        }
    }

    /// Creates a Mac folder's layout on the phone, then queues its files.
    private func add(_ source: URL, to destination: String, as name: String, merging: Bool) async throws {
        guard let queue, let client = conn?.client else { return }
        let tree = try await Task.detached { try LocalTree(source) }.value
        var made: [[String]: String] = [:]         // folder in the tree -> path on the phone
        var stamps: [FolderStamp] = []
        for folder in tree.folders {
            let parent = folder.path.count == 1 ? destination : made[Array(folder.path.dropLast())]!
            let result = try await client.makeFolder(in: parent, name: folder.path.count == 1 ? name : folder.path.last!,
                                                     existingOk: true)
            guard result.error.isEmpty else { throw ClientError.server("“\(folder.path.last!)”: \(result.error)") }
            made[folder.path] = result.path
            stamps.append(FolderStamp(path: result.path, modifiedMs: folder.modifiedMs))
        }
        // Merging: what the phone already has in there.
        var existing = Set<String>()
        if merging, let top = made[tree.folders[0].path] {
            existing = Set(try await client.tree(id: top).map { ($0.parent + "/" + $0.name).lowercased() })
        }
        let files = tree.files.map { ($0.url, made[$0.path]!) }
        let plan = ConflictPrompt.plan(files, taken: { existing.contains(($0.1 + "/" + $0.0.lastPathComponent).lowercased()) },
                                       name: { $0.0.lastPathComponent }, where: name,
                                       note: "Replace moves the old file to Trash.")
        try await queue.upload(plan.map { (url: $0.0.0, directory: $0.0.1, conflict: $0.1) }, stamps: stamps)
    }

    // MARK: Delete (004: always to a recoverable trash)

    func moveToTrash(_ chosen: [FileEntry]) {
        guard !chosen.isEmpty else { return }
        Task { await trash(chosen) }
    }

    /// Moves to the phone's trash and takes what went there off the screen.
    func sendToTrash(_ items: [FileEntry], only: [String: [FileEntry]] = [:]) async throws -> [Andmac_V1_ItemResult] {
        guard let conn else { throw URLError(.notConnectedToInternet) }
        let folder = path
        let results = try await conn.client.trash(items, only: only)
        refreshTrashSize()
        // A folder that kept something stays on screen.
        let gone = Set(results.filter { $0.error.isEmpty && $0.warning.isEmpty && only[$0.id] == nil }.map(\.id))
        found.removeAll { gone.contains($0.id) }
        duplicates.remove(gone)
        collected.removeAll { gone.contains($0.id) }
        timelineItems.removeAll { gone.contains($0.id) }
        if folder == path { show(all.filter { !gone.contains($0.id) }) }
        if !only.isEmpty { await reload() }
        return results
    }

    /// Returns the ids that restore what was moved to Trash.
    @discardableResult
    func trash(_ items: [FileEntry]) async -> [String] {
        guard conn != nil else { return [] }
        let noun = items.contains { $0.kind == .directory } ? "item" : "file"
        do {
            if items.contains(where: { $0.kind == .directory }) {
                undoable = []
                notice = "Deleting…"
            }
            let results = try await sendToTrash(items)
            let done = results.filter { $0.error.isEmpty }
            undoable = done.map(\.trashID)
            notice = done.isEmpty ? "" : "Deleted \(Format.count(done.count, noun)). \(done.count == 1 ? "It is" : "They are") in the phone’s Trash."
            if let failed = results.first(where: { !$0.error.isEmpty }) {
                error = "Couldn’t delete \(Format.count(results.count - done.count, noun)): \(failed.error)"
            } else if let partial = done.first(where: { !$0.warning.isEmpty }) {
                error = partial.warning
            }
            return done.map(\.trashID)
        } catch {
            self.error = Plain.message(error)
            return []
        }
    }

    func restore(_ trashIds: [String]) {
        Task { await putBack(trashIds) }
    }

    /// True when everything came back.
    @discardableResult
    func putBack(_ trashIds: [String]) async -> Bool {
        guard let conn, !trashIds.isEmpty else { return false }
        do {
            let results = try await conn.client.restore(trashIds)
            undoable.removeAll { trashIds.contains($0) }
            let done = results.filter { $0.error.isEmpty }.count
            notice = "Put back \(Format.count(done, "item"))"
            if let failed = results.first(where: { !$0.error.isEmpty }) { error = "Couldn’t put it back: \(failed.error)" }
            if location == .trash { trashed = try await conn.client.trashList() }
            refreshTrashSize()
            refresh()
            return done == trashIds.count
        } catch {
            self.error = Plain.message(error)
            return false
        }
    }

    /// Permanent, so it asks first unless that is turned off in Settings. Only ids the user has seen listed.
    func deleteForGood(_ trashIds: [String], emptying: Bool = false) {
        let chosen = trashed.filter { trashIds.contains($0.trashID) }
        guard let conn, !chosen.isEmpty else { return }
        let size = Format.bytes(chosen.reduce(0) { $0 + $1.size })
        let files = chosen.reduce(0) { $0 + ($1.folder ? Int($1.fileCount) : 1) }
        let noun = chosen.contains(where: \.folder) ? "item" : "file"
        var text = "\(Format.count(files, "file")), \(size). You can’t undo this."
        // "s:" ids are Android's own trash, which every app on the phone shares.
        if chosen.contains(where: { $0.trashID.hasPrefix("s:") }) {
            text += " This can include photos, videos and audio deleted by other apps on the phone."
        }
        // Emptying the Trash asks whatever the setting says.
        guard !(emptying || Prefs.asksBeforeDeleting)
                || confirmPermanent(emptying ? "Empty the phone’s Trash?" : "Delete \(Format.count(chosen.count, noun)) permanently?",
                                    text, button: emptying ? "Empty Trash" : "Delete") else { return }
        Task {
            do {
                let results = try await conn.client.deleteFromTrash(chosen.map(\.trashID))
                let done = Set(results.filter { $0.error.isEmpty }.map(\.id))
                undoable.removeAll { done.contains($0) }
                trashSelection.subtract(done)
                let freed = chosen.filter { done.contains($0.trashID) }.reduce(0) { $0 + $1.size }
                notice = done.isEmpty ? "" : "Deleted \(Format.count(done.count, noun)), freed \(Format.bytes(freed))"
                if let failed = results.first(where: { !$0.error.isEmpty }) {
                    error = "Couldn’t delete \(Format.count(results.count - done.count, "file")): \(failed.error)"
                }
                trashed = try await conn.client.trashList()
                refreshTrashSize()
            } catch { self.error = Plain.message(error) }
        }
    }

    /// Shift + Delete on files that are not in the Trash yet.
    func deleteForGood(_ chosen: [FileEntry]) {
        Task { await deleteLive(chosen) }
    }

    enum Removal { case kept, trashed(String), deleted }

    /// Asks, then moves to Trash and deletes exactly what that returned, so the phone's own rule (only things in
    /// its trash are ever destroyed) still holds. The result describes the first file, for the preview.
    @discardableResult
    func deleteLive(_ files: [FileEntry]) async -> Removal {
        guard let conn, !files.isEmpty else { return .kept }
        let folders = files.contains { $0.kind == .directory }
        let noun = folders ? "item" : "file"
        let what = files.count == 1 ? "“\(files[0].name)”" : Format.count(files.count, noun)
        let detail = folders ? "Everything inside folders is deleted too."
            : "\(Format.count(files.count, "file")), \(Format.bytes(files.reduce(0) { $0 + $1.size }))."
        guard !Prefs.asksBeforeDeleting
                || confirmPermanent("Delete \(what) permanently?", detail + " You can’t undo this.", button: "Delete")
        else { return .kept }
        let trashIds = await trash(files)
        guard !trashIds.isEmpty else { return .kept }
        undoable = []
        do {
            let results = try await conn.client.deleteFromTrash(trashIds)
            let done = Set(results.filter { $0.error.isEmpty }.map(\.id))
            let left = trashIds.filter { !done.contains($0) }
            undoable = left
            refreshTrashSize()
            notice = left.isEmpty ? "Deleted \(Format.count(done.count, noun)) permanently"
                : "\(Format.count(left.count, noun)) could not be deleted and \(left.count == 1 ? "is" : "are") in Trash"
            return left.isEmpty ? .deleted : .trashed(left[0])
        } catch {
            undoable = trashIds
            self.error = "Moved to Trash, but couldn’t delete permanently: " + Plain.message(error)
            return .trashed(trashIds[0])
        }
    }

    /// Cancel is the default button; Return and Esc both keep the files.
    private func confirmPermanent(_ title: String, _ text: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        let cancel = alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: button).hasDestructiveAction = true
        alert.layout()
        alert.window.defaultButtonCell = cancel.cell as? NSButtonCell
        // A default button takes Return only; Esc has to be put back.
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, event.window === alert.window else { return event }
            cancel.performClick(nil)
            return nil
        }
        defer { if let escape { NSEvent.removeMonitor(escape) } }
        return alert.runModal() == .alertSecondButtonReturn
    }

    func emptyTrash() { deleteForGood(trashed.map(\.trashID), emptying: true) }

    func openTrash(remember: Bool = true) {
        guard let conn else { return }
        _ = closePreview()
        record(leavingFor: .trash, remember)
        location = .trash
        selectionCount = 0
        trashSelection = []
        notice = ""; undoable = []; error = nil
        Task {
            do {
                trashed = try await conn.client.trashList()
                trashSize = trashed.reduce(0) { $0 + Int64($1.size) }
            } catch { self.error = Plain.message(error) }
        }
    }

    /// Re-lists the folder on screen, keeping the thumbnails and the scroll position.
    func refresh() {
        Task { await reload() }
    }

    func reload() async {
        guard let conn, !loading else { return }
        if collection != nil { return await loadCollection(quietly: true) }
        if location == .storage { return loadStorage() }
        if location == .duplicates { return }
        if isSearching { await runSearch(quietly: true) }
        if viewMode == .timeline { await loadTimeline(quietly: true) }
        let folder = path
        var fresh: [FileEntry] = []
        do {
            for try await page in conn.client.list(id: folder) where !page.provisional {
                if !page.error.isEmpty { return }
                fresh += page.entries
            }
        } catch { return }
        // Nothing new: leave the screen (and a name being typed) alone.
        guard folder == path, Set(fresh) != Set(all) || reveal != nil else { return }
        if ProcessInfo.processInfo.environment["ANDMAC_DRIVE"] != nil {
            print("SHOWN \(Int(Date().timeIntervalSince1970 * 1000)) \(fresh.count)"); fflush(stdout)
        }
        // A file changed in place keeps its id: its old picture must not stay.
        for e in fresh where byId[e.id].map({ $0.thumbVersion != e.thumbVersion || $0.modifiedMs != e.modifiedMs }) ?? false {
            infos[e.id] = nil
            images.remove(e.id)
            failed.remove(e.id)
        }
        byId = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        metadata.add(fresh)
        show(fresh)
    }

    /// Errors are read out, and leave by themselves while browsing (the welcome screen keeps its own).
    private func announceError() {
        errorTask?.cancel()
        guard let error else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: error, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        guard state == .connected else { return }
        errorTask = Task {
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if !Task.isCancelled { self.error = nil }
        }
    }

    func undo() {
        if let step = undoStep {
            notice = ""
            step()
        } else {
            restore(undoable)
        }
    }

    private func dismissNoticeLater() {
        undoStep = nil
        noticeTask?.cancel()
        guard !notice.isEmpty else { return }
        noticeTask = Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { notice = ""; undoable = [] }
        }
    }

    private func apply(_ list: [Transfer]) {
        defer { evaluateMode() }
        if list != transfers {
            transfers = list
            // Looking for every saved file on disk is too much to do on each progress tick.
            let saved = list.filter { !$0.isUpload && $0.state == .done }.count
            if saved != savedCount { savedCount = saved; updateCopies() }
        }
        let uploaded = list.filter { $0.isUpload && $0.state == .done && !seenUploads.contains($0.id) }
        seenUploads.formUnion(uploaded.map(\.id))
        if state == .connected, uploaded.contains(where: { $0.fileId == path }) { refreshSoon() }
    }

    private var refreshDue = false
    private var refreshAgain = false

    /// Coalesced: many small changes in a row re-list the folder once, and never two listings at a time.
    func refreshSoon(after delay: Double = 0.7) {
        // A collection or the storage view is a walk of the whole phone: only ⌘R repeats it.
        guard inFolder || location == .trash else { return }
        guard !refreshDue else { refreshAgain = true; return }
        refreshDue = true
        Task {
            var wait = delay
            repeat {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                refreshAgain = false
                await reload()
                wait = 1.5          // a phone busy writing is not asked more often than this
            } while refreshAgain
            refreshDue = false
        }
    }

    func updateCopies() {
        guard let queue, let phone = previewContext?.deviceId else { return }
        copiesTask?.cancel()
        copiesTask = Task {
            let all = await queue.copies(deviceId: phone)
            // Looking at each file on disk (and reading one whose date changed) stays off the main thread.
            let fresh = await Task.detached(priority: .utility) { all.filter { $0.value.isPresent() } }.value
            guard !Task.isCancelled, phone == previewContext?.deviceId, fresh != copies else { return }
            copies = fresh
            onMarks?()
        }
    }

    /// The copy must be of the file as it is now: same size and date.
    func isOnMac(_ e: FileEntry) -> Bool { copies[e.id]?.matches(e) ?? false }

    func transferAction(_ action: @escaping (TransferQueue) async -> Void) {
        guard let queue else { return }
        Task { await action(queue) }
    }

    func pauseAllTransfers() { transferAction { await $0.pauseAll() } }
    func resumeAllTransfers() { transferAction { await $0.resumeAll() } }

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

    func open(_ newPath: String, remember: Bool = true) {
        guard let conn, let loader else { return }
        search = ""
        record(leavingFor: .folder(newPath), remember)
        error = nil
        if collection != nil { leaveCollection() }
        storageTask?.cancel()
        if newPath == path && !all.isEmpty {
            // Already listed (possibly behind Trash or Storage): keep the scroll position and selection.
            if coversFiles { location = .folder(newPath); refresh() }
            if location == .folder(newPath) { return }
        }
        cameFrom = path.hasPrefix(newPath + "/")
            ? newPath + "/" + path.dropFirst(newPath.count + 1).prefix { $0 != "/" } : nil
        path = newPath
        location = .folder(newPath)
        startOver()
        loading = true
        let revision = listingRevision
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if loading, revision == listingRevision { slow = true }
        }
        listen()
        loadTimelineIfShown()
        listStart = Date()
        // The phone sorts the same way, so its early first page is the right first screen.
        let key: Andmac_V1_SortKey = sort == .name ? .name : sort == .modified ? .modified : sort == .size ? .size : .kind
        let descending = !ascending
        listTask = Task {
            await loader.reset()
            var fresh: [FileEntry] = []
            var provisional = 0      // entries on screen from the index-only first page
            do {
                for try await page in conn.client.list(id: newPath, sort: key, descending: descending) {
                    if !page.error.isEmpty { self.error = "This folder can’t be opened."; break }
                    for e in page.entries { self.byId[e.id] = e }
                    metadata.add(page.entries)
                    if page.provisional {
                        provisional = page.entries.count
                        self.show(page.entries)
                        continue
                    }
                    fresh += page.entries
                    // Do not shrink the grid while the real pages catch up with the early one.
                    if fresh.count >= provisional || page.nextCursor.isEmpty { self.show(fresh) }
                }
            } catch {
                if !Task.isCancelled {
                    if error is URLError { return self.lostConnection() }
                    self.error = Plain.message(error)
                }
            }
            if Task.isCancelled { return }
            self.loading = false
            self.slow = false
            self.entriesRevision += 1
            self.listSeconds = Date().timeIntervalSince(self.listStart)
            // Folder warm-up (003): after visible cells are requested, fetch the rest at low priority.
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { await loader.warmUp(self.entries) }
        }
    }

    /// Empties the content view for something else.
    func startOver() {
        listTask?.cancel()
        filter = .all
        selectionCount = 0
        notice = ""; undoable = []
        loading = false; slow = false
        all = []; entries = []; groups = []; timelineItems = []
        images.removeAll()
        failed = []
        visible = []; byId = [:]; metadata.clear()
        infos = [:]; infoAsked = []
        listSeconds = nil; firstThumbSeconds = nil; firstScreenSeconds = nil; entriesSeconds = nil
        peakImageBytes = 0
        listingRevision += 1
        Task { [loader] in await loader?.reset() }
    }

    func show(_ list: [FileEntry]) {
        all = list
        present()
        if entriesSeconds == nil && !list.isEmpty { entriesSeconds = Date().timeIntervalSince(listStart) }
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
