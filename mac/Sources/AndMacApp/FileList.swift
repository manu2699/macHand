import AppKit
import IOSurface
import UniformTypeIdentifiers
import AndMacCore

/// The icons macOS itself would use for these files.
enum FileIcon {
    private static var cache: [String: NSImage] = [:]

    /// Phone files that macOS reads wrongly (".bin" as MacBinary), or only knows through whatever apps happen to
    /// be installed on this Mac, which then lend them their own name and icon.
    private static let phoneTypes: [String: (kind: String, type: UTType)] = [
        "apk": ("Android app", .data), "bin": ("BIN file", .data), "dat": ("DAT file", .data),
        "opus": ("Opus audio", .audio), "m4a": ("MPEG-4 audio", .audio), "3gp": ("3GP video", .movie),
        "mkv": ("Matroska video", .movie), "heic": ("HEIC image", .heic), "dng": ("DNG raw image", .rawImage),
    ]

    private static func ext(_ e: FileEntry) -> String { (e.name as NSString).pathExtension.lowercased() }

    static func type(of e: FileEntry) -> UTType {
        if e.kind == .directory { return .folder }
        return phoneTypes[ext(e)]?.type ?? UTType(filenameExtension: ext(e)) ?? .data
    }

    /// The design's placeholder: a plain grey outline glyph for the kind of file (folders keep the system icon).
    static func glyph(for e: FileEntry, pointSize: CGFloat = 32) -> NSImage {
        if e.kind == .directory { return image(for: e) }
        let t = type(of: e)
        let name = e.kind == .video || t.conforms(to: .movie) ? "play"
            : t.conforms(to: .image) ? "photo" : t.conforms(to: .audio) ? "music.note"
            : ext(e) == "apk" ? "shippingbox" : t.conforms(to: .archive) ? "archivebox" : "doc"
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .light)
        let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        glyph?.isTemplate = true
        return glyph ?? image(for: e)
    }

    static func image(for e: FileEntry) -> NSImage {
        let type = type(of: e), package = ext(e) == "apk" && e.kind != .directory
        let key = package ? "apk" : type.identifier
        if let cached = cache[key] { return cached }
        var image = NSWorkspace.shared.icon(for: type)
        if package { image = labelled(image, symbol: "shippingbox.fill") }
        cache[key] = image
        return image
    }

    /// macOS has no icon for an Android package: its blank page, with a box on it.
    private static func labelled(_ page: NSImage, symbol: String) -> NSImage {
        NSImage(size: page.size, flipped: false) { rect in
            page.draw(in: rect)
            let style = NSImage.SymbolConfiguration(pointSize: rect.width, weight: .regular)
                .applying(.init(paletteColors: [Theme.NS.iconGrey]))
            guard let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(style) else { return true }
            let scale = rect.width * 0.5 / max(glyph.size.width, glyph.size.height)
            let size = NSSize(width: glyph.size.width * scale, height: glyph.size.height * scale)
            glyph.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                  width: size.width, height: size.height))
            return true
        }
    }

    static func kind(of e: FileEntry) -> String {
        if e.kind == .directory { return "Folder" }
        if let known = phoneTypes[ext(e)] { return known.kind }
        let type = type(of: e)
        // A type macOS made up on the spot, or no type at all: name the extension rather than guess.
        guard type != .data, !type.isDynamic, let description = type.localizedDescription else {
            return ext(e).isEmpty ? "Document" : "\(ext(e).uppercased()) file"
        }
        return description.prefix(1).uppercased() + description.dropFirst()
    }
}

