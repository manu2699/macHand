import SwiftUI
import AndMacCore

struct RootView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Group {
            switch model.state {
            case .connected: BrowserView()
            default: WelcomeView()
            }
        }
        .navigationTitle(model.title)
    }
}

/// A Finder window onto the phone.
struct BrowserView: View {
    @EnvironmentObject var model: AppModel

    private var inTrash: Bool { model.location == .trash }

    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 168, ideal: 200, max: 280)
        } detail: {
            VStack(spacing: 0) {
                ZStack {
                    // Stays alive behind Trash, so coming back is instant.
                    ThumbGrid().opacity(inTrash ? 0 : 1).accessibilityHidden(inTrash)
                    if inTrash { TrashView() }
                    else { FolderState().allowsHitTesting(false) }   // drops still reach the folder underneath
                }
                .overlay(alignment: .bottom) { Toast() }
                // Finder's order: path bar, then status bar.
                Divider()
                PathBar()
                Divider()
                StatusBar()
            }
            .navigationTitle(model.title)
            .toolbar { toolbar }
            .searchable(text: $model.search, placement: .toolbar, prompt: "Search")
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.back() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(!model.canGoBack).help("Back (⌘[)")
            Button { model.forward() } label: { Label("Forward", systemImage: "chevron.right") }
                .disabled(!model.canGoForward).help("Forward (⌘])")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("View", selection: $model.viewMode) {
                Label("Icons", systemImage: "square.grid.2x2").tag(AppModel.ViewMode.icons).help("Icons (⌘1)")
                Label("List", systemImage: "list.bullet").tag(AppModel.ViewMode.list).help("List (⌘2)")
                Label("Gallery", systemImage: "squares.below.rectangle").tag(AppModel.ViewMode.gallery).help("Gallery (⌘4)")
            }
            .pickerStyle(.segmented).labelStyle(.iconOnly).disabled(inTrash)

            Menu {
                SortMenu(model: model)
                FilterMenu(model: model)
            } label: {
                Label("Sort and Filter", systemImage: model.filter == .all ? "arrow.up.arrow.down" : "line.3.horizontal.decrease.circle.fill")
            }
            .help("Sort and filter").disabled(inTrash)

            Button { model.share() } label: { Label("Share", systemImage: "square.and.arrow.up") }
                .disabled(model.selectionCount == 0 || inTrash).help("Share")
            Button { model.moveToTrash(model.selection()) } label: { Label("Move to Trash", systemImage: "trash") }
                .disabled(model.selectionCount == 0 || inTrash).help("Move to Trash (⌫). You can get it back for 30 days. ⇧⌫ deletes permanently.")

            Menu {
                Button("Open") { model.openSelection() }.disabled(model.selectionCount == 0)
                Button("Quick Look") { model.quickLook() }.disabled(model.selectionCount == 0)
                Button("Get Info") { model.getInfo() }
                Divider()
                Button("Save to Mac…") { model.copyToFolder(model.selection()) }.disabled(model.selectionCount == 0)
                Button("Add Files to Phone…") { model.chooseUpload() }
                Divider()
                Toggle("Show Hidden Files", isOn: $model.showHidden)
                Button("Refresh") { model.refresh() }
            } label: { Label("Actions", systemImage: "ellipsis.circle") }
                .help("Actions").disabled(inTrash)

            if !model.transfers.isEmpty { TransfersButton() }
        }
    }
}

struct SortMenu: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Menu("Sort By") {
            Picker("Sort By", selection: Binding(get: { model.sort },
                                                 set: { model.sort(by: $0, ascending: $0 == .name || $0 == .kind) })) {
                ForEach(AppModel.Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.inline).labelsHidden()
            Divider()
            Picker("Order", selection: Binding(get: { model.ascending }, set: { model.sort(by: model.sort, ascending: $0) })) {
                Text("Ascending").tag(true)
                Text("Descending").tag(false)
            }.pickerStyle(.inline).labelsHidden()
        }
    }
}

struct FilterMenu: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Menu("Show Only") {
            Picker("Show Only", selection: $model.filter) {
                ForEach(AppModel.Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.inline).labelsHidden()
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
                    Label(model.name(of: v.rootPath), systemImage: Symbol.volume(v))
                        .tag(AppModel.Location.folder(v.rootPath))
                        .help(v.totalBytes > 0 ? "\(Format.bytes(v.freeBytes)) of \(Format.bytes(v.totalBytes)) available" : "")
                }
                Label("Trash", systemImage: "trash").tag(AppModel.Location.trash)
            }
        }
        .listStyle(.sidebar)
    }
}

/// One symbol per thing, wherever it appears (sidebar, path bar, states).
enum Symbol {
    static let phone = "iphone.gen3"
    static let folder = "folder"
    static func volume(_ v: Andmac_V1_Volume) -> String { v.removable ? "sdcard" : phone }
    static func link(_ name: String) -> String { name == "USB" ? "cable.connector" : "wifi" }
}

/// What to say when there are no files to show.
private struct FolderState: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if !model.entries.isEmpty {
            EmptyView()
        } else if model.loading {
            if model.slow { StateView(symbol: Symbol.folder, title: "Loading…", busy: true) }
        } else if !model.search.isEmpty {
            StateView(symbol: "magnifyingglass", title: "No Results", message: "Nothing in this folder is named “\(model.search)”.")
        } else if model.filter != .all {
            StateView(symbol: "line.3.horizontal.decrease.circle", title: "No \(model.filter.rawValue)",
                      message: "Choose Show Only → All Items to see everything here.")
        } else {
            StateView(symbol: Symbol.folder, title: "This Folder Is Empty",
                      message: "Drag files here to copy them to \(model.deviceName).")
        }
    }
}
