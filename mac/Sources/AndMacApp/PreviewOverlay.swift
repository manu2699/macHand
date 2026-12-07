import AppKit
import AVKit
import ImageIO
import PDFKit
import Quartz
import UniformTypeIdentifiers
import AndMacCore

/// What the overlay needs from the connection.
struct PreviewContext {
    let client: AndMacClient
    let deviceId: String
    let cache: PreviewCache
}

/// Quick Look-style popup (CLAUDE.md "Preview"): Space opens, arrows (keys or buttons) move between files,
/// Space, Esc or the close button closes. Share, Save to Mac and Delete (⌫ or ⌘⌫, undo with ⌘Z) act on the
/// file shown; after a delete the next one comes up. Images are decoded from the original (T3, 003), video and audio stream from the phone, and
/// documents are rendered from a temp copy (PDFKit, Quick Look; 002).
@MainActor
final class PreviewOverlay: NSView {
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private var content: PreviewContent?
    private var items: [FileEntry] = []
    private var index = 0
    private var context: PreviewContext?
    private var monitor: Any?
    private let previous = PreviewOverlay.button("chevron.left", "Previous")
    private let following = PreviewOverlay.button("chevron.right", "Next")
    private let closer = PreviewOverlay.button("xmark.circle.fill", "Close")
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
    private let shareButton = PreviewOverlay.action("square.and.arrow.up", "Share")
    private let saveButton = PreviewOverlay.action("square.and.arrow.down", "Save to Mac")
    private let deleteButton = PreviewOverlay.action("trash", "Delete")
    private let note = NSTextField(labelWithString: "")
    private let undoButton = NSButton(title: "Undo", target: nil, action: nil)
    private var sharing: Task<Void, Never>?
    private var deleting = Set<String>()
    private var deleted: (trashId: String, entry: FileEntry, position: Int)?
    /// Moves the file to Trash; returns the id that restores it, or nil if it could not.
    var onDelete: ((FileEntry) async -> String?)?
    var onRestore: ((String) async -> Bool)?
    /// Asks where and saves; returns the folder's name, or nil if nothing is being saved.
    var onSave: ((FileEntry) -> String?)?
    private var prefetch: [String: Task<Void, Never>] = [:]
    /// The grid keeps its selection in step with what is shown.
    var onShow: ((FileEntry) -> Void)?
    var onClose: (() -> Void)?
    var placeholder: ((String) -> IOSurface?)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.97).cgColor
        appearance = NSAppearance(named: .darkAqua)
        title.font = .boldSystemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingMiddle
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        note.alignment = .right
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingMiddle
        undoButton.bezelStyle = .rounded
        undoButton.isHidden = true
        for v in [title, detail, message, spinner, previous, following, closer,
                  shareButton, saveButton, deleteButton, note, undoButton] as [NSView] { addSubview(v) }
        for (button, action) in [(shareButton, #selector(shareClicked)), (saveButton, #selector(saveClicked)),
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

    private static func button(_ symbol: String, _ name: String) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)!
            .withSymbolConfiguration(.init(pointSize: 22, weight: .medium))!
        let button = NSButton(image: image, target: nil, action: nil)
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = name
        return button
    }

    private static func action(_ symbol: String, _ title: String) -> NSButton {
        let button = NSButton(title: title, image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!,
                              target: nil, action: nil)
        button.bezelStyle = .rounded
        button.imagePosition = .imageLeading
        button.sizeToFit()
        return button
    }

    @objc private func previousClicked() { move(-1) }
    @objc private func deleteClicked() { deleteCurrent() }
    @objc private func undoClicked() { undoDelete() }

    @objc private func saveClicked() {
        guard items.indices.contains(index), let folder = onSave?(items[index]) else { return }
        say("Saving to \(folder)…")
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
    }

    func deleteCurrent() {
        guard isOpen, items.indices.contains(index) else { return }
        let e = items[index]
        guard deleting.insert(e.id).inserted else { return }
        Task {
            let trashId = await onDelete?(e)
            deleting.remove(e.id)
            guard isOpen else { return }
            guard let trashId, let i = items.firstIndex(where: { $0.id == e.id }) else { return say("Couldn’t delete that file.") }
            let current = items[index].id
            items.remove(at: i)
            guard !items.isEmpty else { return close() }      // the window behind offers Undo
            deleted = (trashId, e, i)
            if current == e.id {
                index = min(i, items.count - 1)
                show()
            } else {
                index = items.firstIndex { $0.id == current } ?? 0
                updatePosition()
            }
            say("Moved “\(e.name)” to Trash", undo: true)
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
        title.stringValue = "\(items[index].name)  —  \(index + 1) of \(items.count)"
        previous.isEnabled = index > 0
        following.isEnabled = index < items.count - 1
    }
    @objc private func nextClicked() { move(1) }
    @objc private func closeClicked() { close() }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    private var contentFrame: NSRect { NSRect(x: 52, y: 52, width: bounds.width - 104, height: max(0, bounds.height - 96)) }

    override func layout() {
        super.layout()
        closer.frame = NSRect(x: bounds.width - 44, y: 10, width: 32, height: 32)
        var right = closer.frame.minX - 12
        for button in [deleteButton, saveButton, shareButton] {
            right -= button.frame.width
            button.setFrameOrigin(NSPoint(x: right, y: 11))
            right -= 4
        }
        title.frame = NSRect(x: 16, y: 10, width: max(0, right - 24), height: 18)
        detail.frame = NSRect(x: 16, y: 29, width: max(0, right - 24), height: 15)
        note.frame = NSRect(x: 52, y: bounds.height - 30, width: max(0, bounds.width - 200), height: 17)
        undoButton.frame = NSRect(x: bounds.width - 136, y: bounds.height - 36, width: 84, height: 28)
        previous.frame = NSRect(x: 8, y: bounds.midY - 22, width: 36, height: 44)
        following.frame = NSRect(x: bounds.width - 44, y: bounds.midY - 22, width: 36, height: 44)
        content?.view.frame = contentFrame
        message.frame = NSRect(x: 40, y: contentFrame.maxY - 60, width: bounds.width - 80, height: 40)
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
        if e.keyCode == 51 || e.keyCode == 117 {      // ⌫, ⌘⌫, ⌦
            if !e.isARepeat { deleteCurrent() }       // holding the key must not sweep through the folder
            return true
        }
        if e.modifierFlags.contains(.command) {
            switch e.charactersIgnoringModifiers {
            case "z" where deleted != nil: undoDelete()
            case "s": saveClicked()
            default: return false
            }
            return true
        }
        switch e.keyCode {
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
        let next: PreviewContent
        let ext = (e.name as NSString).pathExtension.lowercased()
        switch e.kind {
        case _ where e.size == 0: next = IconContent(e, note: "This file is empty.")
        case .image: next = ImageContent(e, context: context, placeholder: placeholder?(e.id), report: report)
        case .video, .audio: next = MediaContent(e, context: context, report: report)
        case _ where ext == "pdf": next = DocumentContent(e, context: context, pdf: true, report: report)
        case .document: next = DocumentContent(e, context: context, pdf: false, report: report)
        case .apk, .archive: next = IconContent(e, note: "No preview for this type.")
        default:
            // Source code, JSON, logs and the like arrive as "other": Quick Look reads anything macOS can.
            next = UTType(filenameExtension: ext)?.conforms(to: .text) == true && e.size < 20_000_000
                ? DocumentContent(e, context: context, pdf: false, report: report)
                : IconContent(e, note: "No preview for this type.")
        }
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
        var parts = [ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file)]
        let date = Date(timeIntervalSince1970: Double(e.modifiedMs) / 1000)
        parts.append(DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short))
        if e.width > 0, e.height > 0 {
            let turned = (5...8).contains(e.orientation)
            parts.append("\(turned ? e.height : e.width) × \(turned ? e.width : e.height)")
        }
        if e.durationMs > 0 { parts.append(String(format: "%d:%02d", e.durationMs / 60_000, e.durationMs / 1000 % 60)) }
        return parts.joined(separator: "  ·  ")
    }
}

