import SwiftUI
import AppKit

/// Finder's sidebar, as the system control it is: an AppKit source list (drops onto folders and Trash work as in
/// Finder), drawn as the design's sidebar: 32 pt rows, Inter Medium 13.5 in the secondary colour, a soft forest
/// plate (cream in dark) behind the selected row with its text in ink, and caps section labels.
struct SourceList: NSViewRepresentable {
    struct Row: Equatable {
        var title: String
        var symbol: String
        var location: AppModel.Location
        var help = ""
        /// Greyed: the row leads to a screen that says why it has nothing to show.
        var dimmed = false
    }
    struct Group: Equatable {
        var title: String
        var rows: [Row]
        /// The heading folds its rows on a click (Finder's Show / Hide).
        var collapsible = false
        /// Starts folded; set again whenever the list is rebuilt.
        var collapsed = false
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
        // The design draws its own rows: 32 pt, secondary symbols, a soft plate for the selection.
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
            let collapsible: Bool
            let collapsed: Bool
            init(_ title: String, row: Row? = nil, children: [Node] = [], collapsible: Bool = false, collapsed: Bool = false) {
                self.title = title; self.row = row; self.children = children
                self.collapsible = collapsible; self.collapsed = collapsed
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
                nodes = new.map { g in
                    Node(g.title, children: g.rows.map { Node($0.title, row: $0) }, collapsible: g.collapsible, collapsed: g.collapsed)
                }
                list.reloadData()
                for node in nodes where !node.collapsed { list.expandItem(node) }
            }
            let wanted = (0..<list.numberOfRows).first { (list.item(atRow: $0) as? Node)?.row?.location == selection }
            if let wanted {
                if list.selectedRow != wanted { list.selectRowIndexes([wanted], byExtendingSelection: false) }
            } else {
                list.deselectAll(nil)
            }
            for r in 0..<list.numberOfRows {
                guard let row = (list.item(atRow: r) as? Node)?.row,
                      let cell = list.view(atColumn: 0, row: r, makeIfNecessary: false) as? NSTableCellView else { continue }
                Self.style(cell, selected: row.location == selection, dimmed: row.dimmed)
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
        func outlineView(_ view: NSOutlineView, shouldCollapseItem item: Any) -> Bool { (item as? Node)?.collapsible ?? false }
        func outlineView(_ view: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { false }

        func outlineView(_ view: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            (item as? Node)?.row == nil ? 36 : Theme.Size.sidebarRow + 2
        }

        func outlineView(_ view: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            (item as? Node)?.row == nil ? nil : PlateRow()
        }

        /// The selected row: forest at 9 % (cream at 12 % in dark), radius 9, the full width of the list, with
        /// 2 pt between rows.
        private final class PlateRow: NSTableRowView {
            override var isEmphasized: Bool { get { true } set {} }
            override func drawSelection(in dirtyRect: NSRect) {
                guard isSelected else { return }
                var plate: NSColor?
                effectiveAppearance.performAsCurrentDrawingAppearance { plate = Theme.NS.accentTint.usingColorSpace(.sRGB) }
                (plate ?? Theme.NS.accentTint).setFill()
                let r = bounds.insetBy(dx: 0, dy: 1)
                NSBezierPath(roundedRect: r, xRadius: Theme.Radius.chip, yRadius: Theme.Radius.chip).fill()
            }
        }

        /// Secondary when resting, ink and semibold on the selection plate.
        private static func style(_ cell: NSTableCellView, selected on: Bool, dimmed: Bool = false) {
            let rest = dimmed ? Theme.NS.textTertiary : Theme.NS.textSecondary
            cell.textField?.textColor = on ? Theme.NS.text : rest
            cell.textField?.font = on ? Theme.NSFonts.bodyStrong.withSize(13.5) : Theme.NSFonts.sidebar
            cell.imageView?.contentTintColor = on ? Theme.NS.text : rest
        }

        func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node else { return nil }
            let id = NSUserInterfaceItemIdentifier(node.row == nil ? "group" : "row")
            let cell = view.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? Self.cell(id, image: node.row != nil)
            let field = cell.textField ?? cell.subviews.first as? NSTextField
            if let row = node.row {
                field?.stringValue = node.title
                cell.imageView?.image = NSImage(systemSymbolName: row.symbol, accessibilityDescription: nil)
                cell.imageView?.symbolConfiguration = .init(pointSize: 15, weight: .medium)
                Self.style(cell, selected: row.location == selection, dimmed: row.dimmed)
                cell.toolTip = row.help.isEmpty ? nil : row.help
            } else {
                // Caps, spaced +0.08 em; VoiceOver reads the words as written.
                field?.attributedStringValue = NSAttributedString(string: node.title.uppercased(), attributes: [
                    .font: Theme.NSFonts.section, .foregroundColor: Theme.NS.textTertiary, .kern: Theme.sectionTracking])
                field?.setAccessibilityLabel(node.title)
                // A foldable heading shows its state and folds on a click.
                let chevron = cell.subviews.compactMap { $0 as? NSImageView }.first
                chevron?.isHidden = !node.collapsible
                if node.collapsible {
                    let open = view.isItemExpanded(node)
                    chevron?.image = NSImage(systemSymbolName: open ? "chevron.down" : "chevron.right",
                                             accessibilityDescription: open ? "Hide" : "Show")
                    cell.toolTip = open ? "Hide \(node.title)" : "Show \(node.title)"
                    cell.gestureRecognizers = [NSClickGestureRecognizer(target: self, action: #selector(toggleGroup(_:)))]
                } else {
                    cell.gestureRecognizers = []
                    cell.toolTip = nil
                }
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
                text.font = Theme.NSFonts.sidebar
                text.textColor = Theme.NS.textSecondary
                cell.textField = text
                let view = NSImageView()
                view.imageScaling = .scaleNone
                view.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(view)
                cell.imageView = view
                NSLayoutConstraint.activate([
                    view.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                    view.widthAnchor.constraint(equalToConstant: 18),
                    view.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    text.leadingAnchor.constraint(equalTo: view.trailingAnchor, constant: 10),
                    text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
                    text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
            } else {
                // A heading: Inter SemiBold 12, caps, near the bottom of its row; foldable ones carry a chevron.
                text.font = Theme.NSFonts.section
                text.textColor = Theme.NS.textTertiary
                let chevron = NSImageView()
                chevron.imageScaling = .scaleNone
                chevron.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
                chevron.contentTintColor = Theme.NS.textTertiary
                chevron.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(chevron)
                NSLayoutConstraint.activate([
                    text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                    text.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -6),
                    text.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -6),
                    chevron.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
                    chevron.centerYAnchor.constraint(equalTo: text.centerYAnchor),
                ])
            }
            return cell
        }

        /// A click on a foldable heading folds or unfolds its rows.
        @objc private func toggleGroup(_ click: NSClickGestureRecognizer) {
            guard let list, let cell = click.view else { return }
            let row = list.row(for: cell)
            guard row >= 0, let node = list.item(atRow: row) as? Node, node.collapsible else { return }
            if list.isItemExpanded(node) { list.collapseItem(node) } else { list.expandItem(node) }
            list.reloadItem(node, reloadChildren: false)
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