/// Finder's list view: Name, Date Modified, Size, Kind; click a column to sort.
final class FileTable: NSTableView {
    var onKey: ((FileKey) -> Bool)?
    var onDragEnd: (() -> Void)?
    var isOnMac: (FileEntry) -> Bool = { _ in false }
    var menuForRow: ((Int?) -> NSMenu?)?
    /// "Phone ▸ DCIM ▸ Camera", for the column that search results have.
    var place: (FileEntry) -> String = { _ in "" }
    static let whereColumn = NSUserInterfaceItemIdentifier("Where")
    var info: (FileEntry) -> FileInfo? = { _ in nil }
    /// Columns about the file's contents, off until chosen from the header, as in Finder.
    enum Detail: String, CaseIterable { case dimensions = "Dimensions", duration = "Duration", camera = "Camera" }
    var showsDetails: Bool { Detail.allCases.contains { !isHidden($0) } }
    private func column(_ d: Detail) -> NSTableColumn? { tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(d.rawValue)) }
    private func isHidden(_ d: Detail) -> Bool { column(d)?.isHidden ?? true }
    var onColumns: (() -> Void)?
    var onCopy: (() -> Void)?
    var onNameClick: ((Int) -> Void)?
    private let slowClick = ClickToRename()

    @objc func copy(_ sender: Any?) { onCopy?() }

    /// Where a ⇧-click range starts: the row last clicked on plainly or with ⌘.
    private var anchor: Int?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)
        let flags = event.modifierFlags.intersection([.shift, .command])
        // ⇧-click selects from the last clicked row to this one; ⇧⌘-click adds that range to the selection.
        if flags.contains(.shift), row >= 0, delegate?.tableView?(self, shouldSelectRow: row) != false,
           let from = anchor.flatMap({ $0 < numberOfRows ? $0 : nil }) ?? selectedRowIndexes.first {
            slowClick.cancel()
            window?.makeFirstResponder(self)
            let range = IndexSet(integersIn: min(from, row) ... max(from, row))
                .filter { delegate?.tableView?(self, shouldSelectRow: $0) != false }
            selectRowIndexes(IndexSet(range), byExtendingSelection: flags.contains(.command))
            anchor = from
            return
        }
        if row >= 0 { anchor = row }
        let onName = row >= 0 && selectedRowIndexes == [row] && window?.firstResponder === self
            && nameFrame(row: row)?.contains(point) == true
        super.mouseDown(with: event)
        slowClick.clicked(event, onSelectedName: onName) { [weak self] in
            if self?.selectedRowIndexes == [row] { self?.onNameClick?(row) }
        }
    }

    func cancelSlowClick() { slowClick.cancel() }

    /// The text part of a row's name cell.
    func nameFrame(row: Int) -> NSRect? {
        let column = column(withIdentifier: NSUserInterfaceItemIdentifier(AppModel.Sort.name.rawValue))
        guard column >= 0, row >= 0, row < numberOfRows else { return nil }
        var frame = frameOfCell(atColumn: column, row: row)
        frame.origin.x += Metric.listIcon + Space.s
        frame.size.width -= Metric.listIcon + Space.s
        return frame
    }

    init() {
        super.init(frame: .zero)
        style = .plain
        rowHeight = Metric.listRowHeight
        intercellSpacing = NSSize(width: 17, height: 0)
        backgroundColor = .clear
        usesAlternatingRowBackgroundColors = false
        allowsMultipleSelection = true
        allowsColumnReordering = false
        floatsGroupRows = true
        columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        // Name takes what the others leave, and never less than a readable file name.
        for (key, width, least) in [(AppModel.Sort.name, 240.0, 200.0), (.modified, 168, 128), (.size, 72, 56), (.kind, 112, 80)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key.rawValue))
            column.title = key.rawValue
            column.width = width
            column.minWidth = least
            column.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: key == .name || key == .kind)
            addTableColumn(column)
        }
        let place = NSTableColumn(identifier: Self.whereColumn)
        place.title = "Where"
        place.width = 200
        place.minWidth = 120
        place.isHidden = true
        addTableColumn(place)
        let chosen = UserDefaults.standard.stringArray(forKey: "listColumns") ?? []
        let menu = NSMenu()
        for detail in Detail.allCases {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(detail.rawValue))
            column.title = detail.rawValue
            column.width = detail == .camera ? 160 : 96
            column.minWidth = 64
            column.isHidden = !chosen.contains(detail.rawValue)
            addTableColumn(column)
            let item = NSMenuItem(title: detail.rawValue, action: #selector(toggleDetail(_:)), keyEquivalent: "")
            item.target = self
            item.state = column.isHidden ? .off : .on
            item.representedObject = detail
            menu.addItem(item)
        }
        headerView?.menu = menu
        for c in tableColumns { c.headerCell.font = .systemFont(ofSize: 11.5, weight: .semibold); c.headerCell.textColor = Theme.NS.textSecondary }
    }

    @objc private func toggleDetail(_ item: NSMenuItem) {
        if let detail = item.representedObject as? Detail { show(detail, isHidden(detail)) }
    }

    func show(_ detail: Detail, _ on: Bool) {
        column(detail)?.isHidden = !on
        headerView?.menu?.items.first { $0.representedObject as? Detail == detail }?.state = on ? .on : .off
        UserDefaults.standard.set(Detail.allCases.filter { !isHidden($0) }.map(\.rawValue), forKey: "listColumns")
        sizeToFit()
        onColumns?()
    }

    private func text(_ detail: Detail, _ e: FileEntry) -> String {
        let known = info(e)
        switch detail {
        case .dimensions:
            if let size = PreviewOverlay.dimensions(e) { return size }
            guard let known, known.width > 0 else { return "--" }
            return "\(known.width) × \(known.height)"
        case .duration:
            let ms = e.durationMs > 0 ? e.durationMs : known?.durationMs ?? 0
            return ms > 0 ? Format.clock(ms: ms) : "--"
        case .camera:
            let camera = known.map { PhotoText.camera(make: $0.cameraMake, model: $0.cameraModel) } ?? ""
            return camera.isEmpty ? "--" : camera
        }
    }

    func refreshDetails() {
        let columns = IndexSet(Detail.allCases.compactMap { d in
            let i = column(withIdentifier: NSUserInterfaceItemIdentifier(d.rawValue))
            return i >= 0 && !isHidden(d) ? i : nil
        })
        let rows = rows(in: visibleRect)
        guard !columns.isEmpty, rows.length > 0 else { return }
        reloadData(forRowIndexes: IndexSet(integersIn: rows.location ..< rows.location + rows.length), columnIndexes: columns)
    }

    /// The heading row of a group.
    func heading(_ title: String, count: Int) -> NSView {
        let view = makeView(withIdentifier: GroupHeader.reuseId, owner: nil) as? GroupHeader ?? GroupHeader(frame: .zero)
        view.identifier = GroupHeader.reuseId
        view.show(title, count: count)
        return view
    }

    func showsPlace(_ on: Bool) {
        guard let column = tableColumn(withIdentifier: Self.whereColumn), column.isHidden == on else { return }
        column.isHidden = !on
        sizeToFit()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows the model's sort in the header without reporting it back as a click.
    func markSort(_ key: AppModel.Sort, ascending: Bool) {
        let wanted = NSSortDescriptor(key: key.rawValue, ascending: ascending)
        if sortDescriptors.first?.key != wanted.key || sortDescriptors.first?.ascending != ascending {
            sortDescriptors = [wanted]
        }
    }

    func cell(_ id: NSUserInterfaceItemIdentifier, for e: FileEntry, image: IOSurface?) -> NSView {
        if id.rawValue == AppModel.Sort.name.rawValue {
            let cell = makeView(withIdentifier: id, owner: nil) as? NameCell ?? NameCell(identifier: id)
            cell.show(e, image: image, onMac: isOnMac(e))
            return cell
        }
        let text = makeView(withIdentifier: id, owner: nil) as? TextCell ?? TextCell(identifier: id)
        if id == Self.whereColumn {
            text.label.stringValue = place(e)
            text.label.lineBreakMode = .byTruncatingMiddle
            text.label.alignment = .natural
            text.toolTip = text.label.stringValue
            return text
        }
        text.label.lineBreakMode = .byTruncatingTail
        text.toolTip = nil
        if let detail = Detail(rawValue: id.rawValue) {
            text.label.stringValue = self.text(detail, e)
            text.label.alignment = .natural
            return text
        }
        switch AppModel.Sort(rawValue: id.rawValue) {
        case .modified: text.label.stringValue = Format.date(ms: e.modifiedMs)
        case .size: text.label.stringValue = e.kind == .directory ? "--" : Format.bytes(e.size)
        default: text.label.stringValue = FileIcon.kind(of: e)
        }
        text.label.alignment = id.rawValue == AppModel.Sort.size.rawValue ? .right : .natural
        return text
    }

    /// The "on this Mac" marks changed.
    func refreshMarks() {
        let column = column(withIdentifier: NSUserInterfaceItemIdentifier(AppModel.Sort.name.rawValue))
        guard column >= 0 else { return }
        enumerateAvailableRowViews { row, _ in
            if let cell = row.view(atColumn: column) as? NameCell, let e = cell.entry { cell.mark(self.isOnMac(e)) }
        }
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { super.draggingExited(sender); onDragEnd?() }
    override func draggingEnded(_ sender: NSDraggingInfo) { super.draggingEnded(sender); onDragEnd?() }

    func setImage(_ image: IOSurface?, for id: String) {
        let column = column(withIdentifier: NSUserInterfaceItemIdentifier(AppModel.Sort.name.rawValue))
        guard column >= 0 else { return }
        enumerateAvailableRowViews { row, _ in
            if let cell = row.view(atColumn: column) as? NameCell, cell.entryId == id { cell.setThumb(image) }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        return menuForRow?(row >= 0 ? row : nil)
    }

    override func keyDown(with event: NSEvent) {
        slowClick.cancel()
        if let key = FileKey(event), onKey?(key) == true { return }
        super.keyDown(with: event)
    }

    final class TextCell: NSTableCellView {
        let label = NSTextField(labelWithString: "")
        init(identifier: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            self.identifier = identifier
            label.textColor = Theme.NS.textSecondary
            label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            label.lineBreakMode = .byTruncatingTail
            textField = label            // lets the table colour it on selection
            addSubview(label)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        /// Secondary grey; white on the accent plate of a selected row.
        override var backgroundStyle: NSView.BackgroundStyle {
            didSet { label.textColor = backgroundStyle == .emphasized ? Theme.NS.onAccent : Theme.NS.textSecondary }
        }
        override func layout() {
            super.layout()
            label.frame = NSRect(x: 0, y: (bounds.height - 17) / 2, width: bounds.width, height: 17)
        }
    }

    /// The 16 pt rounded tile behind a file's glyph.
    private final class Tile: NSView {
        var fill: NSColor? { didSet { needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) {
            guard let fill else { return }
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: Theme.Radius.icon, yRadius: Theme.Radius.icon).fill()
        }
    }

    /// Stripes and the accent selection of the design: a rounded accent plate (forest, amber in dark) with on-accent text.
    final class PlateRow: NSTableRowView {
        var odd = false
        override var isEmphasized: Bool { get { true } set {} }
        override func drawBackground(in dirtyRect: NSRect) {
            guard odd, !isSelected else { return }
            Theme.NS.rowStripe.setFill()
            bounds.fill()
        }
        override func drawSelection(in dirtyRect: NSRect) {
            Theme.NS.accent.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: Theme.Radius.pill, yRadius: Theme.Radius.pill).fill()
        }
    }

    final class NameCell: NSTableCellView {
        private let icon = NSImageView()
        private let tile = Tile()
        private let thumb = NSView()
        private let label = NSTextField(labelWithString: "")
        private let badge = NSImageView()
        private(set) var entry: FileEntry?
        var entryId: String { entry?.id ?? "" }

        init(identifier: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            self.identifier = identifier
            thumb.wantsLayer = true
            thumb.layer?.contentsGravity = .resizeAspectFill
            label.lineBreakMode = .byTruncatingMiddle
            label.font = Theme.NSFonts.body
            label.textColor = Theme.NS.text
            textField = label            // lets the table colour it on selection
            badge.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "On this Mac")
            badge.contentTintColor = Theme.NS.textTertiary
            badge.toolTip = "A copy of this file is on this Mac"
            thumb.layer?.cornerRadius = Theme.Radius.icon
            thumb.layer?.masksToBounds = true
            for v in [tile, icon, thumb, label, badge] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ e: FileEntry, image: IOSurface?, onMac: Bool) {
            entry = e
            label.stringValue = e.name
            icon.image = e.kind == .directory ? FileIcon.image(for: e) : FileIcon.glyph(for: e, pointSize: 10)
            icon.contentTintColor = e.kind == .directory ? nil : Theme.NS.iconGrey
            tile.fill = e.kind == .directory ? nil : Theme.NS.thumbs[abs(e.name.hashValue) % Theme.NS.thumbs.count]
            mark(onMac)
            setThumb(image)
        }

        func mark(_ onMac: Bool) { badge.isHidden = !onMac; needsLayout = true }

        func setThumb(_ image: IOSurface?) {
            thumb.layer?.contents = image
            icon.isHidden = image != nil
        }

        override var backgroundStyle: NSView.BackgroundStyle {
            didSet { label.textColor = backgroundStyle == .emphasized ? Theme.NS.onAccent : Theme.NS.text }
        }

        override func layout() {
            super.layout()
            let box = NSRect(x: 0, y: (bounds.height - Metric.listIcon) / 2, width: Metric.listIcon, height: Metric.listIcon)
            icon.frame = box
            tile.frame = box
            thumb.frame = box
            let x = box.maxX + Space.s
            let trailing = badge.isHidden ? 0 : Metric.listIcon + Space.xs
            label.frame = NSRect(x: x, y: (bounds.height - 17) / 2, width: max(0, bounds.width - x - trailing), height: 17)
            badge.frame = NSRect(x: bounds.width - Metric.listIcon, y: box.minY, width: Metric.listIcon, height: Metric.listIcon)
        }
    }
}
