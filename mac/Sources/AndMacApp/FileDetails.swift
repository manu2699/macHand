import SwiftUI
import AndMacCore

/// Camera, dimensions and the like: the phone reads them from the file, the Mac keeps them.
extension AppModel {
    /// What is known without asking.
    func knownInfo(_ e: FileEntry) -> FileInfo? { infos[e.id] }

    /// Asks the phone for whatever of these is not already here; `onInfo` fires as answers arrive.
    func wantInfo(_ entries: [FileEntry]) {
        let missing = entries.filter { [.image, .video, .audio].contains($0.kind) && infos[$0.id] == nil && !infoAsked.contains($0.id) }
        guard !missing.isEmpty else { return }
        infoAsked.formUnion(missing.map(\.id))
        Task {
            await fetchInfo(missing)
            infoAsked.subtract(missing.map(\.id))
        }
    }

    func fetchInfo(_ entries: [FileEntry]) async {
        guard let client = conn?.client, let phone = previewContext?.deviceId else { return }
        var ask: [String: FileEntry] = [:]
        for e in entries {
            if e.kind != .directory, let kept = infoCache?.get(e, deviceId: phone) { infos[e.id] = kept }
            else { ask[e.id] = e }
        }
        if !ask.isEmpty {
            do {
                for try await info in client.info(ids: Array(ask.keys)) {
                    guard let e = ask[info.id] else { continue }
                    infos[info.id] = info
                    infoCache?.put(info, for: e, deviceId: phone)
                    onInfo?()
                }
            } catch { }          // the columns and the panel simply stay without it
        }
        onInfo?()
    }

    /// The rows Get Info adds once the file has been read.
    static func infoRows(_ info: FileInfo, for e: FileEntry) -> [(String, String)] {
        var rows: [(String, String)] = []
        func add(_ label: String, _ value: String?) {
            if let value, !value.isEmpty { rows.append((label, value)) }
        }
        if e.kind == .directory {
            if info.error.isEmpty {
                add("Size", "\(Format.bytes(info.totalBytes)), \(Format.count(Int(info.fileCount), "file"))")
            }
            return rows
        }
        if info.width > 0, info.height > 0 { add("Dimensions", "\(info.width) × \(info.height)") }
        if info.durationMs > 0 { add("Duration", Format.clock(ms: info.durationMs)) }
        if info.takenMs > 0 { add("Taken", Format.date(ms: info.takenMs)) }
        add("Camera", PhotoText.camera(make: info.cameraMake, model: info.cameraModel))
        add("Lens", info.lens)
        add("Exposure", [PhotoText.exposure(info.exposureS), PhotoText.aperture(info.fNumber),
                         info.iso > 0 ? "ISO \(info.iso)" : nil].compactMap { $0 }.joined(separator: ", "))
        add("Focal length", PhotoText.focalLength(info.focalMm))
        if info.hasLocation_p { add("Location", PhotoText.place(latitude: info.latitude, longitude: info.longitude)) }
        add("Title", info.title)
        add("Artist", info.artist)
        add("Album", info.album)
        return rows
    }
}
