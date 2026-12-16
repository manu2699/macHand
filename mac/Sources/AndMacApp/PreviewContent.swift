import AppKit
import AVKit
import ImageIO
import PDFKit
import Quartz
import UniformTypeIdentifiers
import AndMacCore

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

    /// The renderer for this file. `autoplay` is for the popup; the gallery waits for a click.
    static func make(_ e: FileEntry, context: PreviewContext, placeholder: IOSurface?, autoplay: Bool,
                     report: @escaping Report) -> PreviewContent {
        let ext = (e.name as NSString).pathExtension.lowercased()
        switch e.kind {
        case .directory: return IconContent(e, note: "Folder")
        case _ where e.size == 0: return IconContent(e, note: "This file is empty.")
        case .image: return ImageContent(e, context: context, placeholder: placeholder, report: report)
        case .video, .audio: return MediaContent(e, context: context, autoplay: autoplay, report: report)
        case _ where ext == "pdf": return DocumentContent(e, context: context, pdf: true, report: report)
        case .document: return DocumentContent(e, context: context, pdf: false, report: report)
        case .apk, .archive: return IconContent(e, note: "No preview for this type.")
        default:
            // Source code, JSON, logs and the like arrive as "other": Quick Look reads anything macOS can.
            return UTType(filenameExtension: ext)?.conforms(to: .text) == true && e.size < 20_000_000
                ? DocumentContent(e, context: context, pdf: false, report: report)
                : IconContent(e, note: "No preview for this type.")
        }
    }
}

/// A large file icon with its name and a line of explanation.
private func iconStack(_ e: FileEntry, note: String) -> NSView {
    let image = NSImageView(image: FileIcon.image(for: e))
    image.imageScaling = .scaleProportionallyUpOrDown
    let title = NSTextField(labelWithString: e.name)
    title.font = Fonts.title
    title.lineBreakMode = .byTruncatingMiddle
    let label = NSTextField(labelWithString: note)
    label.textColor = Theme.NS.textSecondary
    let stack = NSStackView(views: [image, title, label])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = Space.s
    let box = NSView()
    box.addSubview(stack)
    stack.translatesAutoresizingMaskIntoConstraints = false
    title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    NSLayoutConstraint.activate([
        image.widthAnchor.constraint(equalToConstant: Metric.previewIcon),
        image.heightAnchor.constraint(equalToConstant: Metric.previewIcon),
        title.widthAnchor.constraint(lessThanOrEqualTo: box.widthAnchor, constant: -Space.xl),
        stack.centerXAnchor.constraint(equalTo: box.centerXAnchor),
        stack.centerYAnchor.constraint(equalTo: box.centerYAnchor),
    ])
    return box
}

private final class IconContent: PreviewContent {
    override var loads: Bool { false }
    init(_ e: FileEntry, note: String) { super.init(view: iconStack(e, note: note)) }
}

private final class ImageContent: PreviewContent {
    private let entry: FileEntry
    private let context: PreviewContext
    private let report: Report
    private var task: Task<Void, Never>?
    private var stopped = StopFlag()
    private let zoom = ZoomView()

    final class StopFlag: @unchecked Sendable { var stop = false }

