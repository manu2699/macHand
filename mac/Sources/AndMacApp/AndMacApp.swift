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
            RootView().environmentObject(model).frame(minWidth: 760, minHeight: 520)
        }
    }
}
