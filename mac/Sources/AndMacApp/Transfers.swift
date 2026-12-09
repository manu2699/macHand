import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AndMacCore

/// One drag out of the window, however many files. Whether it moves or copies is decided when it is dropped,
/// by the setting and the keys held (`DragOut`).
@MainActor
final class DragBatch {
    private var move: Bool?
    private var waiting: [CheckedContinuation<Bool, Never>] = []
    /// What the move has put in the phone's trash, for one Undo.
    var trashIds: [String] = []

    func decide(move: Bool) {
        self.move = move
        waiting.forEach { $0.resume(returning: move) }
        waiting = []
    }

    func isMove() async -> Bool {
        if let move { return move }
        return await withCheckedContinuation { waiting.append($0) }
    }
}

struct DragPromise {
    let entry: FileEntry
    let batch: DragBatch
}

/// Drag from the grid to Finder (002): the file is promised and fetched through the transfer queue only if
/// it is dropped somewhere.
final class DragPromiser: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    /// Copies the entry to exactly this URL; returns when it is there (or not).
    var copy: ((DragPromise, URL, @escaping (Error?) -> Void) -> Void)?
    private let queue = OperationQueue()
    @MainActor private var batch: DragBatch?
    @MainActor private var keys = DragKeys()
    @MainActor private var watch: Timer?

    /// The keyboard and mouse as they are, not as the last event this app was given.
    private static var held: (option: Bool, command: Bool, buttonDown: Bool) {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return (flags.contains(.maskAlternate), flags.contains(.maskCommand),
                CGEventSource.buttonState(.combinedSessionState, button: .left))
    }

    @MainActor private func watchKeys() {
        keys = DragKeys()
        watch?.invalidate()
        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let now = Self.held
                self?.keys.sample(option: now.option, command: now.command, buttonDown: now.buttonDown)
            }
        }
        RunLoop.main.add(timer, forMode: .common)          // the drag runs in a tracking mode
        watch = timer
    }

    /// The drag is over. A drag that was dropped nowhere moves nothing.
    @MainActor func ended(_ operation: NSDragOperation) {
        watch?.invalidate()
        watch = nil
        let now = Self.held
        let move = operation != [] && !operation.contains(.delete)
            && keys.moves(byDefault: Prefs.movesOnDrag, optionNow: now.option, commandNow: now.command)
        NSLog("drag out ended: operation %lu, option now %d, %@", operation.rawValue, now.option ? 1 : 0, move ? "move" : "copy")
        batch?.decide(move: move)
        batch = nil
    }

    @MainActor func provider(for e: FileEntry) -> NSFilePromiseProvider {
        let type: UTType = e.kind == .directory ? .folder
            : UTType(filenameExtension: (e.name as NSString).pathExtension) ?? .data
        let p = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        if batch == nil { watchKeys() }          // the first file of a new drag
        let batch = batch ?? DragBatch()
        self.batch = batch
        p.userInfo = DragPromise(entry: e, batch: batch)
        return p
    }

    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (p.userInfo as? DragPromise).map { PreviewCache.safeName($0.entry.name) } ?? "file"
    }

    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        guard let promise = p.userInfo as? DragPromise, let copy else { return completionHandler(CocoaError(.fileWriteUnknown)) }
        DispatchQueue.main.async { copy(promise, url, completionHandler) }
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { queue }
}

/// "Copy to…": pick a folder, ask about names already taken (skip / keep both / replace, optionally for all).
@MainActor
enum CopyPanel {
    static func chooseFolder(transfer: Bool = false) -> URL? {
        if let dir = ProcessInfo.processInfo.environment["ANDMAC_COPY_TO"] { return URL(fileURLWithPath: dir) }  // dev aid
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        let usual = Prefs.saveDirectory
        // A folder that has since been moved or unplugged is asked about again.
        if !Prefs.asksWhereToSave, (try? usual.checkResourceIsReachable()) == true { return usual }
        panel.directoryURL = usual
        panel.message = transfer ? "Choose where to transfer to on this Mac" : "Choose where to copy to on this Mac"
        panel.prompt = transfer ? "Transfer Here" : "Copy Here"
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func plan(_ entries: [FileEntry], into folder: URL) -> [(FileEntry, URL, ConflictPolicy)] {
        let targets = entries.map { ($0, folder.appendingPathComponent(PreviewCache.safeName($0.name))) }
        return ConflictPrompt.plan(targets, taken: { FileManager.default.fileExists(atPath: $0.1.path) },
                                   name: { $0.0.name }, where: folder.lastPathComponent)
            .map { ($0.0.0, $0.0.1, $0.1) }
    }
}

/// Skip / keep both / replace for names already taken, optionally answered once for all. Skipped items are
/// left out of the result.
@MainActor
enum ConflictPrompt {
    static func plan(_ urls: [URL], taken: (URL) -> Bool, where place: String, note: String = "") -> [(URL, ConflictPolicy)] {
        plan(urls, taken: taken, name: \.lastPathComponent, where: place, note: note)
    }

