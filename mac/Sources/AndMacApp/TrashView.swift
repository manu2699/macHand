import SwiftUI
import AndMacCore

private struct TrashRow: Identifiable {
    let item: Andmac_V1_TrashItem
    var id: String { item.trashID }
    var name: String { item.name }
    var daysLeft: Int { max(0, Int((Double(item.expiresMs) / 1000 - Date().timeIntervalSince1970) / 86400)) }
    var icon: NSImage {
        var e = FileEntry(); e.name = item.name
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
                        Text("Items are removed for good after 30 days.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Put Back") { model.restore(Array(model.trashSelection)) }
                            .smallButton().disabled(model.trashSelection.isEmpty)
                    }
                    .font(.subheadline).padding(.horizontal, Space.l).padding(.vertical, Space.s)
                    Divider()
                    table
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
            if !ids.isEmpty { Button("Put Back") { model.restore(Array(ids)) } }
        }
    }
}
