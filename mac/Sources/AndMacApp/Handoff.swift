import AppKit
import UniformTypeIdentifiers
import AndMacCore

/// Opening a phone file in an app on this Mac: which apps will take it, and starting one.
@MainActor
enum Handoff {
    private static func type(_ name: String) -> UTType? {
        let ext = (name as NSString).pathExtension
        return ext.isEmpty ? nil : UTType(filenameExtension: ext)
    }

    static func defaultApp(for e: FileEntry) -> URL? {
        type(e.name).flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }

    static func apps(for e: FileEntry) -> [URL] {
        type(e.name).map { NSWorkspace.shared.urlsForApplications(toOpen: $0) } ?? []
    }

    /// For what this app cannot play (mkv, avi, webm…): a player known to take anything, else the default.
    static func player(for e: FileEntry) -> URL? {
        let known = ["org.videolan.vlc", "com.colliderli.iina", "io.mpv"]
        if let found = known.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            return found
        }
        return defaultApp(for: e)
    }

    static func name(_ app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    /// "Other…" in Open With.
    static func chooseApp() -> URL? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Open"
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func launch(_ file: URL, with app: URL, failed: @escaping @MainActor (Error) -> Void) {
        if ProcessInfo.processInfo.environment["ANDMAC_OPEN_LOG"] != nil {      // dev aid: say, don't launch
            print("OPEN \(file.path) WITH \(app.lastPathComponent)"); fflush(stdout)
            return
        }
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init()) { _, error in
            if let error { Task { @MainActor in failed(error) } }
        }
    }
}
