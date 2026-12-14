import SwiftUI
import AndMacCore

/// What one smart collection holds right now: the numbers on its card.
struct HubStat: Equatable { var count = 0; var bytes: Int64 = 0; var done = false }

extension AppModel {
    /// The Overview: the phone, its features, storage and activity; the smart collections below when the phone
    /// can search by filters.
    func openCollections(remember: Bool = true) {
        guard conn != nil, location != .collections else { return }
        _ = closePreview()
        record(leavingFor: .collections, remember)
        if collection != nil { leaveCollection() }
        storageTask?.cancel()
        search = ""
        location = .collections
        selectionCount = 0
        notice = ""; undoable = []; error = nil
        if phoneCan("search.filters") { loadHub() }
    }

    /// Asks the phone for each collection in turn; cards fill in as the answers come.
    func loadHub() {
        guard let client = conn?.client else { return }
        hubTask?.cancel()
        hubTask = Task {
            for c in SmartCollection.allCases {
                var stat = hubStats[c] ?? HubStat()
                stat.done = false
                var count = 0, bytes: Int64 = 0
                do {
                    for try await page in client.search("", limit: 100_000, narrowedBy: c.query()) {
                        if Task.isCancelled || location != .collections { return }
                        for e in page.entries { count += 1; bytes += Int64(clamping: e.size) }
                    }
                } catch { if Task.isCancelled { return } }
                stat.count = count; stat.bytes = bytes; stat.done = true
                hubStats[c] = stat
            }
        }
    }

    /// "Start review": the biggest collection that has photos or videos, opened and then reviewed.
    func startReviewFromHub() {
        let pick = SmartCollection.allCases.first {
            [.largeVideos, .screenshots, .screenRecordings].contains($0) && (hubStats[$0]?.count ?? 0) > 0
        } ?? .screenshots
        reviewWhenLoaded = true
        openCollection(pick)
    }
}


