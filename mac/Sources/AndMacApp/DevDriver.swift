import SwiftUI
import AppKit
import AndMacCore

/// Dev aid for screenshots and smoke runs without a person at the keyboard: with `ANDMAC_DRIVE=1` the app
/// reads one command per line from standard input (see `docs/design/ux-report.md`). Does nothing otherwise.
@MainActor
enum DevDriver {
    private static var buffer = ""

    static func start(_ model: AppModel) {
        let env = ProcessInfo.processInfo.environment
        guard env["ANDMAC_DRIVE"] != nil else { return }
        FileHandle.standardInput.readabilityHandler = { handle in
            let text = String(decoding: handle.availableData, as: UTF8.self)
            // Run-loop blocks rather than the main queue: a command may open a modal alert, and the next
            // command (which answers it) must still get through.
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                MainActor.assumeIsolated {
                    buffer += text
                    while let end = buffer.firstIndex(of: "\n") {
                        let line = String(buffer[..<end])
                        buffer.removeSubrange(...end)
                        run(line, model)
                    }
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    private static var window: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) && $0.sheetParent == nil }
    }

    private static var front: NSWindow? {
        NSApp.modalWindow ?? review ?? window?.attachedSheet ?? window
    }

    private static var review: NSWindow?

    private static func run(_ line: String, _ model: AppModel) {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        guard let command = parts.first else { return }
        let argument = parts.count > 1 ? parts[1] : ""
        review = model.review?.window
        switch command {
        case "appearance": NSApp.appearance = NSAppearance(named: argument == "dark" ? .darkAqua : argument == "light" ? .aqua
            : argument == "contrast" ? .accessibilityHighContrastAqua : .accessibilityHighContrastDarkAqua)
        case "size":
            let n = argument.split(separator: " ").compactMap { Double($0) }
            if n.count == 2, let window { window.setFrame(NSRect(x: 80, y: 80, width: n[0], height: n[1]), display: true) }
        case "responder":
            let items = window?.toolbar?.items.map { String(describing: type(of: $0)) } ?? []
            print("RESPONDER \(String(describing: window?.firstResponder)) key=\(window?.isKeyWindow == true) items=\(items)")
            fflush(stdout)
        case "menus":
            for top in NSApp.mainMenu?.items ?? [] {
                if let menu = top.submenu { menu.delegate?.menuNeedsUpdate?(menu); menu.update() }
                for item in top.submenu?.items ?? [] where !item.isSeparatorItem {
                    let m = item.keyEquivalentModifierMask
                    let keys = item.keyEquivalent.isEmpty ? "" : (m.contains(.shift) ? "⇧" : "") + (m.contains(.command) ? "⌘" : "")
                        + String(format: "U+%04X", item.keyEquivalent.unicodeScalars.first!.value)
                    print("MENU \(top.submenu?.title ?? "") > \(item.title) \(keys) \(item.isEnabled ? "" : "(off)")")
                }
            }
            fflush(stdout)
        case "panelid":
            if let panel = NSApp.windows.last(where: { $0.isVisible && $0 is NSPanel }) { print("WINDOW \(panel.windowNumber)"); fflush(stdout) }
        case "windowid": print("WINDOW \(front?.windowNumber ?? 0)"); fflush(stdout)
        case "mainid": print("WINDOW \(window?.windowNumber ?? 0)"); fflush(stdout)
        case "host": host(argument, model)
        case "notiffixture": model.notifications.loadFixture(); model.go(.notifications)
        case "settab": UserDefaults.standard.set(argument, forKey: Prefs.tab)
        case "unhost": for w in NSApp.windows where w.identifier?.rawValue == "dev-host" { w.close() }
        case "sidebar": clickSidebar(argument)
        case "key": press(argument)
        case "activate": NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
        default: model.drive(command, argument)
        }
    }

    /// Selects the sidebar row with this title, as a click would.
    private static func clickSidebar(_ title: String) {
        func find(_ view: NSView) -> NSOutlineView? {
            view as? NSOutlineView ?? view.subviews.lazy.compactMap(find).first
        }
        guard let content = window?.contentView, let list = find(content) else { return NSLog("drive: no sidebar") }
        for row in 0..<list.numberOfRows {
            let cell = list.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView
            if cell?.textField?.stringValue == title { return list.selectRowIndexes([row], byExtendingSelection: false) }
        }
    }

    /// SwiftUI fills its menus when they are about to open.
    private static func refreshMenus() -> Bool {
        for top in NSApp.mainMenu?.items ?? [] {
            if let menu = top.submenu { menu.delegate?.menuNeedsUpdate?(menu); menu.update() }
        }
        return true
    }

