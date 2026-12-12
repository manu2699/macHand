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

/// ⌘, — five short panes.
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @AppStorage(Prefs.tab) private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings(model: model).tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            TransferSettings().tabItem { Label("Transfers", systemImage: "arrow.up.arrow.down") }.tag("transfers")
            DeleteSettings().tabItem { Label("Delete", systemImage: "trash") }.tag("delete")
            NotificationSettings(notes: model.notifications).tabItem { Label("Notifications", systemImage: "bell") }.tag("notifications")
            ClipboardSettings(clip: model.phoneClip).tabItem { Label("Clipboard", systemImage: "doc.on.clipboard") }.tag("clipboard")
        }
        .frame(width: Metric.settingsWidth)
        .font(Theme.Font.body)
        .tint(Theme.accent)
        .background(WindowGround())
    }
}

/// "Open at login": read from the system each time the pane shows, since System Settings can change it too.
@MainActor
private final class LoginState: ObservableObject {
    @Published var on = LoginItem.enabled
    @Published var problem = ""

    func refresh() { on = LoginItem.enabled; problem = LoginItem.needsApproval ? "Allow macHand in System Settings ▸ General ▸ Login Items." : "" }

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
        Form {
            Toggle("Open at login", isOn: Binding(get: { login.on }, set: { login.set($0) })).disabled(!LoginItem.available)
            SettingsNote(!LoginItem.available ? "Only the built app (macHand.app) can open at login."
                         : login.problem.isEmpty ? "macHand then lives in the menu bar and keeps the clipboard, notifications and calls in sync, using almost nothing while the window is closed."
                         : login.problem)
            Divider()
            Picker("Default view:", selection: $view) {
                Text("Icons").tag(AppModel.ViewMode.icons.rawValue)
                Text("List").tag(AppModel.ViewMode.list.rawValue)
                Text("Timeline").tag(AppModel.ViewMode.timeline.rawValue)
                Text("Gallery").tag(AppModel.ViewMode.gallery.rawValue)
            }
            .fixedSize()
            .onChange(of: view) { _, new in if let mode = AppModel.ViewMode(rawValue: new) { model.viewMode = mode } }
            Toggle("Show hidden files", isOn: $model.showHidden)
            SettingsNote("Names that begin with a dot. Same as ⇧⌘. in the window.")
        }
        .padding(Space.xl)
        .onAppear { login.refresh() }
    }
}

private struct TransferSettings: View {
    @AppStorage(Prefs.saveFolder) private var folder = Prefs.downloads
    @AppStorage(Prefs.askWhereToSave) private var ask = true
    @AppStorage(Prefs.dragMoves) private var moves = false
    @AppStorage(Prefs.dropFolder) private var dropFolder = Prefs.downloads

    var body: some View {
        Form {
            LabeledContent("Copy and transfer to:") {
                HStack(spacing: Space.s) {
                    Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                        .resizable().frame(width: Metric.listIcon, height: Metric.listIcon).accessibilityHidden(true)
                    Text(FileManager.default.displayName(atPath: folder))
                        .lineLimit(1).truncationMode(.middle).help(folder)
                    Button("Choose…") { choose() }.formButton()
                }
            }
            LabeledContent("Received from phone:") {
                HStack(spacing: Space.s) {
                    Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                        .resizable().frame(width: Metric.listIcon, height: Metric.listIcon).accessibilityHidden(true)
                    Text(FileManager.default.displayName(atPath: dropFolder))
                        .lineLimit(1).truncationMode(.middle).help(dropFolder)
                    Button("Choose…") { chooseDropFolder() }.formButton()
                }
            }
            SettingsNote("Files sent with “Send to Mac” from the phone’s share menu (macDrop).")
            Toggle("Ask where to copy each time", isOn: $ask)
            Picker("Dragging to Finder:", selection: $moves) {
                Text("Transfers the files (moves them)").tag(true)
                Text("Copies the files").tag(false)
            }
            .pickerStyle(.radioGroup)
            SettingsNote((moves ? "Hold ⌥ while dropping to copy instead. " : "Hold ⌘ while dropping to transfer instead. ")
                         + "Transferred originals go to the phone’s Trash only after the copy is verified.")
        }
        .padding(Space.xl)
    }

    private func chooseDropFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: dropFolder)
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { dropFolder = url.path }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: folder)
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}

private struct DeleteSettings: View {
    @AppStorage(Prefs.deleteKeyTrashes) private var bareKey = true
    @AppStorage(Prefs.askBeforeDeleting) private var ask = true

    var body: some View {
        Form {
            Toggle("⌫ alone deletes files (to the phone’s Trash)", isOn: $bareKey)
            SettingsNote("When off, press ⌘⌫, as in Finder.")
            Toggle("Ask before deleting permanently", isOn: $ask)
            SettingsNote("Emptying the Trash always asks.")
        }
        .padding(Space.xl)
    }
}

/// The small grey line under a setting.
struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: Metric.settingsNote, alignment: .leading)
    }
}
