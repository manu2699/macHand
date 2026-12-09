import AppKit
import IOSurface
import AndMacCore

/// Icons, list, or gallery (a large preview over a filmstrip), plus the drop ring.
final class BrowserContainer: NSView {
    private let scroll: NSScrollView
    private let tableScroll: NSScrollView
    let gallery = GalleryPane()
    private let separator = NSBox()
    let ring = DropRing()

    var mode: AppModel.ViewMode = .icons { didSet { needsLayout = true } }

    /// The gallery's large picture or document may hold the keyboard; delete keys still reach the selection.
    var onKey: ((FileKey) -> Bool)?
    override func keyDown(with event: NSEvent) {
        if let key = FileKey(event), key != .space, key != .rename, onKey?(key) == true { return }
        super.keyDown(with: event)
    }

    init(scroll: NSScrollView, tableScroll: NSScrollView) {
        self.scroll = scroll
        self.tableScroll = tableScroll
        super.init(frame: .zero)
        separator.boxType = .separator
        ring.isHidden = true
        for v in [scroll, tableScroll, gallery, separator, ring] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        // The strip is one row of cells, its insets and room for the scroller.
        let strip = Metric.filmCell.height + Space.s * 2 + Space.l
        let isGallery = mode == .gallery
        gallery.isHidden = !isGallery
        separator.isHidden = !isGallery
        tableScroll.frame = bounds
        scroll.frame = isGallery ? NSRect(x: 0, y: 0, width: bounds.width, height: strip) : bounds
        separator.frame = NSRect(x: 0, y: strip, width: bounds.width, height: 1)
        gallery.frame = NSRect(x: 0, y: strip + 1, width: bounds.width, height: max(0, bounds.height - strip - 1))
        ring.frame = bounds
    }
}

/// The large half of the gallery view: the selected file, its name and details.
@MainActor
final class GalleryPane: NSView {
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private var content: PreviewContent?
    private var shownId = ""
    private var pending: Task<Void, Never>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        name.font = Theme.NSFonts.bodyStrong
        name.textColor = Theme.NS.text
        name.alignment = .center
        name.lineBreakMode = .byTruncatingMiddle
        detail.font = Theme.NSFonts.meta
        detail.textColor = Theme.NS.textSecondary
        detail.alignment = .center
        detail.lineBreakMode = .byTruncatingTail
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for v in [name, detail, spinner] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    private var contentFrame: NSRect {
        NSRect(x: Space.xl, y: Space.l, width: max(0, bounds.width - Space.xl * 2), height: max(0, bounds.height - Space.l - 56))
    }

    override func layout() {
        super.layout()
        content?.view.frame = contentFrame
        name.frame = NSRect(x: Space.l, y: contentFrame.maxY + Space.s, width: max(0, bounds.width - Space.l * 2), height: 18)
        detail.frame = NSRect(x: Space.l, y: name.frame.maxY + Space.xxs, width: name.frame.width, height: 15)
        spinner.frame = NSRect(x: bounds.midX - 8, y: contentFrame.midY - 8, width: 16, height: 16)
    }

    func show(_ e: FileEntry?, context: PreviewContext?, placeholder: IOSurface?) {
        guard e?.id ?? "" != shownId else { return }
        shownId = e?.id ?? ""
        pending?.cancel()
        content?.stop()
        content?.view.removeFromSuperview()
        content = nil
        spinner.stopAnimation(nil)
        name.stringValue = e?.name ?? ""
        detail.stringValue = e.map(PreviewOverlay.describe) ?? ""
        guard let e, let context else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)     // arrowing past a file must not fetch it
            guard let self, !Task.isCancelled else { return }
            let next = PreviewContent.make(e, context: context, placeholder: placeholder, autoplay: false) { [weak self] event in
                guard let self, self.shownId == e.id else { return }
                self.spinner.stopAnimation(nil)
                switch event {
                case .ready(let info): if let info { self.detail.stringValue = PreviewOverlay.describe(e) + "  ·  " + info }
                case .failed(let why): self.detail.stringValue = why
                }
            }
            self.content = next
            next.view.frame = self.contentFrame
            self.addSubview(next.view, positioned: .below, relativeTo: self.spinner)
            if next.loads { self.spinner.startAnimation(nil) }
            next.start()
        }
    }
}
