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
    var onKey: ((GridView.Key) -> Bool)?
    var menuForRow: ((Int?) -> NSMenu?)?

    private static let dates: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    init() {
        super.init(frame: .zero)
        style = .inset
        rowHeight = 24
        usesAlternatingRowBackgroundColors = true
        allowsMultipleSelection = true
        columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for (key, width) in [(AppModel.Sort.name, 300.0), (.modified, 170), (.size, 80), (.kind, 150)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key.rawValue))
            column.title = key.rawValue
            column.width = width
            column.minWidth = 70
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
            cell.show(e, image: image)
            return cell
        }
        let text = makeView(withIdentifier: id, owner: nil) as? TextCell ?? TextCell(identifier: id)
        switch AppModel.Sort(rawValue: id.rawValue) {
        case .modified:
            text.label.stringValue = e.modifiedMs > 0
                ? Self.dates.string(from: Date(timeIntervalSince1970: Double(e.modifiedMs) / 1000)) : "--"
        case .size:
            text.label.stringValue = e.kind == .directory ? "--"
                : ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file)
        default:
            text.label.stringValue = FileIcon.kind(of: e)
        }
        return text
    }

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
        if let key = GridView.key(for: event), onKey?(key) == true { return }
        super.keyDown(with: event)
    }

    final class TextCell: NSView {
        let label = NSTextField(labelWithString: "")
        init(identifier: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            self.identifier = identifier
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func layout() {
            super.layout()
            label.frame = NSRect(x: 0, y: (bounds.height - 17) / 2, width: bounds.width, height: 17)
        }
    }

    final class NameCell: NSView {
        private let icon = NSImageView()
        private let thumb = NSView()
        private let label = NSTextField(labelWithString: "")
        private(set) var entryId = ""

        init(identifier: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            self.identifier = identifier
            thumb.wantsLayer = true
            thumb.layer?.contentsGravity = .resizeAspect
            label.lineBreakMode = .byTruncatingMiddle
            for v in [icon, thumb, label] as [NSView] { addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ e: FileEntry, image: IOSurface?) {
            entryId = e.id
            label.stringValue = e.name
            icon.image = FileIcon.image(for: e)
            setThumb(image)
        }

        func setThumb(_ image: IOSurface?) {
            thumb.layer?.contents = image
            icon.isHidden = image != nil
        }

        override func layout() {
            super.layout()
            let box = NSRect(x: 0, y: (bounds.height - 20) / 2, width: 20, height: 20)
            icon.frame = box
            thumb.frame = box
            label.frame = NSRect(x: 26, y: (bounds.height - 17) / 2, width: max(0, bounds.width - 26), height: 17)
        }
    }
}
