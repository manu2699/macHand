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
        .background(AmbientBackground())
        .background(WindowChrome())
    }
}

/// The window the design draws: no title bar (the traffic lights float over the sidebar), content under it, on the
/// ground and its ambient light.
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
                        StateView(symbol: "lock", title: "Files are off on \(model.deviceName)",
                                  message: "Turn on Files in MacHands on your phone. Notifications, Clipboard and macDrop keep working.")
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

/// The 60 pt toolbar: back and forward, where you are (Bricolage 20, with a line under it on the phone's own
/// screens), then the view, sort, filter, share, delete, search and the one primary action.
struct ToolbarBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var notes: PhoneNotifications
    @FocusState private var searchFocused: Bool

    private var inTrash: Bool { model.coversFiles }

    /// The line under the title on the phone's own screens.
    private var subtitle: String? {
        switch model.location {
        case .collections: return "Everything your phone and Mac do together"
        case .notifications:
            let apps = Set(notes.log.items.map(\.appName)).count
            let today = notes.log.items.filter { Calendar.current.isDateInToday($0.posted) }.count
            return apps == 0 ? "Phone alerts as Mac banners" : "\(Format.count(apps, "app")) · \(today.formatted()) today"
        case .clipboard: return "Copy on one, paste on the other"
        case .macDrop: return "Quick send between your devices"
        case .storage: return "What takes up space on \(model.deviceName)"
        case .duplicates: return "Exact copies, burst shots and similar photos"
        case .trash: return "Kept on the phone for 30 days"
        default: return nil
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if !inTrash {
                HStack(spacing: 2) {
                    Button { model.back() } label: { Image(systemName: "chevron.left") }
                        .disabled(!model.canGoBack).help("Back (⌘[)").accessibilityLabel("Back")
                    Button { model.forward() } label: { Image(systemName: "chevron.right") }
                        .disabled(!model.canGoForward).help("Forward (⌘])").accessibilityLabel("Forward")
                }.buttonStyle(GlyphChrome())
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(model.location == .collections ? "Overview" : inTrash ? model.screenTitle : (model.title.components(separatedBy: " ▸ ").last ?? model.title))
                    .font(Theme.Font.title).tracking(-0.3).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.middle)
                if let subtitle {
                    Text(subtitle).font(Theme.Font.subtitle).foregroundStyle(Theme.textTertiary).lineLimit(1)
                }
            }
            .layoutPriority(0)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if model.location == .clipboard {
                ClipboardBar()
            } else if model.location == .notifications {
                NotificationsBar()
            } else if model.location == .macDrop {
                MacDropBar(drop: model.drop)
            } else if model.location == .collections {
                if model.filesShared && model.phoneCan("search.filters") {
                    Button { model.startReviewFromHub() } label: {
                        HStack(spacing: 7) { Image(systemName: "play.fill").font(.system(size: 11)); Text("Start review") }
                    }
                    .buttonStyle(BorderedChrome())
                    .help("Review the biggest collection of photos and videos, one at a time")
                }
            } else if model.location == .trash {
                HStack(spacing: 8) {
                    Button("Restore") { model.restore(Array(model.trashSelection)) }
                        .buttonStyle(BorderedChrome()).disabled(model.trashSelection.isEmpty)
                    Button("Empty Trash…") { model.emptyTrash() }
                        .buttonStyle(BorderedChrome(destructive: true)).disabled(model.trashed.isEmpty)
                }
            } else if !inTrash && model.filesShared {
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
                    barLabel("arrow.up.arrow.down")
                }.barMenu().disabled(inTrash).help("Sort and group").accessibilityLabel("Sort")

                Menu { FilterMenu(model: model) } label: {
                    barLabel("line.3.horizontal.decrease", tinted: model.filter != .all)
                }.barMenu().disabled(inTrash).help(model.filter == .all ? "Show only" : "Showing only \(model.filter.rawValue)")
                    .accessibilityLabel("Filter")

                Button { model.share() } label: { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(IconChrome()).disabled(model.selectionCount == 0 || inTrash).help("Share")
                    .accessibilityLabel("Share")
                Button { model.moveToTrash(model.selection()) } label: { Image(systemName: "trash") }
                    .buttonStyle(IconChrome()).disabled(model.selectionCount == 0 || inTrash)
                    .help("Delete (⌫). Goes to the phone’s Trash, where you can get it back for 30 days. ⇧⌫ deletes permanently.")
                    .accessibilityLabel("Delete")
                if !model.transfers.isEmpty { TransfersButton() }
                SearchField(focused: $searchFocused)
                Button { model.transferToFolder(model.selection()) } label: {
                    // Full label when there is room, the glyph alone when the window is narrow; never taller than the bar's other controls.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) { Image(systemName: "arrow.down.to.line").font(.system(size: 12, weight: .semibold)); Text("Move to Mac").lineLimit(1) }
                            .fixedSize()
                        Image(systemName: "arrow.down.to.line").font(.system(size: 13, weight: .semibold)).fixedSize()
                    }
                }
                .buttonStyle(BorderedChrome(prominent: true))
                .fixedSize(horizontal: false, vertical: true)
                .disabled(model.selectionCount == 0)
                .help("Move the selection to a folder on this Mac (⇧⌘T). Copy to Mac (⌘S) keeps it on the phone too.")
            }
            }
        }
        .padding(.leading, 20).padding(.trailing, 24)
        .frame(height: Theme.Size.toolbarHeight)
        .background(Glass(tint: Theme.barGlass))
        .edge(.bottom)
        .onChange(of: model.searchFocusTick) { _ in searchFocused = true }
    }

    private func barLabel(_ symbol: String, tinted: Bool = false) -> some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .medium))
            .foregroundStyle(tinted ? Theme.accentText : Theme.text)
            .frame(width: Theme.Size.iconButtonWidth, height: Theme.Size.controlHeight)
            .controlChrome(fill: tinted ? Theme.warnChipFill : Theme.controlBg)
    }
}

