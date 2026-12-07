import SwiftUI
import AndMacCore

/// ⌘3: every photo and video under the folder on screen, newest first, by day or month. The phone's media index
/// answers; it is walked only when it has nothing.
extension AppModel {
    func viewModeChanged(from old: ViewMode) {
        if viewMode == .timeline {
            loadTimelineIfShown()
        } else if old == .timeline {
            timelineTask?.cancel()
            timelineLoading = false
        }
        present()
    }

    func loadTimelineIfShown() {
        timelineTask?.cancel()
        guard viewMode == .timeline, conn != nil, !path.isEmpty else { return }
        timelineLoading = true
        present()
        timelineTask = Task { await loadTimeline() }
    }

    /// `quietly`: catching up after a change, so the screen is only replaced when all is in.
    func loadTimeline(quietly: Bool = false) async {
        guard let client = conn?.client else { return }
        let folder = path
        let start = Date()
        var fresh: [FileEntry] = []
        var shown = Date.distantPast
        var first: TimeInterval?
        var whole = false
        do {
            for try await page in client.search("", scope: folder, kinds: [.image, .video], limit: 100_000) {
                if Task.isCancelled || folder != path { return }
                if !page.error.isEmpty { break }
                for e in page.entries { byId[e.id] = e }
                metadata.add(page.entries)
                fresh += page.entries
                whole = page.nextCursor.isEmpty
                if !quietly, !page.entries.isEmpty, Date().timeIntervalSince(shown) > 0.4 {
                    first = first ?? Date().timeIntervalSince(start)
                    timelineItems = fresh
                    present()
                    shown = Date()
                }
            }
        } catch {
            if !Task.isCancelled, !quietly { self.error = Plain.message(error) }
        }
        if Task.isCancelled || folder != path { return }
        timelineLoading = false
        if quietly, !whole || Set(fresh) == Set(timelineItems) { return }
        timelineItems = fresh
        present()
        if !quietly, ProcessInfo.processInfo.environment["ANDMAC_DRIVE"] != nil {
            print(String(format: "TIMELINE n=%d first=%.3f all=%.3f", fresh.count,
                         first ?? Date().timeIntervalSince(start), Date().timeIntervalSince(start)))
            fflush(stdout)
        }
    }
}
