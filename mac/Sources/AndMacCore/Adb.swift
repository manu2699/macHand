import Foundation

/// Minimal adb wrapper for the wired path (001: `adb forward`, no USB tethering).
public enum Adb {
    public enum AdbError: Error, CustomStringConvertible {
        case notFound
        case failed(String)
        public var description: String {
            switch self {
            case .notFound: return "adb not found (install platform-tools or put adb on PATH)"
            case .failed(let m): return "adb failed: \(m)"
            }
        }
    }

    public static func locate() -> String? {
        let candidates = ["/opt/homebrew/bin/adb", "/usr/local/bin/adb",
                          NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb"]
        if let c = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return c }
        for dir in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":") {
            let p = "\(dir)/adb"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    @discardableResult
    public static func run(_ args: [String]) throws -> String {
        guard let path = locate() else { throw AdbError.notFound }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        try p.run(); p.waitUntilExit()
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard p.terminationStatus == 0 else { throw AdbError.failed(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return text
    }

    public static func devices() throws -> [String] {
        try run(["devices"]).split(separator: "\n").dropFirst()
            .compactMap { $0.contains("\tdevice") ? String($0.split(separator: "\t")[0]) : nil }
    }

    /// `adb forward tcp:<local> tcp:<remote>`; returns the local port (adb allocates one when local == 0).
    public static func forward(local: Int = 0, remote: Int) throws -> Int {
        let out = try run(["forward", "tcp:\(local)", "tcp:\(remote)"]).trimmingCharacters(in: .whitespacesAndNewlines)
        return Int(out) ?? local
    }
}
