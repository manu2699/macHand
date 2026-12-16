import AppKit
import IOSurface
import AndMacCore

/// Keys the file views handle themselves, on top of AppKit's own arrow-key selection.
enum FileKey {
    case space, rename, trash, deleteForGood
    /// A delete key held down: swallowed, so it cannot sweep through the folder.
    case held

    init?(_ event: NSEvent) {
        switch event.keyCode {
        case 49: self = .space
        case 36, 76: self = .rename              // Finder: Return renames, ⌘↓ and ⌘O open
        case 51, 117:                                // ⌫ and ⌦
            switch event.modifierFlags.intersection([.command, .shift, .option, .control]) {
            case [] where Prefs.bareDeleteKeyTrashes, .command: self = .trash
            case .shift: self = .deleteForGood
            default: return nil                      // ⌥⌘⌫ and ⇧⌘⌫ belong to the menu
            }
            if event.isARepeat { self = .held }
        default: return nil
        }
    }
}

/// The collection view of the icon and gallery views.
final class GridView: NSCollectionView {
    var onKey: ((FileKey) -> Bool)?
    /// Type-to-select: the letters typed so far.
    var onType: ((String) -> Void)?
    var menuForItem: ((IndexPath?) -> NSMenu?)?
    var onDragEnd: (() -> Void)?
    var onCopy: (() -> Void)?
    /// A plain click on the name of the one selected item.
    var onNameClick: ((IndexPath) -> Void)?
    private let slowClick = ClickToRename()
    private var typed = ""
    private var typedAt: TimeInterval = 0
    private var observers: [NSObjectProtocol] = []

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForItem?(indexPathForItem(at: convert(event.locationInWindow, from: nil)))
    }

    @objc func copy(_ sender: Any?) { onCopy?() }

    /// Where a ⇧-click range starts: the item last clicked on plainly or with ⌘.
    private var anchor: IndexPath?

    /// Every item from `a` to `b` in reading order, across groups.
    private func items(from a: IndexPath, to b: IndexPath) -> Set<IndexPath> {
        let (low, high) = a <= b ? (a, b) : (b, a)
        var found = Set<IndexPath>()
        for section in low.section ... high.section where section < numberOfSections {
            let count = numberOfItems(inSection: section)
            let first = section == low.section ? low.item : 0
            let last = section == high.section ? min(high.item, count - 1) : count - 1
            if first <= last { for i in first ... last { found.insert(IndexPath(item: i, section: section)) } }
        }
        return found
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hit = indexPathForItem(at: point)
        let flags = event.modifierFlags.intersection([.shift, .command])
        // ⇧-click selects from the last clicked item to this one; ⇧⌘-click adds that range to the selection.
        if flags.contains(.shift), let hit, let from = anchor ?? selectionIndexPaths.sorted().first {
            slowClick.cancel()
            window?.makeFirstResponder(self)
            let before = selectionIndexPaths
            let range = items(from: from, to: hit)
            let now = flags.contains(.command) ? before.union(range) : range
            selectionIndexPaths = now
            anchor = from
            let changed = now.symmetricDifference(before)
            if !changed.isEmpty { delegate?.collectionView?(self, didSelectItemsAt: changed) }
            return
        }
        if let hit { anchor = hit }
        let onName = hit.map { selectionIndexPaths == [$0] && window?.firstResponder === self
            && (item(at: $0) as? ThumbItem)?.isName(point, in: self) == true } ?? false
        super.mouseDown(with: event)
        slowClick.clicked(event, onSelectedName: onName) { [weak self] in
            if let hit, self?.selectionIndexPaths == [hit] { self?.onNameClick?(hit) }
        }
    }

    func cancelSlowClick() { slowClick.cancel() }

    override func keyDown(with event: NSEvent) {
        slowClick.cancel()
        if let key = FileKey(event), onKey?(key) == true { return }
        if event.modifierFlags.intersection([.command, .control]).isEmpty, let text = event.characters,
           let first = text.unicodeScalars.first, CharacterSet.alphanumerics.union(.punctuationCharacters).contains(first) {
            typed = event.timestamp - typedAt < 1 ? typed + text : text
            typedAt = event.timestamp
            onType?(typed)
            return
        }
        super.keyDown(with: event)
    }

    // Selection is accent-coloured only while this view has the keyboard, as in Finder.
    var isEmphasized: Bool { window?.isKeyWindow == true && window?.firstResponder === self }

    func redrawSelection() { visibleItems().forEach { ($0 as? ThumbItem)?.redraw() } }

    override func becomeFirstResponder() -> Bool {
        defer { DispatchQueue.main.async { self.redrawSelection() } }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        defer { DispatchQueue.main.async { self.redrawSelection() } }
        return super.resignFirstResponder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.redrawSelection() }
            }
        }
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { super.draggingExited(sender); onDragEnd?() }
    override func draggingEnded(_ sender: NSDraggingInfo) { super.draggingEnded(sender); onDragEnd?() }
}

