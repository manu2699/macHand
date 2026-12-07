import SwiftUI
import AppKit
import IOSurface
import AndMacCore

/// The folder contents, as icons or as a list like Finder (002: `NSCollectionView` / `NSTableView` hosted in
/// SwiftUI). Thumbnails go straight from the model to the visible items; SwiftUI is only involved when the
/// listing, sort or view changes.
struct ThumbGrid: NSViewRepresentable {
    @EnvironmentObject var model: AppModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSView {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = ThumbItem.size
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 12
        layout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)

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
        let table = FileTable()
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.rowDoubleClicked)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.registerForDraggedTypes([.fileURL])
        let tableScroll = NSScrollView()
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.contentView.postsBoundsChangedNotifications = true

        let container = NSView()
        for v in [scroll, tableScroll] as [NSView] {
            v.autoresizingMask = [.width, .height]
            container.addSubview(v)
        }
        context.coordinator.attach(grid: grid, scroll: scroll, table: table, tableScroll: tableScroll)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.show(model.viewMode)
        context.coordinator.listingChanged()
    }

    /// Losing the phone takes this view away; the preview popup must go with it.
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.overlay.close() }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewPrefetching, NSCollectionViewDelegate,
        NSTableViewDataSource, NSTableViewDelegate {
        private let model: AppModel
        private weak var grid: NSCollectionView?
        private weak var scroll: NSScrollView?
        private weak var table: FileTable?
        private weak var tableScroll: NSScrollView?
        private var mode: AppModel.ViewMode?
        private var shownRevision = -1
        private var shownEntries = -1
        private var items: [FileEntry] = []
        private var prefetched = Set<Int>()
        private var lastOffset: CGFloat = 0
        private var forward = true
        private var pending = false
        private var bench: GridBench?
        let overlay = PreviewOverlay(frame: .zero)
        private var devSelected = false
        private var devUploaded = false

        init(model: AppModel) { self.model = model }

        func attach(grid: GridView, scroll: NSScrollView, table: FileTable, tableScroll: NSScrollView) {
            self.grid = grid; self.scroll = scroll
            self.table = table; self.tableScroll = tableScroll
            grid.onKey = { [weak self] key in self?.handle(key) ?? false }
            grid.menuForItem = { [weak self] index in self?.menu(at: index?.item) }
            table.onKey = { [weak self] key in self?.handle(key) ?? false }
            table.menuForRow = { [weak self] row in self?.menu(at: row) }
            model.selection = { [weak self] in self?.selected ?? [] }
            model.quickLook = { [weak self] in if let e = self?.firstSelected, e.kind != .directory { self?.preview(e) } }
            model.openSelection = { [weak self] in if let e = self?.firstSelected { self?.activate(e) } }
            NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                                   name: NSView.boundsDidChangeNotification, object: tableScroll.contentView)
            overlay.placeholder = { [weak self] id in self?.model.image(for: id) }
            overlay.onShow = { [weak self] e in self?.reveal(e) }
            overlay.onClose = { [weak self] in self?.focus() }
            overlay.onDelete = { [weak self] e in await self?.model.trash([e]).first }
            overlay.onRestore = { [weak self] id in await self?.model.putBack([id]) ?? false }
            overlay.onSave = { [weak self] e in self?.model.copyToFolder([e], quietly: true) }
            model.deleteInPreview = { [weak self] in
                guard let overlay = self?.overlay, overlay.isOpen else { return false }
                overlay.deleteCurrent()
                return true
            }
            model.closePreview = { [weak self] in
                guard let overlay = self?.overlay, overlay.isOpen else { return false }
                overlay.close()
                return true
            }
            NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                                   name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                                   name: NSView.frameDidChangeNotification, object: scroll.contentView)
            model.onThumb = { [weak self] id in self?.refresh(id) }
            if ProcessInfo.processInfo.environment["ANDMAC_BENCH"] != nil {
                bench = GridBench(model: model, scroll: scroll)
            }
        }

        private func focus() {
            let view: NSView? = mode == .list ? table : grid
            view?.window?.makeFirstResponder(view)
        }

        func show(_ new: AppModel.ViewMode) {
            guard new != mode else { return }
            let keep = Set(selected.map(\.id))
            mode = new
            scroll?.isHidden = new != .icons
            tableScroll?.isHidden = new != .list
            reload()
            select(keep)
            scheduleViewport()
        }

        /// Both, always: AppKit may lay out the hidden view too, and it must not remember an older listing.
        private func reload() {
            table?.reloadData()
            grid?.reloadData()
        }

        private func select(_ ids: Set<String>) {
            let indices = items.indices.filter { ids.contains(items[$0].id) }
            if mode == .list {
                table?.selectRowIndexes(IndexSet(indices), byExtendingSelection: false)
            } else {
                grid?.deselectAll(nil)
                grid?.selectionIndexPaths = Set(indices.map { IndexPath(item: $0, section: 0) })
            }
            selectionChanged()
        }

        func listingChanged() {
            table?.markSort(model.sort, ascending: model.ascending)
            guard let grid, shownRevision != model.listingRevision || shownEntries != model.entriesRevision else { return }
            shownEntries = model.entriesRevision
            let newFolder = shownRevision != model.listingRevision
            shownRevision = model.listingRevision
            if newFolder { overlay.close() }
            let keep = newFolder ? [] : Set(selected.map(\.id))   // later pages, sort and search keep the selection
            items = model.entries
            prefetched = []
            reload()
            if newFolder { grid.scroll(.zero); table?.scroll(.zero); lastOffset = 0 }
            select(keep)
            // The files can change under an open preview (delete, undo): keep its file highlighted.
            if let e = overlay.current { reveal(e) }
            // Back on the way up: show where we came from.
            if let id = model.cameFrom, let e = items.first(where: { $0.id == id }) {
                model.cameFrom = nil
                reveal(e)
            }
            selectForDevelopment()
            scheduleViewport()
            if !items.isEmpty { bench?.listingArrived() }
        }

        /// Deferred: this can be reached from a SwiftUI view update.
        private func selectionChanged() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let n = self.selectedIndices.count
                if self.model.selectionCount != n { self.model.selectionCount = n }
            }
        }

        func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
        func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }

        // MARK: List view

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, row < items.count, let table = tableView as? FileTable else { return nil }
            let e = items[row]
            return table.cell(column.identifier, for: e, image: model.image(for: e.id))
        }

        func tableViewSelectionDidChange(_ notification: Notification) { selectionChanged() }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let d = tableView.sortDescriptors.first, let key = d.key.flatMap(AppModel.Sort.init(rawValue:)) else { return }
            model.sort(by: key, ascending: d.ascending)
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard row < items.count, items[row].kind != .directory else { return nil }
            return model.promiser.provider(for: items[row])
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation: NSTableView.DropOperation) -> NSDragOperation {
            if info.draggingSource as? NSTableView === tableView { return [] }
            tableView.setDropRow(-1, dropOperation: .on)       // into the folder, not between rows
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool { accept(info) }

        @objc func rowDoubleClicked() {
            guard let row = table?.clickedRow, row >= 0, row < items.count else { return }
            activate(items[row])
        }

        // MARK: Data source

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: ThumbItem.reuseId, for: indexPath) as! ThumbItem
            guard indexPath.item < items.count else { return item }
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
            let y = (mode == .list ? tableScroll : scroll)?.contentView.bounds.origin.y ?? 0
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
            let showing: [Int]
            if mode == .list, let table {
                let rows = table.rows(in: table.visibleRect)
                showing = Array(rows.location ..< rows.location + rows.length)
            } else {
                showing = grid.indexPathsForVisibleItems().map(\.item)
            }
            let visible = showing.filter { $0 < items.count }.sorted()
            guard let first = visible.first, let last = visible.last else { return }
            // One screen ahead in the scroll direction (003), plus whatever AppKit asked to prefetch.
            let screen = visible.count
            let ahead = forward ? Array((last + 1) ..< min(items.count, last + 1 + screen))
                                : Array((max(0, first - screen) ..< first).reversed())
            let extra = prefetched.filter { $0 < items.count && ($0 < first || $0 > last) && !ahead.contains($0) }.sorted()
            model.viewport(visible: visible.map { items[$0] }, ahead: (ahead + extra).map { items[$0] })
        }

        private func refresh(_ id: String) {
            if mode == .list {
                table?.setImage(model.image(for: id), for: id)
                return
            }
            for case let item as ThumbItem in grid?.visibleItems() ?? [] where item.entryId == id {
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
            guard let window = grid?.window else { return }
            overlay.open(items, at: e, context: context, over: window)
        }

        private var selectedIndices: [Int] {
            let all = mode == .list ? Array(table?.selectedRowIndexes ?? [])
                                    : grid?.selectionIndexPaths.map(\.item) ?? []
            return all.filter { $0 < items.count }.sorted()
        }

        private var selected: [FileEntry] { selectedIndices.map { items[$0] } }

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
                            indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool { accept(draggingInfo) }

        private func accept(_ info: NSDraggingInfo) -> Bool {
            let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                           options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            guard !urls.isEmpty else { return false }
            DispatchQueue.main.async { [model] in model.upload(urls) }   // after the drag ends; may open an alert
            return true
        }

        /// Right-click: on an item, what can be done with it; on empty space, with the folder.
        private func menu(at index: Int?) -> NSMenu {
            let menu = NSMenu()
            func add(_ title: String, _ symbol: String, _ action: Selector) {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                menu.addItem(item)
            }
            guard let index, index >= 0, index < items.count else {
                add("Add Files from Mac…", "plus", #selector(addClicked))
                add("Refresh", "arrow.clockwise", #selector(refreshClicked))
                return menu
            }
            if !selectedIndices.contains(index) { select([items[index].id]) }
            add("Open", "arrow.up.forward.square", #selector(openClicked))
            if items[index].kind != .directory {
                add("Quick Look", "eye", #selector(lookClicked))
                menu.addItem(.separator())
                add("Save to Mac…", "square.and.arrow.down", #selector(copyClicked))
                menu.addItem(.separator())
                add("Move to Trash", "trash", #selector(trashClicked))
            }
            return menu
        }

        @objc private func openClicked() { if let e = firstSelected { activate(e) } }
        @objc private func lookClicked() { model.quickLook() }
        @objc private func addClicked() { model.chooseUpload() }
        @objc private func refreshClicked() { model.refresh() }
        @objc private func copyClicked() { model.copyToFolder(selected) }
        @objc private func trashClicked() { model.moveToTrash(selected) }

        private var firstSelected: FileEntry? { selectedIndices.first.map { items[$0] } }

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
            guard let i = items.firstIndex(where: { $0.id == e.id }) else { return }
            select([e.id])
            if mode == .list { table?.scrollRowToVisible(i) }
            else { grid?.scrollToItems(at: [IndexPath(item: i, section: 0)], scrollPosition: .nearestHorizontalEdge) }
        }

        /// Dev aid: ANDMAC_SELECT=<file name> selects it once listed (then ANDMAC_KEYS can press Space).
        private func selectForDevelopment() {
            // ANDMAC_TRASH_VIEW=<seconds> opens Trash then.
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
            focus()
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

    static func key(for event: NSEvent) -> Key? {
        switch event.keyCode {
        case 49: return .space
        case 36, 76: return .open
        case 51 where event.modifierFlags.contains(.command): return .trash      // ⌘⌫, as in Finder
        default: return nil
        }
    }

    override func keyDown(with event: NSEvent) {
        if let key = Self.key(for: event), onKey?(key) == true { return }
        super.keyDown(with: event)
    }
}

/// One cell: aspect-correct T0 placeholder from listing metadata, then the thumbnail in the same rectangle.
final class ThumbItem: NSCollectionViewItem {
    static let reuseId = NSUserInterfaceItemIdentifier("thumb")
    private(set) var entryId = ""
    private var cell: CellView { view as! CellView }

    override func loadView() { view = CellView(frame: NSRect(origin: .zero, size: ThumbItem.size)) }

    static let size = NSSize(width: 124, height: 152)

    func show(_ e: FileEntry, image: IOSurface?, failed: Bool) {
        entryId = e.id
        cell.label.stringValue = e.name
        cell.toolTip = e.name
        cell.fallback = FileIcon.image(for: e)
        cell.hasThumb = !e.thumbVersion.isEmpty
        cell.aspect = ThumbImage.aspect(of: e)
        update(image: image, failed: failed)
    }

    func update(image: IOSurface?, failed: Bool) { cell.set(image: image, failed: failed) }

    override var isSelected: Bool { didSet { cell.selected = isSelected; cell.needsDisplay = true } }

    /// Finder's icon view: picture or file icon, name underneath (two lines), grey plate behind a selected
    /// icon and a blue pill behind its name.
    final class CellView: NSView {
        let label = NSTextField(wrappingLabelWithString: "")
        /// The decoded bitmap goes straight into a layer: no second copy inside AppKit or Core Animation.
        private let picture = NSView()
        private var hasImage = false
        private let icon = NSImageView()
        var fallback: NSImage?
        var aspect: CGFloat = 1
        var hasThumb = false
        var selected = false { didSet { label.textColor = selected ? .alternateSelectedControlTextColor : .labelColor } }

        override var isFlipped: Bool { true }

        override init(frame: NSRect) {
            super.init(frame: frame)
            picture.wantsLayer = true
            picture.layer?.contentsGravity = .resizeAspect
            icon.imageScaling = .scaleProportionallyUpOrDown
            label.font = .systemFont(ofSize: 12)
            label.alignment = .center
            label.isSelectable = false
            label.maximumNumberOfLines = 2
            label.lineBreakMode = .byCharWrapping
            label.cell?.truncatesLastVisibleLine = true
            for v in [picture, icon, label] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        private var box: NSRect { NSRect(x: (bounds.width - 108) / 2, y: 4, width: 108, height: 108) }

        func set(image: IOSurface?, failed: Bool) {
            picture.layer?.contents = image
            hasImage = image != nil
            let showIcon = image == nil && (!hasThumb || failed)
            icon.isHidden = !showIcon
            icon.image = showIcon ? fallback : nil
            needsDisplay = true
        }

        override func layout() {
            super.layout()
            picture.frame = box.insetBy(dx: 4, dy: 4)
            icon.frame = box.insetBy(dx: 18, dy: 18)
            label.frame = NSRect(x: 2, y: box.maxY + 4, width: bounds.width - 4, height: 32)
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            if selected {
                NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
                NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
                let text = label.attributedStringValue.boundingRect(
                    with: NSSize(width: label.frame.width - 4, height: 32), options: [.usesLineFragmentOrigin])
                let width = min(label.frame.width, ceil(text.width) + 10)
                let pill = NSRect(x: bounds.midX - width / 2, y: label.frame.minY - 1,
                                  width: width, height: text.height > 20 ? 32 : 17)
                NSColor.selectedContentBackgroundColor.setFill()
                NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
            }
            guard !hasImage, icon.isHidden else { return }
            var r = box.insetBy(dx: 4, dy: 4)
            let side = r.width
            if aspect > 1 { r.size.height = side / aspect; r.origin.y += (side - r.height) / 2 }
            else { r.size.width = side * aspect; r.origin.x += (side - r.width) / 2 }
            NSColor.gray.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        }
    }
}
