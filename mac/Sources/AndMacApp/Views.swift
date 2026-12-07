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
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.up() } label: { Image(systemName: "chevron.up") }
                Text(model.path).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.head)
                Spacer()
                Button("Copy to…") { model.copyToFolder(model.selection()) }
                Button("Upload…") { model.chooseUpload() }
                Button("Trash") { model.openTrash() }
                Button("Disconnect") { model.disconnect() }
            }.padding(8)
            Divider()
            ThumbGrid()
            Divider()
            if !model.transfers.isEmpty {
                TransferPanel()
                Divider()
            }
            HStack(spacing: 12) {
                Text("\(model.deviceName) · \(model.endpoint) · \(model.protocolName)")
                Text("\(model.entries.count) items")
                if model.loading { ProgressView().controlSize(.mini) }
                if !model.notice.isEmpty { Text(model.notice) }
                if !model.undoable.isEmpty { Button("Undo") { model.restore(model.undoable) }.controlSize(.small) }
                Spacer()
                Text(model.statsLine)
                if let e = model.error { Text(e).foregroundStyle(.red) }
            }.font(.caption).foregroundStyle(.secondary).padding(6)
        }
        .sheet(isPresented: $model.showingTrash) { TrashSheet().environmentObject(model) }
    }
}