/// Finder's accent ring around a folder that files are being dragged into.
final class DropRing: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: Space.xxs, dy: Space.xxs), xRadius: Radius.medium, yRadius: Radius.medium)
        path.lineWidth = 3
        Theme.NS.accent.setStroke()
        path.stroke()
    }
}

/// One cell: aspect-correct placeholder from listing metadata, then the thumbnail in the same rectangle.
/// Small cells (the gallery's filmstrip) show the picture only.
final class ThumbItem: NSCollectionViewItem {
    static let reuseId = NSUserInterfaceItemIdentifier("thumb")
    private(set) var entryId = ""
    private var cell: CellView { view as! CellView }
    private var compactGlyph: Bool { view.bounds.height < Metric.gridCell.height }

    override func loadView() { view = CellView(frame: NSRect(origin: .zero, size: Metric.gridCell)) }

    func show(_ e: FileEntry, image: IOSurface?, failed: Bool, onMac: Bool) {
        entryId = e.id
        cell.name = e.name
        cell.toolTip = e.name
        cell.fallback = FileIcon.glyph(for: e, pointSize: compactGlyph ? 20 : 32)
        cell.tintsIcon = e.kind != .directory
        cell.hasThumb = !e.thumbVersion.isEmpty
        cell.aspect = ThumbImage.aspect(of: e)
        cell.isVideo = e.kind == .video
        cell.durationText = e.kind == .video && e.durationMs > 0 ? Format.clock(ms: e.durationMs) : ""
        cell.setAccessibilityLabel("\(e.name), \(FileIcon.kind(of: e))")
        mark(onMac)
        update(image: image, failed: failed)
    }

    func update(image: IOSurface?, failed: Bool) { cell.set(image: image, failed: failed) }
    func mark(_ onMac: Bool) { cell.badge.isHidden = !onMac }
    func redraw() { cell.restyle() }

    override var isSelected: Bool { didSet { cell.selected = isSelected } }
    override var highlightState: NSCollectionViewItem.HighlightState {
        didSet {
            cell.selected = highlightState == .forSelection || highlightState == .asDropTarget
                || (highlightState != .forDeselection && isSelected)
        }
    }

    /// Where the name is, in the collection view's coordinates; nil in the filmstrip, which shows none.
    func nameFrame(in view: NSView) -> NSRect? { cell.nameFrame.map { cell.convert($0, to: view) } }
    func isName(_ point: NSPoint, in view: NSView) -> Bool { nameFrame(in: view)?.contains(point) ?? false }