extension View {
    /// A menu drawn only by its own label, with no system arrow.
    func barMenu() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize() }
}

/// 180 × 34 search field: soft fill, glyph, placeholder.
struct SearchField: View {
    @EnvironmentObject var model: AppModel
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textTertiary)
            TextField("Search", text: $model.search).textFieldStyle(.plain).font(Theme.Font.body)
                .foregroundStyle(Theme.text).focused(focused)
            if model.isSearching {
                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textTertiary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 11)
        .frame(width: Theme.Size.searchWidth, height: Theme.Size.controlHeight)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.field))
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
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 50)          // room for the traffic lights
            if model.state == .connected {
                DeviceCard().padding(.horizontal, 12).padding(.bottom, 4)
                PhoneSection().padding(.horizontal, 12)
            }
            SourceList(groups: groups, selection: model.location, drop: drop) { target in
                // After the table has finished with the click: opening a folder updates this list again.
                DispatchQueue.main.async { if target != model.location { model.go(target) } }
            }
            .padding(.horizontal, 12)
            if model.state == .connected && !model.transfers.isEmpty {
                Divider().padding(.horizontal, 12).opacity(0.5)
                TransfersRow().padding(.horizontal, 12).padding(.vertical, 8)
            }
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
        // File sharing off: the places stay listed so the Mac still shows where the files are; opening one says
        // that sharing is off on the phone.
        // Greyed with a tooltip when the phone has file sharing off, so nothing looks usable that is not.
        let off = !model.filesShared
        let offHelp = "Files are off on your phone"
        let favorites = model.favorites.map {
            SourceList.Row(title: $0.name, symbol: $0.symbol, location: .folder($0.path), help: off ? offHelp : "", dimmed: off)
        }
        let places = model.volumes.map { v in
            SourceList.Row(title: model.name(of: v.rootPath), symbol: Symbol.volume(v), location: .folder(v.rootPath),
                           help: off ? offHelp : v.totalBytes > 0 ? "\(Format.bytes(v.freeBytes)) of \(Format.bytes(v.totalBytes)) available" : "",
                           dimmed: off)
        }
        var storage = [SourceList.Row(title: "Storage", symbol: "chart.pie", location: .storage,
                                      help: off ? offHelp : "What takes up space", dimmed: off)]
        storage.append(.init(title: "Duplicates", symbol: "square.on.square", location: .duplicates,
                             help: off ? offHelp : "Exact copies, burst shots and similar photos", dimmed: off))
        storage.append(.init(title: "Trash", symbol: "trash", location: .trash, help: off ? offHelp : "", dimmed: off))
        // Files folds away while sharing is off (the rows stay one click away). A lone Locations entry would only
        // repeat the device card above, which opens the phone itself, so Locations shows for two or more volumes.
        return (favorites.isEmpty ? [] : [.init(title: "Files", rows: favorites, collapsible: true, collapsed: off)])
            + (places.count > 1 ? [.init(title: "Locations", rows: places)] : [])
            + [.init(title: "Storage", rows: storage)]
    }
}

