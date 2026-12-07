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
                guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.contentView != nil && $0.isVisible }),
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

    var body: some Scene {
        WindowGroup("and-mac") {
            RootView().environmentObject(model).frame(minWidth: 760, minHeight: 520)
        }
    }
}
