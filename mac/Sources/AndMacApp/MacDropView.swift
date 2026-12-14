import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AndMacCore
import MacDropShared

/// The macDrop item of the sidebar (board Mac-6): a drop zone that sends to the phone, what moved lately (names and
/// times only), the Received folder and the quick guide. Files from the phone are accepted automatically, so the board's
/// Accept / Decline card is a note here.
struct MacDropView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var drop: MacDrop
    @AppStorage(Prefs.dropFolder) private var dropFolder = Prefs.downloads
    @AppStorage("macDropGuideOpen") private var guideOpen = true
    @StateObject private var target = DropTarget()

    private var phone: String { model.deviceName.isEmpty ? "your phone" : model.deviceName }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 16) {
                    zone
                    recent
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 14) {
                    folderCard
                    guide
                }
                .frame(width: 300)
            }
            .padding(24)
        }
    }

    // MARK: Drop zone

    private var zone: some View {
        let ring = Theme.accent
        return ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.cardGlass)
            // Art and caption are one centred column: the tile sits at the exact centre of the rings, the glow is only
            // drawn behind them (it does not size anything), and the caption follows below, inside the zone.
            VStack(spacing: 14) {
                ZStack {
                    Circle().fill(RadialGradient(colors: [Theme.amber.opacity(target.over ? 0.5 : 0.35), Theme.amber.opacity(0)],
                                                 center: .center, startRadius: 0, endRadius: 110))
                        .frame(width: 220, height: 220)
                    ForEach(Array([(200.0, 0.14), (156.0, 0.22), (112.0, 0.32)].enumerated()), id: \.offset) { _, r in
                        Circle().strokeBorder(ring.opacity(r.1), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                            .frame(width: r.0, height: r.0)
                    }
                    RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.Tile.amber.fill)
                        .frame(width: 72, height: 72)
                        .overlay(Image(systemName: "paperplane.fill").font(.system(size: 26, weight: .medium))
                            .foregroundStyle(Theme.Tile.amber.glyph))
                        .scaleEffect(target.over ? 1.06 : 1)
                }
                .frame(width: 200, height: 200)
                VStack(spacing: 4) {
                    Text("Drop files on \(phone)").font(Theme.Font.title)
                        .foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
                    Text("or use Share, then macDrop, from any Mac app").font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 20)
        }
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
            .strokeBorder(target.over ? Theme.accent : Theme.cardEdge, style: StrokeStyle(lineWidth: target.over ? 2 : 1.5, dash: [6, 5])))
        .onDrop(of: [.fileURL], isTargeted: $target.over) { MacDropSend.files($0, drop: drop) }
        .opacity(drop.capable ? 1 : 0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Drop files here to send them to \(phone)")
    }

    // MARK: Recent

    private var recent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent").font(Theme.Font.cardTitle).foregroundStyle(Theme.text)
                Spacer()
                Button("Clear history") { drop.clearHistory() }.buttonStyle(.plain)
                    .font(Theme.Font.caption).foregroundStyle(Theme.accentText).disabled(drop.history.isEmpty)
            }
            .padding(.bottom, 4)
            if drop.history.isEmpty {
                Text("Nothing sent or received yet.").font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
                    .padding(.vertical, 10)
            } else {
                let rows = Array(drop.history.reversed())
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, e in
                    if i > 0 { Rectangle().fill(Theme.separatorSoft).frame(height: 1) }
                    row(e)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func row(_ e: MacDrop.Entry) -> some View {
        let canReveal = e.fromPhone && e.path.map { FileManager.default.fileExists(atPath: $0) } == true
        // Links keep their address as the name; older entries said only "Link".
        let link = e.kind == "link" ? URL(string: e.name).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil } : nil
        let hint = canReveal ? " · click to reveal" : link != nil ? " · click to open" : ""
        let tile: Theme.Tile = e.kind == "link" ? .softMint : e.fromPhone ? .mint : .amber
        let symbol = e.kind == "link" ? "link" : e.kind == "text" ? "text.alignleft" : e.fromPhone ? "arrow.down" : "arrow.up"
        return Button {
            if let link { NSWorkspace.shared.open(link) }
            else if canReveal, let p = e.path { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
        } label: {
            HStack(spacing: 12) {
                IconTile(symbol: symbol, tile: tile, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(Theme.Font.rowTitle).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    Text("\(e.fromPhone ? "\(phone) to Mac" : "Mac to \(phone)") · \(e.at.formatted(.relative(presentation: .named)))\(hint)")
                        .font(Theme.Font.meta).foregroundStyle(Theme.textTertiary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Chip(text: label(e.state), symbol: e.state == .failed ? "exclamationmark" : e.state == .waiting ? "clock" : "checkmark",
                     tone: e.state == .failed ? .error : e.state == .waiting ? .warn : .ok)
            }
            .padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!canReveal && link == nil)
        .accessibilityElement(children: .combine)
    }

    private func label(_ s: MacDrop.Entry.State) -> String {
        switch s { case .waiting: "Waiting"; case .sent: "Delivered"; case .received: "Received"; case .failed: "Failed" }
    }

    // MARK: Right column

    private var folderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Received folder").font(Theme.Font.cardTitle).foregroundStyle(Theme.text)
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(for: .folder)).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
                Text(FileManager.default.displayName(atPath: dropFolder)).font(Theme.Font.bodyMedium).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.middle).help(dropFolder)
            }
            HStack(spacing: 8) {
                Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: dropFolder)) }.buttonStyle(BorderedChrome(height: 30))
                Button("Choose…") { choose() }.buttonStyle(BorderedChrome(height: 30))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var guide: some View {
        DisclosureGroup(isExpanded: $guideOpen) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Files from \(phone) are accepted automatically and saved in the Received folder. Text goes to the clipboard; links show a banner.").foregroundStyle(Theme.textSecondary)
                Text("**From your Mac:** drop files above, or choose Share, then MacHands, in Finder or any app. Files, text and links all work.")
                Text("**From your phone:** tap Share, then your Mac in the top row (or “Send to Mac”).")
                Text("If the phone is away, items wait up to 15 minutes.").foregroundStyle(Theme.textSecondary)
            }
            .font(Theme.Font.caption).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
        } label: {
            Text("How it works").font(Theme.Font.bodyStrong).foregroundStyle(Theme.text)
        }
        .tint(Theme.textSecondary)
        .glassCard(radius: 18, padding: 14)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: dropFolder); panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { dropFolder = url.path }
    }
}