    /// `replace` names the third choice: for folders it is Merge.
    static func plan<T>(_ items: [T], taken: (T) -> Bool, name: (T) -> String, where place: String,
                        note: String = "", replace: String = "Replace") -> [(T, ConflictPolicy)] {
        var plan: [(T, ConflictPolicy)] = []
        var forAll: NSApplication.ModalResponse?
        for (n, item) in items.enumerated() {
            guard taken(item) else { plan.append((item, .rename)); continue }
            var answer = forAll
            if answer == nil {
                let alert = NSAlert()
                alert.messageText = "An item named “\(name(item))” already exists in \(place)."
                alert.informativeText = note
                alert.addButton(withTitle: "Keep Both")
                alert.addButton(withTitle: "Skip")
                alert.addButton(withTitle: replace).hasDestructiveAction = replace == "Replace"
                alert.alertStyle = .warning
                alert.showsSuppressionButton = items[(n + 1)...].contains(where: taken)
                let more = items[(n + 1)...].filter(taken).count
                alert.suppressionButton?.title = more > 0 ? "Apply to all (\(more) more)" : "Apply to all"
                answer = alert.runModal()
                if alert.suppressionButton?.state == .on { forAll = answer }
            }
            switch answer {
            case .alertFirstButtonReturn: plan.append((item, .rename))
            case .alertThirdButtonReturn: plan.append((item, .replace))
            default: break
            }
        }
        return plan
    }
}

/// Like Safari's downloads button: shows progress, opens the list.
struct TransfersButton: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button { model.showingTransfers.toggle() } label: {
            if let fraction {
                ProgressView(value: fraction).progressViewStyle(.circular).controlSize(.small)
                    .accessibilityLabel("Transfers, \(Int(fraction * 100)) percent")
            } else {
                Label("Transfers", systemImage: "arrow.up.arrow.down.circle").labelStyle(.iconOnly)
            }
        }
        .buttonStyle(IconChrome())
        .help("Transfers")
        .popover(isPresented: $model.showingTransfers, arrowEdge: .bottom) { TransferPanel().environmentObject(model) }
    }

    private var fraction: Double? {
        let active = model.transfers.filter { !$0.state.finished && $0.state != .paused }
        let total = active.reduce(0) { $0 + $1.size }
        guard !active.isEmpty else { return nil }
        return total == 0 ? 0 : Double(active.reduce(0) { $0 + $1.done }) / Double(total)
    }
}

struct TransferPanel: View {
    @EnvironmentObject var model: AppModel
    private static let row: CGFloat = 56

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(summary).font(Theme.Font.bodyStrong).foregroundStyle(Theme.text).monospacedDigit()
                Spacer()
                if model.transfers.contains(where: { !$0.state.finished && $0.state != .paused }) {
                    Button("Pause All") { model.pauseAllTransfers() }.smallButton()
                } else if model.transfers.contains(where: { $0.state == .paused }) {
                    Button("Resume All") { model.resumeAllTransfers() }.smallButton()
                }
                Button("Clear") { model.clearFinishedTransfers() }
                    .smallButton().disabled(!model.transfers.contains { $0.state.finished })
            }.padding(Space.m)
            Rectangle().fill(Theme.separator).frame(height: 1)
            if model.transfers.isEmpty {
                Text("No transfers.").font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).padding(Space.xl)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.transfers.reversed()) { t in
                            TransferRow(t: t).frame(height: Self.row).padding(.horizontal, Space.m)
                        }
                    }
                }.frame(height: min(6, CGFloat(model.transfers.count)) * Self.row)
            }
        }.frame(width: 360).background(Glass(tint: Theme.windowGlass, material: .popover))
    }

    private var summary: String {
        let active = model.transfers.filter { !$0.state.finished }
        guard !active.isEmpty else { return "Transfers" }
        let speed = model.transferSpeed
        let moving = active.allSatisfy { $0.moves == true }
        return "\(moving ? "Transferring" : "Copying") \(Format.count(active.count, "file"))" + (speed > 0 ? " · \(Format.bytes(Int64(speed)))/s" : "")
    }
}

