import AppKit
import SwiftUI
import AndMacCore

extension AppModel {
    /// ⇧⌘R: what is selected, if several photos or videos are, otherwise everything of that kind on screen,
    /// from the selected one on.
    func startReview() {
        guard let context = previewContext, !coversFiles else { return }
        let media: (FileEntry) -> Bool = { $0.kind == .image || $0.kind == .video }
        let chosen = selection()
        let several = chosen.filter(media)
        let items = several.count > 1 ? several : entries.filter(media)
        guard !items.isEmpty else {
            undoable = []
            notice = "There are no photos or videos here to review."
            return
        }
        _ = closePreview()
        review?.close()
        review = ReviewController(model: self, context: context,
                                  session: ReviewSession(items, startingAt: several.count == 1 ? several[0].id : nil))
        review?.open()
    }

    /// Verified copy, then the original goes to the phone's trash: anything short of that leaves it on the phone.
    func moveToMac(_ files: [FileEntry], folder: URL) {
        guard let phone = previewContext?.deviceId, !files.isEmpty else { return }
        let plan = CopyPanel.plan(files, into: folder)
        guard !plan.isEmpty, let queue = transferQueue else { return }
        showingTransfers = true
        Task {
            var trashIds: [String] = []
            var kept = 0
            await withTaskGroup(of: String?.self) { group in
                for (e, url, conflict) in plan {
                    group.addTask {
                        let id = TrashId()
                        await queue.move(e, to: url, conflict: conflict, trash: { entry in
                            id.value = await self.trashCopied(entry, from: phone)
                            return id.value != nil
                        })
                        return id.value
                    }
                }
                for await id in group {
                    if let id { trashIds.append(id) } else { kept += 1 }
                }
            }
            undoable = trashIds
            notice = trashIds.isEmpty ? ""
                : "Transferred \(Format.count(trashIds.count, "file")) to “\(folder.lastPathComponent)”. Originals are in the phone’s Trash."
            if kept > 0 {
                error = "\(Format.count(kept, "file")) stayed on the phone: not copied, or not sent to the Trash."
            }
        }
    }

    private func trashCopied(_ e: FileEntry, from phone: String) async -> String? {
        guard previewContext?.deviceId == phone,
              let result = try? await sendToTrash([e]).first, result.error.isEmpty else { return nil }
        return result.trashID
    }
}

private final class TrashId: @unchecked Sendable { var value: String? }

/// What the review window shows.
@MainActor
final class ReviewState: ObservableObject {
    @Published var session: ReviewSession
    @Published var info = ""
    /// The tally and the batch actions, instead of a picture.
    @Published var summing = false
    init(_ session: ReviewSession) { self.session = session }
}

/// Full screen, keys only: K keep, X reject, Space skip, ← → look back and ahead, U or ⌘Z undo, Return for the
/// batch actions, Esc to leave.
@MainActor
final class ReviewController {
    private final class Window: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    private unowned let model: AppModel
    private let context: PreviewContext
    let state: ReviewState
    private(set) var window: NSWindow?
    private let stage = NSView()
    private var content: PreviewContent?
    private var shown: String?
    private var monitor: Any?
    private var prefetch: [String: Task<Void, Never>] = [:]

    init(model: AppModel, context: PreviewContext, session: ReviewSession) {
        self.model = model
        self.context = context
        state = ReviewState(session)
    }