/// The phone at the top of the sidebar: amber tile, its own name, and how it is connected.
private struct DeviceCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button(action: openPhone) { card }
            .buttonStyle(.plain)
            .help(model.filesShared ? "Open \(model.deviceName)" : "Overview")
            .accessibilityHint(model.filesShared ? "Opens the phone's storage" : "Opens the overview")
    }

    /// The phone's own storage when Files is on, otherwise the Overview (there is nothing to browse).
    private func openPhone() {
        if model.filesShared, let root = model.volumes.first?.rootPath { model.go(.folder(root)) } else { model.go(.collections) }
    }

    private var card: some View {
        HStack(spacing: 10) {
            IconTile(symbol: Symbol.phone, tile: .amber, size: Theme.Size.deviceChip)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.deviceName).font(Theme.font(Theme.Face.display, 13.5, fallback: .bold))
                    .foregroundStyle(Theme.text).lineLimit(1)
                HStack(spacing: 5) {
                    StatusDot(color: Theme.success)
                    Text(([model.linkName] + (model.batteryPercent > 0 ? ["\(model.batteryPercent)%"] : [])).filter { !$0.isEmpty }
                        .joined(separator: " · "))
                        .lineLimit(1).monospacedDigit()
                }.font(Theme.font(Theme.Face.medium, 12, fallback: .medium)).foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .glassCard(radius: Theme.Radius.large, padding: 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(model.deviceName), connected over \(model.linkName)"
                            + (model.batteryPercent > 0 ? ", battery \(model.batteryPercent) percent" : ""))
    }
}

/// The phone's own screens: Overview, then the features it supports.
private struct PhoneSection: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var notes: PhoneNotifications
    @EnvironmentObject var clip: PhoneClipboard

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionLabel(text: "Phone").padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 6)
            CardRow(title: "Overview", symbol: "house", selected: model.location == .collections || model.collection != nil) {
                model.go(.collections)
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
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Theme.text : Theme.textSecondary).frame(width: 18)
                Text(title).font(selected ? Theme.Font.rowTitle : Theme.Font.bodyMedium)
                    .foregroundStyle(selected ? Theme.text : Theme.textSecondary)
                Spacer(minLength: 0)
                if badge > 0 { CountBadge(count: badge) }
            }
            .padding(.horizontal, 10).frame(height: Theme.Size.sidebarRow)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(selected ? Theme.accentTint : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(badge > 0 ? "\(badge) unread" : "")
    }
}

/// Transfers at the foot of the sidebar while there are any: how many are moving, and the list on a click.
private struct TransfersRow: View {
    @EnvironmentObject var model: AppModel
    private final class Pop: ObservableObject { @Published var open = false }
    @StateObject private var pop = Pop()

    var body: some View {
        let active = model.transfers.filter { !$0.state.finished }.count
        CardRow(title: "Transfers", symbol: "arrow.up.arrow.down", selected: pop.open, badge: active) { pop.open.toggle() }
            .help("Transfers")
            .popover(isPresented: $pop.open, arrowEdge: .trailing) { TransferPanel().environmentObject(model) }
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

/// App rules and Clear all for the Notifications screen (the category chips are on the screen itself).
struct NotificationsBar: View {
    @EnvironmentObject var notes: PhoneNotifications
    @AppStorage(Prefs.showAppRules) private var showRules = false

    var body: some View {
        HStack(spacing: 10) {
            // Only where the panel can show: with notifications off or revoked the screen is a single message.
            if notes.enabled && notes.access != .revoked {
                Button { showRules.toggle() } label: {
                    HStack(spacing: 7) { Image(systemName: "slider.horizontal.3"); Text("App rules") }
                }
                .buttonStyle(BorderedChrome(prominent: showRules))
                .help(showRules ? "Hide the app rules" : "Show which apps send notifications here")
                .accessibilityAddTraits(showRules ? .isSelected : [])
            }
            Button { notes.dismiss(notes.log.items.map(\.key)) } label: {
                HStack(spacing: 7) { Image(systemName: "checkmark.circle"); Text("Clear all") }
            }
            .buttonStyle(BorderedChrome()).disabled(notes.log.items.isEmpty)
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
