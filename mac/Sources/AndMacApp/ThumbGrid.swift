import SwiftUI
import AppKit
import IOSurface
import AndMacCore

/// The browse grid (002): `NSCollectionView` hosted in SwiftUI. Thumbnails go straight from the model to the
/// visible items; SwiftUI is only involved when the listing itself changes.
struct ThumbGrid: NSViewRepresentable {
    @EnvironmentObject var model: AppModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSView {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 134, height: 154)
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 12
        layout.sectionInset = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)

        let grid = GridView()
        grid.collectionViewLayout = layout
        grid.register(ThumbItem.self, forItemWithIdentifier: ThumbItem.reuseId)
        grid.dataSource = context.coordinator
        grid.prefetchDataSource = context.coordinator
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.delegate = context.coordinator
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.registerForDraggedTypes([.fileURL])       // files dropped from Finder are uploaded
        let open = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleClicked(_:)))
        open.numberOfClicksRequired = 2
        open.delaysPrimaryMouseButtonEvents = false
        grid.addGestureRecognizer(open)

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.contentView.postsBoundsChangedNotifications = true
        let overlay = PreviewOverlay(frame: .zero)
        let container = NSView()
        for v in [scroll, overlay] as [NSView] {
            v.autoresizingMask = [.width, .height]
            container.addSubview(v)
        }
        context.coordinator.attach(grid: grid, scroll: scroll, overlay: overlay)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.listingChanged()
    }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewPrefetching, NSCollectionViewDelegate {
        private let model: AppModel
        private weak var grid: NSCollectionView?
        private weak var scroll: NSScrollView?
        private var shownRevision = -1
        private var shownEntries = -1
        private var items: [FileEntry] = []
        private var prefetched = Set<Int>()
        private var lastOffset: CGFloat = 0
        private var forward = true
        private var pending = false
        private var bench: GridBench?
        private weak var overlay: PreviewOverlay?
        private var devSelected = false
        private var devUploaded = false

        init(model: AppModel) { self.model = model }

        func attach(grid: GridView, scroll: NSScrollView, overlay: PreviewOverlay) {
            self.grid = grid; self.scroll = scroll; self.overlay = overlay
            grid.onKey = { [weak self] key in self?.handle(key) ?? false }
            grid.menuForItem = { [weak self] index in self?.menu(at: index) }
            model.selection = { [weak self] in self?.selected ?? [] }
            overlay.placeholder = { [weak self] id in self?.model.image(for: id) }
            overlay.onShow = { [weak self] e in self?.reveal(e) }
            overlay.onClose = { [weak grid] in grid?.window?.makeFirstResponder(grid) }
            NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                                   name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                                   name: NSView.frameDidChangeNotification, object: scroll.contentView)
            model.onThumb = { [weak self] id in self?.refresh(id) }
            if ProcessInfo.processInfo.environment["ANDMAC_BENCH"] != nil {
                bench = GridBench(model: model, scroll: scroll)
            }
        }

        func listingChanged() {
            guard let grid, shownRevision != model.listingRevision || shownEntries != model.entriesRevision else { return }
            shownEntries = model.entriesRevision
            let newFolder = shownRevision != model.listingRevision
            shownRevision = model.listingRevision
            if newFolder { overlay?.close() }
            let selected = Set(grid.selectionIndexPaths.compactMap { $0.item < items.count ? items[$0.item].id : nil })
            items = model.entries
            prefetched = []
            grid.reloadData()
            if newFolder { grid.scroll(.zero); lastOffset = 0 }
            else if !selected.isEmpty {   // the full listing replacing the early page keeps the selection
                grid.selectionIndexPaths = Set(items.indices.filter { selected.contains(items[$0].id) }.map { IndexPath(item: $0, section: 0) })
            }
            selectForDevelopment()
            scheduleViewport()
            if !items.isEmpty { bench?.listingArrived() }
        }

        // MARK: Data source

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: ThumbItem.reuseId, for: indexPath) as! ThumbItem
            let e = items[indexPath.item]
            item.show(e, image: model.image(for: e.id), failed: model.thumbFailed(e.id))
            return item
        }

        // MARK: Prefetch and viewport

        func collectionView(_ collectionView: NSCollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
            prefetched.formUnion(indexPaths.map(\.item)); scheduleViewport()
        }

        func collectionView(_ collectionView: NSCollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
            prefetched.subtract(indexPaths.map(\.item)); scheduleViewport()
        }

        @objc private func boundsChanged() {
            let y = scroll?.contentView.bounds.origin.y ?? 0
            if y != lastOffset { forward = y > lastOffset; lastOffset = y }
            scheduleViewport()
        }

        /// Coalesced, so cells that only flash past during a fast scroll are never requested.
        private func scheduleViewport() {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.pushViewport() }
        }

        private func pushViewport() {
            pending = false
            guard let grid else { return }
            let visible = grid.indexPathsForVisibleItems().map(\.item).filter { $0 < items.count }.sorted()
            guard let first = visible.first, let last = visible.last else { return }
            // One screen ahead in the scroll direction (003), plus whatever AppKit asked to prefetch.
            let screen = visible.count
            let ahead = forward ? Array((last + 1) ..< min(items.count, last + 1 + screen))
                                : Array((max(0, first - screen) ..< first).reversed())
            let extra = prefetched.filter { $0 < items.count && ($0 < first || $0 > last) && !ahead.contains($0) }.sorted()
            model.viewport(visible: visible.map { items[$0] }, ahead: (ahead + extra).map { items[$0] })
        }

        private func refresh(_ id: String) {
            guard let grid else { return }
            for case let item as ThumbItem in grid.visibleItems() where item.entryId == id {
                item.update(image: model.image(for: id), failed: model.thumbFailed(id))
            }
        }

        @objc func doubleClicked(_ g: NSClickGestureRecognizer) {
            guard let grid, let path = grid.indexPathForItem(at: g.location(in: grid)), path.item < items.count else { return }
            activate(items[path.item])
        }

        private func activate(_ e: FileEntry) {
            if e.kind == .directory { model.open(e.id) } else { preview(e) }
        }

        private func preview(_ e: FileEntry) {
            guard let context = model.previewContext else { return }
            overlay?.open(items, at: e, context: context)
        }

        private var selected: [FileEntry] {
            grid?.selectionIndexPaths.map(\.item).sorted().filter { $0 < items.count }.map { items[$0] } ?? []
        }

        // MARK: Drag out and context menu

        func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
            guard indexPath.item < items.count, items[indexPath.item].kind != .directory else { return nil }
            return model.promiser.provider(for: items[indexPath.item])
        }

        func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: NSDraggingInfo,
                            proposedIndexPath proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                            dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
            draggingInfo.draggingSource as? NSCollectionView === collectionView ? [] : .copy
        }

        func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: NSDraggingInfo,
                            indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
            let urls = draggingInfo.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                                   options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            guard !urls.isEmpty else { return false }
            DispatchQueue.main.async { [model] in model.upload(urls) }   // after the drag ends; may open an alert
            return true
        }

        private func menu(at index: IndexPath?) -> NSMenu? {
            guard let grid, let index else { return nil }
            if !grid.selectionIndexPaths.contains(index) {
                grid.deselectAll(nil)
                grid.selectItems(at: [index], scrollPosition: [])
            }
            let menu = NSMenu()
            let copy = NSMenuItem(title: "Copy to…", action: #selector(copyClicked), keyEquivalent: "")
            copy.target = self
            menu.addItem(copy)
            let trash = NSMenuItem(title: "Move to Trash", action: #selector(trashClicked), keyEquivalent: "\u{8}")
            trash.target = self
            menu.addItem(trash)
            return menu
        }

        @objc private func copyClicked() { model.copyToFolder(selected) }
        @objc private func trashClicked() { model.moveToTrash(selected) }

        private var firstSelected: FileEntry? {
            grid?.selectionIndexPaths.map(\.item).min().flatMap { $0 < items.count ? items[$0] : nil }
        }

        private func handle(_ key: GridView.Key) -> Bool {
            guard let e = firstSelected else { return false }
            switch key {
            case .space: if e.kind != .directory { preview(e) }
            case .open: activate(e)
            case .trash: model.moveToTrash(selected)
            }
            return true
        }

        private func reveal(_ e: FileEntry) {
            guard let grid, let i = items.firstIndex(where: { $0.id == e.id }) else { return }
            let path: Set<IndexPath> = [IndexPath(item: i, section: 0)]
            grid.deselectAll(nil)
            grid.selectItems(at: path, scrollPosition: .nearestHorizontalEdge)
        }

        /// Dev aid: ANDMAC_SELECT=<file name> selects it once listed (then ANDMAC_KEYS can press Space).
        private func selectForDevelopment() {
            // ANDMAC_TRASH_VIEW=<seconds> opens the trash sheet then.
            if !devUploaded, let t = ProcessInfo.processInfo.environment["ANDMAC_TRASH_VIEW"].flatMap(Double.init) {
                devUploaded = true
                Timer.scheduledTimer(withTimeInterval: t, repeats: false) { [model] _ in MainActor.assumeIsolated { model.openTrash() } }
            }
            // ANDMAC_UPLOAD=<file> does what dropping it on the grid does, once the folder is listed.
            if !devUploaded, let file = ProcessInfo.processInfo.environment["ANDMAC_UPLOAD"], !model.loading, !items.isEmpty {
                devUploaded = true
                Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [model] _ in
                    MainActor.assumeIsolated { model.upload([URL(fileURLWithPath: file)]) }
                }
            }
            guard !devSelected, let name = ProcessInfo.processInfo.environment["ANDMAC_SELECT"], let grid,
                  !model.loading, let e = items.first(where: { $0.name == name }) else { return }
            devSelected = true
            grid.window?.makeFirstResponder(grid)
            reveal(e)
            if ProcessInfo.processInfo.environment["ANDMAC_COPY_TO"] != nil {   // outside the view update; may open an alert
                Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [model] _ in MainActor.assumeIsolated { model.copyToFolder([e]) } }
            }
            // ANDMAC_DROP=<dir> does what Finder does when the selected item is dropped there.
            if let dir = ProcessInfo.processInfo.environment["ANDMAC_DROP"], let provider = collectionView(
                grid, pasteboardWriterForItemAt: IndexPath(item: items.firstIndex(of: e)!, section: 0)) as? NSFilePromiseProvider {
                let name = model.promiser.filePromiseProvider(provider, fileNameForType: provider.fileType)
                model.promiser.filePromiseProvider(provider, writePromiseTo: URL(fileURLWithPath: dir).appendingPathComponent(name)) {
                    NSLog("drop of %@ (%@): %@", name, provider.fileType, $0.map { "\($0)" } ?? "written")
                }
            }
        }
    }
}

