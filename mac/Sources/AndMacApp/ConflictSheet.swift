import SwiftUI
import AppKit
import AndMacCore

/// One side of a name conflict: what is there now, for the comparison cards.
struct ConflictSide {
    var title: String
    var name: String
    var size: Int64
    var modifiedMs: Int64

    init(title: String, name: String, size: Int64, modifiedMs: Int64) {
        self.title = title; self.name = name; self.size = size; self.modifiedMs = modifiedMs
    }

    init(title: String, entry e: FileEntry) { self.init(title: title, name: e.name, size: Int64(clamping: e.size), modifiedMs: e.modifiedMs) }

    init?(title: String, url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
        self.init(title: title, name: url.lastPathComponent, size: Int64(values.fileSize ?? 0),
                  modifiedMs: Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000))
    }
}

/// "An item named X already exists": the board's sheet, with the phone's and the Mac's file side by side.
struct ConflictSheet: View {
    var name: String
    var place: String
    var note: String
    var replace: String
    var sides: [ConflictSide]
    var more: Int
    var answer: (NSApplication.ModalResponse, Bool) -> Void
    private final class Flag: ObservableObject { @Published var all = false }
    @StateObject private var flag = Flag()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.warning).frame(width: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text("An item named “\(name)” already exists in \(place).")
                        .font(Theme.Font.titleSmall).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    Text(note.isEmpty ? "Do you want to replace it with the one you’re copying?" : note)
                        .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !sides.isEmpty {
                HStack(spacing: 16) { ForEach(sides.indices, id: \.self) { card(sides[$0]) } }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.controlBg))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.separator))
                    .padding(.top, 14)
            }
            HStack {
                if more > 0 {
                    Toggle("Apply to all (\(more) more)", isOn: $flag.all).toggleStyle(.checkbox).font(Theme.Font.caption)
                }
                Spacer()
                Button("Skip") { answer(.alertSecondButtonReturn, flag.all) }.buttonStyle(BorderedChrome())
                    .keyboardShortcut(.cancelAction)
                Button("Keep Both") { answer(.alertFirstButtonReturn, flag.all) }.buttonStyle(BorderedChrome())
                    .keyboardShortcut(.defaultAction)
                Button(replace) { answer(.alertThirdButtonReturn, flag.all) }.buttonStyle(BorderedChrome(prominent: true))
            }.padding(.top, 14)
        }
        .padding(20).frame(width: 460)
        .background(Glass(tint: Theme.windowGlass, material: .popover))
    }

    private func card(_ side: ConflictSide) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: Theme.Radius.control)
                .fill(Color(nsColor: Theme.NS.thumbs[side.name.count % Theme.NS.thumbs.count]))
                .frame(width: 44, height: 44)
                .overlay(Image(systemName: "photo").foregroundStyle(Theme.iconGrey))
            VStack(alignment: .leading, spacing: 1) {
                Text(side.title).font(Theme.Font.bodyStrong).foregroundStyle(Theme.text)
                Text(Format.bytes(side.size)).font(Theme.Font.meta).foregroundStyle(Theme.textSecondary)
                if side.modifiedMs > 0 { Text(Format.date(ms: side.modifiedMs)).font(Theme.Font.meta).foregroundStyle(Theme.textSecondary) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Asks, and returns the choice and whether it applies to the rest. A panel of its own, modal, so the
    /// callers can keep asking one name after another.
    @MainActor
    static func ask(name: String, place: String, note: String, replace: String, sides: [ConflictSide],
                    more: Int) -> (NSApplication.ModalResponse, Bool) {
        var result: (NSApplication.ModalResponse, Bool) = (.alertSecondButtonReturn, false)
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: ConflictSheet(name: name, place: place, note: note, replace: replace,
                                                         sides: sides, more: more) { code, all in
            result = (code, all)
            NSApp.stopModal()
        })
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.center()
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return result
    }
}
