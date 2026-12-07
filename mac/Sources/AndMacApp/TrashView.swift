import SwiftUI
import AndMacCore

private struct TrashRow: Identifiable {
    let item: Andmac_V1_TrashItem
    var id: String { item.trashID }
    var name: String { item.name }
    var daysLeft: Int { max(0, Int((Double(item.expiresMs) / 1000 - Date().timeIntervalSince1970) / 86400)) }
    var icon: NSImage {
        var e = FileEntry(); e.name = item.name; e.kind = item.folder ? .directory : .other
        return FileIcon.image(for: e)
    }
}

/// Both kinds of trash on the phone as one list (004): select, then Put Back (button, menu or ⌘⌫).
struct TrashView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if model.trashed.isEmpty {
                StateView(symbol: "trash", title: "Trash Is Empty",
                          message: "Files you delete stay here for 30 days.")
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Text("\(Format.bytes(model.trashed.reduce(0) { $0 + $1.size })) still on the phone. Removed after 30 days.")
                            .foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button("Put Back") { model.restore(Array(model.trashSelection)) }
                            .smallButton().disabled(model.trashSelection.isEmpty)
                        Button("Delete…") { model.deleteForGood(Array(model.trashSelection)) }
                            .smallButton().disabled(model.trashSelection.isEmpty)
                        Button("Empty Trash…") { model.emptyTrash() }.smallButton()
                    }
                    .font(.subheadline).padding(.horizontal, Space.l).padding(.vertical, Space.s)
                    Divider()
                    table.background(DeleteKeys { model.deleteForGood(Array(model.trashSelection)) })
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var table: some View {
        Table(model.trashed.map(TrashRow.init), selection: $model.trashSelection) {
            TableColumn("Name") { row in
                HStack(spacing: Space.s) {
                    Image(nsImage: row.icon).resizable().frame(width: Metric.listIcon, height: Metric.listIcon)
                        .accessibilityHidden(true)
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    if row.item.folder {
                        Text(Format.count(Int(row.item.fileCount), "file")).foregroundStyle(.secondary)
                    }
                }
            }.width(min: 200, ideal: 320)
            TableColumn("Original Folder") { row in
                Text(model.name(of: (row.item.originalPath as NSString).deletingLastPathComponent))
                    .foregroundStyle(.secondary).help(row.item.originalPath)
            }.width(min: 100, ideal: 160)
            TableColumn("Size") { row in
                Text(Format.bytes(row.item.size)).foregroundStyle(.secondary).monospacedDigit()
            }.width(min: 60, ideal: 80)
            TableColumn("Time Left") { row in
                Text(Format.count(row.daysLeft, "day")).foregroundStyle(.secondary).monospacedDigit()
            }.width(min: 60, ideal: 80)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                Button("Put Back") { model.restore(Array(ids)) }
                Button("Delete Immediately…") { model.deleteForGood(Array(ids)) }
            }
        }
    }
}

/// ⌫ and ⇧⌫ in the Trash both delete permanently (after asking). SwiftUI's table does not pass them on.
private struct DeleteKeys: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Monitor { Monitor() }
    func updateNSView(_ view: Monitor, context: Context) { view.action = action }

    final class Monitor: NSView {
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // Not while a field is being typed in, or an alert or sheet is up.
                guard let self, let window = self.window, event.window === window, NSApp.modalWindow == nil,
                      window.attachedSheet == nil, !(window.firstResponder is NSText),
                      !event.modifierFlags.contains(.command) else { return event }   // ⌘⌫ is Put Back, in the menu
                switch FileKey(event) {
                case .trash, .deleteForGood:
                    DispatchQueue.main.async { self.action() }
                    return nil
                default: return event
                }
            }
        }
    }
}
