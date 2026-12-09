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
        let grid = GridView()
        grid.collectionViewLayout = ThumbGrid.iconLayout()
        grid.register(ThumbItem.self, forItemWithIdentifier: ThumbItem.reuseId)
        grid.register(GroupHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
                      withIdentifier: GroupHeader.reuseId)
        grid.dataSource = context.coordinator
        grid.prefetchDataSource = context.coordinator
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.delegate = context.coordinator
        grid.setDraggingSourceOperationMask([.move, .copy, .generic], forLocal: false)
        grid.setDraggingSourceOperationMask(.move, forLocal: true)      // onto a folder
        grid.registerForDraggedTypes([.fileURL])       // files dropped from Finder are uploaded
        let open = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleClicked(_:)))
        open.numberOfClicksRequired = 2
        open.delaysPrimaryMouseButtonEvents = false
        grid.addGestureRecognizer(open)

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        let table = FileTable()
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.rowDoubleClicked)
        table.setDraggingSourceOperationMask([.move, .copy, .generic], forLocal: false)
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.registerForDraggedTypes([.fileURL])
        let tableScroll = NSScrollView()
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.contentView.postsBoundsChangedNotifications = true
        tableScroll.contentView.postsFrameChangedNotifications = true

        let container = BrowserContainer(scroll: scroll, tableScroll: tableScroll)
        context.coordinator.attach(grid: grid, scroll: scroll, table: table, tableScroll: tableScroll, container: container)
        return container
    }

    static func iconLayout() -> NSCollectionViewFlowLayout {
        let layout = LeftAlignedFlowLayout()
        layout.itemSize = Metric.gridCell
        layout.minimumInteritemSpacing = Space.s
        layout.minimumLineSpacing = 0
        layout.sectionInset = NSEdgeInsets(top: Space.m, left: Space.l, bottom: Space.l, right: Space.l)
        return layout
    }

    static func timelineLayout() -> NSCollectionViewFlowLayout {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = Metric.timelineCell
        layout.minimumInteritemSpacing = Space.xxs
        layout.minimumLineSpacing = Space.xxs
        layout.sectionInset = NSEdgeInsets(top: Space.xxs, left: Space.m, bottom: Space.m, right: Space.m)
        return layout
    }

    static func filmLayout() -> NSCollectionViewFlowLayout {
        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = Metric.filmCell
        layout.minimumInteritemSpacing = Space.xs
        layout.minimumLineSpacing = Space.xs
        layout.sectionInset = NSEdgeInsets(top: Space.s, left: Space.s, bottom: Space.s, right: Space.s)
        return layout
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.show(model.viewMode)
        context.coordinator.listingChanged()
        context.coordinator.covered(model.coversFiles)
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
        private weak var container: BrowserContainer?
        private var sharing: Task<Void, Never>?
        private weak var editor: NameEditor?

        init(model: AppModel) { self.model = model }

        func attach(grid: GridView, scroll: NSScrollView, table: FileTable, tableScroll: NSScrollView, container: BrowserContainer) {
            self.container = container
            container.onKey = { [weak self] key in self?.handle(key) ?? false }
            grid.onType = { [weak self] text in self?.typeSelect(text) }
            grid.onDragEnd = { [weak container] in container?.ring.isHidden = true }
            table.onDragEnd = grid.onDragEnd
            table.isOnMac = { [weak self] e in self?.model.isOnMac(e) ?? false }
            table.place = { [weak self] e in self?.model.place(of: e) ?? "" }
            table.info = { [weak self] e in self?.model.knownInfo(e) }
            table.onColumns = { [weak self] in self?.scheduleViewport() }
            model.onInfo = { [weak table] in table?.refreshDetails() }
            model.showDetail = { [weak table] name, on in
                if let detail = FileTable.Detail(rawValue: name) { table?.show(detail, on) }
            }
            model.share = { [weak self] in self?.share() }
            model.onMarks = { [weak self] in self?.refreshMarks() }
            NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                                   name: NSView.frameDidChangeNotification, object: tableScroll.contentView)
            self.grid = grid; self.scroll = scroll
            self.table = table; self.tableScroll = tableScroll
            grid.onKey = { [weak self] key in self?.handle(key) ?? false }
            grid.menuForItem = { [weak self] hit in self?.menu(at: hit.flatMap { self?.index($0) }) }
            table.onKey = { [weak self] key in self?.handle(key) ?? false }
            table.menuForRow = { [weak self] row in self?.menu(at: row.flatMap { self?.item(row: $0) }) }
            model.selection = { [weak self] in self?.selected ?? [] }
            model.quickLook = { [weak self] in if let e = self?.firstSelected, e.kind != .directory { self?.preview(e) } }
            model.openSelection = { [weak self] in if let e = self?.firstSelected { self?.activate(e) } }
            model.selectNamed = { [weak self] in self?.selectNamed($0) }
            model.popUpMenu = { [weak self] in self?.popUpMenu() }
            model.beginRename = { [weak self] in self?.beginRename() }
            grid.onCopy = { [weak self] in self?.copySelection() }
            table.onCopy = grid.onCopy
            grid.onNameClick = { [weak self] _ in self?.beginRename() }
            table.onNameClick = { [weak self] _ in self?.beginRename() }
            NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                                   name: NSView.boundsDidChangeNotification, object: tableScroll.contentView)
            overlay.placeholder = { [weak self] id in self?.model.image(for: id) }
            overlay.onShow = { [weak self] e in self?.reveal(e) }
            overlay.onClose = { [weak self] in self?.focus(); self?.galleryFollows() }
            overlay.onDelete = { [weak self] e in await self?.model.trash([e]).first }
            overlay.onDeleteForGood = { [weak self] e in await self?.model.deleteLive([e]) }
            overlay.onRestore = { [weak self] id in await self?.model.putBack([id]) ?? false }
            overlay.onSave = { [weak self] e in self?.model.copyToFolder([e], quietly: true) }
            overlay.onTransfer = { [weak self] e in self?.model.transferToFolder([e]) }
            overlay.onOpen = { [weak self] e, app in self?.model.openInApps([e], with: app) { _ in } }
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
            guard !isCovered else { return }
            let view: NSView? = mode == .list ? table : grid
            view?.window?.makeFirstResponder(view)
        }

        func show(_ new: AppModel.ViewMode) {
            guard new != mode, let grid, let scroll else { return }
            let keep = Set(selected.map(\.id))
            let previous = mode
            mode = new
            if previous == nil || new != .list {
                laidOut = nil
                layOut()
            }
            scroll.hasVerticalScroller = new == .icons || new == .timeline
            scroll.hasHorizontalScroller = new == .gallery
            scroll.isHidden = new == .list
            tableScroll?.isHidden = new != .list
            container?.mode = new
            reload()
            select(keep)
            galleryFollows()
            scheduleViewport()
            // The new view takes the keyboard, so arrows and Space work at once.
            if previous != nil { DispatchQueue.main.async { [weak self] in self?.focus() } }
        }

        // MARK: Groups
        // `items` stays one flat list; the groups are ranges of it, and these translate.

        private var sections: [Range<Int>] = []
        private var titles: [String] = []
        private var laidOut: (mode: AppModel.ViewMode, grouped: Bool)?

        private func takeGroups() {
            var start = 0
            sections = model.groups.map { g in
                defer { start += g.items.count }
                return start ..< start + g.items.count
            }
            titles = model.groups.map(\.title)
        }

        /// The grid's layout for the view and whether it has headers.
        private func layOut() {
            guard let grid, let mode, mode != .list else { return }
            let wanted = (mode: mode, grouped: !sections.isEmpty)
            if let laidOut, laidOut == wanted { return }
            laidOut = wanted
            let layout = mode == .gallery ? ThumbGrid.filmLayout() : mode == .timeline ? ThumbGrid.timelineLayout() : ThumbGrid.iconLayout()
            if wanted.grouped {
                layout.headerReferenceSize = NSSize(width: 100, height: Metric.groupHeader)
                layout.sectionHeadersPinToVisibleBounds = true
            }
            grid.collectionViewLayout = layout
        }

        private func section(of index: Int) -> Int {
            var low = 0, high = sections.count - 1
            while low < high {
                let middle = (low + high) / 2
                if sections[middle].upperBound <= index { low = middle + 1 } else { high = middle }
            }
            return max(low, 0)
        }

        private func path(_ index: Int) -> IndexPath {
            guard !sections.isEmpty else { return IndexPath(item: index, section: 0) }
            let s = section(of: index)
            return IndexPath(item: index - sections[s].lowerBound, section: s)
        }

        private func index(_ path: IndexPath) -> Int {
            sections.isEmpty ? path.item : path.section < sections.count ? sections[path.section].lowerBound + path.item : items.count
        }

        /// In the list a group adds a heading row before its items.
        private func row(_ index: Int) -> Int { sections.isEmpty ? index : index + section(of: index) + 1 }

        /// The group whose heading is at or above this row.
        private func section(row: Int) -> Int {
            var low = 0, high = sections.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if sections[middle].lowerBound + middle <= row { low = middle } else { high = middle - 1 }
            }
            return max(low, 0)
        }

        /// The item in a row; nil for a heading.
        private func item(row: Int) -> Int? {
            guard row >= 0, row < items.count + sections.count else { return nil }
            if sections.isEmpty { return row }
            return heading(row: row) == nil ? row - section(row: row) - 1 : nil
        }

        private func heading(row: Int) -> Int? {
            guard !sections.isEmpty else { return nil }
            let s = section(row: row)
            return sections[s].lowerBound + s == row ? s : nil
        }

        func numberOfSections(in collectionView: NSCollectionView) -> Int { max(sections.count, 1) }

        func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                            at indexPath: IndexPath) -> NSView {
            let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: GroupHeader.reuseId, for: indexPath)
            if indexPath.section < sections.count {
                (view as? GroupHeader)?.show(titles[indexPath.section], count: sections[indexPath.section].count)
            }
            return view
        }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { heading(row: row) != nil }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = FileTable.PlateRow()
            view.odd = row % 2 == 1
            return view
        }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { item(row: row) != nil }

        private var isCovered = false

        /// Trash lies over the files: nothing underneath may keep playing or take keys.
        func covered(_ now: Bool) {
            guard now != isCovered else { return }
            isCovered = now
            if now {
                container?.gallery.show(nil, context: nil, placeholder: nil)
                container?.window?.makeFirstResponder(nil)
            } else {
                galleryFollows()
                DispatchQueue.main.async { [weak self] in self?.focus() }
            }
        }

        /// The gallery always shows something: the selection, or else the first file.
        private func galleryFollows() {
            guard mode == .gallery, !isCovered, !overlay.isOpen, let gallery = container?.gallery else { container?.gallery.show(nil, context: nil, placeholder: nil); return }
            if selectedIndices.isEmpty, let first = items.first(where: { $0.kind != .directory }) ?? items.first {
                select([first.id])
                return
            }
            let e = firstSelected
            gallery.show(e, context: model.previewContext, placeholder: e.flatMap { model.image(for: $0.id) })
        }

        private func typeSelect(_ text: String) {
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .anchored]
            guard let e = items.first(where: { $0.name.range(of: text, options: options) != nil }) else { return }
            reveal(e)
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
            column?.identifier.rawValue == AppModel.Sort.name.rawValue ? item(row: row).map { items[$0].name } : nil
        }

        private func refreshMarks() {
            table?.refreshMarks()
            for case let item as ThumbItem in grid?.visibleItems() ?? [] {
                if let e = items.first(where: { $0.id == item.entryId }) { item.mark(model.isOnMac(e)) }
            }
        }

        /// Both, always: AppKit may lay out the hidden view too, and it must not remember an older listing.
        private func reload() {
            // Nothing to show (Idle, 008): the cells must let go of their pictures, or the hidden window keeps the
            // decoded thumbnails alive. Cells waiting for reuse are dropped by registering the class again.
            if items.isEmpty, let grid {
                for case let item as ThumbItem in grid.visibleItems() { item.update(image: nil, failed: false) }
                grid.register(ThumbItem.self, forItemWithIdentifier: ThumbItem.reuseId)
                table?.enumerateAvailableRowViews { row, _ in
                    for i in 0..<row.numberOfColumns { (row.view(atColumn: i) as? FileTable.NameCell)?.setThumb(nil) }
                }
            }
            table?.reloadData()
            grid?.reloadData()
        }

        private func select(_ ids: Set<String>) {
            let indices = items.indices.filter { ids.contains(items[$0].id) }
            if mode == .list {
                table?.selectRowIndexes(IndexSet(indices.map(row)), byExtendingSelection: false)
            } else {
                grid?.deselectAll(nil)
                grid?.selectionIndexPaths = Set(indices.map(path))
            }
            selectionChanged()
        }

        func listingChanged() {
            table?.markSort(model.sort, ascending: model.ascending)
            table?.showsPlace(model.showsResults)
            guard let grid, shownRevision != model.listingRevision || shownEntries != model.entriesRevision else { return }
            shownEntries = model.entriesRevision
            let newFolder = shownRevision != model.listingRevision
            shownRevision = model.listingRevision
            if newFolder { overlay.close(); container?.gallery.show(nil, context: nil, placeholder: nil); editor?.finish(keeping: false) }
            let keep = newFolder ? [] : Set(selected.map(\.id))   // later pages, sort and search keep the selection
            items = model.entries
            takeGroups()
            layOut()
            prefetched = []
            reload()
            if newFolder {
                grid.scroll(.zero); table?.scroll(.zero); lastOffset = 0
                // Take the keyboard only if nothing has it (the sidebar keeps it while arrowing through places).
                DispatchQueue.main.async { [weak self] in
                    if let window = self?.grid?.window, window.firstResponder === window { self?.focus() }
                }
            }
            select(keep)
            // The files can change under an open preview (delete, undo): keep its file highlighted.
            if let e = overlay.current { reveal(e) }
            // Back on the way up: show where we came from.
            if let id = model.cameFrom, let e = items.first(where: { $0.id == id }) {
                model.cameFrom = nil
                reveal(e)
            }
            // Just made, renamed or asked for: select it, and start the rename of a new folder.
            if let wanted = model.reveal, items.contains(where: { wanted.names.contains($0.name) }) {
                // Later pages move it, so it is asked for again until the folder is whole.
                if !model.loading { model.reveal = nil }
                select(Set(items.filter { wanted.names.contains($0.name) }.map(\.id)))
                if let first = selectedIndices.first { reveal(items[first], keepingSelection: true) }
                if wanted.renaming, !model.loading { DispatchQueue.main.async { [weak self] in self?.beginRename() } }
            }
            scheduleViewport()
            if !items.isEmpty { bench?.listingArrived() }
        }

        /// Deferred: this can be reached from a SwiftUI view update.
        private func selectionChanged() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let n = self.selectedIndices.count
                if self.model.selectionCount != n { self.model.selectionCount = n }
                if self.mode == .gallery { self.galleryFollows() }
            }
        }

        func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
        func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }

        // MARK: List view

        func numberOfRows(in tableView: NSTableView) -> Int { items.count + sections.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let table = tableView as? FileTable else { return nil }
            if let s = heading(row: row) { return table.heading(titles[s], count: sections[s].count) }
            guard let column, let i = item(row: row) else { return nil }
            let e = items[i]
            return table.cell(column.identifier, for: e, image: model.image(for: e.id))
        }

        func tableViewSelectionDidChange(_ notification: Notification) { selectionChanged() }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let d = tableView.sortDescriptors.first, let key = d.key.flatMap(AppModel.Sort.init(rawValue:)) else { return }
            model.sort(by: key, ascending: d.ascending)
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            item(row: row).flatMap { dragged(items[$0]) }
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
                       forRowIndexes rowIndexes: IndexSet) {
            table?.cancelSlowClick()
            model.dragging = rowIndexes.compactMap { item(row: $0) }.map { items[$0] }
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint,
                       operation: NSDragOperation) { dragEnded(operation) }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation: NSTableView.DropOperation) -> NSDragOperation {
            let local = info.draggingSource as? NSTableView === tableView
            if proposedDropOperation == .on, let i = item(row: row), folder(at: i, local: local) != nil {
                container?.ring.isHidden = true
                tableView.setDropRow(row, dropOperation: .on)
                return local ? .move : .copy
            }
            if local || model.showsResults { return [] }        // results are not a folder to drop into
            tableView.setDropRow(-1, dropOperation: .on)       // into the folder, not between rows
            container?.ring.isHidden = false
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            let local = info.draggingSource as? NSTableView === tableView
            return accept(info, onto: item(row: row).flatMap { folder(at: $0, local: local) }, local: local)
        }

        @objc func rowDoubleClicked() {
            guard let i = table.flatMap({ item(row: $0.clickedRow) }) else { return }
            activate(items[i])
        }

        // MARK: Data source

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            sections.isEmpty ? items.count : section < sections.count ? sections[section].count : 0
        }

        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: ThumbItem.reuseId, for: indexPath) as! ThumbItem
            guard index(indexPath) < items.count else { return item }
            let e = items[index(indexPath)]
            item.show(e, image: model.image(for: e.id), failed: model.thumbFailed(e.id), onMac: model.isOnMac(e))
            return item
        }

        // MARK: Prefetch and viewport

        func collectionView(_ collectionView: NSCollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
            prefetched.formUnion(indexPaths.map(index)); scheduleViewport()
        }

        func collectionView(_ collectionView: NSCollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
            prefetched.subtract(indexPaths.map(index)); scheduleViewport()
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
                showing = (rows.location ..< rows.location + rows.length).compactMap { item(row: $0) }
            } else {
                showing = grid.indexPathsForVisibleItems().map(index)
            }
            let visible = showing.filter { $0 < items.count }.sorted()
            guard let first = visible.first, let last = visible.last else { return }
            if mode == .list, table?.showsDetails == true { model.wantInfo(visible.map { items[$0] }) }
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
            guard let grid, let hit = grid.indexPathForItem(at: g.location(in: grid)), index(hit) < items.count else { return }
            activate(items[index(hit)])
        }

        /// Double-click, Return, ⌘O: into a folder, or the file (with the rest of the selection) in its app.
        private func activate(_ e: FileEntry, with app: URL? = nil) {
            if e.kind == .directory { return model.open(e.id) }
            let chosen = selected.contains { $0.id == e.id } ? selected.filter { $0.kind != .directory } : [e]
            model.openInApps(chosen, with: app) { preview($0) }
        }

        private func preview(_ e: FileEntry) {
            guard let context = model.previewContext else { return }
            guard let window = grid?.window else { return }
            container?.gallery.show(nil, context: nil, placeholder: nil)     // one player at a time
            overlay.open(items, at: e, context: context, over: window)
        }

        private var selectedIndices: [Int] {
            let all = mode == .list ? (table?.selectedRowIndexes ?? []).compactMap { item(row: $0) }
                                    : grid?.selectionIndexPaths.map(index) ?? []
            return all.filter { $0 < items.count }.sorted()
        }

        private var selected: [FileEntry] { selectedIndices.map { items[$0] } }

        // MARK: Drag out and context menu

        func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
            index(indexPath) < items.count ? dragged(items[index(indexPath)]) : nil
        }

        func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                            willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
            (grid as? GridView)?.cancelSlowClick()
            model.dragging = indexPaths.map(index).sorted().filter { $0 < items.count }.map { items[$0] }
        }

        func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                            endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
            dragEnded(operation)
        }

        private func dragEnded(_ operation: NSDragOperation) {
            model.promiser.ended(operation)
            model.dragging = []
        }

        private func dragged(_ e: FileEntry) -> NSPasteboardWriting? {
            model.promiser.provider(for: e)
        }

        /// The folder at this position that dragged files may go into; not one of the dragged ones.
        private func folder(at index: Int, local: Bool) -> FileEntry? {
            let e = items[index]
            guard e.kind == .directory, !(local && model.dragging.contains { $0.id == e.id }) else { return nil }
            return e
        }

        func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: NSDraggingInfo,
                            proposedIndexPath proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                            dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
            let local = draggingInfo.draggingSource as? NSCollectionView === collectionView
            let point = collectionView.convert(draggingInfo.draggingLocation, from: nil)
            if let hit = collectionView.indexPathForItem(at: point), index(hit) < items.count, folder(at: index(hit), local: local) != nil {
                container?.ring.isHidden = true
                proposedDropIndexPath.pointee = hit as NSIndexPath
                proposedDropOperation.pointee = .on
                return local ? .move : .copy
            }
            let background = !local && !model.showsResults
            container?.ring.isHidden = !background
            return background ? .copy : []
        }

        func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: NSDraggingInfo,
                            indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
            let local = draggingInfo.draggingSource as? NSCollectionView === collectionView
            let at = index(indexPath)
            let target = dropOperation == .on && at < items.count ? folder(at: at, local: local) : nil
            return accept(draggingInfo, onto: target, local: local)
        }

        private func accept(_ info: NSDraggingInfo, onto target: FileEntry?, local: Bool) -> Bool {
            container?.ring.isHidden = true
            if local {
                guard let target else { return false }
                let items = model.dragging
                DispatchQueue.main.async { [model] in model.move(items, to: target.id) }   // after the drag ends; may ask
                return true
            }
            let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                           options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            guard !urls.isEmpty else { return false }
            DispatchQueue.main.async { [model] in model.upload(urls, into: target?.id) }
            return true
        }

        // MARK: Rename and clipboard

        private func beginRename() {
            guard !isCovered, selectedIndices.count == 1, let i = selectedIndices.first, editor == nil else { return }
            let e = items[i]
            let view: NSView
            let frame: NSRect
            if mode == .list, let table, let name = table.nameFrame(row: row(i)) {
                table.scrollRowToVisible(row(i))
                view = table
                frame = name.insetBy(dx: 0, dy: 1)
            } else if mode == .icons, let grid, let item = grid.item(at: path(i)) as? ThumbItem,
                      let name = item.nameFrame(in: grid) {
                view = grid
                frame = NSRect(x: name.minX - Space.xs, y: name.minY - 2, width: name.width + Space.s, height: 22)
            } else {
                return askName(e)            // the filmstrip has no name to type over
            }
            let field = NameEditor(e, frame: frame, centred: mode == .icons) { [weak self] name in
                if let name { self?.model.rename(e, to: name) }
            }
            view.addSubview(field)
            editor = field
            field.begin()
        }

        private func askName(_ e: FileEntry) {
            let alert = NSAlert()
            alert.messageText = "Rename “\(e.name)”"
            let field = NSTextField(string: e.name)
            field.frame = NSRect(x: 0, y: 0, width: Metric.settingsNote, height: 24)
            alert.accessoryView = field
            alert.addButton(withTitle: "Rename")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            if alert.runModal() == .alertFirstButtonReturn { model.rename(e, to: field.stringValue) }
        }

        private func copySelection() {
            guard !selected.isEmpty else { return }
            model.clipboard = selected.map { var e = $0; e.parent = model.parent(of: $0); return e }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(selected.map(\.name).joined(separator: "\n"), forType: .string)
        }

        /// Right-click, in Finder's order and wording. On an item: what can be done with it; on empty space,
        /// with the folder.
        private func menu(at index: Int?) -> NSMenu {
            let menu = NSMenu()
            func add(_ title: String, _ symbol: String, _ action: Selector, to target: NSMenu? = nil) {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                (target ?? menu).addItem(item)
            }
            func submenu(_ title: String, _ symbol: String, _ entries: [(String, Bool, Any)], _ action: Selector) {
                let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                parent.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                parent.submenu = NSMenu()
                for (name, on, value) in entries {
                    let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
                    item.target = self
                    item.state = on ? .on : .off
                    item.representedObject = value
                    parent.submenu?.addItem(item)
                }
                menu.addItem(parent)
            }
            guard let index, index >= 0, index < items.count else {
                add("New Folder", "folder.badge.plus", #selector(newFolderClicked))
                add("Add from Mac…", "plus", #selector(addClicked))
                if !model.clipboard.isEmpty {
                    add("Move \(Format.count(model.clipboard.count, "Item")) Here", "arrow.right.doc.on.clipboard", #selector(moveHereClicked))
                }
                menu.addItem(.separator())
                add("Get Info", "info.circle", #selector(folderInfoClicked))
                menu.addItem(.separator())
                submenu("View", "square.grid.2x2", [("as Icons", mode == .icons, AppModel.ViewMode.icons),
                                                    ("as List", mode == .list, AppModel.ViewMode.list),
                                                    ("as Timeline", mode == .timeline, AppModel.ViewMode.timeline),
                                                    ("as Gallery", mode == .gallery, AppModel.ViewMode.gallery)],
                        #selector(viewChosen(_:)))
                if mode != .timeline {
                    submenu("Sort By", "arrow.up.arrow.down", AppModel.Sort.allCases.map { ($0.rawValue, model.sort == $0, $0) },
                            #selector(sortChosen(_:)))
                }
                if mode == .icons || mode == .list {
                    submenu("Group By", "square.grid.3x1.below.line.grid.1x2",
                            AppModel.GroupBy.allCases.map { ($0.rawValue, model.groupBy == $0, $0) }, #selector(groupChosen(_:)))
                }
                menu.addItem(.separator())
                add("Refresh", "arrow.clockwise", #selector(refreshClicked))
                return menu
            }
            if !selectedIndices.contains(index) { select([items[index].id]) }
            let chosen = selected.isEmpty ? [items[index]] : selected
            let files = chosen.filter { $0.kind != .directory }
            let subject = chosen.count == 1 ? "“\(chosen[0].name)”" : "\(chosen.count) Items"
            if !files.isEmpty { add("Quick Look", "eye", #selector(lookClicked)) }
            if let first = files.first, !OpenedFiles.isRunnable(first.name), let app = Handoff.defaultApp(for: first) {
                add("Open in \(Handoff.name(app))", "arrow.up.right.square", #selector(openClicked))
                openWith(first, in: menu)
            } else {
                add("Open", "arrow.up.right.square", #selector(openClicked))
                if let first = files.first, !OpenedFiles.isRunnable(first.name) { openWith(first, in: menu) }
            }
            menu.addItem(.separator())
            if model.showsResults, chosen.count == 1 {
                add("Show in Enclosing Folder", "folder", #selector(enclosingClicked))
            }
            add("Transfer to Mac…", "arrow.right.circle", #selector(transferClicked))
            add("Copy to Mac…", "square.and.arrow.down", #selector(copyClicked))
            if !files.isEmpty { add("Share…", "square.and.arrow.up", #selector(shareClicked)) }
            menu.addItem(.separator())
            add("Get Info", "info.circle", #selector(infoClicked))
            if chosen.count == 1 { add("Rename", "pencil", #selector(renameClicked)) }
            add("Copy \(subject)", "doc.on.doc", #selector(copyNamesClicked))
            menu.addItem(.separator())
            add("Delete", "trash", #selector(trashClicked))
            return menu
        }

        /// Finder's Open With: the usual app first, then the others that take this kind of file.
        private func openWith(_ e: FileEntry, in menu: NSMenu) {
            let parent = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            parent.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
            let list = NSMenu()
            func add(_ app: URL, _ title: String) {
                let item = NSMenuItem(title: title, action: #selector(openWithClicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = app
                let icon = NSWorkspace.shared.icon(forFile: app.path)
                icon.size = NSSize(width: Metric.listIcon, height: Metric.listIcon)
                item.image = icon
                list.addItem(item)
            }
            let usual = Handoff.defaultApp(for: e)
            if let usual { add(usual, "\(Handoff.name(usual)) (default)") }
            let others = Handoff.apps(for: e).filter { $0 != usual }
                .sorted { Handoff.name($0).localizedStandardCompare(Handoff.name($1)) == .orderedAscending }
            if usual != nil, !others.isEmpty { list.addItem(.separator()) }
            for app in others { add(app, Handoff.name(app)) }
            if list.numberOfItems > 0 { list.addItem(.separator()) }
            let other = NSMenuItem(title: "Other…", action: #selector(openWithOtherClicked), keyEquivalent: "")
            other.target = self
            list.addItem(other)
            parent.submenu = list
            menu.addItem(parent)
        }

        @objc private func openWithClicked(_ item: NSMenuItem) {
            if let app = item.representedObject as? URL, let e = firstSelected { activate(e, with: app) }
        }
        @objc private func openWithOtherClicked() {
            if let app = Handoff.chooseApp(), let e = firstSelected { activate(e, with: app) }
        }
        @objc private func enclosingClicked() { if let e = firstSelected { model.showInEnclosingFolder(e) } }
        @objc private func newFolderClicked() { model.newFolder() }
        @objc private func moveHereClicked() { model.moveItemsHere() }
        @objc private func renameClicked() { DispatchQueue.main.async { [weak self] in self?.beginRename() } }
        @objc private func copyNamesClicked() { copySelection() }
        @objc private func openClicked() { if let e = firstSelected { activate(e) } }
        @objc private func lookClicked() { model.quickLook() }
        @objc private func addClicked() { model.chooseUpload() }
        @objc private func refreshClicked() { model.refresh() }
        @objc private func copyClicked() { model.copyToFolder(selected) }
        @objc private func transferClicked() { model.transferToFolder(selected) }
        @objc private func trashClicked() { model.moveToTrash(selected) }
        @objc private func shareClicked() { share() }
        @objc private func infoClicked() { model.getInfo() }
        @objc private func folderInfoClicked() { select([]); model.getInfo() }
        @objc private func viewChosen(_ item: NSMenuItem) { if let m = item.representedObject as? AppModel.ViewMode { model.viewMode = m } }
        @objc private func groupChosen(_ item: NSMenuItem) { if let g = item.representedObject as? AppModel.GroupBy { model.groupBy = g } }
        @objc private func sortChosen(_ item: NSMenuItem) {
            if let s = item.representedObject as? AppModel.Sort { model.sort(by: s, ascending: s == .name || s == .kind) }
        }

        /// macOS shares files, so the selected ones are brought over first; the picker opens beside them.
        private func share() {
            guard let context = model.previewContext, let first = selectedIndices.first else { return }
            let files = selected.filter { $0.kind != .directory }
            guard !files.isEmpty else { return }
            sharing?.cancel()
            model.undoable = []
            model.notice = "Getting \(Format.count(files.count, "file")) ready to share…"
            sharing = Task { [weak self] in
                do {
                    var urls: [URL] = []
                    for e in files { urls.append(try await context.cache.file(for: e, deviceId: context.deviceId, from: context.client)) }
                    guard let self, !Task.isCancelled else { return }
                    self.model.notice = ""
                    var anchor: NSView?
                    var rect = NSRect.zero
                    if self.mode == .list, let table = self.table {
                        anchor = table; rect = table.rect(ofRow: self.row(first))
                    } else if let grid = self.grid, let frame = grid.layoutAttributesForItem(at: self.path(first))?.frame {
                        anchor = grid; rect = frame
                    }
                    if let anchor { NSSharingServicePicker(items: urls).show(relativeTo: rect, of: anchor, preferredEdge: .maxY) }
                } catch {
                    if !Task.isCancelled { self?.model.notice = ""; self?.model.error = Plain.message(error) }
                }
            }
        }

        private var firstSelected: FileEntry? { selectedIndices.first.map { items[$0] } }

        private func handle(_ key: FileKey) -> Bool {
            guard !isCovered, let e = firstSelected else { return false }
            switch key {
            case .space: if e.kind != .directory { preview(e) }
            case .rename: beginRename()
            case .trash: model.moveToTrash(selected)
            case .deleteForGood: model.deleteForGood(selected)
            case .held: break
            }
            return true
        }

        private func reveal(_ e: FileEntry, keepingSelection: Bool = false) {
            guard let i = items.firstIndex(where: { $0.id == e.id }) else { return }
            if !keepingSelection { select([e.id]) }
            if mode == .list { table?.scrollRowToVisible(row(i)) }
            else {
                grid?.scrollToItems(at: [path(i)],
                                    scrollPosition: mode == .gallery ? .centeredHorizontally : .nearestHorizontalEdge)
            }
        }

        /// Dev driver: select by name, or open the context menu of the selection.
        func selectNamed(_ names: [String]) {
            focus()
            select(Set(items.filter { names.contains($0.name) }.map(\.id)))
            if let first = selectedIndices.first { reveal(items[first], keepingSelection: true) }
        }

        func popUpMenu() {
            guard let view: NSView = mode == .list ? table : grid else { return }
            let menu = menu(at: selectedIndices.first)
            // Tracking blocks: start it outside the driver's queue block, and let it close itself.
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    let close = Timer(timeInterval: 2.5, repeats: false) { _ in menu.cancelTracking() }
                    RunLoop.main.add(close, forMode: .common)
                    _ = menu.popUp(positioning: nil, at: NSPoint(x: 260, y: view.visibleRect.minY + 120), in: view)
                }
            }
        }
    }
}



/// Rows start at the left edge and keep the minimum gap, as in the design; the stock layout spreads them out.
final class LeftAlignedFlowLayout: NSCollectionViewFlowLayout {
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        let found = super.layoutAttributesForElements(in: rect)
        var rowY: CGFloat = -.greatestFiniteMagnitude
        var x = sectionInset.left
        return found.map { a in
            guard a.representedElementCategory == .item, let copy = a.copy() as? NSCollectionViewLayoutAttributes else { return a }
            if abs(copy.frame.minY - rowY) > 1 { rowY = copy.frame.minY; x = sectionInset.left }
            copy.frame.origin.x = x
            x += copy.frame.width + minimumInteritemSpacing
            return copy
        }
    }
}