/// One file's renderer. `stop` cancels whatever it was loading.
@MainActor
class PreviewContent {
    enum Event { case ready(info: String?), failed(String) }
    typealias Report = @MainActor (Event) -> Void

    let view: NSView
    var loads: Bool { true }
    init(view: NSView) { self.view = view }
    func start() {}
    func stop() {}
}

private final class IconContent: PreviewContent {
    override var loads: Bool { false }
    init(_ e: FileEntry, note: String) {
        let ext = (e.name as NSString).pathExtension
        let image = NSImageView(image: NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data))
        image.imageScaling = .scaleProportionallyDown
        let label = NSTextField(labelWithString: note)
        label.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [image, label])
        stack.orientation = .vertical
        stack.alignment = .centerX
        image.widthAnchor.constraint(equalToConstant: 128).isActive = true
        image.heightAnchor.constraint(equalToConstant: 128).isActive = true
        let box = NSView()
        box.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.centerXAnchor.constraint(equalTo: box.centerXAnchor).isActive = true
        stack.centerYAnchor.constraint(equalTo: box.centerYAnchor).isActive = true
        super.init(view: box)
    }
}

private final class ImageContent: PreviewContent {
    private let entry: FileEntry
    private let context: PreviewContext
    private let report: Report
    private var task: Task<Void, Never>?
    private var stopped = StopFlag()

    final class StopFlag: @unchecked Sendable { var stop = false }

    init(_ e: FileEntry, context: PreviewContext, placeholder: IOSurface?, report: @escaping Report) {
        entry = e
        self.context = context
        self.report = report
        let view = NSView()
        view.wantsLayer = true
        view.layer?.contentsGravity = .resizeAspect
        view.layer?.contents = placeholder       // the grid thumbnail until the original arrives
        super.init(view: view)
    }

    private struct Decoded: @unchecked Sendable {
        let image: CGImage
        let animated: Bool
        let info: String?
    }

