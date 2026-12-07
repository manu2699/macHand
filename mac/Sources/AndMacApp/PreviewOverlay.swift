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

/// Quick Look-style overlay (CLAUDE.md "Preview"): Space opens, arrows move between files, Space or Esc
/// closes. Images are decoded from the original (T3, 003), video and audio stream from the phone, and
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
    private var prefetch: [String: Task<Void, Never>] = [:]
    /// The grid keeps its selection in step with what is shown.
    var onShow: ((FileEntry) -> Void)?
    var onClose: (() -> Void)?
    var placeholder: ((String) -> IOSurface?)?

    var isOpen: Bool { !isHidden }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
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
        for v in [title, detail, message, spinner] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    private var contentFrame: NSRect { NSRect(x: 12, y: 48, width: bounds.width - 24, height: max(0, bounds.height - 60)) }

    override func layout() {
        super.layout()
        title.frame = NSRect(x: 12, y: 8, width: bounds.width - 24, height: 18)
        detail.frame = NSRect(x: 12, y: 27, width: bounds.width - 24, height: 15)
        content?.view.frame = contentFrame
        message.frame = NSRect(x: 40, y: contentFrame.maxY - 60, width: bounds.width - 80, height: 40)
        spinner.frame = NSRect(x: bounds.midX - 16, y: bounds.midY - 16, width: 32, height: 32)
    }

    // Clicks stay in the overlay instead of reaching the grid underneath.
    override func mouseDown(with event: NSEvent) {}

    func open(_ list: [FileEntry], at entry: FileEntry, context: PreviewContext) {
        items = list.filter { $0.kind != .directory }
        guard let i = items.firstIndex(where: { $0.id == entry.id }) else { return }
        self.context = context
        index = i
        isHidden = false
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, self.isOpen, e.window === self.window else { return e }
                return self.handle(e) ? nil : e
            }
        }
        window?.makeFirstResponder(self)
        show()
    }

    override var acceptsFirstResponder: Bool { true }

    private func handle(_ e: NSEvent) -> Bool {
        if e.modifierFlags.contains(.command) { return false }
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
        show()
    }

    func close() {
        guard isOpen else { return }
        clear()
        prefetch.values.forEach { $0.cancel() }
        prefetch = [:]
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isHidden = true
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
        let e = items[index]
        title.stringValue = "\(e.name)  —  \(index + 1) of \(items.count)"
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
