import SwiftUI
import AndMacCore

/// What is using the phone's space (CLAUDE.md, "Storage breakdown view"): by type across the top, then what is
/// directly in a folder, largest first, to step into.
extension AppModel {
    func openStorage(remember: Bool = true) {
        guard conn != nil, location != .storage, phoneCan("storage") else { return }
        _ = closePreview()
        record(leavingFor: .storage, remember)
        if collection != nil { leaveCollection() }
        search = ""
        location = .storage
        selectionCount = 0
        notice = ""; undoable = []; error = nil
        loadStorage(storagePath.isEmpty ? volumes.first?.rootPath ?? "" : storagePath)
    }

    func loadStorage(_ folder: String? = nil) {
        guard let client = conn?.client else { return }
        let folder = folder ?? storagePath
        guard !folder.isEmpty else { return }
        storageTask?.cancel()
        // The numbers on screen stay while the same folder is added up again.
        if folder != storagePath { storageReport = nil }
        storagePath = folder
        storageTask = Task {
            let start = Date()
            do {
                for try await report in client.storage(id: folder) {
                    if Task.isCancelled || folder != storagePath { return }
                    if !report.error.isEmpty { error = "This folder can’t be added up."; return }
                    // A repeat only replaces the old numbers with whole new ones.
                    if report.done || storageReport?.done != true { storageReport = report }
                    if report.done, ProcessInfo.processInfo.environment["ANDMAC_DRIVE"] != nil {
                        let items = report.items.map { "\($0.name)=\($0.bytes)" }.joined(separator: "|")
                        print(String(format: "STORAGE %.3f total=%llu files=%u ", Date().timeIntervalSince(start),
                                     report.totalBytes, report.fileCount) + items)
                        fflush(stdout)
                    }
                }
            } catch {
                if !Task.isCancelled { self.error = Plain.message(error) }
            }
        }
    }

    var storageStatus: String {
        guard let r = storageReport else { return "Adding up…" }
        let text = "\(Format.count(Int(r.fileCount), "file")), \(Format.bytes(r.totalBytes))"
        return r.done ? text : "Adding up… \(text) so far"
    }

    /// The volume being looked at.
    var storageVolume: Andmac_V1_Volume? {
        volumes.first { storagePath == $0.rootPath || storagePath.hasPrefix($0.rootPath + "/") }
    }
}

struct StorageView: View {
    @EnvironmentObject var model: AppModel

