import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AndMacCore

/// Drag from the grid to Finder (002): the file is promised and fetched through the transfer queue only if
/// it is dropped somewhere.
final class DragPromiser: NSObject, NSFilePromiseProviderDelegate {
    /// Copies the entry to exactly this URL; returns when it is there (or not).
    var copy: ((FileEntry, URL, @escaping (Error?) -> Void) -> Void)?
    private let queue = OperationQueue()

    func provider(for e: FileEntry) -> NSFilePromiseProvider {
        let type = UTType(filenameExtension: (e.name as NSString).pathExtension) ?? .data
        let p = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        p.userInfo = e
        return p
    }

    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (p.userInfo as? FileEntry).map { PreviewCache.safeName($0.name) } ?? "file"
    }

    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        guard let e = p.userInfo as? FileEntry, let copy else { return completionHandler(CocoaError(.fileWriteUnknown)) }
        DispatchQueue.main.async { copy(e, url, completionHandler) }
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { queue }
}

/// "Copy to…": pick a folder, ask about names already taken (skip / keep both / replace, optionally for all).
@MainActor
enum CopyPanel {
    static func chooseFolder() -> URL? {
        if let dir = ProcessInfo.processInfo.environment["ANDMAC_COPY_TO"] { return URL(fileURLWithPath: dir) }  // dev aid
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Copy"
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

    static func plan<T>(_ items: [T], taken: (T) -> Bool, name: (T) -> String, where place: String,
                        note: String = "") -> [(T, ConflictPolicy)] {
        var plan: [(T, ConflictPolicy)] = []
        var forAll: NSApplication.ModalResponse?
        for item in items {
            guard taken(item) else { plan.append((item, .rename)); continue }
            var answer = forAll
            if answer == nil {
                let alert = NSAlert()
                alert.messageText = "“\(name(item))” already exists in \(place)"
                alert.informativeText = note
                alert.addButton(withTitle: "Keep Both")
                alert.addButton(withTitle: "Skip")
                alert.addButton(withTitle: "Replace")
                alert.showsSuppressionButton = true
                alert.suppressionButton?.title = "Apply to all"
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

/// Both kinds of trash on the phone as one list (004).
struct TrashSheet: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Phone trash").font(.headline)
            if model.trashed.isEmpty { Text("Nothing here.").foregroundStyle(.secondary) }
            List(model.trashed, id: \.trashID) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        Text(detail(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                    Spacer()
                    Button("Restore") { model.restore([item.trashID]) }
                }
            }
            HStack {
                Text("Files are removed for good after 30 days.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { model.showingTrash = false }.keyboardShortcut(.cancelAction)
            }
        }.padding(14).frame(width: 520, height: 380)
    }

    private func detail(_ item: Andmac_V1_TrashItem) -> String {
        let days = max(0, Int((Double(item.expiresMs) / 1000 - Date().timeIntervalSince1970) / 86400))
        let size = ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)
        return "\(size) · \(days) days left · \((item.originalPath as NSString).deletingLastPathComponent)"
    }
}

struct TransferPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(summary).font(.caption.bold())
                Spacer()
                Button("Clear finished") { model.clearFinishedTransfers() }.controlSize(.small)
            }.padding(.horizontal, 8).padding(.top, 6)
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(model.transfers.reversed()) { TransferRow(t: $0) }
                }.padding(8)
            }.frame(height: min(170, CGFloat(model.transfers.count) * 52 + 12))
        }
    }

    private var summary: String {
        let active = model.transfers.filter { !$0.state.finished }
        guard !active.isEmpty else { return "Transfers" }
        let speed = active.reduce(0) { $0 + $1.speed }
        return "Transfers: \(active.count) to go" + (speed > 0 ? " · \(bytes(Int64(speed)))/s" : "")
    }
}

private func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

private func duration(_ s: Double) -> String {
    let n = Int(s.rounded(.up))
    return n < 60 ? "\(n) s" : n < 3600 ? "\(n / 60) min \(n % 60) s" : "\(n / 3600) h \(n % 3600 / 60) min"
}

private struct TransferRow: View {
    @EnvironmentObject var model: AppModel
    let t: Transfer

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: t.isUpload ? "arrow.up.circle" : "arrow.down.circle").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name).lineLimit(1).truncationMode(.middle)
                if !t.state.finished { ProgressView(value: Double(t.done), total: Double(max(t.size, 1))) }
                Text(detail).font(.caption2).foregroundStyle(t.state == .failed ? .red : .secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            switch t.state {
            case .running, .queued, .waiting: button("pause.fill", "Pause") { await $0.pause(t.id) }
            case .paused, .failed: button("play.fill", "Resume") { await $0.resume(t.id) }
            case .done:
                if !t.isUpload { Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: t.destination)]) } label: {
                    Image(systemName: "magnifyingglass")
                }.help("Show in Finder") }
            case .verifying, .cancelled: EmptyView()
            }
            if !t.state.finished { button("xmark", "Cancel") { await $0.cancel(t.id) } }
        }.buttonStyle(.borderless)
    }

    private var detail: String {
        let amount = "\(bytes(t.done)) of \(bytes(t.size))"
        switch t.state {
        case .queued: return "queued · \(amount)"
        case .running:
            let rate = t.speed > 0 ? " · \(bytes(Int64(t.speed)))/s" : ""
            return amount + rate + (t.remainingSeconds.map { " · \(duration($0)) left" } ?? "")
        case .verifying: return "checking the copy…"
        case .waiting: return "waiting for the phone · \(amount)"
        case .paused: return "paused · \(amount)"
        case .done:
            let place = t.isUpload ? "on the phone in \((t.fileId as NSString).lastPathComponent)"
                                   : (t.destination as NSString).deletingLastPathComponent
            return "\(bytes(t.size)) · verified · \(place)"
        case .failed: return t.error ?? "failed"
        case .cancelled: return "cancelled"
        }
    }

    private func button(_ symbol: String, _ help: String, _ action: @escaping (TransferQueue) async -> Void) -> some View {
        Button { model.transferAction(action) } label: { Image(systemName: symbol) }.help(help)
    }
}
