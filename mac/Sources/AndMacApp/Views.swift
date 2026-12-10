import SwiftUI
import AppKit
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
        .tint(Theme.accent)
        .background(WindowChrome())
    }
}

/// The window the design draws: no title bar (the traffic lights float over the sidebar), content under it,
/// and the glass behind showing through.
struct WindowChrome: NSViewRepresentable {
    private final class Anchor: NSView {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); WindowChrome.apply(window) }
    }
    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ view: NSView, context: Context) { WindowChrome.apply(view.window) }

    static func apply(_ window: NSWindow?) {
        guard let window else { return }
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        window.toolbar = nil
        window.isOpaque = false
        window.backgroundColor = .clear
    }
}

/// A Finder window onto the phone, drawn as in the design: sidebar with the phone's card, then toolbar, files,
/// path bar and status bar.
struct BrowserView: View {
    @EnvironmentObject var model: AppModel

    private var inTrash: Bool { model.coversFiles }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar().frame(width: Theme.Size.sidebarWidth)
            VStack(spacing: 0) {
                ToolbarBar().disabled(model.filesOff)
                if model.isSearching && model.inFolder {
                    SearchBar()
                }
                ZStack {
                    // Stays alive behind Trash and Storage, so coming back is instant.
                    ThumbGrid().opacity(inTrash || model.filesOff ? 0 : 1).accessibilityHidden(inTrash || model.filesOff)
                    if model.filesOff {
                        StateView(symbol: "lock", title: "File sharing is off on \(model.deviceName)",
                                  message: "Turn it on in macHand on your phone.")
                    }
                    else if model.location == .trash { TrashView() }
                    else if model.location == .storage { StorageView() }
                    else if model.location == .duplicates { DuplicatesView(scan: model.duplicates) }
                    else if model.location == .notifications { NotificationsView() }
                    else if model.location == .clipboard { ClipboardView() }
                    else if model.location == .macDrop { MacDropView(drop: model.drop) }
                    else if model.location == .collections { HubView() }
                    else { FolderState().allowsHitTesting(false) }   // drops still reach the folder underneath
                }
                .overlay(alignment: .bottom) { VStack(spacing: 0) { ClipToast(); Toast() } }
                if !model.coversFiles && !model.filesOff { PathBar() }
                StatusBar()
            }
            .background(Glass(tint: Theme.windowGlass))
        }
        .ignoresSafeArea()
    }
}