    /// Finder's icon view: picture or file icon, name underneath (two lines, middle truncated), a grey
    /// plate behind a selected icon and an accent pill behind its name.
    final class CellView: NSView {
        private let label = NSTextField(wrappingLabelWithString: "")
        /// The decoded bitmap goes straight into a layer: no second copy inside AppKit or Core Animation.
        private let picture = NSView()
        private var hasImage = false
        private let icon = NSImageView()
        /// "A copy of this file is on this Mac."
        let badge = NSImageView()
        var fallback: NSImage?
        var aspect: CGFloat = 1
        var hasThumb = false
        var tintsIcon = false
        /// Small cells have no name, so a video says what it is.
        var isVideo = false { didSet { needsLayout = true } }
        private let play = NSImageView()
        /// Videos say how long they are, bottom left on the picture.
        private let duration = NSTextField(labelWithString: "")
        var durationText = "" { didSet { if durationText != oldValue { duration.stringValue = durationText; needsLayout = true } } }
        var name = "" { didSet { if name != oldValue { fittedFor = 0; needsLayout = true } } }
        private var fittedFor: CGFloat = 0
        var selected = false { didSet { restyle() } }

        override var isFlipped: Bool { true }
        private var compact: Bool { bounds.height < Metric.gridCell.height }
        var nameFrame: NSRect? { compact ? nil : label.frame }
        private var emphasized: Bool { (superview as? GridView)?.isEmphasized ?? false }

