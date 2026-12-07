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
            "return": (36, "\r"), "delete": (51, "\u{7f}"),
        ]
        for step in script.split(separator: ",") {
            let parts = step.split(separator: ":")
            guard parts.count == 2, let t = Double(parts[0]), let (code, chars) = codes[String(parts[1])] else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                guard let window = NSApp.modalWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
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
            RootView().environmentObject(model).frame(minWidth: 760, minHeight: 520)
        }
    }
}
