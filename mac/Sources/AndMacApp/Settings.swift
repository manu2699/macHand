import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The user's choices, read where each behaviour lives. `register()` runs once, before the first read.
enum Prefs {
    static let view = "view"
    static let showAppRules = "showAppRules"
    static let showHidden = "showHidden"
    static let dragMoves = "dragMoves"
    static let deleteKeyTrashes = "deleteKeyTrashes"
    static let askBeforeDeleting = "askBeforeDeleting"
    static let saveFolder = "saveFolder"
    static let dropFolder = "dropFolder"
    static let askWhereToSave = "askWhereToSave"
    static let tab = "settingsTab"

    private static var store: UserDefaults { .standard }

    static var downloads: String {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
    }

    static func register() {
        store.register(defaults: [showHidden: false, dragMoves: false, deleteKeyTrashes: true,
                                  askBeforeDeleting: true, askWhereToSave: true, saveFolder: downloads, dropFolder: downloads])
    }

    static var movesOnDrag: Bool { store.bool(forKey: dragMoves) }
    static var bareDeleteKeyTrashes: Bool { store.bool(forKey: deleteKeyTrashes) }
    static var asksBeforeDeleting: Bool { store.bool(forKey: askBeforeDeleting) }
    static var asksWhereToSave: Bool { store.bool(forKey: askWhereToSave) }
    /// Where macDrop puts what the phone sends (009).
    static var dropDirectory: URL { URL(fileURLWithPath: store.string(forKey: dropFolder) ?? downloads) }
    static var saveDirectory: URL { URL(fileURLWithPath: store.string(forKey: saveFolder) ?? downloads) }
}

/// The panes, in the order and groups the sidebar lists them.
enum SettingsPane: String, CaseIterable {
    case general, transfers, delete, notifications, clipboard

    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .transfers: return "arrow.up.arrow.down"
        case .delete: return "trash"
        case .notifications: return "bell"
        case .clipboard: return "doc.on.clipboard"
        }
    }
    static let groups: [(title: String, panes: [SettingsPane])] = [
        ("This Mac", [.general, .transfers, .delete]),
        ("With the phone", [.notifications, .clipboard]),
    ]
}