/// The Overview (board Mac-2): one hero for the phone, the features as tiles, storage and recent activity, then
/// the smart collections to clean up.
struct HubView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var notes: PhoneNotifications
    @EnvironmentObject var clip: PhoneClipboard

    private var free: Int64 {
        SmartCollection.allCases.filter { [.largest, .oldApks, .downloads].contains($0) == false }
            .reduce(0) { $0 + (model.hubStats[$1]?.bytes ?? 0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                tiles
                HStack(alignment: .top, spacing: 14) {
                    if model.filesShared { storage.frame(maxWidth: .infinity, alignment: .topLeading).layoutPriority(1) }
                    // Full width when there is no storage card beside it (file sharing off).
                    OverviewActivity(drop: model.drop)
                        .frame(minWidth: 280, idealWidth: 320, maxWidth: model.filesShared ? 420 : .infinity, alignment: .topLeading)
                }
                if model.filesShared && model.phoneCan("search.filters") { collections }
            }
            .padding(24)
        }
    }

    // MARK: Hero

    private var fingerprint: String? {
        guard let fp = model.pairedDevices.first?.fingerprint, fp.count >= 6 else { return nil }
        return stride(from: 0, to: 6, by: 2).map { i -> String in
            let a = fp.index(fp.startIndex, offsetBy: i)
            return fp[a..<fp.index(a, offsetBy: 2)].uppercased()
        }.joined(separator: ":")
    }

    private var hero: some View {
        let volume = model.volumes.first
        let line = "Connected over \(model.linkName.isEmpty ? "Wi-Fi" : model.linkName)"
        return HeroCard {
            HStack(spacing: 22) {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.Tile.amber.fill)
                    .frame(width: 72, height: 72)
                    .overlay(Image(systemName: Symbol.phone).font(.system(size: 26, weight: .medium))
                        .foregroundStyle(Theme.Tile.amber.glyph))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.deviceName).font(Theme.Font.hero).tracking(-0.3).foregroundStyle(Theme.heroText).lineLimit(1)
                    HStack(spacing: 8) {
                        StatusDot(color: Color(nsColor: Theme.NS.success), size: 9)
                        Text(line).font(Theme.font(Theme.Face.medium, 13.5, fallback: .medium)).foregroundStyle(Theme.heroSub)
                            .lineLimit(1).truncationMode(.tail).monospacedDigit()
                    }.padding(.top, 8)
                    HStack(spacing: 8) {
                        if let v = volume, v.totalBytes > 0 {
                            Chip(text: "\(Format.bytes(v.freeBytes)) free", symbol: "folder", tone: .hero)
                        }
                        // The fingerprint is for checking a pairing, not for reading: it lives in the tooltip.
                        Chip(text: "Encrypted", symbol: "lock", tone: .hero)
                            .help(fingerprint.map { "Fingerprint \($0)" } ?? "End-to-end encrypted")
                    }.padding(.top, 14)
                }
                Spacer(minLength: 12)
                if model.filesShared {
                    Button { if let v = volume { model.go(.folder(v.rootPath)) } } label: { Text("Open files") }
                        .buttonStyle(HeroButtonStyle())
                        .disabled(volume == nil)
                } else {
                    // Not a dead button: say what is off and where to turn it on.
                    VStack(alignment: .trailing, spacing: 4) {
                        Label("Files are off", systemImage: "lock").font(Theme.font(Theme.Face.semibold, 13, fallback: .semibold))
                            .foregroundStyle(Theme.heroText)
                        Text("Turn on Files in MacHands on your phone to browse them here.").font(Theme.Font.caption)
                            .foregroundStyle(Theme.heroSub).multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 230, alignment: .trailing)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Feature tiles

    private var tiles: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 120), spacing: 14, alignment: .top), count: 3),
                  alignment: .leading, spacing: 14) {
            FeatureTile(symbol: "bell", tile: .amber, title: "Notifications", detail: "Phone alerts as Mac banners",
                        status: notesStatus.text, statusTone: notesStatus.tone,
                        isOn: notes.capable ? Binding(get: { notes.enabled }, set: { notes.setEnabled($0) }) : nil,
                        open: notes.capable ? { model.go(.notifications) } : nil)
            FeatureTile(symbol: "doc.on.clipboard", tile: .mint, title: "Clipboard", detail: "Copy on one, paste on the other",
                        status: !clip.capable ? "Needs a newer phone app" : clip.enabled ? "Live" : "Off",
                        statusTone: clip.capable && clip.enabled ? .ok : .neutral,
                        isOn: clip.capable ? Binding(get: { clip.enabled }, set: { clip.setEnabled($0) }) : nil,
                        open: clip.capable ? { model.go(.clipboard) } : nil)
            DropTile(drop: model.drop)
        }
    }

    private var notesStatus: (text: String, tone: Chip.Tone) {
        if !notes.capable { return ("Needs a newer phone app", .neutral) }
        if !notes.enabled { return ("Off", .neutral) }
        if notes.access == .revoked { return ("Access off on phone", .warn) }
        let items = notes.log.items
        let apps = Set(items.map(\.appName)).count
        let today = items.filter { Calendar.current.isDateInToday($0.posted) }.count
        return apps == 0 ? ("Live", .ok) : ("\(Format.count(apps, "app")) · \(today.formatted()) today", .ok)
    }

    // MARK: Storage

    private var storage: some View {
        let volume = model.volumes.first
        let total = Int64(clamping: volume?.totalBytes ?? 0), left = Int64(clamping: volume?.freeBytes ?? 0)
        let used = max(0, total - left)
        let report = model.storageReport.flatMap { $0.totalBytes > 0 && model.storagePath == volume?.rootPath ? $0 : nil }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Storage").font(Theme.Font.cardTitle).foregroundStyle(Theme.text)
                Spacer()
                if total > 0 {
                    Text("\(Format.bytes(used)) of \(Format.bytes(total)) used").font(Theme.font(Theme.Face.medium, 12.5, fallback: .medium))
                        .foregroundStyle(Theme.textTertiary).monospacedDigit()
                }
            }
            if let report {
                GeometryReader { box in
                    HStack(spacing: 2) {
                        ForEach(Array(report.kinds.enumerated()), id: \.offset) { i, k in
                            StorageView.palette[i % StorageView.palette.count]
                                .frame(width: max(1, box.size.width * CGFloat(k.bytes) / CGFloat(report.totalBytes)))
                        }
                    }
                }
                .frame(height: 14).clipShape(RoundedRectangle(cornerRadius: 7)).padding(.top, 14).accessibilityHidden(true)
                FlowLegend(items: legend(report)).padding(.top, 14)
            } else {
                ProgressBar(value: total > 0 ? Double(used) / Double(total) : 0, height: 14, fill: Theme.chart[0])
                    .padding(.top, 14)
            }
            Group {
                if let videos = model.hubStats[.largeVideos], videos.done, videos.bytes > 0 {
                    Button { model.go(.collection(.largeVideos)) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles").foregroundStyle(Theme.accentText)
                            Text("Largest videos could free \(Format.bytes(videos.bytes)). Review them in Files.")
                        }
                    }.buttonStyle(.plain)
                } else if free > 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.accentText)
                        Text("You could free up to \(Format.bytes(free)).")
                    }
                } else {
                    Button("See what takes up space") { model.go(.storage) }.buttonStyle(.plain).foregroundStyle(Theme.accentText)
                        .disabled(!model.phoneCan("storage"))
                }
            }
            .font(Theme.font(Theme.Face.medium, 12.5, fallback: .medium)).foregroundStyle(Theme.textSecondary)
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func legend(_ report: Andmac_V1_StorageReport) -> [(Color, String)] {
        var out: [(Color, String)] = []
        for (i, k) in report.kinds.enumerated() {
            let share = Int((Double(k.bytes) / Double(report.totalBytes) * 100).rounded())
            out.append((StorageView.palette[i % StorageView.palette.count], "\(StorageView.name(k.kind)) · \(share)%"))
        }
        return out
    }

    // MARK: Smart collections

    private var collections: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Smart collections").padding(.leading, 6).padding(.top, 6)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 14, alignment: .top)],
                      alignment: .leading, spacing: 14) {
                ForEach(Array(SmartCollection.allCases.enumerated()), id: \.element) { i, c in
                    card(title: c.title, symbol: Symbol.collection(c), tile: Self.tiles[i % Self.tiles.count],
                         stat: model.hubStats[c], unit: "item") { model.go(.collection(c)) }
                }
                card(title: "Duplicates", symbol: "square.on.square", tile: .softAmber, stat: nil, unit: "group") {
                    model.go(.duplicates)
                }
            }
        }
    }

    private static let tiles: [Theme.Tile] = [.coral, .amber, .softMint, .mint, .softAmber, .cream, .forest]

    private func card(title: String, symbol: String, tile: Theme.Tile, stat: HubStat?, unit: String,
                      action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, tile: tile, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Font.rowTitle).foregroundStyle(Theme.text).lineLimit(1)
                Text(summary(stat, unit)).font(Theme.Font.meta).foregroundStyle(Theme.textTertiary).lineLimit(1).monospacedDigit()
            }
            Spacer(minLength: 6)
            Button("Review", action: action).buttonStyle(BorderedChrome(height: 30))
        }
        .glassCard(radius: Theme.Radius.row, padding: 12)
        .accessibilityElement(children: .contain)
    }

    private func summary(_ stat: HubStat?, _ unit: String) -> String {
        if unit == "group" { return "Exact copies and similar photos" }
        guard let s = stat, s.done else { return "Counting…" }
        return "\(Format.count(s.count, unit)) · \(s.bytes == 0 ? "0 KB" : Format.bytes(s.bytes))"
    }
}

