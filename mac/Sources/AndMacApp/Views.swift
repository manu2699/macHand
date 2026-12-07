import SwiftUI
import AndMacCore

struct RootView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        switch model.state {
        case .connected: BrowserView()
        default: ConnectView()
        }
    }
}

struct ConnectView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect to phone").font(.title2.bold())
            ForEach(model.pairedDevices, id: \.deviceId) { d in
                HStack {
                    Image(systemName: "iphone.gen3")
                    Text(d.name)
                    Spacer()
                    Button("Connect") { model.connect(d) }.disabled(model.state == .connecting)
                    Button("Unpair") { model.unpair(d) }
                }
            }
            Text("Pair a new phone: tap \"Pair a Mac\" in the Android app, then paste the payload shown under the QR code.")
                .foregroundStyle(.secondary)
            TextEditor(text: $model.payloadText)
                .font(.system(.caption, design: .monospaced))
                .frame(height: 90).border(.separator)
            Picker("Transport", selection: $model.transport) {
                ForEach(Transport.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).frame(width: 260)
            HStack {
                Button("Pair") { model.pair() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.state == .connecting || model.payloadText.isEmpty)
                if model.state == .connecting { ProgressView().controlSize(.small) }
            }
            if let e = model.error { Text(e).foregroundStyle(.red).textSelection(.enabled) }
            Spacer()
        }.padding(20)
    }
}

struct BrowserView: View {
    @EnvironmentObject var model: AppModel
    private let columns = [GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 10)]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.up() } label: { Image(systemName: "chevron.up") }
                Text(model.path).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.head)
                Spacer()
                Button("Disconnect") { model.disconnect() }
            }.padding(8)
            Divider()
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(model.entries, id: \.id) { e in
                        Cell(entry: e).onAppear { model.cellAppeared(e) }
                            .onTapGesture(count: 2) { if e.kind == .directory { model.open(e.id) } }
                    }
                }.padding(12)
            }
            Divider()
            HStack(spacing: 12) {
                Text("\(model.deviceName) · \(model.endpoint) · \(model.protocolName)")
                Text("\(model.entries.count) items")
                if model.loading { ProgressView().controlSize(.mini) }
                Spacer()
                Text(model.statsLine)
                if let e = model.error { Text(e).foregroundStyle(.red) }
            }.font(.caption).foregroundStyle(.secondary).padding(6)
        }
    }
}

struct Cell: View {
    @EnvironmentObject var model: AppModel
    let entry: FileEntry

    var body: some View {
        // Reading thumbTick makes the cell refresh when any thumbnail arrives.
        let _ = model.thumbTick
        VStack(spacing: 4) {
            // Square base decides the cell size; content is an overlay so a fill-scaled image can't resize it.
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    // T0 placeholder: grey box until a thumbnail arrives.
                    ZStack {
                        RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.18))
                        if entry.kind == .directory {
                            Image(systemName: "folder.fill").font(.system(size: 40)).foregroundStyle(.blue.opacity(0.7))
                        } else if let img = model.image(for: entry.id) {
                            Image(nsImage: img).resizable().scaledToFill()
                        } else if entry.thumbVersion.isEmpty || model.thumbFailed(entry.id) {
                            Image(systemName: TypeIcon.symbol(for: entry.kind)).font(.system(size: 32)).foregroundStyle(.secondary)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Text(entry.name).font(.caption).lineLimit(1).truncationMode(.middle)
        }
    }
}

/// SF Symbol shown when a file has no thumbnail (never an endless grey placeholder).
enum TypeIcon {
    static func symbol(for kind: Andmac_V1_FileKind) -> String {
        switch kind {
        case .directory: return "folder.fill"
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "music.note"
        case .document: return "doc.text"
        case .apk: return "app.badge"
        case .archive: return "doc.zipper"
        default: return "doc"
        }
    }
}
