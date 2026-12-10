import Foundation

/// A few lines about what the app is doing (mode changes, connects, lost streams), kept in
/// ~/Library/Logs/macHand/trace.log: the unified log drops an ad-hoc build's NSLog, and "why is the phone being woken
/// every 90 s" needs an answer from the Mac's side. Appends only; trimmed at launch once it passes 256 KB.
enum Trace {
    private static let queue = DispatchQueue(label: "app.andmac.trace", qos: .utility)
    private static let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/macHand/trace.log")
    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; f.timeZone = .current
        return f
    }()

    static func note(_ text: String) {
        let line = "\(stamp.string(from: Date())) \(text)\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
            guard let h = try? FileHandle(forWritingTo: url) else { return }
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data(line.utf8))
        }
    }

    static func trimIfLarge() {
        queue.async {
            guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 256 * 1024,
                  let data = try? Data(contentsOf: url) else { return }
            try? data.suffix(64 * 1024).write(to: url)
        }
    }
}
