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

    /// Dev aid: ANDMAC_SNAPSHOT=/dir ANDMAC_SNAPSHOT_AT=3,10 writes the window contents to /dir/snap-<sec>.png
    /// (no screen-recording permission needed, since the app renders its own view).
    private static func scheduleSnapshots() {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["ANDMAC_SNAPSHOT"] else { return }
        let times = (env["ANDMAC_SNAPSHOT_AT"] ?? "5").split(separator: ",").compactMap { Double($0) }
        for t in times {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                guard let view = NSApp.windows.first(where: { $0.contentView != nil && $0.isVisible })?.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("snap-\(Int(t)).png"))
            }
        }
    }

    var body: some Scene {
        WindowGroup("and-mac") {
            RootView().environmentObject(model).frame(minWidth: 760, minHeight: 520)
        }
    }
}
