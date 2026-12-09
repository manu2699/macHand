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

    private var inTrash: Bool { model.coversFiles }

    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 168, ideal: 200, max: 280)
        } detail: {
            VStack(spacing: 0) {
                if model.isSearching && model.inFolder {
                    SearchBar()
                    Divider()
                }
                ZStack {
                    // Stays alive behind Trash and Storage, so coming back is instant.
                    ThumbGrid().opacity(inTrash ? 0 : 1).accessibilityHidden(inTrash)
                    if model.location == .trash { TrashView() }
                    else if model.location == .storage { StorageView() }
                    else if model.location == .duplicates { DuplicatesView(scan: model.duplicates) }
                    else if model.location == .notifications { NotificationsView() }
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
                Label("Timeline", systemImage: "calendar").tag(AppModel.ViewMode.timeline).help("Timeline (⌘3)")
                Label("Gallery", systemImage: "squares.below.rectangle").tag(AppModel.ViewMode.gallery).help("Gallery (⌘4)")
            }
            .pickerStyle(.segmented).labelStyle(.iconOnly).disabled(inTrash)

            Menu {
                ArrangeMenus(model: model)
            } label: {
                Label("Sort and Filter", systemImage: model.filter == .all ? "arrow.up.arrow.down" : "line.3.horizontal.decrease.circle.fill")
            }
            .help("Sort and filter").disabled(inTrash)

            Button { model.share() } label: { Label("Share", systemImage: "square.and.arrow.up") }
                .disabled(model.selectionCount == 0 || inTrash).help("Share")
            Button { model.moveToTrash(model.selection()) } label: { Label("Delete", systemImage: "trash") }
                .disabled(model.selectionCount == 0 || inTrash).help("Delete (⌫). Goes to the phone’s Trash, where you can get it back for 30 days. ⇧⌫ deletes permanently.")

            Menu {
                Button("Open") { model.openSelection() }.disabled(model.selectionCount == 0)
                Button("Quick Look") { model.quickLook() }.disabled(model.selectionCount == 0)
                Button("Get Info") { model.getInfo() }
                Divider()
                Button("Transfer to Mac…") { model.transferToFolder(model.selection()) }.disabled(model.selectionCount == 0)
                Button("Copy to Mac…") { model.copyToFolder(model.selection()) }.disabled(model.selectionCount == 0)
                Button("Review Photos and Videos") { model.startReview() }
                Button("New Folder") { model.newFolder() }.disabled(!model.inFolder)
                Button("Add to Phone…") { model.chooseUpload() }.disabled(!model.inFolder)
                Divider()
                Toggle("Show Hidden Files", isOn: $model.showHidden)
                Button("Refresh") { model.refresh() }
            } label: { Label("Actions", systemImage: "ellipsis.circle") }
                .help("Actions").disabled(inTrash)

            if model.notifications.capable { NotificationsButton() }
            if !model.transfers.isEmpty { TransfersButton() }
        }
    }
}

