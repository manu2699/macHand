import SwiftUI
import AppKit

@main
struct AndMacApp: App {
    @StateObject private var model = AppModel()

    init() {
        // Running as a bare SwiftPM executable (no app bundle): become a regular foreground app.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        Self.scheduleSnapshots()
        Self.scheduleKeys()
    }

    /// Dev aid: ANDMAC_SNAPSHOT=/dir ANDMAC_SNAPSHOT_AT=3,10 writes the front window to /dir/snap-<sec>.png.
    /// `screencapture` of our own window includes layer contents (thumbnails, video); without screen-recording
    /// permission it falls back to the app drawing its own views, which leaves those blank.
    private static func scheduleSnapshots() {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["ANDMAC_SNAPSHOT"] else { return }
        let times = (env["ANDMAC_SNAPSHOT_AT"] ?? "5").split(separator: ",").compactMap { Double($0) }
        for t in times {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                guard let window = NSApp.modalWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.contentView != nil && $0.isVisible }),
                      let view = window.contentView else { return }
                let file = URL(fileURLWithPath: dir).appendingPathComponent("snap-\(Int(t)).png")
                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", file.path]
                try? capture.run(); capture.waitUntilExit()
                if capture.terminationStatus == 0, FileManager.default.fileExists(atPath: file.path) { return }
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: file)
            }
        }
    }

    /// Dev aid: ANDMAC_KEYS=4:space,6:right,9:esc presses keys in the front window at those seconds.
    private static func scheduleKeys() {
        guard let script = ProcessInfo.processInfo.environment["ANDMAC_KEYS"] else { return }
        let codes: [String: (UInt16, String)] = [
            "space": (49, " "), "esc": (53, "\u{1b}"), "left": (123, "\u{F702}"), "right": (124, "\u{F703}"),
            "return": (36, "\r"), "delete": (51, "\u{7f}"), "backspace": (51, "\u{7f}"),
            "up": (126, "\u{F700}"), "down": (125, "\u{F701}"),
        ]
        for step in script.split(separator: ",") {
            let parts = step.split(separator: ":")
            guard parts.count == 2, let t = Double(parts[0]), let (code, chars) = codes[String(parts[1])] else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                guard let window = NSApp.windows.compactMap(\.attachedSheet).first ?? NSApp.modalWindow ?? NSApp.keyWindow
                        ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
                NSLog("key %@ -> %@", String(parts[1]), window.className)
                if parts[1] == "return", NSApp.modalWindow === window, let button = window.defaultButtonCell {
                    return button.performClick(nil)     // key equivalents need an active app
                }
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: parts[1] == "delete" ? .command : [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                                isARepeat: false, keyCode: code) {
                        NSApp.postEvent(e, atStart: false)
                    }
                }
            }
        }
    }

    var body: some Scene {
        WindowGroup("and-mac") {
            RootView().environmentObject(model).frame(minWidth: 820, minHeight: 520)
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
