import SwiftUI
import AndMacCore

/// The scan and what it found. Kept while the app is connected, so going to look at a file and back loses nothing.
@MainActor
final class DuplicateScan: ObservableObject {
    @Published var running = false
    /// What the scan is doing, or how it ended.
    @Published var progress = ""
    @Published var groups: [Duplicates.Group] = []
    /// Ids ticked for the Trash.
    @Published var marked: Set<String> = []
    @Published var scanned = false
    var thumbs: [String: Data] = [:]
    var scope = ""
    var task: Task<Void, Never>?

    func reset() {
        task?.cancel()
        running = false; scanned = false; progress = ""; groups = []; marked = []; thumbs = [:]
    }

    /// Never every copy of something: the last one standing is not a duplicate.
    func wouldRemoveAll(_ g: Duplicates.Group) -> Bool { g.files.allSatisfy { marked.contains($0.id) } }

    var chosen: [FileEntry] {
        groups.filter { !wouldRemoveAll($0) }.flatMap(\.files).filter { marked.contains($0.id) }
    }

    /// Files that went to the Trash leave their groups; a group of one is done with.
    func remove(_ ids: Set<String>) {
        groups = groups.compactMap { g in
            let left = g.files.filter { !ids.contains($0.id) }
            return left.count > 1 ? Duplicates.Group(kind: g.kind, files: left) : nil
        }
        marked.subtract(ids)
    }

    func scan(scope: String, model: AppModel) {
        guard let context = model.previewContext, let cache = model.thumbCache, model.phoneCan("search.filters") else { return }
        reset()
        self.scope = scope
        running = true
        progress = "Listing files…"
        task = Task {
            do {
                try await find(scope: scope, context: context, cache: cache)
                scanned = true
            } catch {
                if !Task.isCancelled { model.error = Plain.message(error) }
            }
            if Task.isCancelled { return }
            running = false
        }
    }