    func open() {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: ReviewView(state: state, controller: self, stage: stage))
        window.setFrame(frame, display: true)
        self.window = window
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
        window.makeKeyAndOrderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                // Nothing typed here may reach the menus behind: ⌘⌫ there deletes what is selected in the files.
                guard let self, event.window === self.window, NSApp.modalWindow == nil else { return event }
                return self.key(event) ? nil : event
            }
        }
        show()
    }

    func close() {
        content?.stop()
        content = nil
        prefetch.values.forEach { $0.cancel() }
        prefetch = [:]
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window?.orderOut(nil)
        window = nil
        NSApp.presentationOptions = []
        if model.review === self { model.review = nil }
    }

    private func key(_ event: NSEvent) -> Bool {
        let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.modifierFlags.contains(.command) {
            if ["q", "h", "m"].contains(characters) { return false }
            if characters == "z" { undo() }
            return true
        }
        if event.keyCode == 53 { leave(); return true }
        if state.summing {
            if characters == "u" { undo() }
            if event.keyCode == 123 { back() }
            return event.keyCode != 48 && event.keyCode != 49      // Tab and Space work the buttons
        }
        switch event.keyCode {
        case 123: back()
        case 124: state.session.move(1); show()
        case 126: decide(.keep)
        case 125, 51, 117: decide(.reject)
        case 49: decide(.skip)
        case 36, 76: sum()
        default:
            if characters == "k" { decide(.keep) }
            else if characters == "x" { decide(.reject) }
            else if characters == "s" { decide(.skip) }
            else if characters == "u" || characters == "z" { undo() }
        }
        return true
    }

    func decide(_ decision: ReviewSession.Decision) {
        state.session.decide(decision)
        show()
    }

    func undo() {
        state.session.undo()
        state.summing = false
        show()
    }

    func back() {
        // From the tally reached early, back to the picture it was left at.
        if !state.summing || state.session.atEnd { state.session.move(-1) }
        state.summing = false
        show()
    }

    func sum() {
        state.summing = true
        content?.stop()
        content?.view.removeFromSuperview()
        content = nil
        shown = nil
    }

    /// Choices not acted on are lost on leaving, so the first Esc shows them.
    func leave() {
        let decided = !state.session.chosen(.keep).isEmpty || !state.session.chosen(.reject).isEmpty
        if decided && !state.summing { sum() } else { close() }
    }

    private func show() {
        if state.session.atEnd { return sum() }
        state.summing = false
        guard let e = state.session.current, e.id != shown else { return }
        shown = e.id
        content?.stop()
        content?.view.removeFromSuperview()
        state.info = ""
        let c = PreviewContent.make(e, context: context, placeholder: model.image(for: e.id), autoplay: true) { [weak self] event in
            guard let self, self.shown == e.id else { return }
            switch event {
            case .ready(let info): self.state.info = info ?? ""
            case .failed(let why): self.state.info = why
            }
        }
        content = c
        c.view.frame = stage.bounds
        c.view.autoresizingMask = [.width, .height]
        stage.addSubview(c.view)
        c.start()
        fetchAhead()
    }

    /// The next two photos, so deciding does not wait for the phone.
    private func fetchAhead() {
        let session = state.session
        let next = session.items.dropFirst(session.index + 1).prefix(2).filter { $0.kind == .image }
        for (id, task) in prefetch where !next.contains(where: { $0.id == id }) {
            task.cancel()
            prefetch[id] = nil
        }
        let context = context
        for e in next where prefetch[e.id] == nil {
            prefetch[e.id] = Task { _ = try? await context.cache.file(for: e, deviceId: context.deviceId, from: context.client) }
        }
    }

    func moveKept() {
        let files = state.session.chosen(.keep)
        guard !files.isEmpty else { return }
        // The panel and the conflict questions belong to the main window.
        window?.orderOut(nil)
        defer { window?.makeKeyAndOrderFront(nil) }
        guard let folder = CopyPanel.chooseFolder() else { return }
        model.moveToMac(files, folder: folder)
        finished(files)
    }

    func trashRejected() {
        let files = state.session.chosen(.reject)
        guard !files.isEmpty else { return }
        model.moveToTrash(files)
        finished(files)
    }

    /// What has been acted on leaves; with no choices left to act on, so does the review.
    private func finished(_ files: [FileEntry]) {
        state.session.remove(Set(files.map(\.id)))
        if state.session.chosen(.keep).isEmpty && state.session.chosen(.reject).isEmpty { close() }
    }
}

private struct Stage: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}

private struct ReviewView: View {
    @ObservedObject var state: ReviewState
    let controller: ReviewController
    let stage: NSView

    private var session: ReviewSession { state.session }

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                Stage(view: stage).opacity(state.summing ? 0 : 1)
                if state.summing { summary }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !state.summing { footer }
        }
        .background(Color.black)
    }

    private var header: some View {
        HStack(spacing: Space.l) {
            Button { controller.leave() } label: { Image(systemName: "xmark") }
                .inlineButton().help("Leave (Esc)").accessibilityLabel("Leave review")
            VStack(alignment: .leading, spacing: 2) {
                if let e = session.current, !state.summing {
                    Text(e.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(([Format.bytes(e.size), Format.date(ms: e.takenMs > 0 ? e.takenMs : e.modifiedMs), state.info])
                        .filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text("Review").font(.headline)
                }
            }
            Spacer()
            if !state.summing, let e = session.current, let d = session.decisions[e.id], d != .skip {
                Label(d == .keep ? "Kept" : "Rejected", systemImage: d == .keep ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(d == .keep ? Color.green : Color.red)
            }
            Text("\(min(session.index + 1, session.items.count)) of \(session.items.count)").monospacedDigit()
            Text("\(session.chosen(.keep).count) kept, \(session.chosen(.reject).count) rejected")
                .foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(Space.l)
    }

    private var footer: some View {
        HStack(spacing: Space.l) {
            Button("Reject  (X)") { controller.decide(.reject) }
            Button("Skip  (Space)") { controller.decide(.skip) }
            Button("Keep  (K)") { controller.decide(.keep) }
            Spacer()
            Text("← → look   U undo   Return finish").foregroundStyle(.secondary).font(.subheadline)
            Button("Undo") { controller.undo() }.disabled(!session.canUndo)
            Button("Finish") { controller.sum() }
        }
        .padding(Space.l)
    }

    private var summary: some View {
        let kept = session.chosen(.keep), rejected = session.chosen(.reject)
        let size: ([FileEntry]) -> String = { Format.bytes($0.reduce(0) { $0 + $1.size }) }
        let rest = session.items.count - kept.count - rejected.count
        return VStack(spacing: Space.l) {
            Text("\(kept.count) kept, \(rejected.count) rejected, \(rest) left as they are")
                .font(.title2.weight(.semibold)).monospacedDigit()
            Button("Transfer \(Format.count(kept.count, "Kept File")) to Mac…  (\(size(kept)))") { controller.moveKept() }
                .controlSize(.large).disabled(kept.isEmpty)
            Text("Each original goes to the phone’s Trash only after its copy has been checked.")
                .foregroundStyle(.secondary).font(.subheadline)
            Button("Delete \(Format.count(rejected.count, "Rejected File"))  (\(size(rejected)))") { controller.trashRejected() }
                .controlSize(.large).disabled(rejected.isEmpty)
            Text("You can put them back for 30 days.").foregroundStyle(.secondary).font(.subheadline)
            HStack {
                Button("Back to Review") { controller.back() }.disabled(session.items.isEmpty)
                Button(kept.isEmpty && rejected.isEmpty ? "Close" : "Discard Choices") { controller.close() }
            }
            .padding(.top, Space.l)
        }
    }
}