    private static let palette: [Color] = [Theme.accent, Color(nsColor: .systemOrange), Color(nsColor: Theme.NS.warning), Color(red: 0.75, green: 0.35, blue: 0.95), Theme.success, Theme.badge, Color(red: 0.78, green: 0.78, blue: 0.8), Color(nsColor: .systemTeal)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(Space.l)
            Divider()
            if let report = model.storageReport {
                list(report)
            } else {
                StateView(symbol: "chart.pie", title: "Adding Up…",
                          message: "A phone with many files can take a minute.", busy: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        
    }

    private var steps: [(name: String, path: String)] {
        guard let v = model.storageVolume else { return [] }
        var at = v.rootPath
        var out = [(name: model.name(of: at), path: at)]
        for part in model.storagePath.dropFirst(at.count).split(separator: "/") {
            at += "/" + part
            out.append((String(part), at))
        }
        return out
    }

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.xxs) {
                if model.volumes.count > 1 {
                    Picker("Volume", selection: Binding(get: { model.storageVolume?.rootPath ?? "" },
                                                        set: { model.loadStorage($0) })) {
                        ForEach(model.volumes, id: \.rootPath) { Text(model.name(of: $0.rootPath)).tag($0.rootPath) }
                    }.labelsHidden().fixedSize()
                }
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    if i > 0 { Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary) }
                    Button(step.name) { if i < steps.count - 1 { model.loadStorage(step.path) } }
                        .inlineButton().foregroundStyle(i == steps.count - 1 ? .primary : .secondary)
                }
                Spacer()
                if model.storageReport?.done != true { ProgressView().controlSize(.small) }
            }
            if let v = model.storageVolume, v.totalBytes > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Format.bytes(v.totalBytes >= v.freeBytes ? v.totalBytes - v.freeBytes : 0)).font(.system(size: 22, weight: .semibold))
                    Text(volumeLine(v)).font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                }
            }
            if let report = model.storageReport, report.totalBytes > 0 { kinds(report) }
        }
    }

    private func volumeLine(_ v: Andmac_V1_Volume) -> String {
        let used = v.totalBytes >= v.freeBytes ? v.totalBytes - v.freeBytes : 0
        var text = "\(Format.bytes(used)) of \(Format.bytes(v.totalBytes)) used, \(Format.bytes(v.freeBytes)) available"
        // Only a whole volume can say what is left over: apps and the system keep their files out of reach.
        if model.storagePath == v.rootPath, let r = model.storageReport, r.done {
            let counted = r.totalBytes + UInt64(max(0, model.trashSize))
            if used > counted { text += ". \(Format.bytes(used - counted)) is apps and system data" }
            if model.trashSize > 0 { text += ", \(Format.bytes(model.trashSize)) is in Trash" }
        }
        return text + "."
    }

    private func kinds(_ report: Andmac_V1_StorageReport) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            GeometryReader { box in
                HStack(spacing: 1) {
                    ForEach(Array(report.kinds.enumerated()), id: \.offset) { i, k in
                        Self.palette[i % Self.palette.count]
                            .frame(width: max(1, box.size.width * Double(k.bytes) / Double(report.totalBytes)))
                            .help("\(Self.name(k.kind)): \(Format.bytes(k.bytes))")
                    }
                }
            }
            .frame(height: 22)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.pill))
            .accessibilityHidden(true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.l) {
                    ForEach(Array(report.kinds.enumerated()), id: \.offset) { i, k in
                        HStack(spacing: Space.xs) {
                            Circle().fill(Self.palette[i % Self.palette.count]).frame(width: Space.s, height: Space.s)
                            Text(Self.name(k.kind))
                            Text(Format.bytes(k.bytes)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .help(Format.count(Int(k.fileCount), "file"))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .font(.subheadline)
        }
    }

    private static func name(_ kind: Andmac_V1_FileKind) -> String {
        switch kind {
        case .image: return "Images"
        case .video: return "Videos"
        case .audio: return "Audio"
        case .document: return "Documents"
        case .apk: return "Android Apps"
        case .archive: return "Archives"
        default: return "Other"
        }
    }

    private func entry(_ item: Andmac_V1_StorageItem) -> FileEntry {
        var e = FileEntry()
        e.id = item.id; e.name = item.name; e.kind = item.folder ? .directory : item.kind; e.size = item.bytes
        e.parent = model.storagePath
        return e
    }

    private func list(_ report: Andmac_V1_StorageReport) -> some View {
        let largest = report.items.first?.bytes ?? 0
        return List {
            ForEach(Array(report.items.enumerated()), id: \.element.name) { _, item in
                HStack(spacing: Space.s) {
                    Image(nsImage: FileIcon.image(for: entry(item)))
                        .resizable().frame(width: Metric.listIcon, height: Metric.listIcon)
                        .opacity(item.id.isEmpty ? 0.4 : 1).accessibilityHidden(true)
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    if item.folder { Text(Format.count(Int(item.fileCount), "file")).foregroundStyle(.secondary) }
                    Spacer(minLength: Space.l)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.toggleOff.opacity(0.6))
                        Capsule().fill(Theme.accent)
                            .frame(width: largest > 0 ? max(2, 160 * Double(item.bytes) / Double(largest)) : 0)
                    }
                    .frame(width: 160, height: Space.s).accessibilityHidden(true)
                    Text(Format.bytes(item.bytes)).monospacedDigit().frame(width: 90, alignment: .trailing)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture(count: 2).onEnded { open(item) })
                .contextMenu {
                    if !item.id.isEmpty {
                        if item.folder { Button("Show What Takes Space") { model.loadStorage(item.id) } }
                        Button(item.folder ? "Open Folder" : "Show in Folder") { show(item) }
                    }
                }
            }
        }
    }

    private func open(_ item: Andmac_V1_StorageItem) {
        if item.folder { model.loadStorage(item.id) } else if !item.id.isEmpty { show(item) }
    }

    private func show(_ item: Andmac_V1_StorageItem) {
        if item.folder { model.open(item.id) } else { model.showInEnclosingFolder(entry(item)) }
    }
}
