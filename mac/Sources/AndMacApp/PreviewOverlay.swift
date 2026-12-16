import AppKit
import AndMacCore

/// What the overlay needs from the connection.
struct PreviewContext {
    let client: AndMacClient
    let deviceId: String
    let cache: PreviewCache
    /// Copies a file over and opens it in that app.
    let openExternally: @MainActor (FileEntry, URL) -> Void
}

/// Quick Look-style popup (CLAUDE.md "Preview"): Space opens, arrows (keys or buttons) move between files,
/// Space, Esc or the close button closes. Share, Copy to Mac, Transfer to Mac and Delete (⌫ or ⌘⌫, undo with ⌘Z; ⇧⌫ permanent, after asking) act on the
/// file shown; after a delete the next one comes up. Images are decoded from the original (T3, 003), video
/// and audio stream from the phone, and documents are rendered from a temp copy (PDFKit, Quick Look; 002).
@MainActor
final class PreviewOverlay: NSVisualEffectView {
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let position = NSTextField(labelWithString: "")
    private let message = ClickThroughLabel(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private var content: PreviewContent?
    private var items: [FileEntry] = []
    private var index = 0
    private var context: PreviewContext?
    private var monitor: Any?
    private let previous = Controls.icon("chevron.left", "Previous (←)", size: 20)
    private let following = Controls.icon("chevron.right", "Next (→)", size: 20)
    private let closer = Controls.icon("xmark", "Close (Space)")
    /// The popup: a sheet on the file window, so the files stay in view and follow along.
    private lazy var sheet: NSPanel = {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 560),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 640, height: 400)
        panel.contentView = self
        return panel
    }()
    private(set) var isOpen = false
    var current: FileEntry? { isOpen && items.indices.contains(index) ? items[index] : nil }
    private let shareButton = Controls.icon("square.and.arrow.up", "Share")
    private let saveButton = Controls.icon("square.and.arrow.down", "Copy to Mac (⌘S)")
    private let transferButton = Controls.icon("arrow.right.circle", "Transfer to Mac (⇧⌘T)")
    private let deleteButton = Controls.icon("trash", "Delete")
    /// macOS's Preview, for what it opens (images, PDFs); hidden for the rest.
    private let previewAppButton = Controls.icon("eye", "Open in Preview (P)")
    /// The Mac's default app for this kind of file: its own icon and name, looked up for each file.
    private let defaultAppButton = Controls.icon("arrow.up.right.square", "Open")
    private var defaultApp: URL?
    private var previewApp: URL?
    private let note = NSTextField(labelWithString: "")
    private let hints = NSTextField(labelWithString: "")
    private let undoButton = Controls.secondary("Undo")
    private var sharing: Task<Void, Never>?
    private var deleting = Set<String>()
    private var deleted: (trashId: String, entry: FileEntry, position: Int)?
    /// Deletes the file (to the phone’s Trash); returns the id that restores it, or nil if it could not.
    var onDelete: ((FileEntry) async -> String?)?
    var onRestore: ((String) async -> Bool)?
    /// Asks first, then deletes permanently.
    var onDeleteForGood: ((FileEntry) async -> AppModel.Removal?)?
    /// Asks where and saves; returns the folder's name, or nil if nothing is being saved.
    var onSave: ((FileEntry) -> String?)?
    /// Asks where, copies, and trashes the phone's original once the copy is verified.
    var onTransfer: ((FileEntry) -> Void)?
    /// Opens a copy in the given app.
    var onOpen: ((FileEntry, URL) -> Void)?
    private var prefetch: [String: Task<Void, Never>] = [:]
    /// The grid keeps its selection in step with what is shown.
    var onShow: ((FileEntry) -> Void)?
    var onClose: (() -> Void)?
    var placeholder: ((String) -> IOSurface?)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .windowBackground       // follows light/dark, and turns opaque with Reduce Transparency
        state = .active
        title.font = Theme.NSFonts.bodyStrong
        title.textColor = Theme.NS.text
        title.lineBreakMode = .byTruncatingMiddle
        title.alignment = .center
        for link in [previewAppButton, defaultAppButton] {
            link.isBordered = false
            link.imagePosition = .imageLeading
            link.font = Theme.NSFonts.caption
            link.contentTintColor = Theme.NS.accentText
        }
        previewAppButton.title = "Open in Preview"
        hints.stringValue = "← → to move · Space to close"
        hints.font = Theme.NSFonts.meta
        hints.textColor = Theme.NS.textSecondary
        hints.alignment = .center
        detail.font = Theme.NSFonts.meta
        detail.textColor = Theme.NS.textSecondary
        detail.lineBreakMode = .byTruncatingTail
        message.alignment = .center
        message.textColor = Theme.NS.textSecondary
        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        note.alignment = .right
        note.font = Fonts.caption
        note.textColor = Theme.NS.textSecondary
        note.lineBreakMode = .byTruncatingMiddle
        undoButton.controlSize = .small
        undoButton.isHidden = true
        position.font = Theme.NSFonts.meta
        position.textColor = Theme.NS.textSecondary
        for v in [title, detail, position, message, spinner, previous, following, closer,
                  shareButton, saveButton, transferButton, deleteButton, previewAppButton, defaultAppButton, note, undoButton, hints] as [NSView] { addSubview(v) }
        for (button, action) in [(shareButton, #selector(shareClicked)), (saveButton, #selector(saveClicked)),
                                 (transferButton, #selector(transferClicked)), (previewAppButton, #selector(previewAppClicked)),
                                 (defaultAppButton, #selector(defaultAppClicked)),
                                 (deleteButton, #selector(deleteClicked)), (undoButton, #selector(undoClicked))] {
            button.target = self
            button.action = action
        }
        for (button, action) in [(previous, #selector(previousClicked)), (following, #selector(nextClicked)),
                                 (closer, #selector(closeClicked))] {
            button.target = self
            button.action = action
        }
    }

    @objc private func previousClicked() { move(-1) }
    @objc private func deleteClicked() { deleteCurrent() }
    @objc private func undoClicked() { undoDelete() }

    @objc private func saveClicked() {
        guard items.indices.contains(index), let folder = onSave?(items[index]) else { return }
        say("Copying to \(folder)…")
    }

    @objc private func transferClicked() {
        guard items.indices.contains(index) else { return }
        onTransfer?(items[index])
    }

    @objc private func previewAppClicked() {
        guard items.indices.contains(index), let app = previewApp else { return }
        onOpen?(items[index], app)
    }

    @objc private func defaultAppClicked() {
        guard items.indices.contains(index), let app = defaultApp else { return }
        onOpen?(items[index], app)
    }

    /// Which apps this file can be opened in, for the two buttons beside Share.
    private func updateApps() {
        guard items.indices.contains(index) else { return }
        let e = items[index]
        let runnable = OpenedFiles.isRunnable(e.name)
        let usual = runnable ? nil : Handoff.defaultApp(for: e)
        defaultApp = usual
        if let usual {
            let icon = NSWorkspace.shared.icon(forFile: usual.path)
            icon.size = NSSize(width: 14, height: 14)
            defaultAppButton.image = icon
            let name = Handoff.name(usual)
            defaultAppButton.title = "Open in \(name)"
            defaultAppButton.toolTip = "Open in \(name) (⌘O)"
            defaultAppButton.setAccessibilityLabel("Open in \(name)")
        }
        defaultAppButton.isHidden = usual == nil
        let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview")
        let takes = !runnable && preview.map { p in Handoff.apps(for: e).contains(p) } == true && preview != usual
        previewApp = takes ? preview : nil
        previewAppButton.isHidden = !takes
        needsLayout = true
    }

    /// macOS shares files, so the whole file is brought over first.
    @objc private func shareClicked() {
        guard let context, items.indices.contains(index) else { return }
        let e = items[index]
        sharing?.cancel()
        say("Getting the file ready to share…")
        sharing = Task { [weak self] in
            do {
                let url = try await context.cache.file(for: e, deviceId: context.deviceId, from: context.client)
                guard let self, !Task.isCancelled, self.isOpen else { return }
                self.say("")
                NSSharingServicePicker(items: [url]).show(relativeTo: self.shareButton.bounds, of: self.shareButton,
                                                          preferredEdge: .maxY)
            } catch {
                if !Task.isCancelled { self?.say("Couldn’t get the file from the phone.") }
            }
        }
    }

    private func say(_ text: String, undo: Bool = false) {
        note.stringValue = text
        undoButton.isHidden = !undo
        needsLayout = true
    }

    func deleteCurrent(forGood: Bool = false) {
        guard isOpen, items.indices.contains(index) else { return }
        let e = items[index]
        guard deleting.insert(e.id).inserted else { return }
        Task {
            let removal: AppModel.Removal
            if forGood { removal = await onDeleteForGood?(e) ?? .kept }
            else if let id = await onDelete?(e) { removal = .trashed(id) }
            else { removal = .kept }
            deleting.remove(e.id)
            guard isOpen else { return }
            var trashId: String?
            switch removal {
            case .kept: return forGood ? () : say("Couldn’t delete that file.")      // Cancel is not a failure
            case .trashed(let id): trashId = id
            case .deleted: break
            }
            guard let i = items.firstIndex(where: { $0.id == e.id }) else { return }
            let current = items[index].id
            items.remove(at: i)
            guard !items.isEmpty else { return close() }      // the window behind offers Undo
            deleted = trashId.map { ($0, e, i) }
            if current == e.id {
                index = min(i, items.count - 1)
                show()
            } else {
                index = items.firstIndex { $0.id == current } ?? 0
                updatePosition()
            }
            say(trashId == nil ? "Deleted “\(e.name)” permanently" : "Deleted “\(e.name)”. It is in the phone’s Trash", undo: trashId != nil)
        }
    }

    private func undoDelete() {
        guard let last = deleted else { return }
        deleted = nil
        say("Putting it back…")
        Task {
            let ok = await onRestore?(last.trashId) ?? false
            guard isOpen else { return }
            guard ok else { return say("Couldn’t put it back. Look in Trash.") }
            index = min(last.position, items.count)
            items.insert(last.entry, at: index)
            show()
            say("Put back")
        }
    }

    private func updatePosition() {
        updateApps()
        title.stringValue = items[index].name
        position.stringValue = "\((index + 1).formatted()) of \(items.count.formatted())"
        previous.isEnabled = index > 0
        following.isEnabled = index < items.count - 1
    }
    @objc private func nextClicked() { move(1) }
    @objc private func closeClicked() { close() }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    private static let header: CGFloat = 44
    private static let footer: CGFloat = 40
    private static let side: CGFloat = 48
    private var contentFrame: NSRect {
        NSRect(x: Self.side, y: Self.header, width: max(0, bounds.width - Self.side * 2),
               height: max(0, bounds.height - Self.header - Self.footer))
    }

    /// Quick Look's arrangement: close on the left, name beside it, actions on the right; position and
    /// what just happened along the bottom.
    override func layout() {
        super.layout()
        deleteButton.toolTip = Prefs.bareDeleteKeyTrashes ? "Delete (⌫)" : "Delete (⌘⌫)"
        let button: CGFloat = 32
        let top = (Self.header - button) / 2
        closer.frame = NSRect(x: Space.m, y: top, width: button, height: button)
        var right = bounds.width - Space.m
        for b in [deleteButton, transferButton, saveButton, shareButton] where !b.isHidden {
            right -= button
            b.frame = NSRect(x: right, y: top, width: button, height: button)
            right -= Space.xs
        }
        let x = closer.frame.maxX + Space.s
        let span = max(0, min(right - x - Space.s, bounds.width - 2 * (closer.frame.maxX + Space.s)))
        title.frame = NSRect(x: (bounds.width - span) / 2, y: (Self.header - 17) / 2, width: span, height: 17)
        detail.isHidden = true
        let bottom = bounds.height - Self.footer
        position.sizeToFit()
        position.setFrameOrigin(NSPoint(x: Space.l, y: bottom + (Self.footer - position.frame.height) / 2))
        var linkRight = bounds.width - Space.l
        for link in [defaultAppButton, previewAppButton] where !link.isHidden {
            link.sizeToFit()
            link.frame = NSRect(x: linkRight - link.frame.width, y: bottom + (Self.footer - link.frame.height) / 2,
                                width: link.frame.width, height: link.frame.height)
            linkRight = link.frame.minX - Space.m
        }
        hints.isHidden = !note.stringValue.isEmpty
        hints.sizeToFit()
        hints.frame = NSRect(x: (bounds.width - hints.frame.width) / 2, y: bottom + (Self.footer - hints.frame.height) / 2,
                             width: hints.frame.width, height: hints.frame.height)
        let undoWidth: CGFloat = undoButton.isHidden ? 0 : 64
        undoButton.frame = NSRect(x: bounds.width - Space.l - undoWidth, y: bottom + Space.s, width: undoWidth, height: 24)
        let noteRight = min(linkRight, undoButton.isHidden ? bounds.width - Space.l : undoButton.frame.minX - Space.s)
        note.frame = NSRect(x: 120, y: bottom + (Self.footer - 15) / 2, width: max(0, noteRight - 120), height: 15)
        previous.frame = NSRect(x: Space.s, y: bounds.midY - 20, width: 32, height: 40)
        following.frame = NSRect(x: bounds.width - Space.s - 32, y: bounds.midY - 20, width: 32, height: 40)
        content?.view.frame = contentFrame
        message.frame = NSRect(x: Space.xxl, y: contentFrame.maxY - 48, width: max(0, bounds.width - Space.xxl * 2), height: 40)
        spinner.frame = NSRect(x: bounds.midX - 16, y: bounds.midY - 16, width: 32, height: 32)
    }

    func open(_ list: [FileEntry], at entry: FileEntry, context: PreviewContext, over window: NSWindow) {
        items = list.filter { $0.kind != .directory }
        guard let i = items.firstIndex(where: { $0.id == entry.id }) else { return }
        self.context = context
        index = i
        deleted = nil
        say("")
        if !isOpen {
            isOpen = true
            sheet.setContentSize(NSSize(width: max(640, window.frame.width * 0.82),
                                        height: max(440, window.frame.height * 0.85)))
            window.beginSheet(sheet)
        }
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, self.isOpen, e.window === self.window else { return e }
                return self.handle(e) ? nil : e
            }
        }
        sheet.makeFirstResponder(self)
        show()
    }

    override var acceptsFirstResponder: Bool { true }

    private func handle(_ e: NSEvent) -> Bool {
        // Never while text is being typed.
        if (window?.firstResponder as? NSText)?.isEditable != true {
            switch FileKey(e) {
            case .trash: deleteCurrent(); return true
            case .deleteForGood: deleteCurrent(forGood: true); return true
            case .held: return true
            default: break
            }
        }
        if e.modifierFlags.contains(.command) {
            switch e.charactersIgnoringModifiers {
            case "z" where deleted != nil: undoDelete()
            case "s": saveClicked()
            case "T": transferClicked()
            case "o": defaultAppClicked()
            case "=", "+", "-", "0":
                guard let zoom = content?.view as? ZoomView else { return false }
                switch e.charactersIgnoringModifiers {
                case "-": zoom.zoomOut()
                case "0": zoom.zoomToFit()
                default: zoom.zoomIn()
                }
            default: return false
            }
            return true
        }
        switch e.keyCode {
        case 35 where e.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty: previewAppClicked()   // P
        case 49, 53: close()                    // space, esc
        case 123, 126: move(-1)                 // left, up
        case 124, 125: move(1)                  // right, down
        default: return false
        }
        return true
    }

    func move(_ delta: Int) {
        let next = min(max(index + delta, 0), items.count - 1)
        guard next != index else { return }
        index = next
        if deleted == nil { say("") }
        show()
    }

    func close() {
        guard isOpen else { return }
        clear()
        sharing?.cancel()
        deleted = nil
        prefetch.values.forEach { $0.cancel() }
        prefetch = [:]
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isOpen = false
        sheet.sheetParent?.endSheet(sheet)
        sheet.orderOut(nil)
        onClose?()
    }

    private func clear() {
        content?.stop()
        content?.view.removeFromSuperview()
        content = nil
        message.stringValue = ""
        spinner.stopAnimation(nil)
    }

    private func show() {
        guard let context else { return }
        clear()
        sharing?.cancel()
        let e = items[index]
        updatePosition()
        detail.stringValue = Self.describe(e)
        onShow?(e)

        let started = Date()
        let report: PreviewContent.Report = { [weak self] event in
            self?.handle(event, of: e, since: started)
        }
        let next = PreviewContent.make(e, context: context, placeholder: placeholder?(e.id), autoplay: true, report: report)
        needsLayout = true
        content = next
        next.view.frame = contentFrame
        addSubview(next.view, positioned: .below, relativeTo: message)
        if next.loads { spinner.startAnimation(nil) }
        next.start()
        prefetchNeighbours()
    }

    private func handle(_ event: PreviewContent.Event, of e: FileEntry, since: Date) {
        guard isOpen, items[index].id == e.id else { return }
        switch event {
        case .ready(let info):
            spinner.stopAnimation(nil)
            if let info { detail.stringValue = Self.describe(e) + "  ·  " + info }
            if ProcessInfo.processInfo.environment["ANDMAC_PREVIEW_LOG"] != nil {
                print(String(format: "PREVIEW %@ ready in %.0f ms", e.name, Date().timeIntervalSince(since) * 1000))
                fflush(stdout)
            }
        case .failed(let why):
            spinner.stopAnimation(nil)
            message.stringValue = why
            if ProcessInfo.processInfo.environment["ANDMAC_PREVIEW_LOG"] != nil { print("PREVIEW \(e.name) failed: \(why)"); fflush(stdout) }
        }
    }

    /// 003: originals of the neighbouring images are fetched ahead, so arrowing is instant.
    private func prefetchNeighbours() {
        guard let context else { return }
        var near: [FileEntry] = []
        for i in [index + 1, index - 1, index + 2] where items.indices.contains(i) {
            let e = items[i]
            if e.kind == .image && e.size > 0 && e.size < 60_000_000 { near.append(e) }
        }
        var wanted = Set<String>([items[index].id])
        for e in near { wanted.insert(e.id) }
        for (id, task) in prefetch where !wanted.contains(id) { task.cancel(); prefetch[id] = nil }
        for e in near where prefetch[e.id] == nil {
            prefetch[e.id] = Task.detached(priority: .utility) {
                _ = try? await context.cache.file(for: e, deviceId: context.deviceId, from: context.client)
            }
        }
    }

    static func describe(_ e: FileEntry) -> String {
        var parts = e.kind == .directory ? ["Folder"] : [Format.bytes(e.size)]
        if e.modifiedMs > 0 { parts.append(Format.date(ms: e.modifiedMs)) }
        if let size = dimensions(e) { parts.append(size) }
        if e.durationMs > 0 { parts.append(Format.clock(ms: e.durationMs)) }
        return parts.joined(separator: "  ·  ")
    }

    static func dimensions(_ e: FileEntry) -> String? {
        guard e.width > 0, e.height > 0 else { return nil }
        let turned = (5...8).contains(e.orientation)
        return "\(turned ? e.height : e.width) × \(turned ? e.width : e.height)"
    }
}

/// A label that never takes a click. The overlay's message sits over the bottom of the preview, where the
/// player's controls are: as a plain label it caught every click meant for them, so the time bar did nothing.
private final class ClickThroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
