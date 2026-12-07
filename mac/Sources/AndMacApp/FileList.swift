import AppKit
import IOSurface
import UniformTypeIdentifiers
import AndMacCore

/// The icons macOS itself would use for these files.
enum FileIcon {
    private static var cache: [String: NSImage] = [:]

    static func type(of e: FileEntry) -> UTType {
        if e.kind == .directory { return .folder }
        return UTType(filenameExtension: (e.name as NSString).pathExtension) ?? .data
    }

    static func image(for e: FileEntry) -> NSImage {
        let type = type(of: e)
        if let cached = cache[type.identifier] { return cached }
        let image = NSWorkspace.shared.icon(for: type)
        cache[type.identifier] = image
        return image
    }

    static func kind(of e: FileEntry) -> String {
        if e.kind == .directory { return "Folder" }
        if (e.name as NSString).pathExtension.lowercased() == "apk" { return "Android app" }
        let description = type(of: e).localizedDescription ?? "Document"
        return description.prefix(1).uppercased() + description.dropFirst()
    }
}

/// Finder's list view: Name, Date Modified, Size, Kind; click a column to sort.
final class FileTable: NSTableView {
    var onKey: ((FileKey) -> Bool)?
    var onDragEnd: (() -> Void)?
    var isOnMac: (FileEntry) -> Bool = { _ in false }
    var menuForRow: ((Int?) -> NSMenu?)?

    init() {
        super.init(frame: .zero)
        style = .inset
        rowHeight = Metric.listRowHeight
        usesAlternatingRowBackgroundColors = true
        allowsMultipleSelection = true
        allowsColumnReordering = false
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
        if let key = FileKey(event), onKey?(key) == true { return }
        super.keyDown(with: event)
    }

    final class TextCell: NSTableCellView {
        let label = NSTextField(labelWithString: "")
        init(identifier: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            self.identifier = identifier
            label.textColor = .secondaryLabelColor
            label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            label.lineBreakMode = .byTruncatingTail
            textField = label            // lets the table colour it on selection
            addSubview(label)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func layout() {
            super.layout()
            label.frame = NSRect(x: 0, y: (bounds.height - 17) / 2, width: bounds.width, height: 17)
        }
    }

    final class NameCell: NSTableCellView {
        private let icon = NSImageView()
        private let thumb = NSView()
        private let label = NSTextField(labelWithString: "")
        private let badge = NSImageView()
        private(set) var entry: FileEntry?
        var entryId: String { entry?.id ?? "" }

        init(identifier: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            self.identifier = identifier
            thumb.wantsLayer = true
            thumb.layer?.contentsGravity = .resizeAspect
            label.lineBreakMode = .byTruncatingMiddle
            textField = label            // lets the table colour it on selection
            badge.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "On this Mac")
            badge.contentTintColor = .secondaryLabelColor
            badge.toolTip = "A copy of this file is on this Mac"
            for v in [icon, thumb, label, badge] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ e: FileEntry, image: IOSurface?, onMac: Bool) {
            entry = e
            label.stringValue = e.name
            icon.image = FileIcon.image(for: e)
            mark(onMac)
            setThumb(image)
        }

        func mark(_ onMac: Bool) { badge.isHidden = !onMac; needsLayout = true }

        func setThumb(_ image: IOSurface?) {
            thumb.layer?.contents = image
            icon.isHidden = image != nil
        }

        override func layout() {
            super.layout()
            let box = NSRect(x: 0, y: (bounds.height - Metric.listIcon) / 2, width: Metric.listIcon, height: Metric.listIcon)
            icon.frame = box
            thumb.frame = box
            let x = box.maxX + Space.s
            let trailing = badge.isHidden ? 0 : Metric.listIcon + Space.xs
            label.frame = NSRect(x: x, y: (bounds.height - 17) / 2, width: max(0, bounds.width - x - trailing), height: 17)
            badge.frame = NSRect(x: bounds.width - Metric.listIcon, y: box.minY, width: Metric.listIcon, height: Metric.listIcon)
        }
    }
}