        override init(frame: NSRect) {
            super.init(frame: frame)
            picture.wantsLayer = true
            picture.layer?.contentsGravity = .resizeAspectFill
            icon.imageScaling = .scaleProportionallyUpOrDown
            label.font = Fonts.label
            label.alignment = .center
            label.isSelectable = false
            label.maximumNumberOfLines = 2
            label.cell?.truncatesLastVisibleLine = true
            badge.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "On this Mac")?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold)
                    .applying(.init(paletteColors: [.white, Theme.NS.success])))
            badge.toolTip = "A copy of this file is on this Mac"
            badge.isHidden = true
            play.image = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: "Video")?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold)
                    .applying(.init(paletteColors: [.white, NSColor.black.withAlphaComponent(0.5)])))
            duration.font = Theme.NSFonts.duration
            duration.textColor = Theme.NS.onScrim
            duration.alignment = .center
            duration.wantsLayer = true
            duration.layer?.backgroundColor = Theme.NS.scrim.cgColor
            duration.layer?.cornerRadius = Theme.Radius.pill
            for v in [picture, icon, label, badge, play, duration] as [NSView] { addSubview(v) }
            setAccessibilityElement(true)
            setAccessibilityRole(.image)
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        private var box: NSRect {
            if compact { return bounds.insetBy(dx: Space.xxs, dy: Space.xxs) }
            return NSRect(x: (bounds.width - Metric.gridIcon) / 2, y: 6, width: Metric.gridIcon, height: Metric.gridIcon)
        }

        func set(image: IOSurface?, failed: Bool) {
            picture.layer?.contents = image
            hasImage = image != nil
            let showIcon = image == nil && (!hasThumb || failed)
            icon.isHidden = !showIcon
            icon.image = showIcon ? fallback : nil
            icon.contentTintColor = tintsIcon ? Theme.NS.iconGrey : nil
            needsDisplay = true
        }

        func restyle() {
            label.textColor = selected && !compact && emphasized ? Theme.NS.onAccent : Theme.NS.text
            needsDisplay = true
        }

        override func layout() {
            super.layout()
            let inner = box
            picture.frame = inner
            picture.layer?.cornerRadius = Theme.Radius.thumb
            picture.layer?.masksToBounds = true
            icon.frame = compact ? inner.insetBy(dx: Space.xs, dy: Space.xs) : box.insetBy(dx: 28, dy: 28)
            badge.frame = NSRect(x: box.maxX - 20, y: box.maxY - 20, width: 16, height: 16)
            play.frame = NSRect(x: box.minX + 4, y: box.maxY - 20, width: 16, height: 16)
            play.isHidden = !(compact && isVideo)
            duration.sizeToFit()
            let dw = duration.frame.width + 8
            duration.frame = NSRect(x: box.minX + 4, y: box.maxY - 20, width: dw, height: 16)
            duration.isHidden = compact || durationText.isEmpty
            label.isHidden = compact
            label.frame = NSRect(x: 0, y: box.maxY + 6, width: bounds.width, height: 32)
            if !compact, fittedFor != label.frame.width {
                fittedFor = label.frame.width
                label.stringValue = Self.fit(name, width: label.frame.width - Space.xs)
            }
            needsDisplay = true
        }

        /// Two lines at most, losing characters from the middle so the start and the extension stay.
        static func fit(_ name: String, width: CGFloat) -> String {
            let attributes: [NSAttributedString.Key: Any] = [.font: Fonts.label]
            let line = ("Ag" as NSString).size(withAttributes: attributes).height
            func fits(_ s: String) -> Bool {
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byWordWrapping
                let r = (s as NSString).boundingRect(with: NSSize(width: width - Space.xs, height: 1000), options: [.usesLineFragmentOrigin],
                                                     attributes: attributes.merging([.paragraphStyle: style]) { a, _ in a })
                return r.height <= line * 2.5 && r.width <= width
            }
            if fits(name) { return name }
            let c = Array(name)
            var low = 4, high = c.count - 1
            while low < high {
                let keep = (low + high + 1) / 2
                let tail = max(keep / 2, 2)
                if fits(String(c.prefix(keep - tail)) + "…" + String(c.suffix(tail))) { low = keep } else { high = keep - 1 }
            }
            let tail = max(low / 2, 2)
            return String(c.prefix(low - tail)) + "…" + String(c.suffix(tail))
        }

        override func draw(_ dirtyRect: NSRect) {
            if selected {
                // 3 pt accent outline 2 pt outside the picture (forest in light, amber in dark), name in an accent pill.
                let tone = emphasized ? Theme.NS.accent : Theme.NS.selectionInactive
                let ring = NSBezierPath(roundedRect: box.insetBy(dx: -3.5, dy: -3.5), xRadius: Theme.Radius.thumb + 3.5, yRadius: Theme.Radius.thumb + 3.5)
                ring.lineWidth = 3
                tone.setStroke()
                ring.stroke()
                if !compact {
                    let text = label.attributedStringValue.boundingRect(
                        with: NSSize(width: label.frame.width - Space.xs, height: 32), options: [.usesLineFragmentOrigin])
                    let width = min(label.frame.width, ceil(text.width) + 12)
                    let pill = NSRect(x: bounds.midX - width / 2, y: label.frame.minY - 1,
                                      width: width, height: text.height > 20 ? 32 : 17)
                    tone.setFill()
                    NSBezierPath(roundedRect: pill, xRadius: Theme.Radius.pill, yRadius: Theme.Radius.pill).fill()
                }
            }
            guard !hasImage else { return }
            var r = box
            if icon.isHidden {
                let side = r.width
                if aspect > 1 { r.size.height = side / aspect; r.origin.y += (side - r.height) / 2 }
                else { r.size.width = side * aspect; r.origin.x += (side - r.width) / 2 }
            }
            Theme.NS.thumbs[abs(name.hashValue) % Theme.NS.thumbs.count].setFill()
            NSBezierPath(roundedRect: r, xRadius: Theme.Radius.thumb, yRadius: Theme.Radius.thumb).fill()
        }
    }
}

/// The title above a group; it stays at the top while its items scroll past.
final class GroupHeader: NSView, NSCollectionViewElement {
    static let reuseId = NSUserInterfaceItemIdentifier("group")
    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = Fonts.title
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ title: String, count: Int) {
        let text = NSMutableAttributedString(string: title, attributes: [.font: Fonts.title, .foregroundColor: Theme.NS.text])
        text.append(NSAttributedString(string: "  \(count.formatted())",
                                       attributes: [.font: Fonts.caption, .foregroundColor: Theme.NS.textSecondary]))
        label.attributedStringValue = text
        setAccessibilityLabel("\(title), \(Format.count(count, "item"))")
    }

    override func layout() {
        super.layout()
        label.frame = NSRect(x: Space.l, y: (bounds.height - 20) / 2, width: max(0, bounds.width - Space.xl * 2), height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.NS.windowGlass.setFill()
        bounds.fill()
    }
}
