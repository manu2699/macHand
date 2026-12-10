import SwiftUI
import AppKit

/// Tells the model when the main window is on screen (008: that is what makes the app Active). A window that is
/// closed, minimised, or hidden with the app does not count.
@MainActor
final class WindowWatch {
    private(set) weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    var onChange: (Bool) -> Void = { _ in }
    private(set) var visible = false

    /// The window the root view now lives in (the same one again is ignored).
    func attach(_ new: NSWindow?) {
        guard let new, new !== window else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        window = new
        let nc = NotificationCenter.default
        let names: [(Notification.Name, AnyObject?)] = [
            (NSWindow.didBecomeKeyNotification, new), (NSWindow.didBecomeMainNotification, new),
            (NSWindow.didMiniaturizeNotification, new), (NSWindow.didDeminiaturizeNotification, new),
            (NSWindow.didChangeOcclusionStateNotification, new),
            (NSApplication.didHideNotification, nil), (NSApplication.didUnhideNotification, nil),
        ]
        observers = names.map { name, object in
            nc.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        // `isVisible` is still true inside this notification.
        observers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: new, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set(false) }
        })
        refresh()
    }

    func refresh() {
        guard let window else { return set(false) }
        set(window.isVisible && !window.isMiniaturized && !NSApp.isHidden)
    }

    private func set(_ now: Bool) {
        guard now != visible else { return }
        visible = now
        Trace.note("main window visible=\(now)")
        onChange(now)
    }
}

/// Reports the window of the view it is placed behind.
struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = Probe()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        var onWindow: (NSWindow?) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            let window = window
            DispatchQueue.main.async { [onWindow] in onWindow(window) }
        }
    }
}
