import SwiftUI
import AndMacCore

struct RootView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        switch model.state {
        case .connected: BrowserView()
        default: WelcomeView()
        }
    }
}

/// A Finder window onto the phone.
struct BrowserView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 280)
        } detail: {
            VStack(spacing: 0) {
                ZStack {
                    // Stays alive behind Trash, so coming back is instant.
                    ThumbGrid().opacity(model.location == .trash ? 0 : 1)
                    if model.location == .trash { TrashView() }
                    else if model.entries.isEmpty && !model.loading {
                        EmptyFolder().allowsHitTesting(false)   // drops still reach the folder underneath
                    }
                }
                .overlay(alignment: .bottom) { Toast() }
                // Finder's order: path bar, then status bar.
                Divider()
                Breadcrumbs()
                Divider()
                StatusBar()
            }
            .navigationTitle(model.title)
            .toolbar { toolbar }
            .searchable(text: $model.search, placement: .toolbar, prompt: "Search this folder")
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.back() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(!model.canGoBack).help("Back")
            Button { model.forward() } label: { Label("Forward", systemImage: "chevron.right") }
                .disabled(!model.canGoForward).help("Forward")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("View", selection: $model.viewMode) {
                Image(systemName: "square.grid.2x2").help("Icons").tag(AppModel.ViewMode.icons)
                Image(systemName: "list.bullet").help("List").tag(AppModel.ViewMode.list)
            }.pickerStyle(.segmented)
            Menu {
                Picker("Sort by", selection: Binding(get: { model.sort }, set: { model.sort(by: $0, ascending: $0 == .name || $0 == .kind) })) {
                    ForEach(AppModel.Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.inline)
                Picker("Order", selection: Binding(get: { model.ascending }, set: { model.sort(by: model.sort, ascending: $0) })) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }.pickerStyle(.inline)
            } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }.help("Sort")

            Button { model.quickLook() } label: { Label("Quick Look", systemImage: "eye") }
                .disabled(model.selectionCount == 0).help("Quick Look (Space)")
            Button { model.copyToFolder(model.selection()) } label: { Label("Save to Mac", systemImage: "square.and.arrow.down") }
                .disabled(model.selectionCount == 0).help("Save the selected files to this Mac")
            Button { model.chooseUpload() } label: { Label("Add to Phone", systemImage: "plus") }
                .disabled(model.location == .trash).help("Add files from this Mac to this folder")
            Button { model.moveToTrash(model.selection()) } label: { Label("Move to Trash", systemImage: "trash") }
                .disabled(model.selectionCount == 0).help("Move to Trash (⌘⌫). You can get it back for 30 days.")
            TransfersButton()
        }
    }
}

private struct Sidebar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        List(selection: Binding<AppModel.Location?>(
            get: { model.location },
            set: { if let target = $0, target != model.location { model.go(target) } }
        )) {
            if !model.favorites.isEmpty {
                Section("Favorites") {
                    ForEach(model.favorites) { f in
                        Label(f.name, systemImage: f.symbol).tag(AppModel.Location.folder(f.path))
                    }
                }
            }
            Section("Locations") {
                ForEach(model.volumes, id: \.rootPath) { v in
                    Label(model.name(of: v.rootPath), systemImage: v.removable ? "sdcard" : "iphone.gen3")
                        .tag(AppModel.Location.folder(v.rootPath))
                }
                Label("Trash", systemImage: "trash").tag(AppModel.Location.trash)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { ConnectionBadge() }
    }
}

private struct ConnectionBadge: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(.green).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text("Connected").font(.callout)
                Text("over \(model.linkName)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("Disconnect") { model.disconnect() }
                if let d = model.pairedDevices.first { Button("Forget This Phone…") { model.forget(d) } }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// Where you are, from the phone down. Every step but the last is a click away.
private struct Breadcrumbs: View {
    @EnvironmentObject var model: AppModel

    private var crumbs: [(name: String, symbol: String, target: AppModel.Location)] {
        if model.location == .trash {
            return [(model.deviceName, "iphone.gen3", .folder(model.volumes.first?.rootPath ?? "")),
                    ("Trash", "trash", .trash)]
        }
        return model.crumbs.enumerated().map { i, c in (c.name, i == 0 ? "iphone.gen3" : "folder.fill", .folder(c.path)) }
    }

    var body: some View {
        let list = crumbs
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, crumb in
                    if i > 0 { Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.tertiary) }
                    Button { model.go(crumb.target) } label: {
                        Label(crumb.name, systemImage: crumb.symbol).lineLimit(1)
                            .fontWeight(i == list.count - 1 ? .semibold : .regular)
                            .foregroundStyle(i == list.count - 1 ? .primary : .secondary)
                    }
                    .buttonStyle(.accessoryBar)
                    .disabled(i == list.count - 1)
                }
            }.padding(.horizontal, 8).padding(.vertical, 3)
        }
        .background(.bar)
    }
}

private struct StatusBar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 6) {
            Spacer()
            if model.loading { ProgressView().controlSize(.mini) }
            Text(model.statusText).lineLimit(1)
            Spacer()
        }
        .font(.caption).foregroundStyle(.secondary).padding(.vertical, 5)
        .background(.bar)
    }
}

/// What just happened, and anything that went wrong, floating above the files.
private struct Toast: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 6) {
            if let e = model.error {
                capsule {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(e).lineLimit(2)
                    Button { model.error = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
            }
            if !model.notice.isEmpty {
                capsule {
                    Text(model.notice)
                    if !model.undoable.isEmpty { Button("Undo") { model.restore(model.undoable) } }
                }
            }
        }.padding(.bottom, 12)
    }

    private func capsule<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10, content: content)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
    }
}

private struct EmptyFolder: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: model.search.isEmpty ? "folder" : "magnifyingglass").font(.system(size: 44))
            Text(model.search.isEmpty ? "This folder is empty" : "No matches in this folder").font(.title3)
            if model.search.isEmpty { Text("Drag files here to add them to your phone.").font(.callout) }
        }.foregroundStyle(.secondary)
    }
}

/// Both kinds of trash on the phone as one list (004).
private struct TrashView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Text("Deleted files stay here for 30 days. After that they are gone for good.")
                .font(.callout).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity)
            Divider()
            if model.trashed.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "trash").font(.system(size: 44))
                    Text("Trash is empty").font(.title3)
                }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.trashed, id: \.trashID) { item in
                    HStack(spacing: 10) {
                        Image(nsImage: icon(item)).resizable().frame(width: 24, height: 24)
                        VStack(alignment: .leading) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Text(detail(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button("Put Back") { model.restore([item.trashID]) }
                    }.padding(.vertical, 2)
                }
            }
        }.background(Color(nsColor: .controlBackgroundColor))
    }

    private func icon(_ item: Andmac_V1_TrashItem) -> NSImage {
        var e = FileEntry(); e.name = item.name
        return FileIcon.image(for: e)
    }

    private func detail(_ item: Andmac_V1_TrashItem) -> String {
        let days = max(0, Int((Double(item.expiresMs) / 1000 - Date().timeIntervalSince1970) / 86400))
        let size = ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)
        let folder = model.name(of: (item.originalPath as NSString).deletingLastPathComponent)
        return "From \(folder) · \(size) · \(days) days left"
    }
}