/// The hero's own button: the inverse of the hero (cream on forest in light, ink on cream in dark), 34 pt.
struct HeroButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Font.button)
            .foregroundStyle(Theme.heroFill)
            .padding(.horizontal, 16).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.heroText))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
            .contentShape(Rectangle())
    }
}

/// The macDrop tile: watches the drop object so it is right once the phone says it supports it.
private struct DropTile: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var drop: MacDrop
    var body: some View {
        let waiting = drop.history.filter { $0.state == .waiting }.count
        FeatureTile(symbol: "paperplane", tile: .coral, title: "macDrop", detail: "Quick send, both directions",
                    status: !drop.capable ? "Needs a newer phone app" : waiting > 0 ? "\(waiting) waiting" : "Ready",
                    statusTone: !drop.capable ? .neutral : waiting > 0 ? .warn : .ok,
                    open: drop.capable ? { model.go(.macDrop) } : nil)
    }
}

/// What moved lately, from the clipboard, macDrop and notifications: the newest few.
private struct OverviewActivity: View {
    @EnvironmentObject var notes: PhoneNotifications
    @EnvironmentObject var clip: PhoneClipboard
    @ObservedObject var drop: MacDrop

    private struct Item: Identifiable {
        var id: String; var title: String; var at: Date; var symbol: String; var tile: Theme.Tile
    }

    private var items: [Item] {
        var out: [Item] = []
        for e in clip.history.entries.prefix(4) {
            out.append(Item(id: "c" + e.id, title: e.fromPhone ? "Clipboard sent to Mac" : "Clipboard sent to phone",
                            at: e.at, symbol: "doc.on.clipboard", tile: .mint))
        }
        for e in drop.history.suffix(4) {
            let verb: String
            switch e.state { case .received: verb = "received"; case .sent: verb = "sent"; case .waiting: verb = "waiting"; case .failed: verb = "failed" }
            out.append(Item(id: "d" + e.id, title: "\(e.name) \(verb)", at: e.at, symbol: "paperplane", tile: .coral))
        }
        if notes.enabled {
            for n in notes.log.items.prefix(4) {
                out.append(Item(id: "n" + n.key, title: n.title.isEmpty ? n.appName : "\(n.appName), \(n.title)",
                                at: n.posted, symbol: "bell", tile: .amber))
            }
        }
        return Array(out.sorted { $0.at > $1.at }.prefix(4))
    }

    var body: some View {
        let list = items
        VStack(alignment: .leading, spacing: 0) {
            Text("Activity").font(Theme.Font.cardTitle).foregroundStyle(Theme.text).padding(.bottom, 6)
            if list.isEmpty {
                Text("Clipboard, macDrop and notifications show here as they happen.")
                    .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).padding(.vertical, 7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(list) { item in
                HStack(spacing: 10) {
                    IconTile(symbol: item.symbol, tile: item.tile, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(Theme.font(Theme.Face.semibold, 13, fallback: .semibold))
                            .foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                        Text(item.at, format: .relative(presentation: .named)).font(Theme.Font.meta).foregroundStyle(Theme.textTertiary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

/// Legend dots that wrap onto more lines as needed.
private struct FlowLegend: View {
    var items: [(Color, String)]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 18, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 7) {
                    Circle().fill(item.0).frame(width: 10, height: 10)
                    Text(item.1).font(Theme.font(Theme.Face.medium, 12.5, fallback: .medium)).foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