/// What the files are ordered and divided by; the timeline has its own two choices.
struct ArrangeMenus: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if model.viewMode == .timeline {
            Picker("Group Timeline By", selection: $model.timelinePeriod) {
                ForEach(Grouping.Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
        } else {
            SortMenu(model: model)
            Picker("Group By", selection: $model.groupBy) {
                ForEach(AppModel.GroupBy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu).disabled(model.viewMode == .gallery)
        }
        FilterMenu(model: model)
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
        VStack(spacing: 0) {
            if model.state == .connected { DeviceCard() }
            SourceList(groups: groups, selection: model.location, drop: drop) { target in
                // After the table has finished with the click: opening a folder updates this list again.
                DispatchQueue.main.async { if target != model.location { model.go(target) } }
            }
        }
    }

    /// Files dragged from the window move there (onto Trash: to Trash); files from Finder are copied there.
    private func drop(_ target: AppModel.Location, urls: [URL]?, perform: Bool) -> NSDragOperation {
        let local = urls == nil
        let items = model.dragging
        switch target {
        case .folder(let folder):
            if local {
                guard !items.isEmpty, !items.contains(where: { $0.id == folder }), folder != model.path else { return [] }
                if perform { DispatchQueue.main.async { model.move(items, to: folder) } }
                return .move
            }
            if perform, let urls { DispatchQueue.main.async { model.upload(urls, into: folder) } }
            return .copy
        case .trash:
            guard local, !items.isEmpty else { return [] }
            if perform { DispatchQueue.main.async { model.moveToTrash(items) } }
            return .move
        case .collection, .storage, .duplicates, .notifications:
            return []
        }
    }

    private var groups: [SourceList.Group] {
        let favorites = model.favorites.map {
            SourceList.Row(title: $0.name, symbol: $0.symbol, location: .folder($0.path))
        }
        var places = model.volumes.map { v in
            SourceList.Row(title: model.name(of: v.rootPath), symbol: Symbol.volume(v), location: .folder(v.rootPath),
                           help: v.totalBytes > 0 ? "\(Format.bytes(v.freeBytes)) of \(Format.bytes(v.totalBytes)) available" : "")
        }
        places.append(.init(title: "Trash", symbol: "trash", location: .trash))
        var cleanup = SmartCollection.allCases.map {
            SourceList.Row(title: $0.title, symbol: Symbol.collection($0), location: .collection($0), help: $0.explanation)
        }
        cleanup.append(.init(title: "Duplicates", symbol: "square.on.square", location: .duplicates,
                             help: "Exact copies, burst shots and similar photos"))
        cleanup.append(.init(title: "Storage", symbol: "chart.pie", location: .storage, help: "What takes up space"))
        return phone
            + (favorites.isEmpty ? [] : [.init(title: "Files", rows: favorites)])
            + [.init(title: "Locations", rows: places), .init(title: "Cleanup", rows: cleanup)]
    }

    /// The Phone group (Notifications; Messages and Clipboard come later) sits above Files. Give each a
    /// `Location` case and a row here.
    private var phone: [SourceList.Group] {
        guard model.notifications.capable else { return [] }
        return [.init(title: "Phone", rows: [
            .init(title: "Notifications", symbol: "bell", location: .notifications, help: "Notifications from the phone"),
        ])]
    }
}

/// The phone at the top of the sidebar: its own name, and how it is doing.
private struct DeviceCard: View {
    @EnvironmentObject var model: AppModel

    private var battery: String {
        let level = model.batteryPercent
        return level >= 88 ? "battery.100" : level >= 63 ? "battery.75" : level >= 38 ? "battery.50"
            : level >= 13 ? "battery.25" : "battery.0"
    }

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: Symbol.phone).font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.deviceName).font(.headline).lineLimit(1).truncationMode(.tail)
                HStack(spacing: Space.xs) {
                    Text("Connected").lineLimit(1)
                    if model.batteryPercent > 0 {
                        Text("·")
                        Image(systemName: battery).accessibilityHidden(true)
                        Text("\(model.batteryPercent)%").monospacedDigit()
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(model.deviceName), connected" + (model.batteryPercent > 0 ? ", battery \(model.batteryPercent) percent" : ""))
    }
}

enum Symbol {
    static let phone = "iphone.gen3"
    static let folder = "folder"
    static func volume(_ v: Andmac_V1_Volume) -> String { v.removable ? "sdcard" : phone }
    static func collection(_ c: SmartCollection) -> String {
        switch c {
        case .largest: return "arrow.up.right.square"
        case .largeVideos: return "film.stack"
        case .screenshots: return "camera.viewfinder"
        case .screenRecordings: return "record.circle"
        case .messaging: return "bubble.left.and.bubble.right"
        case .downloads: return "arrow.down.circle"
        case .oldApks: return "app.dashed"
        }
    }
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
        } else if let c = model.collection {
            if model.collecting { StateView(symbol: Symbol.collection(c), title: "Looking…", busy: true) }
            else { StateView(symbol: Symbol.collection(c), title: "Nothing Here", message: c.explanation) }
        } else if model.searching {
            StateView(symbol: "magnifyingglass", title: "Searching…", busy: true)
        } else if model.isSearching {
            StateView(symbol: "magnifyingglass", title: "No Results",
                      message: "Nothing \(model.searchScope == .phone ? "on this phone" : "in this folder") is named “\(model.search)”.")
        } else if model.viewMode == .timeline {
            if model.timelineLoading { StateView(symbol: "calendar", title: "Loading…", busy: true) }
            else {
                StateView(symbol: "calendar", title: "No Photos or Videos",
                          message: "The timeline shows the photos and videos in this folder and the folders inside it.")
            }
        } else if model.filter != .all {
            StateView(symbol: "line.3.horizontal.decrease.circle", title: "No \(model.filter.rawValue)",
                      message: "Choose Show Only → All Items to see everything here.")
        } else {
            StateView(symbol: Symbol.folder, title: "This Folder Is Empty",
                      message: "Drag files here to copy them to \(model.deviceName).")
        }
    }
}