/// The 52 pt toolbar: back and forward, where you are, then the view, sort, filter, share, delete and search.
struct ToolbarBar: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var searchFocused: Bool

    private var inTrash: Bool { model.coversFiles }

    var body: some View {
        HStack(spacing: 12) {
            if !inTrash {
                HStack(spacing: 2) {
                    Button { model.back() } label: { Image(systemName: "chevron.left") }
                        .disabled(!model.canGoBack).help("Back (⌘[)").accessibilityLabel("Back")
                    Button { model.forward() } label: { Image(systemName: "chevron.right") }
                        .disabled(!model.canGoForward).help("Forward (⌘])").accessibilityLabel("Forward")
                }.buttonStyle(GlyphChrome())
            }
            Text(inTrash ? model.screenTitle : model.title).font(Theme.Font.title).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                .layoutPriority(0)
            Spacer(minLength: 8)
            if model.location == .clipboard {
                ClipboardBar()
            } else if model.location == .notifications {
                NotificationsBar()
            } else if model.location == .collections {
                Button { model.startReviewFromHub() } label: {
                    HStack(spacing: 6) { Image(systemName: "play").font(.system(size: 11)); Text("Start review") }
                        .font(Theme.Font.control).foregroundStyle(.white).padding(.horizontal, 11).frame(height: Theme.Size.controlHeight)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.control)
                            .fill(LinearGradient(colors: [Theme.accent, Color(red: 0.416, green: 0.361, blue: 1)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(.white.opacity(0.3)))
                }.buttonStyle(.plain)
            } else if model.location == .trash {
                HStack(spacing: 8) {
                    Button("Restore") { model.restore(Array(model.trashSelection)) }
                        .buttonStyle(BorderedChrome()).disabled(model.trashSelection.isEmpty)
                    Button("Empty Trash…") { model.emptyTrash() }
                        .buttonStyle(BorderedChrome(destructive: true)).disabled(model.trashed.isEmpty)
                }
            } else if !inTrash {
            HStack(spacing: 8) {
                Segmented(items: [
                    .init(value: .icons, symbol: "square.grid.2x2", help: "Icons (⌘1)"),
                    .init(value: .list, symbol: "list.bullet", help: "List (⌘2)"),
                    .init(value: .timeline, symbol: "calendar", help: "Timeline (⌘3)"),
                    .init(value: .gallery, symbol: "squares.below.rectangle", help: "Gallery (⌘4)"),
                ], selection: $model.viewMode).disabled(inTrash)

                Menu { SortMenu(model: model); Picker("Group By", selection: $model.groupBy) {
                    ForEach(AppModel.GroupBy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu).disabled(model.viewMode == .gallery) } label: {
                    barLabel("Sort", "chevron.down")
                }.barMenu().disabled(inTrash)

                Menu { FilterMenu(model: model) } label: {
                    barLabel("Filter", "line.3.horizontal.decrease", tinted: model.filter != .all)
                }.barMenu().disabled(inTrash)

                Button { model.share() } label: { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(IconChrome()).disabled(model.selectionCount == 0 || inTrash).help("Share")
                Button { model.moveToTrash(model.selection()) } label: { Image(systemName: "trash") }
                    .buttonStyle(IconChrome()).disabled(model.selectionCount == 0 || inTrash)
                    .help("Delete (⌫). Goes to the phone’s Trash, where you can get it back for 30 days. ⇧⌫ deletes permanently.")
                if !model.transfers.isEmpty { TransfersButton() }
                SearchField(focused: $searchFocused)
            }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Theme.Size.toolbarHeight)
        .background(Theme.barGlass)
        .edge(.bottom)
        .onChange(of: model.searchFocusTick) { _ in searchFocused = true }
    }

    private func barLabel(_ title: String, _ symbol: String, tinted: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(tinted ? Theme.accent : Theme.textSecondary)
            Text(title)
        }
        .font(Theme.Font.control).foregroundStyle(Theme.text)
        .padding(.horizontal, 11).frame(height: Theme.Size.controlHeight)
        .controlChrome()
    }
}

extension View {
    /// A menu drawn only by its own label, with no system arrow.
    func barMenu() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize() }
}

/// 140 × 26 search field: soft fill, glyph, placeholder.
struct SearchField: View {
    @EnvironmentObject var model: AppModel
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            TextField("Search", text: $model.search).textFieldStyle(.plain).font(Theme.Font.control)
                .foregroundStyle(Theme.text).focused(focused)
            if model.isSearching {
                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textTertiary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(width: Theme.Size.searchWidth, height: Theme.Size.controlHeight)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.field))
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

struct Sidebar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 38)          // room for the traffic lights
            if model.state == .connected { DeviceCard().padding(.horizontal, 10).padding(.bottom, 4) }
            SourceList(groups: groups, selection: model.collection != nil ? .collections : model.location, drop: drop) { target in
                // After the table has finished with the click: opening a folder updates this list again.
                DispatchQueue.main.async { if target != model.location { model.go(target) } }
            }
            .padding(.horizontal, 10)
        }
        .background(Glass(tint: Theme.sidebarGlass, material: .sidebar))
        .edge(.trailing)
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
        case .collection, .storage, .duplicates, .notifications, .clipboard, .macDrop, .collections:
            return []
        }
    }

    private var groups: [SourceList.Group] {
        // File sharing off: no volumes, no folders, no cleanup tools; the phone's card above keeps its other rows.
        if !model.filesShared { return [] }
        let favorites = model.favorites.map {
            SourceList.Row(title: $0.name, symbol: $0.symbol, location: .folder($0.path))
        }
        var places = model.volumes.map { v in
            SourceList.Row(title: model.name(of: v.rootPath), symbol: Symbol.volume(v), location: .folder(v.rootPath),
                           help: v.totalBytes > 0 ? "\(Format.bytes(v.freeBytes)) of \(Format.bytes(v.totalBytes)) available" : "")
        }
        places.append(.init(title: "Trash", symbol: "trash", location: .trash))
        var cleanup = [SourceList.Row(title: "Smart collections", symbol: "square.stack.3d.up", location: .collections,
                                      help: "Largest files, large videos, screenshots and more")]
        cleanup.append(.init(title: "Duplicates", symbol: "square.on.square", location: .duplicates,
                             help: "Exact copies, burst shots and similar photos"))
        cleanup.append(.init(title: "Storage", symbol: "chart.pie", location: .storage, help: "What takes up space"))
        return (favorites.isEmpty ? [] : [.init(title: "Files", rows: favorites)])
            + [.init(title: "Locations", rows: places), .init(title: "Cleanup", rows: cleanup)]
    }
}