private func duration(_ s: Double) -> String {
    let n = Int(s.rounded(.up))
    return n < 60 ? "\(n) s" : n < 3600 ? "\(n / 60) min \(n % 60) s" : "\(n / 3600) h \(n % 3600 / 60) min"
}

private struct TransferRow: View {
    @EnvironmentObject var model: AppModel
    let t: Transfer

    private var icon: NSImage {
        var e = FileEntry(); e.name = t.name
        return FileIcon.image(for: e)
    }

    var body: some View {
        HStack(spacing: Space.s) {
            Image(nsImage: icon).resizable().frame(width: Space.xxl, height: Space.xxl).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(t.name).font(Theme.Font.bodyStrong).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                if !t.state.finished {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.NS.separatorSoft.asColor)
                        GeometryReader { g in
                            Capsule().fill(t.state == .paused ? Theme.textTertiary : Theme.accent)
                                .frame(width: g.size.width * CGFloat(min(1, Double(t.done) / Double(max(t.size, 1)))))
                        }
                    }.frame(height: 4)
                }
                Text(detail).font(Theme.Font.meta).monospacedDigit().lineLimit(1)
                    .foregroundStyle(t.state == .failed ? Theme.error : Theme.textSecondary)
                    .help(detail)
            }
            Spacer(minLength: 0)
            switch t.state {
            case .running, .queued, .waiting: button("pause.circle", "Pause") { await $0.pause(t.id) }
            case .paused, .failed: button("arrow.clockwise.circle", "Resume") { await $0.resume(t.id) }
            case .done:
                if !t.isUpload {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: t.destination)]) } label: {
                        Image(systemName: "magnifyingglass.circle")
                    }.help("Show in Finder").accessibilityLabel("Show in Finder")
                }
            case .verifying, .cancelled: EmptyView()
            }
            if !t.state.finished { button("xmark.circle", "Cancel") { await $0.cancel(t.id) } }
        }
        .inlineButton()
        .imageScale(.large)
    }

    /// "Transfer" moves to the Mac, "Copy" copies; which way is in the row too.
    private var kind: String { (t.moves == true ? "Transfer" : "Copy") + (t.isUpload ? " · Mac → phone" : " · Phone → Mac") }

    private var detail: String {
        kind + " · " + status
    }

    private var status: String {
        let amount = "\(Format.bytes(t.done)) of \(Format.bytes(t.size))"
        switch t.state {
        case .queued: return "Waiting to start"
        case .running:
            return amount + (t.remainingSeconds.map { " · \(duration($0)) left" } ?? "")
        case .verifying: return "Checking the copy…"
        case .waiting: return "Waiting for your phone · \(amount)"
        case .paused: return "Paused · \(amount)"
        case .done:
            let folder = t.isUpload ? model.name(of: t.fileId)
                : ((t.destination as NSString).deletingLastPathComponent as NSString).lastPathComponent
            return "\(Format.bytes(t.size)) · \(t.isUpload ? "Added to" : t.moves == true ? "Transferred to" : "Copied to") \(folder) · Verified"
        case .failed: return "Didn’t finish: \(t.error ?? "unknown problem")"
        case .cancelled: return "Cancelled"
        }
    }

    private func button(_ symbol: String, _ help: String, _ action: @escaping (TransferQueue) async -> Void) -> some View {
        Button { model.transferAction(action) } label: { Image(systemName: symbol) }
            .help(help).accessibilityLabel(help)
    }
}

private extension NSColor { var asColor: Color { Color(nsColor: self) } }