    /// "space", "cmd+down", "shift+cmd+n", or a single character.
    private static func press(_ spec: String) {
        var names = spec.split(separator: "+").map(String.init)
        guard let name = names.popLast(), let window = front else { return }
        var flags: NSEvent.ModifierFlags = []
        for m in names { flags.insert(m == "cmd" ? .command : m == "shift" ? .shift : m == "opt" ? .option : .control) }
        let codes: [String: (UInt16, String)] = [
            "space": (49, " "), "esc": (53, "\u{1b}"), "left": (123, "\u{F702}"), "right": (124, "\u{F703}"),
            "return": (36, "\r"), "delete": (51, "\u{7f}"), "up": (126, "\u{F700}"), "down": (125, "\u{F701}"),
            "tab": (48, "\t"),
        ]
        var (code, chars) = codes[name] ?? (0, name)
        // The menu's ⌘⌫ equivalent is backspace; a real keyboard event is matched to it, a synthetic DEL is not.
        if name == "delete", flags.contains(.command) { chars = "\u{8}" }
        if name == "return", NSApp.modalWindow === window, let button = window.defaultButtonCell { return button.performClick(nil) }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                           isARepeat: false, keyCode: code) else { continue }
            // Menu shortcuts: asked directly, since a posted event only reaches the menu of the active app. A
            // sheet (the preview) sees its keys first, as it would from the keyboard.
            if flags.contains(.command), type == .keyDown, window.sheetParent == nil,
               refreshMenus(), NSApp.mainMenu?.performKeyEquivalent(with: e) == true { continue }
            NSApp.postEvent(e, atStart: false)
        }
    }

    /// Hosts one view in a window of its own so it can be captured by itself (popovers and the settings
    /// window cannot be): `host transfers|settings|toast|conflict`. Development only, behind ANDMAC_DRIVE.
    private static func host(_ what: String, _ model: AppModel) {
        let view: AnyView
        var size = NSSize(width: 480, height: 320)
        switch what {
        case "transfers": view = AnyView(TransferPanel().environmentObject(model)); size = NSSize(width: 360, height: 300)
        case "settings": view = AnyView(SettingsView(model: model)); size = NSSize(width: Metric.settingsWidth, height: 320)
        case "toast": view = AnyView(Toast().environmentObject(model).frame(width: 520, height: 160, alignment: .bottom)
            .background(Glass(tint: Theme.windowGlass))); size = NSSize(width: 520, height: 160)
        case "notifications":
            model.notifications.loadFixture()
            view = AnyView(VStack(spacing: 0) {
                HStack { Text("Notifications").font(Theme.Font.title).foregroundStyle(Theme.text); NotificationsBar() }
                    .padding(.horizontal, 14).frame(height: Theme.Size.toolbarHeight).background(Theme.barGlass).edge(.bottom)
                NotificationsView()
            }.environmentObject(model).environmentObject(model.notifications).background(Glass(tint: Theme.windowGlass)))
            size = NSSize(width: 880, height: 460)
        case "clipboard":
            model.phoneClip.loadFixture()
            view = AnyView(VStack(spacing: 0) {
                HStack { Text("Clipboard").font(Theme.Font.title).foregroundStyle(Theme.text); Spacer(); ClipboardBar() }
                    .padding(.horizontal, 14).frame(height: Theme.Size.toolbarHeight).background(Theme.barGlass).edge(.bottom)
                ClipboardView()
            }.environmentObject(model).environmentObject(model.phoneClip).background(Glass(tint: Theme.windowGlass)))
            size = NSSize(width: 880, height: 520)
        case "clipsettings":
            view = AnyView(ClipboardSettings(clip: model.phoneClip).font(Theme.Font.body).tint(Theme.accent)
                .frame(width: Metric.settingsWidth).background(Glass(tint: Theme.windowGlass)))
            size = NSSize(width: Metric.settingsWidth, height: 360)
        case "cliptoast":
            model.phoneClip.loadFixture()
            model.phoneClip.pending = model.phoneClip.history.entries.first { $0.fromPhone }
            view = AnyView(ClipToast().environmentObject(model.phoneClip).frame(width: 620, height: 120, alignment: .bottom)
                .background(Glass(tint: Theme.windowGlass))); size = NSSize(width: 620, height: 120)
        case "clippopover":
            model.phoneClip.loadFixture()
            view = AnyView(ClipboardPopoverPreview().environmentObject(model).environmentObject(model.phoneClip)
                .background(Glass(tint: Theme.windowGlass))); size = NSSize(width: 320, height: 220)
        case "conflict":
            view = AnyView(ConflictSheet(name: "IMG_2041.jpg", place: "Camera", note: "", replace: "Replace", sides: [
                ConflictSide(title: "On the phone", name: "IMG_2041.jpg", size: 3_100_000, modifiedMs: 1_789_000_000_000),
                ConflictSide(title: "On this Mac", name: "IMG_2041.jpg", size: 2_800_000, modifiedMs: 1_788_000_000_000)],
                more: 12) { _, _ in }); size = NSSize(width: 460, height: 260)
        default: return
        }
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("dev-host")
        panel.contentView = NSHostingView(rootView: view)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.setContentSize(size)
        panel.setFrameOrigin(NSPoint(x: 1200, y: 300))
        panel.makeKeyAndOrderFront(nil)
    }
}