/// The phone at the top of the sidebar: its own name and how it is doing, then the Phone rows.
private struct DeviceCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var notes: PhoneNotifications
    @EnvironmentObject var clip: PhoneClipboard

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: Symbol.phone).font(.system(size: 14)).foregroundStyle(Theme.accent)
                    .frame(width: Theme.Size.deviceChip, height: Theme.Size.deviceChip)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.chip).fill(Theme.accentChip))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.deviceName).font(Theme.Font.bodyStrong).foregroundStyle(Theme.text).lineLimit(1)
                    HStack(spacing: 5) {
                        StatusDot()
                        Text("Connected" + (model.batteryPercent > 0 ? " · \(model.batteryPercent)%" : ""))
                            .lineLimit(1).monospacedDigit()
                    }.font(Theme.Font.meta).foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4).padding(.bottom, 8)
            if notes.capable || clip.capable || model.drop.capable {
                Rectangle().fill(Theme.separatorSoft).frame(height: 1).padding(.bottom, 4)
            }
            if notes.capable {
                CardRow(title: "Notifications", symbol: "bell", selected: model.location == .notifications,
                        badge: notes.unread) { model.go(.notifications) }
            }
            if clip.capable {
                CardRow(title: "Clipboard", symbol: "doc.on.clipboard", selected: model.location == .clipboard) { model.go(.clipboard) }
            }
            DropRow(drop: model.drop, selected: model.location == .macDrop) { model.go(.macDrop) }
        }
        .padding(.top, 8).padding(.horizontal, 6).padding(.bottom, 6)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.controlBg))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(Theme.separator, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

private struct CardRow: View {
    var title: String
    var symbol: String
    var selected: Bool
    var badge = 0
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(Theme.accent).frame(width: 18)
                Text(title).font(Theme.Font.body).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                if badge > 0 { CountBadge(count: badge) }
            }
            .padding(.horizontal, 8).frame(height: Theme.Size.sidebarRow)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(selected ? Theme.accentTint : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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

/// Tabs, Clear all and Filter apps for the Notifications screen.
struct NotificationsBar: View {
    @EnvironmentObject var notes: PhoneNotifications

    var body: some View {
        HStack(spacing: 8) {
            Segmented(items: PhoneNotifications.Tab.allCases.map { .init(value: $0, title: $0.rawValue, help: $0.rawValue) },
                      selection: $notes.tab)
            Spacer(minLength: 8)
            Button("Clear all") { notes.dismiss(notes.log.items.map(\.key)) }
                .buttonStyle(BorderedChrome()).disabled(notes.log.items.isEmpty)
            Button { notes.tab = notes.tab; UserDefaults.standard.set("notifications", forKey: Prefs.tab)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) } label: {
                HStack(spacing: 5) { Image(systemName: "line.3.horizontal.decrease"); Text("Filter apps") }
            }.buttonStyle(BorderedChrome())
        }
    }
}

/// Sidebar row for macDrop; watches the drop object so it appears once the phone supports it.
private struct DropRow: View {
    @ObservedObject var drop: MacDrop
    var selected: Bool
    var action: () -> Void
    var body: some View {
        if drop.capable { CardRow(title: "macDrop", symbol: "paperplane", selected: selected, action: action) }
    }
}
