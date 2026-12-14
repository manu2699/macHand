import SwiftUI
import AppKit
import AndMacCore

/// The menu-bar extra (008): the app's face while no window is open.
struct MenuBarLabel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var notes: PhoneNotifications
    @ObservedObject var calls: PhoneCalls
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Image(nsImage: MenuBarGlyph.image(connected: model.state == .connected, dot: notes.unread > 0 || calls.active))
            .onAppear {
                Lifecycle.openWindow = { openWindow(id: "main") }
                Lifecycle.showSettings = { openSettings() }
            }
    }
}

struct MenuBarMenu: View {
    @ObservedObject var model: AppModel
    @ObservedObject var notes: PhoneNotifications
    @ObservedObject var clip: PhoneClipboard
    @ObservedObject var calls: PhoneCalls

    private var status: String {
        switch model.state {
        case .connected:
            return [model.deviceName, model.batteryPercent > 0 ? "\(model.batteryPercent)%" : nil, model.linkName]
                .compactMap { $0 }.joined(separator: " · ")
        case .connecting: return "Looking for your phone…"
        case .disconnected:
            if model.pairedDevices.isEmpty { return "No phone paired" }
            return model.stayDisconnected ? "Disconnected" : "Not connected"
        }
    }

    var body: some View {
        Text(status)
        Divider()
        if let call = calls.ongoing {
            // Read when the menu opens: a menu cannot tick.
            Text("On a call · \(CallLog.clock(call.elapsed()))")
            if call.canDecline { Button("Hang up") { calls.decline(call) } }
            Divider()
        }
        Button("Open MacHands") { Lifecycle.openMain() }
        Button(notes.unread > 0 ? "Notifications (\(notes.unread))" : "Notifications") { model.show(.notifications) }
            .disabled(model.state != .connected)
        Toggle("Clipboard sharing", isOn: Binding(get: { clip.enabled }, set: { clip.setEnabled($0) }))
        Divider()
        Button("Buy Me a Coffee…") { Support.open() }
        Button("Settings…") { Lifecycle.openSettings() }.keyboardShortcut(",")
        Button("Quit MacHands") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

/// The phone glyph in the menu bar: a template image, so the system colours it; a dot when something is waiting.
enum MenuBarGlyph {
    static func image(connected: Bool, dot: Bool) -> NSImage {
        let base = NSImage(systemSymbolName: connected ? "iphone" : "iphone.slash", accessibilityDescription: "MacHands")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) ?? NSImage()
        let size = NSSize(width: 20, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let s = base.size
            base.draw(in: NSRect(x: (rect.width - s.width) / 2 - 1, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            if dot {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.width - 7, y: rect.height - 7, width: 6, height: 6)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