    init(_ e: FileEntry, context: PreviewContext, placeholder: IOSurface?, report: @escaping Report) {
        entry = e
        self.context = context
        self.report = report
        zoom.imageLayer?.contents = placeholder       // the grid thumbnail until the original arrives
        super.init(view: zoom)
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
                self.zoom.imageLayer?.contents = decoded.image
                if decoded.animated { self.animate(url) }
                self.report(.ready(info: decoded.info))
            } catch {
                if !Task.isCancelled { self?.report(.failed(Plain.message(error))) }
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
        let flag = stopped, layer = zoom.imageLayer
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
    private let playerView = AVPlayerView()
    private let controls: MediaControls
    private let isVideo: Bool
    private let autoplay: Bool
    private let report: Report
    private var observations: [NSKeyValueObservation] = []
    private var reported = false
    private let entry: FileEntry
    private let context: PreviewContext

    init(_ e: FileEntry, context: PreviewContext, autoplay: Bool, report: @escaping Report) {
        entry = e
        self.context = context
        source = PhoneAsset(client: context.client, entry: e)
        player = AVPlayer(playerItem: AVPlayerItem(asset: source.asset))
        isVideo = e.kind == .video
        self.autoplay = autoplay
        self.report = report
        controls = MediaControls(player: player, duration: TimeInterval(e.durationMs) / 1000)
        playerView.controlsStyle = .none        // the bar is ours (MediaControls)
        playerView.player = player
        let stage = MediaStage(picture: isVideo ? playerView : iconStack(e, note: "Audio"), controls: controls)
        if isVideo {
            // A click on the picture plays or pauses, as in Quick Look.
            playerView.addGestureRecognizer(NSClickGestureRecognizer(target: controls, action: #selector(MediaControls.togglePlay)))
        }
        super.init(view: stage)
    }

    /// macOS has no decoder for some containers (decision 002 names libmpv, which is not bundled): say so and
    /// offer an app that can.
    private func cannotPlay(_ why: String?) {
        let type = (entry.name as NSString).pathExtension.lowercased()
        let reason = type.isEmpty ? "macOS can’t play this file." : "macOS can’t play this .\(type) file."
        let app = Handoff.player(for: entry)
        let fallback = CannotPlayView(entry, note: reason, app: app.map(Handoff.name)) { [weak self] chooses in
            guard let self, let app = chooses ? Handoff.chooseApp() : app else { return }
            self.context.openExternally(self.entry, app)
        }
        player.pause()
        view.subviews.forEach { $0.removeFromSuperview() }
        fallback.frame = view.bounds
        fallback.autoresizingMask = [.width, .height]
        view.addSubview(fallback)
        if ProcessInfo.processInfo.environment["ANDMAC_DRIVE"] != nil {
            print("CANNOTPLAY \(entry.name) app=\(app?.lastPathComponent ?? "-") \(why ?? "")"); fflush(stdout)
        }
        report(.ready(info: reason))
    }

    /// The picture (or, for sound, the file's icon) with the transport bar floating over its bottom edge.
    private final class MediaStage: NSView {
        private let picture: NSView
        private let controls: MediaControls
        init(picture: NSView, controls: MediaControls) {
            self.picture = picture
            self.controls = controls
            super.init(frame: .zero)
            addSubview(picture)
            addSubview(controls)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func layout() {
            super.layout()
            let width = min(bounds.width - Space.l * 2, Metric.textColumn + Space.xxl * 4)
            controls.frame = NSRect(x: (bounds.width - width) / 2, y: Space.m, width: max(0, width), height: MediaControls.height)
            picture.frame = picture is AVPlayerView
                ? bounds
                : NSRect(x: 0, y: controls.frame.maxY + Space.l, width: bounds.width,
                         height: max(0, bounds.height - controls.frame.maxY - Space.l))
        }
    }

    override func start() {
        let done: @MainActor () -> Void = { [weak self] in
            guard let self, !self.reported else { return }
            self.reported = true
            self.report(.ready(info: nil))
        }
        if isVideo {
            observations.append(playerView.observe(\.isReadyForDisplay, options: [.new]) { v, _ in
                if v.isReadyForDisplay { Task { @MainActor in done() } }
            })
        }
        if let item = player.currentItem {
            let video = isVideo
            observations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
                let status = item.status, why = item.error?.localizedDescription
                Task { @MainActor in
                    if status == .failed { self?.cannotPlay(why) }
                    else if status == .readyToPlay && !video { done() }
                }
            })
        }
        player.isMuted = ProcessInfo.processInfo.environment["ANDMAC_MUTE"] != nil   // dev aid: silent test runs
        if autoplay { player.play() }
    }

    override func stop() {
        observations = []
        controls.stop()
        player.pause()
        source.cancel()
        player.replaceCurrentItem(with: nil)
    }
}

/// An icon, why there is no picture, and the ways to play it elsewhere.
private final class CannotPlayView: NSView {
    private let chosen: (Bool) -> Void

    init(_ e: FileEntry, note: String, app: String?, chosen: @escaping (Bool) -> Void) {
        self.chosen = chosen
        super.init(frame: .zero)
        var buttons: [NSView] = []
        if let app {
            let open = NSButton(title: "Open in \(app)", target: self, action: #selector(openClicked))
            open.keyEquivalent = "\r"
            buttons.append(open)
        }
        buttons.append(NSButton(title: "Choose App…", target: self, action: #selector(chooseClicked)))
        let row = NSStackView(views: buttons)
        let stack = NSStackView(views: [iconStack(e, note: note), row])
        stack.orientation = .vertical
        stack.spacing = Space.m
        let art = stack.views[0]
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            art.widthAnchor.constraint(equalTo: widthAnchor, constant: -Space.xl),
            art.heightAnchor.constraint(equalToConstant: Metric.previewIcon + Space.xxl * 3),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func openClicked() { chosen(false) }
    @objc private func chooseClicked() { chosen(true) }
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
                if !Task.isCancelled { self?.report(.failed(Plain.message(error))) }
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