/// The collection view, with Quick Look's keys on top of its own arrow-key selection.
final class GridView: NSCollectionView {
    enum Key { case space, open, trash }
    var onKey: ((Key) -> Bool)?
    var menuForItem: ((IndexPath?) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForItem?(indexPathForItem(at: convert(event.locationInWindow, from: nil)))
    }

    override func keyDown(with event: NSEvent) {
        let key: Key?
        switch event.keyCode {
        case 49: key = .space
        case 36, 76: key = .open
        case 51 where event.modifierFlags.contains(.command): key = .trash      // ⌘⌫, as in Finder
        default: key = nil
        }
        if let key, onKey?(key) == true { return }
        super.keyDown(with: event)
    }
}

/// One cell: aspect-correct T0 placeholder from listing metadata, then the thumbnail in the same rectangle.
final class ThumbItem: NSCollectionViewItem {
    static let reuseId = NSUserInterfaceItemIdentifier("thumb")
    private(set) var entryId = ""
    private var cell: CellView { view as! CellView }

    override func loadView() { view = CellView(frame: NSRect(x: 0, y: 0, width: 134, height: 154)) }

    func show(_ e: FileEntry, image: IOSurface?, failed: Bool) {
        entryId = e.id
        cell.label.stringValue = e.name
        cell.kind = e.kind
        cell.hasThumb = !e.thumbVersion.isEmpty
        cell.aspect = ThumbImage.aspect(of: e)
        update(image: image, failed: failed)
    }

