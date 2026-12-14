import SwiftUI
import AppKit

@main
struct AndMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    init() {
        // Before any view asks for a font: Bricolage Grotesque and Inter, bundled (Theme, BrandFonts).
        BrandFonts.register()
        Prefs.register()
        PhoneNotifications.register()
        PhoneClipboard.register()
        // A normal launch is a regular foreground app (also as a bare SwiftPM executable); a login launch
        // becomes an accessory in `Lifecycle.launched()`.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        // One window: there is one phone and one selection.
        Window("Phone", id: "main") {
            RootView().environmentObject(model).environmentObject(model.notifications).environmentObject(model.phoneClip).frame(minWidth: 860, minHeight: 520)
                .background(WindowAccessor { window in
                    // Attached first, so the hide below is seen as the window leaving.
                    model.mainWindow.attach(window)
                    _ = Lifecycle.consumeStartHidden(window)
                })
                .onAppear { DevDriver.start(model) }
                .onOpenURL { model.drop.handle(url: $0) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 720)
        .commands { Menus(model: model) }
        Settings { SettingsView(model: model) }
        MenuBarExtra {
            MenuBarMenu(model: model, notes: model.notifications, clip: model.phoneClip, calls: model.calls)
        } label: {
            MenuBarLabel(model: model, notes: model.notifications, calls: model.calls)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// The menu bar, laid out like Finder's.
private struct Menus: Commands {
    @ObservedObject var model: AppModel

    private var connected: Bool { model.state == .connected }
    private var inTrash: Bool { model.location == .trash }
    private var covered: Bool { model.coversFiles }
    private var hasSelection: Bool { model.selectionCount > 0 && !model.coversFiles }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open") { model.openSelection() }.keyboardShortcut("o").disabled(!hasSelection)
            Button("Quick Look") { model.quickLook() }.keyboardShortcut("y").disabled(!hasSelection)
            Button("Get Info") { model.getInfo() }.keyboardShortcut("i").disabled(!connected || inTrash)
            Divider()
            Button("New Folder") { model.newFolder() }.keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!connected || !model.inFolder)
            Button("Rename") { model.beginRename() }.disabled(model.selectionCount != 1 || inTrash)
            Button("Add to Phone…") { model.chooseUpload() }.keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!connected || !model.inFolder)
            Button("Transfer to Mac…") { model.transferToFolder(model.selection()) }
                .keyboardShortcut("t", modifiers: [.command, .shift]).disabled(!hasSelection || inTrash)
            Button("Copy to Mac…") { model.copyToFolder(model.selection()) }.keyboardShortcut("s").disabled(!hasSelection)
            Button("Share…") { model.share() }.disabled(!hasSelection)
            Button("Review Photos and Videos") { model.startReview() }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(!connected || covered)
            Divider()
            // One shortcut, as in Finder: ⌘⌫ deletes, and in Trash puts back.
            Button(inTrash ? "Put Back" : "Delete") { commandDelete() }
                .keyboardShortcut(.delete)
                .disabled(inTrash ? model.trashSelection.isEmpty : !connected)
            Button("Delete Immediately…") { model.deleteForGood(Array(model.trashSelection)) }
                .keyboardShortcut(.delete, modifiers: [.command, .option])
                .disabled(!inTrash || model.trashSelection.isEmpty)
            Button("Empty Trash…") { model.emptyTrash() }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(!inTrash || model.trashed.isEmpty)
        }
        CommandGroup(after: .pasteboard) {
            Button("Move Items Here") { model.moveItemsHere() }.keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(!connected || !model.inFolder || model.clipboard.isEmpty)
            Divider()
            Button("Find") { model.focusSearch() }.keyboardShortcut("f").disabled(!connected || inTrash)
        }
        CommandGroup(before: .toolbar) {
            Group {
                Toggle("as Icons", isOn: mode(.icons)).keyboardShortcut("1")
                Toggle("as List", isOn: mode(.list)).keyboardShortcut("2")
                Toggle("as Timeline", isOn: mode(.timeline)).keyboardShortcut("3")
                Toggle("as Gallery", isOn: mode(.gallery)).keyboardShortcut("4")
            }.disabled(!connected || inTrash)
            Divider()
            ArrangeMenus(model: model).disabled(!connected || inTrash)
            Toggle("Show Hidden Files", isOn: $model.showHidden).keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Refresh") { model.refresh() }.keyboardShortcut("r").disabled(!connected)
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { model.back() }.keyboardShortcut("[").disabled(!model.canGoBack)
            Button("Forward") { model.forward() }.keyboardShortcut("]").disabled(!model.canGoForward)
            Button("Enclosing Folder") { model.up() }.keyboardShortcut(.upArrow).disabled(!model.canGoUp)
            Button("Open Selection") { model.openSelection() }.keyboardShortcut(.downArrow).disabled(!hasSelection)
            Divider()
            ForEach(model.favorites) { f in Button(f.name) { model.open(f.path) }.disabled(!connected) }
            Button("Trash") { model.openTrash() }.disabled(!connected)
            Divider()
            Button("Disconnect") { model.disconnectByChoice() }.disabled(!connected)
            Button("Forget This Phone…") { model.forgetPhone() }.disabled(model.pairedDevices.isEmpty)
        }
        CommandGroup(replacing: .help) {
            Button("Buy Me a Coffee…") { Support.open() }
        }
    }

    private func mode(_ m: AppModel.ViewMode) -> Binding<Bool> {
        Binding(get: { model.viewMode == m }, set: { if $0 { model.viewMode = m } })
    }

    private func commandDelete() {
        // While typing, ⌘⌫ is the text system's "delete to start of line", never a file operation.
        if let text = NSApp.keyWindow?.firstResponder as? NSText { return text.deleteToBeginningOfLine(nil) }
        if inTrash { return model.restore(Array(model.trashSelection)) }
        if !model.deleteInPreview() { model.moveToTrash(model.selection()) }
    }
}

/// The developer's tip page. Tips go toward the Apple developer fee that lets MacHands be signed and notarized.
enum Support {
    static let url = URL(string: "https://buymeacoffee.com/manu2699")!
    static func open() { NSWorkspace.shared.open(url) }
}
