import SwiftUI
import AndMacCore

/// What one smart collection holds right now: the numbers on its card.
struct HubStat: Equatable { var count = 0; var bytes: Int64 = 0; var done = false }

extension AppModel {
    func openCollections(remember: Bool = true) {
        guard conn != nil, location != .collections, phoneCan("search.filters") else { return }
        _ = closePreview()
        record(leavingFor: .collections, remember)
        if collection != nil { leaveCollection() }
        storageTask?.cancel()
        search = ""
        location = .collections
        selectionCount = 0
        notice = ""; undoable = []; error = nil
        loadHub()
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

/// The Smart collections screen: how much could go, then a card per collection.
struct HubView: View {
    @EnvironmentObject var model: AppModel

    private var free: Int64 {
        SmartCollection.allCases.filter { [.largest, .oldApks, .downloads].contains($0) == false }
            .reduce(0) { $0 + (model.hubStats[$1]?.bytes ?? 0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 6)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 268, maximum: 268), spacing: 12, alignment: .top)],
                          alignment: .leading, spacing: 12) {
                    ForEach(SmartCollection.allCases, id: \.self) { c in
                        card(title: c.title, symbol: Symbol.collection(c), stat: model.hubStats[c], unit: "item", button: "Review") {
                            model.go(.collection(c))
                        }
                    }
                    card(title: "Duplicates", symbol: "square.on.square", stat: nil, unit: "group", button: "Review") {
                        model.go(.duplicates)
                    }
                }.padding(.horizontal, 18).padding(.vertical, 8)
            }
        }
    }

    private var header: some View {
        let volume = model.volumes.first
        let total = Int64(volume?.totalBytes ?? 0), left = Int64(volume?.freeBytes ?? 0)
        let used = max(0, total - left)
        return VStack(alignment: .leading, spacing: 0) {
            Text("You could free up to \(Format.bytes(free))").font(Theme.Font.titleSmall).foregroundStyle(Theme.text)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.NS.separatorSoft.swiftUI)
                GeometryReader { g in
                    Capsule().fill(Theme.accent).frame(width: total > 0 ? g.size.width * CGFloat(used) / CGFloat(total) : 0)
                }
            }.frame(height: 6).padding(.top, 8)
            if total > 0 {
                Text("\(Format.bytes(used)) used of \(Format.bytes(total))").font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary).padding(.top, 4)
            }
        }
    }

    private func card(title: String, symbol: String, stat: HubStat?, unit: String, button: String,
                      action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Theme.accent).frame(width: 18, height: 18)
                Text(title).font(Theme.Font.bodyStrong).foregroundStyle(Theme.text).lineLimit(1)
            }
            Text(summary(stat, unit)).font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    RoundedRectangle(cornerRadius: Theme.Radius.segment)
                        .fill(Color(nsColor: Theme.NS.thumbs[(title.count + i) % Theme.NS.thumbs.count]))
                        .frame(width: 40, height: 40)
                        .overlay(Image(systemName: "photo").font(.system(size: 11)).foregroundStyle(Theme.iconGrey))
                }
            }.padding(.top, 2)
            Spacer(minLength: 0)
            Button(button, action: action).buttonStyle(BorderedChrome())
        }
        .padding(14)
        .frame(width: 268, height: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.controlBg))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.separator, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func summary(_ stat: HubStat?, _ unit: String) -> String {
        if unit == "group" { return "Exact copies and similar photos" }
        if unit == "group" { return "Exact copies and similar photos" }
        guard let s = stat, s.done else { return "Counting…" }
        return "\(Format.count(s.count, unit)) · \(s.bytes == 0 ? "0 KB" : Format.bytes(s.bytes))"
    }
}

private extension NSColor {
    var swiftUI: Color { Color(nsColor: self) }
}
