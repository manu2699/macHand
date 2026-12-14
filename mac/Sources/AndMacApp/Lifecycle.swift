import SwiftUI
import AppKit
import ServiceManagement

/// 008: MacHands runs from login as a menu-bar agent. The Dock icon and menus exist only while a window is up;
/// closing the last window leaves the app running; ⌘Q and the menu's Quit really quit.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            Lifecycle.launched()
            DevDriver.start(AppModel.shared)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A second launch from Finder, or the Dock icon, while no window is open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainActor.assumeIsolated { Lifecycle.openMain() } }
        return true
    }
}

@MainActor
enum Lifecycle {
    /// Started by the system as a login item: no window, no Dock icon.
    private(set) static var startHidden = false
    /// SwiftUI's `openWindow`, captured by the menu-bar label (the only view that is always there).
    static var openWindow: (() -> Void)?

    /// `keyAELaunchedAsLogInItem` is in the open-application event a login item is started with.
    static func launched() {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        let env = ProcessInfo.processInfo.environment
        startHidden = login || env["ANDMAC_LOGIN_ITEM"] != nil || CommandLine.arguments.contains("--login-item")   // the flag is a dev aid
        if startHidden {
            NSApp.setActivationPolicy(.accessory)
            hideUntil = Date().addingTimeInterval(4)
            for window in NSApp.windows { _ = consumeStartHidden(window) }
        }
        observeWindows()
    }

    /// SwiftUI shows its window a moment after the view is there, so for the first few seconds of a login launch any
    /// main window that appears is put away again.
    private static var hideUntil = Date.distantPast

    static func consumeStartHidden(_ window: NSWindow?) -> Bool {
        guard startHidden, Date() < hideUntil, let window, window.styleMask.contains(.titled), !(window is NSPanel) else { return false }
        window.orderOut(nil)
        AppModel.shared.mainWindow.refresh()
        updatePolicy()
        return true
    }

    private static func observeWindows() {
        let nc = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification, NSWindow.willCloseNotification,
            NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
            NSApplication.didHideNotification, NSApplication.didUnhideNotification,
        ]
        for name in names {
            nc.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    if name == NSWindow.didBecomeKeyNotification || name == NSWindow.didBecomeMainNotification {
                        _ = consumeStartHidden(note.object as? NSWindow)
                    }
                    updatePolicy(excluding: name == NSWindow.willCloseNotification ? note.object as? NSWindow : nil)
                }
            }
        }
    }

    /// Regular (Dock icon, menus) while a window of ours is on screen, accessory otherwise.
    static func updatePolicy(excluding closing: NSWindow? = nil) {
        let shown = NSApp.windows.contains {
            $0 !== closing && $0.isVisible && !$0.isMiniaturized && $0.styleMask.contains(.titled) && !($0 is NSPanel)
        }
        let wanted: NSApplication.ActivationPolicy = shown ? .regular : .accessory
        if NSApp.activationPolicy() != wanted { NSApp.setActivationPolicy(wanted) }
    }

    /// Brings the window up, making it first if it is not there.
    static func openMain() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let openWindow { openWindow() }
        else if let window = AppModel.shared.mainWindow.window { window.makeKeyAndOrderFront(nil) }
    }

    /// SwiftUI's `openSettings`, captured like `openWindow`: macOS 14 and later ignore the old
    /// `showSettingsWindow:` action, so this is the only way in from code.
    static var showSettings: (() -> Void)?

    static func openSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        showSettings?()
    }
}

/// "Open at login" (`SMAppService.mainApp`). It needs the app bundle: a bare `swift run` has nothing to register.
@MainActor
enum LoginItem {
    static let decided = "login.decided"

    static var available: Bool { Bundle.main.bundleURL.pathExtension == "app" }
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var enabled: Bool { status == .enabled }
    /// Registered, but the owner has to allow it in System Settings ▸ General ▸ Login Items.
    static var needsApproval: Bool { status == .requiresApproval }

    static func set(_ on: Bool) throws {
        UserDefaults.standard.set(true, forKey: decided)
        guard available else { return }
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    /// On by default once a phone is paired, decided once: after that the owner's choice stands. A development run
    /// (the driver, `ANDMAC_NO_LOGIN_ITEM`) never registers anything.
    static func offerOnce() {
        let env = ProcessInfo.processInfo.environment
        guard available, env["ANDMAC_DRIVE"] == nil, env["ANDMAC_NO_LOGIN_ITEM"] == nil,
              !UserDefaults.standard.bool(forKey: decided) else { return }
        try? set(true)
    }
}