/// ⌘, — a sidebar of panes beside the chosen one, each a titled page of rows.
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.tab) private var tab = SettingsPane.general.rawValue

    private var pane: SettingsPane { SettingsPane(rawValue: tab) ?? .general }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            page
        }
        // Fills the window, which is a title bar taller than this once the content runs under it.
        .frame(width: Metric.settingsWidth)
        .frame(minHeight: Metric.settingsHeight, maxHeight: .infinity)
        .font(Theme.Font.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .background(WindowGround())
        .ignoresSafeArea()
        // The sidebar runs to the top of the window, under the traffic lights; the page names itself.
        .background(WindowAccessor { window in
            window?.styleMask.insert(.fullSizeContentView)
            window?.titlebarAppearsTransparent = true
            window?.titleVisibility = .hidden
            window?.isMovableByWindowBackground = true
        })
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsPane.groups, id: \.title) { group in
                SectionLabel(text: group.title)
                    .padding(.horizontal, Space.s).padding(.top, Space.m).padding(.bottom, Space.xs)
                ForEach(group.panes, id: \.self) { item($0) }
            }
            Spacer(minLength: 0)
            coffee
        }
        .padding(.horizontal, Space.m)
        .padding(.top, Metric.settingsTitlebar)
        .frame(width: Metric.settingsSidebar)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebarGlass)
        .edge(.trailing, color: Theme.separatorSoft)
    }

    /// At the foot of the sidebar, out of the way of the settings themselves.
    private var coffee: some View {
        Button { Support.open() } label: {
            HStack(spacing: Space.s) {
                Image(systemName: "cup.and.saucer").frame(width: 20)
                Text("Buy me a coffee").font(Theme.Font.bodyMedium)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Space.s)
            .frame(height: Theme.Size.sidebarRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Opens buymeacoffee.com. Tips help pay for signing MacHands with Apple.")
        .padding(.bottom, Space.m)
    }

    private func item(_ target: SettingsPane) -> some View {
        let on = target == pane
        return Button { tab = target.rawValue } label: {
            HStack(spacing: Space.s) {
                Image(systemName: target.symbol).frame(width: 20)
                    .foregroundStyle(on ? Theme.text : Theme.textSecondary)
                Text(target.title).font(Theme.Font.bodyMedium)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s)
            .frame(height: Theme.Size.sidebarRow)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(on ? Theme.accentTint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                Text(pane.title).font(Theme.Font.hero).accessibilityAddTraits(.isHeader)
                switch pane {
                case .general: GeneralSettings(model: model)
                case .transfers: TransferSettings()
                case .delete: DeleteSettings()
                case .notifications: NotificationSettings(notes: model.notifications)
                case .clipboard: ClipboardSettings(clip: model.phoneClip)
                }
            }
            .padding(.horizontal, Space.xxl)
            .padding(.top, Metric.settingsTitlebar)
            .padding(.bottom, Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // A new pane starts at its top.
        .id(pane)
    }
}

/// "Open at login": read from the system each time the pane shows, since System Settings can change it too.
@MainActor
private final class LoginState: ObservableObject {
    @Published var on = LoginItem.enabled
    @Published var problem = ""

    func refresh() { on = LoginItem.enabled; problem = LoginItem.needsApproval ? "Allow MacHands in System Settings ▸ General ▸ Login Items." : "" }

    func set(_ wanted: Bool) {
        do { try LoginItem.set(wanted); problem = "" } catch { problem = Plain.message(error) }
        refresh()
    }
}

private struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.view) private var view = AppModel.ViewMode.icons.rawValue
    @StateObject private var login = LoginState()

    var body: some View {
        SettingsSection("Startup") {
            SettingToggle("Open at login",
                          !LoginItem.available ? "Only the built app (MacHands.app) can open at login."
                          : login.problem.isEmpty ? "MacHands then lives in the menu bar and keeps the clipboard, notifications and calls in sync, using almost nothing while the window is closed."
                          : login.problem,
                          isOn: Binding(get: { login.on }, set: { login.set($0) }))
                .disabled(!LoginItem.available)
        }
        .onAppear { login.refresh() }
        SettingsSection("Files") {
            SettingRow("Default view", "How a folder on the phone opens.") {
                Picker("Default view", selection: $view) {
                    Text("Icons").tag(AppModel.ViewMode.icons.rawValue)
                    Text("List").tag(AppModel.ViewMode.list.rawValue)
                    Text("Timeline").tag(AppModel.ViewMode.timeline.rawValue)
                    Text("Gallery").tag(AppModel.ViewMode.gallery.rawValue)
                }
                .labelsHidden().fixedSize()
                .onChange(of: view) { _, new in if let mode = AppModel.ViewMode(rawValue: new) { model.viewMode = mode } }
            }
            SettingToggle("Show hidden files", "Names that begin with a dot. Same as ⇧⌘. in the window.", isOn: $model.showHidden)
        }
    }
}

private struct TransferSettings: View {
    @AppStorage(Prefs.saveFolder) private var folder = Prefs.downloads
    @AppStorage(Prefs.askWhereToSave) private var ask = true
    @AppStorage(Prefs.dragMoves) private var moves = false
    @AppStorage(Prefs.dropFolder) private var dropFolder = Prefs.downloads

    var body: some View {
        SettingsSection("Folders") {
            SettingRow("Copy and transfer to", "Where files from the phone are saved.") {
                folderChooser($folder)
            }
            SettingRow("Received from phone", "Files sent with “Send to Mac” from the phone’s share menu (macDrop).") {
                folderChooser($dropFolder)
            }
            SettingToggle("Ask where to copy each time", isOn: $ask)
        }
        SettingsSection("Drag and drop") {
            SettingRow("Dragging to Finder",
                       (moves ? "Hold ⌥ while dropping to copy instead. " : "Hold ⌘ while dropping to transfer instead. ")
                       + "Transferred originals go to the phone’s Trash only after the copy is verified.") {
                Picker("Dragging to Finder", selection: $moves) {
                    Text("Copies the files").tag(false)
                    Text("Transfers (moves) them").tag(true)
                }
                .labelsHidden().fixedSize()
            }
        }
    }

    private func folderChooser(_ path: Binding<String>) -> some View {
        HStack(spacing: Space.s) {
            Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                .resizable().frame(width: Metric.listIcon, height: Metric.listIcon).accessibilityHidden(true)
            Text(FileManager.default.displayName(atPath: path.wrappedValue))
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: Metric.settingsFolderName, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true).help(path.wrappedValue)
            Button("Choose…") { choose(path) }.formButton()
        }
    }

    private func choose(_ path: Binding<String>) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: path.wrappedValue)
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.path }
    }
}

private struct DeleteSettings: View {
    @AppStorage(Prefs.deleteKeyTrashes) private var bareKey = true
    @AppStorage(Prefs.askBeforeDeleting) private var ask = true

    var body: some View {
        SettingsSection("Deleting") {
            SettingToggle("⌫ alone deletes files", "Files go to the phone’s Trash. When off, press ⌘⌫, as in Finder.", isOn: $bareKey)
            SettingToggle("Ask before deleting permanently", "Emptying the Trash always asks.", isOn: $ask)
        }
    }
}

// MARK: - Building blocks

/// A heading over rows that are parted by hairlines.
struct SettingsSection<Content: View>: View {
    var title: String
    var content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(Theme.Font.titleSmall).padding(.bottom, Space.xs).accessibilityAddTraits(.isHeader)
            content
        }
    }
}

/// One setting: its name and a line about it on the left, its control on the right.
struct SettingRow<Control: View>: View {
    var title: String
    var detail: String
    var control: Control
    init(_ title: String, _ detail: String = "", @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title).font(Theme.Font.bodyMedium)
                if !detail.isEmpty { SettingsNote(detail) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.vertical, Space.m)
        .edge(.bottom, color: Theme.separatorSoft)
    }
}

/// A row whose control is a switch.
struct SettingToggle: View {
    var title: String
    var detail: String
    @Binding var isOn: Bool
    init(_ title: String, _ detail: String = "", isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        SettingRow(title, detail) {
            Toggle(title, isOn: $isOn).labelsHidden().brandSwitch()
        }
    }
}

/// The small grey line under a setting.
struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
