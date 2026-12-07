import SwiftUI
import AppKit

@main
struct AndMacApp: App {
    @StateObject private var model = AppModel()

    init() {
        // Running as a bare SwiftPM executable (no app bundle): become a regular foreground app.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("and-mac") {
            RootView().environmentObject(model).frame(minWidth: 820, minHeight: 520)
                .onAppear { DevDriver.start(model) }
        }
        .defaultSize(width: 1040, height: 680)
        .commands { Menus(model: model) }
    }
}

/// The menu bar, laid out like Finder's. (⌘⌫ stays with the file view, so it can't fire while typing a search.)
private struct Menus: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Files to Phone…") { model.chooseUpload() }.keyboardShortcut("o")
                .disabled(model.state != .connected || model.location == .trash)
            Button("Save to Mac…") { model.copyToFolder(model.selection()) }.keyboardShortcut("s")
                .disabled(model.selectionCount == 0)
            Divider()
            Button("Open") { model.openSelection() }.disabled(model.selectionCount == 0)
            Button("Quick Look") { model.quickLook() }.keyboardShortcut("y").disabled(model.selectionCount == 0)
            Button("Move to Trash") { if !model.deleteInPreview() { model.moveToTrash(model.selection()) } }.disabled(model.selectionCount == 0)
        }
        CommandGroup(before: .toolbar) {
            Button("as Icons") { model.viewMode = .icons }.keyboardShortcut("1")
            Button("as List") { model.viewMode = .list }.keyboardShortcut("2")
            Toggle("Show Hidden Files", isOn: $model.showHidden).keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Refresh") { model.refresh() }.keyboardShortcut("r").disabled(model.state != .connected)
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { model.back() }.keyboardShortcut("[").disabled(!model.canGoBack)
            Button("Forward") { model.forward() }.keyboardShortcut("]").disabled(!model.canGoForward)
            Button("Enclosing Folder") { model.up() }.keyboardShortcut(.upArrow).disabled(!model.canGoUp)
            Divider()
            ForEach(model.favorites) { f in Button(f.name) { model.open(f.path) } }
            Button("Trash") { model.openTrash() }.disabled(model.state != .connected)
        }
    }
}
