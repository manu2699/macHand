import SwiftUI
import AndMacCore

/// The sidebar's cleanup collections: files from all over the phone, shown like search results.
extension AppModel {
    func openCollection(_ c: SmartCollection, remember: Bool = true) {
        guard conn != nil, location != .collection(c), phoneCan("search.filters") else { return }
        _ = closePreview()
        record(leavingFor: .collection(c), remember)
        search = ""
        storageTask?.cancel()
        collectionTask?.cancel()
        location = .collection(c)
        error = nil
        collected = []
        // Its own order, without changing the one remembered for folders.
        sort = c.sortsBySize ? .size : .modified
        ascending = false
        startOver()
        collecting = true
        present()
        collectionTask = Task { await loadCollection() }
    }

    /// Back to the order folders are shown in.
    func leaveCollection() {
        collectionTask?.cancel()
        collecting = false
        collected = []
        sort = Sort(rawValue: UserDefaults.standard.string(forKey: "sort") ?? "") ?? .modified
        ascending = UserDefaults.standard.bool(forKey: "ascending")
    }

    /// `quietly`: catching up after a change, so the list is only replaced when all is in.
    func loadCollection(quietly: Bool = false) async {
        guard let client = conn?.client, let c = collection else { return }
        let start = Date()
        var fresh: [FileEntry] = []
        var shown = Date.distantPast
        var whole = false
        if !quietly { collecting = true }
        do {
            for try await page in client.search("", limit: 100_000, narrowedBy: c.query()) {
                if Task.isCancelled || collection != c { return }
                if !page.error.isEmpty { error = "The phone couldn’t look for these."; break }
                for e in page.entries { byId[e.id] = e }
                metadata.add(page.entries)
                fresh += page.entries
                whole = page.nextCursor.isEmpty
                if !quietly, !page.entries.isEmpty, Date().timeIntervalSince(shown) > 0.4 {
                    collected = fresh
                    present()
                    shown = Date()
                }
            }
        } catch {
            if !Task.isCancelled { self.error = Plain.message(error) }
        }
        if Task.isCancelled || collection != c { return }
        collecting = false
        if reviewWhenLoaded { reviewWhenLoaded = false; startReview() }
        if quietly, !whole || Set(fresh) == Set(collected) { return }
        collected = fresh
        present()
        if ProcessInfo.processInfo.environment["ANDMAC_DRIVE"] != nil {
            print(String(format: "COLLECTION %@ n=%d all=%.3f", c.rawValue, fresh.count, Date().timeIntervalSince(start)))
            fflush(stdout)
        }
    }
}
