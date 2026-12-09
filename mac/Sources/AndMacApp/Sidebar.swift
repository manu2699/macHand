import SwiftUI
import AppKit

/// Finder's sidebar, as the system control it is: an AppKit source list. The text size and the column the
/// symbols are centred in follow System Settings ▸ Appearance ▸ Sidebar icon size; the greying of an inactive
/// window and the selection are the system's own. Finder draws its symbols a step larger, in rows 4 pt taller
/// than a plain source list, and tints all of them with the accent; so does this (`Metric.sidebar`).
struct SourceList: NSViewRepresentable {
    struct Row: Equatable {
        var title: String
        var symbol: String
        var location: AppModel.Location
        var help = ""
    }
    struct Group: Equatable {
        var title: String
        var rows: [Row]
    }

    var groups: [Group]
    var selection: AppModel.Location
    /// Files over a row: `urls` nil when they are this window's own. Returns what dropping would do.
    var drop: (AppModel.Location, _ urls: [URL]?, _ perform: Bool) -> NSDragOperation
    var choose: (AppModel.Location) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let list = NSOutlineView()
        let column = NSTableColumn()
        column.resizingMask = .autoresizingMask
        list.addTableColumn(column)
        list.outlineTableColumn = column
        list.headerView = nil
        // The design draws its own rows: 28 pt, accent symbols, a soft accent plate for the selection.
        list.style = .plain
        list.rowSizeStyle = .custom
        list.rowHeight = Theme.Size.sidebarRow
        list.intercellSpacing = .zero
        list.backgroundColor = .clear
        list.selectionHighlightStyle = .none
        list.floatsGroupRows = false
        list.indentationPerLevel = 0
        list.allowsEmptySelection = true
        list.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        list.dataSource = context.coordinator
        list.delegate = context.coordinator
        context.coordinator.list = list
        // A file dragged from this window is a promise, one from Finder a file URL.
        list.registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })

        let scroll = NSScrollView()
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.drop = drop
        context.coordinator.update(groups, selection: selection, choose: choose)
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        /// The outline view wants objects it can recognise again.
        private final class Node {
            let title: String
            let row: Row?
            let children: [Node]
            init(_ title: String, row: Row? = nil, children: [Node] = []) {
                self.title = title; self.row = row; self.children = children
            }
        }

        weak var list: NSOutlineView?
        var drop: (AppModel.Location, [URL]?, Bool) -> NSDragOperation = { _, _, _ in [] }
        private var groups: [Group] = []
        private var nodes: [Node] = []
        private var choose: (AppModel.Location) -> Void = { _ in }
        private var syncing = false
        private var selection = AppModel.Location.folder("")

        override init() {
            super.init()
            for name in [NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(mainChanged), name: name, object: nil)
            }
        }

        /// The symbols grey with their window, as Finder's do: the tint is asked for again.
        @objc private func mainChanged(_ notification: Notification) {
            guard let list, notification.object as? NSWindow === list.window else { return }
            let shown = groups
            groups = []
            update(shown, selection: selection, choose: choose)
        }

        func update(_ new: [Group], selection: AppModel.Location, choose: @escaping (AppModel.Location) -> Void) {
            guard let list else { return }
            self.selection = selection
            self.choose = choose
            syncing = true
            defer { syncing = false }
            if new != groups {
                groups = new
                nodes = new.map { g in Node(g.title, children: g.rows.map { Node($0.title, row: $0) }) }
                list.reloadData()
                for node in nodes { list.expandItem(node) }
            }
            let wanted = (0..<list.numberOfRows).first { (list.item(atRow: $0) as? Node)?.row?.location == selection }
            if let wanted {
                if list.selectedRow != wanted { list.selectRowIndexes([wanted], byExtendingSelection: false) }
            } else {
                list.deselectAll(nil)
            }
        }

        func outlineView(_ view: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Node)?.children.count ?? nodes.count
        }
        func outlineView(_ view: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Node)?.children[index] ?? nodes[index]
        }
        func outlineView(_ view: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Node)?.row == nil }
        func outlineView(_ view: NSOutlineView, isGroupItem item: Any) -> Bool { (item as? Node)?.row == nil }
        func outlineView(_ view: NSOutlineView, shouldSelectItem item: Any) -> Bool { (item as? Node)?.row != nil }
        func outlineView(_ view: NSOutlineView, shouldCollapseItem item: Any) -> Bool { false }
        func outlineView(_ view: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { false }

        func outlineView(_ view: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            (item as? Node)?.row == nil ? 31 : Theme.Size.sidebarRow
        }

        func outlineView(_ view: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            (item as? Node)?.row == nil ? nil : PlateRow()
        }

        /// The selected row: the accent at 14 % (28 % in dark), radius 6, the full width of the list.
        private final class PlateRow: NSTableRowView {
            override var isEmphasized: Bool { get { true } set {} }
            override func drawSelection(in dirtyRect: NSRect) {
                guard isSelected else { return }
                var plate: NSColor?
                effectiveAppearance.performAsCurrentDrawingAppearance { plate = Theme.NS.accentTint.usingColorSpace(.sRGB) }
                (plate ?? Theme.NS.accentTint).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: Theme.Radius.control, yRadius: Theme.Radius.control).fill()
            }
        }

        func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node else { return nil }
            let id = NSUserInterfaceItemIdentifier(node.row == nil ? "group" : "row")
            let cell = view.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? Self.cell(id, image: node.row != nil)
            (cell.textField ?? cell.subviews.first as? NSTextField)?.stringValue = node.title
            if let row = node.row {
                cell.imageView?.image = NSImage(systemSymbolName: row.symbol, accessibilityDescription: nil)
                cell.imageView?.symbolConfiguration = .init(pointSize: 14, weight: .regular)
                cell.imageView?.contentTintColor = Theme.NS.accent
                cell.toolTip = row.help.isEmpty ? nil : row.help
            }
            return cell
        }

        private static func cell(_ id: NSUserInterfaceItemIdentifier, image: Bool) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = id
            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = .byTruncatingMiddle
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            if image {
                text.font = Theme.NSFonts.body
                text.textColor = Theme.NS.text
                cell.textField = text
                let view = NSImageView()
                view.imageScaling = .scaleNone
                view.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(view)
                cell.imageView = view
                NSLayoutConstraint.activate([
                    view.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                    view.widthAnchor.constraint(equalToConstant: 18),
                    view.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    text.leadingAnchor.constraint(equalTo: view.trailingAnchor, constant: 8),
                    text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
                    text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
            } else {
                // A heading: 11 pt semibold, sentence case, near the bottom of its row.
                text.font = Theme.NSFonts.section
                text.textColor = Theme.NS.textTertiary
                NSLayoutConstraint.activate([
                    text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                    text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
                    text.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4),
                ])
            }
            return cell
        }

        private func operation(_ info: NSDraggingInfo, _ item: Any?, perform: Bool) -> NSDragOperation {
            guard let row = (item as? Node)?.row else { return [] }
            // Drags from this app have a source view; anything from outside has none.
            if info.draggingSource != nil { return drop(row.location, nil, perform) }
            let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                           options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            return urls.isEmpty ? [] : drop(row.location, urls, perform)
        }

        func outlineView(_ view: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                         proposedChildIndex index: Int) -> NSDragOperation {
            guard index == NSOutlineViewDropOnItemIndex else { return [] }
            return operation(info, item, perform: false)
        }

        func outlineView(_ view: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
            operation(info, item, perform: true) != []
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !syncing, let list, let row = (list.item(atRow: list.selectedRow) as? Node)?.row else { return }
            choose(row.location)
        }
    }
}