    override func start() {
        let e = entry, context = context
        task = Task { [weak self] in
            do {
                let url = try await context.cache.file(for: e, deviceId: context.deviceId, from: context.client)
                let decoded = await Task.detached(priority: .userInitiated) { Self.decode(url) }.value
                guard let self, !Task.isCancelled else { return }
                guard let decoded else { return self.report(.failed("macOS cannot decode this image.")) }
                self.view.layer?.contents = decoded.image
                if decoded.animated { self.animate(url) }
                self.report(.ready(info: decoded.info))
            } catch {
                if !Task.isCancelled { self?.report(.failed("\(error)")) }
            }
        }
    }

    /// Oriented, and no larger than a big screen needs: a 50 MP original would cost 200 MB decoded.
    nonisolated private static func decode(_ url: URL) -> Decoded? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary)
        else { return nil }
        let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
        let animated = CGImageSourceGetCount(source) > 1 && [UTType.gif, .webP, .png].contains { type?.conforms(to: $0) == true }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let tiff = properties?[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        var info: [String] = []
        if let model = tiff?[kCGImagePropertyTIFFModel] as? String { info.append(model) }
        if let f = exif?[kCGImagePropertyExifFNumber] as? Double { info.append(String(format: "ƒ/%.1f", f)) }
        if let t = exif?[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
            info.append(t < 1 ? "1/\(Int((1 / t).rounded())) s" : String(format: "%.1f s", t))
        }
        if let iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { info.append("ISO \(iso)") }
        if animated { info.append("\(CGImageSourceGetCount(source)) frames") }
        return Decoded(image: image, animated: animated, info: info.isEmpty ? nil : info.joined(separator: "  ·  "))
    }

    private func animate(_ url: URL) {
        let flag = stopped, layer = view.layer
        CGAnimateImageAtURLWithBlock(url as CFURL, nil) { _, frame, stop in
            if flag.stop { stop.pointee = true; return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer?.contents = frame
            CATransaction.commit()
        }
    }

    override func stop() {
        stopped.stop = true
        task?.cancel()
    }
}

private final class MediaContent: PreviewContent {
    private let source: PhoneAsset
    private let player: AVPlayer
    private let isVideo: Bool
    private let report: Report
    private var observations: [NSKeyValueObservation] = []
    private var reported = false

    init(_ e: FileEntry, context: PreviewContext, report: @escaping Report) {
        source = PhoneAsset(client: context.client, entry: e)
        player = AVPlayer(playerItem: AVPlayerItem(asset: source.asset))
        isVideo = e.kind == .video
        self.report = report
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        super.init(view: view)
    }

    override func start() {
        let done: @MainActor () -> Void = { [weak self] in
            guard let self, !self.reported else { return }
            self.reported = true
            self.report(.ready(info: nil))
        }
        if let view = view as? AVPlayerView, isVideo {
            observations.append(view.observe(\.isReadyForDisplay, options: [.new]) { v, _ in
                if v.isReadyForDisplay { Task { @MainActor in done() } }
            })
        }
        if let item = player.currentItem {
            let video = isVideo, report = report
            observations.append(item.observe(\.status, options: [.new]) { item, _ in
                let status = item.status, why = item.error?.localizedDescription
                Task { @MainActor in
                    if status == .failed { report(.failed("Cannot play this file: \(why ?? "unsupported format").")) }
                    else if status == .readyToPlay && !video { done() }
                }
            })
        }
        player.isMuted = ProcessInfo.processInfo.environment["ANDMAC_MUTE"] != nil   // dev aid: silent test runs
        player.play()
    }

    override func stop() {
        observations = []
        player.pause()
        source.cancel()
        player.replaceCurrentItem(with: nil)
    }
}

private final class DocumentContent: PreviewContent {
    private let entry: FileEntry
    private let context: PreviewContext
    private let pdf: Bool
    private let report: Report
    private var task: Task<Void, Never>?

    init(_ e: FileEntry, context: PreviewContext, pdf: Bool, report: @escaping Report) {
        entry = e
        self.context = context
        self.pdf = pdf
        self.report = report
        super.init(view: NSView())
    }

    override func start() {
        let e = entry, context = context
        task = Task { [weak self] in
            do {
                let url = try await context.cache.file(for: e, deviceId: context.deviceId, from: context.client)
                guard let self, !Task.isCancelled else { return }
                self.render(url)
            } catch {
                if !Task.isCancelled { self?.report(.failed("\(error)")) }
            }
        }
    }

    private func render(_ url: URL) {
        let child: NSView
        if pdf {
            guard let document = PDFDocument(url: url) else { return report(.failed("This PDF cannot be opened.")) }
            let v = PDFView()
            v.autoScales = true
            v.document = document
            child = v
            report(.ready(info: "\(document.pageCount) pages"))
        } else {
            guard let v = QLPreviewView(frame: view.bounds, style: .normal) else { return report(.failed("Quick Look is unavailable.")) }
            v.previewItem = url as NSURL
            child = v
            report(.ready(info: nil))
        }
        child.frame = view.bounds
        child.autoresizingMask = [.width, .height]
        view.addSubview(child)
    }

    override func stop() {
        task?.cancel()
        view.subviews.compactMap { $0 as? QLPreviewView }.forEach { $0.close() }
    }
}