    func update(image: IOSurface?, failed: Bool) { cell.set(image: image, failed: failed) }

    override var isSelected: Bool { didSet { cell.selected = isSelected; cell.needsDisplay = true } }

    final class CellView: NSView {
        let label = NSTextField(labelWithString: "")
        /// The decoded bitmap goes straight into a layer: no second copy inside AppKit or Core Animation.
        private let picture = NSView()
        private var hasImage = false
        private let icon = NSImageView()
        var kind: Andmac_V1_FileKind = .other
        var aspect: CGFloat = 1
        var hasThumb = false
        var selected = false

        override var isFlipped: Bool { true }

        override init(frame: NSRect) {
            super.init(frame: frame)
            picture.wantsLayer = true
            picture.layer?.contentsGravity = .resizeAspect
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.alignment = .center
            label.lineBreakMode = .byTruncatingMiddle
            for v in [picture, icon, label] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        private var box: NSRect { NSRect(x: 0, y: 0, width: bounds.width, height: bounds.width) }

        func set(image: IOSurface?, failed: Bool) {
            picture.layer?.contents = image
            hasImage = image != nil
            let showIcon = image == nil && (kind == .directory || !hasThumb || failed)
            icon.isHidden = !showIcon
            if showIcon {
                icon.image = NSImage(systemSymbolName: TypeIcon.symbol(for: kind), accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 36, weight: .regular))
                icon.contentTintColor = kind == .directory ? .systemBlue : .secondaryLabelColor
            }
            needsDisplay = true
        }

        override func layout() {
            super.layout()
            picture.frame = box
            icon.frame = box
            label.frame = NSRect(x: 0, y: box.maxY + 3, width: bounds.width, height: 16)
        }

        override func draw(_ dirtyRect: NSRect) {
            if selected {
                NSColor.selectedContentBackgroundColor.withAlphaComponent(0.35).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
            }
            guard !hasImage, icon.isHidden else { return }
            var r = box
            if aspect > 1 { r.size.height = box.width / aspect; r.origin.y = (box.height - r.height) / 2 }
            else { r.size.width = box.height * aspect; r.origin.x = (box.width - r.width) / 2 }
            NSColor.gray.withAlphaComponent(0.22).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        }
    }
}