    private func find(scope: String, context: PreviewContext, cache: ThumbCache) async throws {
        let client = context.client, phone = context.deviceId
        var files: [FileEntry] = []
        var whole = false
        let start = Date()
        // Timings for driven runs: counts only, no names.
        func report(_ line: @autoclosure () -> String) {
            guard ProcessInfo.processInfo.environment["ANDMAC_DRIVE"] != nil else { return }
            print(String(format: "DUPSCAN %.1f s: ", Date().timeIntervalSince(start)) + line()); fflush(stdout)
        }
        // A minimum size makes the phone look everywhere, not only in its media index.
        for try await page in client.search("", scope: scope, limit: 100_000, narrowedBy: .init(minSize: 1)) {
            if !page.error.isEmpty { throw ClientError.server(page.error) }
            files += page.entries
            whole = page.nextCursor.isEmpty
            progress = "Listing files… \(files.count.formatted())"
        }
        try Task.checkCancellation()
        guard whole else { throw URLError(.networkConnectionLost) }

        // Exact: only files that share a size are read, which is the slow part.
        let candidates = Duplicates.sameSize(files)
        report("listed \(files.count) files, \(candidates.count) share a size, \(candidates.reduce(0) { $0 + $1.size } / 1_000_000) MB to read")
        var hashes: [String: Data] = [:]
        // A few at a time: one by one took four minutes for 4,800 files on a phone.
        try await withThrowingTaskGroup(of: (String, Data?).self) { group in
            var next = 0, done = 0
            func add() {
                guard next < candidates.count else { return }
                let f = candidates[next]; next += 1
                // One that vanished or cannot be read is simply not compared.
                group.addTask {
                    let h = try? await client.hash(id: f.id)
                    return (f.id, h.flatMap { $0.size == f.size ? $0.sha256 : nil })
                }
            }
            for _ in 0..<6 { add() }
            for try await (id, hash) in group {
                try Task.checkCancellation()
                hashes[id] = hash
                done += 1
                if done % 500 == 0 { report("compared \(done)") }
                progress = "Comparing contents: \(done.formatted()) of \(candidates.count.formatted())"
                add()
            }
        }
        let exact = Duplicates.exact(candidates, hashes: hashes)
        groups = exact
        marked = Set(exact.flatMap { $0.files.dropFirst().map(\.id) })

        report("\(exact.count) exact groups, \(exact.reduce(0) { $0 + $1.spare } / 1_000_000) MB spare, \(hashes.count) read")
        // Near: one of each exact group, and every other picture.
        let copies = Set(exact.flatMap { $0.files.dropFirst().map(\.id) })
        let pictures = files.filter { $0.kind == .image && !$0.thumbVersion.isEmpty && !copies.contains($0.id) }
        let shown = exact.flatMap(\.files).filter { !$0.thumbVersion.isEmpty }
        var perceptual: [String: UInt64] = [:]
        var data: [String: Data] = [:]
        var wanted: [FileEntry] = []
        for f in pictures + shown {
            if let d = cache.get(deviceId: phone, fileId: f.id, version: f.thumbVersion) { data[f.id] = d } else { wanted.append(f) }
        }
        let versions = Dictionary(wanted.map { ($0.id, $0.thumbVersion) }, uniquingKeysWith: { a, _ in a })
        let ids = Array(versions.keys)
        for start in stride(from: 0, to: ids.count, by: 100) {
            try Task.checkCancellation()
            progress = "Looking at pictures: \(start.formatted()) of \(ids.count.formatted())"
            let batch = ids[start..<min(start + 100, ids.count)].map { (id: $0, priority: 3) }
            for try await frame in client.thumbs(items: batch) where frame.format == .jpeg {
                data[frame.id] = frame.payload
                try? cache.put(frame.payload, deviceId: phone, fileId: frame.id, version: frame.thumbVersion)
            }
        }
        progress = "Matching pictures…"
        report("\(data.count) thumbnails (\(ids.count) fetched)")
        let all = data
        perceptual = try await Task.detached(priority: .userInitiated) {
            var out: [String: UInt64] = [:]
            for (id, jpeg) in all {
                try Task.checkCancellation()
                out[id] = autoreleasepool { Duplicates.perceptualHash(jpeg) }
            }
            return out
        }.value
        try Task.checkCancellation()
        let near = Duplicates.similar(pictures, hashes: perceptual)
        groups = exact + near
        let inGroups = Set(groups.flatMap(\.files).map(\.id))
        thumbs = data.filter { inGroups.contains($0.key) }
        report("done: \(near.count) similar groups, \(near.reduce(0) { $0 + $1.files.count }) pictures in them, largest group \(near.map(\.files.count).max() ?? 0)")
        progress = ""
    }
}

extension AppModel {
    func openDuplicates(remember: Bool = true) {
        guard conn != nil, location != .duplicates else { return }
        _ = closePreview()
        record(leavingFor: .duplicates, remember)
        if collection != nil { leaveCollection() }
        storageTask?.cancel()
        search = ""
        location = .duplicates
        selectionCount = 0
        notice = ""; undoable = []; error = nil
    }

    func trashDuplicates() {
        let files = duplicates.chosen
        guard !files.isEmpty else { return }
        Task {
            await trash(files)
        }
    }
}

