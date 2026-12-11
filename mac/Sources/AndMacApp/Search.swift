import SwiftUI
import AndMacCore

/// ⌘F, as in Finder: the whole phone, or the folder on screen and everything in it. The phone does the looking
/// and the results arrive in batches.
extension AppModel {
    enum SearchScope: String { case phone, folder }

    var isSearching: Bool { !search.isEmpty }

    func searchChanged(clearing: Bool = false) {
        searchTask?.cancel()
        searchTruncated = false
        if clearing || search.isEmpty { found = [] }
        // Inside a collection the field narrows what is there; the phone is not asked again.
        // On the notifications panel the field narrows that list, not the phone's files.
        guard !search.isEmpty, collection == nil, location != .notifications else {
            searching = false
            return present()
        }
        searching = true
        present()                       // what was already found narrows at once
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)      // still typing
            if !Task.isCancelled { await runSearch() }
        }
    }

    /// `quietly`: catching up after a change on the phone, so the list is only replaced when all is in.
    func runSearch(quietly: Bool = false) async {
        guard let client = conn?.client, !search.isEmpty, collection == nil else { return }
        let term = search, scope = searchScope == .folder ? path : ""
        let start = Date()
        var fresh: [FileEntry] = []
        var shown = Date.distantPast
        var first: TimeInterval?
        var whole = false
        do {
            for try await page in client.search(term, scope: scope) {
                if Task.isCancelled || term != search { return }
                if !page.error.isEmpty { error = "This folder can’t be searched."; break }
                for e in page.entries { byId[e.id] = e }
                metadata.add(page.entries)
                fresh += page.entries
                if page.nextCursor.isEmpty { whole = true; searchTruncated = page.truncated }
                // Sorting thousands of results on every batch would stall typing.
                if !quietly, !page.entries.isEmpty, Date().timeIntervalSince(shown) > 0.25 {
                    first = first ?? Date().timeIntervalSince(start)
                    found = fresh
                    present()
                    shown = Date()
                }
            }
        } catch {
            if !Task.isCancelled { self.error = Plain.message(error) }
        }
        if Task.isCancelled || term != search { return }
        searching = false
        if quietly, Set(fresh) == Set(found) { return }
        if whole || (!quietly && !fresh.isEmpty) { found = fresh }
        present()
        if ProcessInfo.processInfo.environment["ANDMAC_DRIVE"] != nil {
            print(String(format: "SEARCH “%@” n=%d first=%.3f all=%.3f", term, fresh.count,
                         first ?? Date().timeIntervalSince(start), Date().timeIntervalSince(start)))
            fflush(stdout)
        }
    }

    /// Where a result lives, from the volume down.
    func place(of e: FileEntry) -> String {
        let folder = parent(of: e)
        guard let v = volumes.first(where: { folder == $0.rootPath || folder.hasPrefix($0.rootPath + "/") }) else { return folder }
        let inside = folder.dropFirst(v.rootPath.count).split(separator: "/")
        return ([name(of: v.rootPath)] + inside.map(String.init)).joined(separator: " ▸ ")
    }

    func showInEnclosingFolder(_ e: FileEntry) {
        let folder = parent(of: e)
        reveal = (names: [e.name], renaming: false)
        search = ""
        if folder == path, inFolder { present() } else { open(folder) }
    }
}

/// Finder's scope bar, while there is something in the search field.
struct SearchBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: Space.s) {
            Text("Search:").foregroundStyle(Theme.textSecondary)
            Picker("Search", selection: $model.searchScope) {
                Text("This Phone").tag(AppModel.SearchScope.phone)
                Text("“\(model.name(of: model.path))”").tag(AppModel.SearchScope.folder)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            Spacer()
            if model.searching { ProgressView().controlSize(.mini).accessibilityLabel("Searching") }
        }
        .font(Theme.Font.caption)
        .padding(.horizontal, Space.m)
        .frame(height: Metric.barHeight + Space.s)
        .background(.bar)
    }
}
