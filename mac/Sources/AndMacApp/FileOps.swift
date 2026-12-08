import AppKit
import AndMacCore

/// Rename, New Folder and moving things around on the phone.
extension AppModel {
    private var canChangeFiles: Bool { state == .connected && !coversFiles }

    /// Asks before a change of extension, then renames and selects the result.
    func rename(_ e: FileEntry, to name: String) {
        guard let client = conn?.client, canChangeFiles, name != e.name else { return }
        guard Names.isUsable(name) else {
            error = "“\(name)” can’t be used as a name."
            return
        }
        if let change = Names.extensionChange(from: e.name, to: name, isFolder: e.kind == .directory) {
            let alert = NSAlert()
            alert.messageText = change.new.isEmpty ? "Remove the extension “.\(change.old)”?"
                : "Change the extension from “.\(change.old)” to “.\(change.new)”?"
            alert.informativeText = "Apps on the phone may no longer open the file."
            alert.addButton(withTitle: "Keep .\(change.old)")
            alert.addButton(withTitle: change.new.isEmpty ? "Remove" : "Use .\(change.new)")
            if alert.runModal() == .alertFirstButtonReturn { return }
        }
        Task {
            do {
                let result = try await client.rename(id: e.id, to: name)
                guard result.error.isEmpty else {
                    error = result.exists ? "The name “\(name)” is already taken." : "Couldn’t rename “\(e.name)”: \(result.error)"
                    return
                }
                reveal = ([name], false)
                await reload()
                if e.kind == .directory { await refreshFavorites() }
            } catch { self.error = Plain.message(error) }
        }
    }

    /// ⇧⌘N, as in Finder: the folder appears at once with its name ready to be typed over.
    func newFolder() {
        search = ""                      // the new folder goes into, and shows in, the folder
        if viewMode == .timeline { viewMode = .icons }
        guard let client = conn?.client, canChangeFiles, inFolder else { return }
        let folder = path
        let name = Names.free("untitled folder", taken: all.map(\.name))
        Task {
            do {
                let result = try await client.makeFolder(in: folder, name: name)
                guard result.error.isEmpty else { error = "Couldn’t create a folder: \(result.error)"; return }
                guard folder == path else { return }
                search = ""; filter = .all
                reveal = ([name], true)
                await reload()
            } catch { self.error = Plain.message(error) }
        }
    }

    func moveItemsHere() {
        guard !clipboard.isEmpty else { return }
        let items = clipboard
        clipboard = []
        move(items, to: path)
    }

    /// Moves within the phone. Taken names are asked about, and the move can be undone.
    func move(_ items: [FileEntry], to folder: String) {
        // Dropped on itself or where it already is: nothing to do.
        let items = items.filter { $0.id != folder && parent(of: $0) != folder }
        guard let client = conn?.client, state == .connected, !items.isEmpty else { return }
        let sources = Dictionary(items.map { ($0.id, parent(of: $0)) }, uniquingKeysWith: { a, _ in a })
        Task {
            do {
                var results = try await client.move(ids: items.map(\.id), to: folder)
                let taken = results.filter(\.exists).map(\.id)
                if !taken.isEmpty {
                    results.removeAll(where: \.exists)
                    let plan = ConflictPrompt.plan(items.filter { taken.contains($0.id) }, taken: { _ in true },
                                                   name: \.name, where: name(of: folder),
                                                   note: "Replace moves the old item to Trash.")
                    for policy in [ConflictPolicy.rename, .replace] {
                        let ids = plan.filter { $0.1 == policy }.map(\.0.id)
                        if !ids.isEmpty { results += try await client.move(ids: ids, to: folder, conflict: policy) }
                    }
                }
                let done = results.filter { $0.error.isEmpty && !$0.path.isEmpty }
                if !done.isEmpty {
                    undoable = []
                    notice = "Moved \(Format.count(done.count, "item")) to \(name(of: folder))"
                    // Back to where each came from. Ids of moved files may have changed, paths are certain.
                    let back = done.compactMap { r in sources[r.id].map { (r.path, $0) } }
                    undoStep = { [weak self] in self?.moveBack(back) }
                }
                if let failed = results.first(where: { !$0.error.isEmpty }) {
                    error = "Couldn’t move \(Format.count(results.count - done.count, "item")): \(failed.error)"
                }
                await reload()
                await refreshFavorites()
            } catch { self.error = Plain.message(error) }
        }
    }

    private func moveBack(_ moves: [(path: String, to: String)]) {
        guard let client = conn?.client else { return }
        Task {
            do {
                for (folder, group) in Dictionary(grouping: moves, by: \.to) {
                    let results = try await client.move(ids: group.map(\.path), to: folder, conflict: .rename)
                    if let failed = results.first(where: { !$0.error.isEmpty }) { error = "Couldn’t move it back: \(failed.error)" }
                }
                await reload()
                await refreshFavorites()
            } catch { self.error = Plain.message(error) }
        }
    }

    /// The folder an entry is in: search results say, a folder's own listing does not need to.
    func parent(of e: FileEntry) -> String { e.parent.isEmpty ? path : e.parent }

    func refreshFavorites() async {
        guard let client = conn?.client else { return }
        favorites = await Favorite.present(root: volumes.first?.rootPath ?? "/", client: client)
    }
}