/// The macDrop toolbar: Choose files, which sends what you pick to the phone.
struct MacDropBar: View {
    @ObservedObject var drop: MacDrop
    var body: some View {
        Button {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = true
            panel.prompt = "Send"
            if panel.runModal() == .OK, !panel.urls.isEmpty { MacDropSend.urls(panel.urls, drop: drop) }
        } label: {
            HStack(spacing: 7) { Image(systemName: "plus"); Text("Choose files") }
        }
        .buttonStyle(BorderedChrome())
        .disabled(!drop.capable)
        .help("Choose files to send to your phone")
    }
}

private final class DropTarget: ObservableObject { @Published var over = false }

/// Turns dropped or chosen files into one macDrop batch.
@MainActor
enum MacDropSend {
    static func urls(_ urls: [URL], drop: MacDrop) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        drop.send(DropBatch(items: files.map { .init(kind: .file, value: $0.path) }))
    }

    static func files(_ providers: [NSItemProvider], drop: MacDrop) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty, drop.capable else { return false }
        let box = Collected()
        let group = DispatchGroup()
        for p in fileProviders {
            group.enter()
            _ = p.loadObject(ofClass: NSURL.self) { item, _ in
                if let url = item as? NSURL { box.add(url as URL) }
                group.leave()
            }
        }
        group.notify(queue: .main) { MainActor.assumeIsolated { urls(box.all, drop: drop) } }
        return true
    }

    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [URL] = []
        func add(_ u: URL) { lock.lock(); list.append(u); lock.unlock() }
        var all: [URL] { lock.lock(); defer { lock.unlock() }; return list }
    }
}