struct DuplicatesView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var scan: DuplicateScan

    var body: some View {
        Group {
            if scan.groups.isEmpty { empty } else { results }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var empty: some View {
        StateView(symbol: "square.on.square",
                  title: scan.running ? "Looking for Duplicates…" : scan.scanned ? "No Duplicates" : "Find Duplicates",
                  message: scan.running ? scan.progress : "Exact copies, burst shots and similar photos. Nothing is deleted until you choose.",
                  busy: scan.running) {
            if scan.running {
                Button("Stop") { scan.reset() }
            } else {
                HStack { scanButtons }
            }
        }
    }

    @ViewBuilder private var scanButtons: some View {
        Button("Scan This Phone") { scan.scan(scope: "", model: model) }
        if !model.path.isEmpty {
            Button("Scan “\(model.name(of: model.path))”") { scan.scan(scope: model.path, model: model) }
        }
    }

    private var results: some View {
        let chosen = scan.chosen
        let size = chosen.reduce(0) { $0 + $1.size }
        return VStack(spacing: 0) {
            HStack {
                if scan.running {
                    ProgressView().controlSize(.small)
                    Text(scan.progress).foregroundStyle(Theme.textSecondary)
                } else {
                    Text(Format.count(scan.groups.count, "group")).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if scan.running { Button("Stop") { scan.reset() }.smallButton() }
                else { Button("Scan Again") { scan.scan(scope: scan.scope, model: model) }.smallButton() }
                Button("Select None") { scan.marked = [] }.smallButton().disabled(scan.marked.isEmpty)
                Button("Delete \(Format.count(chosen.count, "File")) (\(Format.bytes(size)))") { model.trashDuplicates() }
                    .smallButton().disabled(chosen.isEmpty || scan.running)
            }
            .font(Theme.Font.caption).padding(.horizontal, Space.l).padding(.vertical, Space.s)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xl) {
                    ForEach(scan.groups) { group(of: $0) }
                }
                .padding(Space.l)
            }
        }
    }

    private func group(of g: Duplicates.Group) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text(g.kind == .exact ? "\(g.files.count) identical files" : "\(g.files.count) similar photos")
                    .font(Theme.Font.rowTitle)
                Text("\(Format.bytes(g.spare)) besides the suggested one").foregroundStyle(Theme.textSecondary).font(Theme.Font.caption)
                Spacer()
                if scan.wouldRemoveAll(g) {
                    Text("Keep at least one: this group is left alone.").foregroundStyle(Theme.warnChipText).font(Theme.Font.caption)
                }
                Button("All but the Suggested One") {
                    scan.marked.remove(g.keeper.id)
                    scan.marked.formUnion(g.files.dropFirst().map(\.id))
                }
                .smallButton()
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Space.m) {
                    ForEach(g.files, id: \.id) { tile($0, keeper: $0.id == g.keeper.id) }
                }
            }
            .frame(height: 210)
        }
    }

    private func tile(_ e: FileEntry, keeper: Bool) -> some View {
        let marked = scan.marked.contains(e.id)
        return VStack(alignment: .leading, spacing: Space.xxs) {
            Button {
                if marked { scan.marked.remove(e.id) } else { scan.marked.insert(e.id) }
            } label: {
                ZStack(alignment: .topLeading) {
                    Group {
                        if let data = scan.thumbs[e.id], let image = NSImage(data: data) {
                            Image(nsImage: image).resizable().scaledToFit()
                        } else {
                            Image(nsImage: FileIcon.image(for: e)).resizable().scaledToFit().padding(Space.xl)
                        }
                    }
                    .frame(width: 150, height: 130)
                    .opacity(marked ? 0.45 : 1)
                    Image(systemName: marked ? "trash.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(marked ? Theme.error : Theme.textSecondary).padding(Space.xs)
                }
                .background(.quaternary, in: RoundedRectangle(cornerRadius: Radius.large))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(e.name), \(marked ? "to be trashed" : "kept")")
            Text(e.name).lineLimit(1).truncationMode(.middle)
            Text(model.place(of: e)).lineLimit(1).truncationMode(.head).foregroundStyle(Theme.textSecondary).help(model.place(of: e))
            HStack(spacing: Space.xs) {
                Text(Format.bytes(e.size)).foregroundStyle(Theme.textSecondary).monospacedDigit()
                if keeper { Text("Suggested").foregroundStyle(Theme.okChipText) }
                if model.isOnMac(e) { Image(systemName: "checkmark.circle").foregroundStyle(Theme.textSecondary).help("Already on this Mac") }
            }
        }
        .font(Theme.Font.meta)
        .frame(width: 150)
        .contextMenu { Button("Show in Folder") { model.showInEnclosingFolder(e) } }
    }
}
