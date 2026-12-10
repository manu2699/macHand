import SwiftUI
import AndMacCore

/// Live updates (001, layer 6): the phone says what changed while the Mac is looking.
extension AppModel {
    /// Starts over for the folder now on screen.
    func listen() {
        eventTask?.cancel(); probeTask?.cancel()
        guard let client = conn?.client else { return }
        // Idle (008): no folder to watch, and a phone that knows modes is told so. One that does not is asked as before.
        let active = mode == .active
        let folder = active ? path : ""
        let streamMode: PowerMode? = capabilities.contains("background") ? mode : nil
        var liveness = IdleLiveness()
        if streamMode == .idle {
            probeTask = Task {
                while !Task.isCancelled {
                    let wait = liveness.probeAt.timeIntervalSinceNow
                    if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)); continue }
                    Trace.note("probe: hello sent after \(Int(-liveness.lastSign.timeIntervalSinceNow)) s of silence")
                    let ok = (try? await client.hello(timeout: IdleLiveness.probeTimeout)) != nil
                    if Task.isCancelled { return }
                    let verdict = liveness.probeFinished(succeeded: ok)
                    Trace.note("probe: \(ok ? "answered" : "no answer") -> \(verdict == .keep ? "keep stream" : "reconnect")")
                    if verdict == .reconnect { return lostConnection() }
                }
            }
        }
        eventTask = Task {
            var again = false
            while !Task.isCancelled {
                do {
                    var first = true
                    for try await event in client.events(watch: folder, mode: streamMode) {
                        if Task.isCancelled { return }
                        liveness.frameSeen()
                        // After a gap, whatever happened in it has to be looked up.
                        apply(event, folder: folder, catchingUp: first && again)
                        first = false
                    }
                } catch {}
                if Task.isCancelled { return }
                Trace.note("events: stream ended (mode \(mode.rawValue))")
                // The stream is gone. Is the phone?
                if (try? await client.hello(timeout: 4)) == nil {
                    if !Task.isCancelled { lostConnection() }
                    return
                }
                again = true
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func apply(_ event: Andmac_V1_Event, folder: String, catchingUp: Bool) {
        notifications.apply(event)
        phoneClip.apply(event)
        drop.apply(event)
        calls.apply(event)
        if event.fileSharing != .fileSharingUnknown { fileSharingChanged(event.fileSharing != .fileSharingOff) }
        if event.batteryPercent > 0, Int(event.batteryPercent) != batteryPercent { batteryPercent = Int(event.batteryPercent) }
        if !event.volumes.isEmpty, event.volumes != volumes {
            volumes = event.volumes
            // The card being looked at was taken out.
            if mode == .active, !path.isEmpty, volume == nil, let first = volumes.first { return open(first.rootPath) }
        }
        guard mode == .active else { return }
        var trashChanged = catchingUp
        if event.hasTrash {
            trashChanged = trashChanged || (lastTrash != nil && lastTrash != event.trash)
            lastTrash = event.trash
            trashSize = Int64(event.trash.bytes)
        }
        if trashChanged, location == .trash { refreshTrash() }
        if catchingUp || event.libraryChanged || event.changedDirs.contains(folder) { refreshSoon(after: 0.15) }
    }

    func refreshTrash() {
        guard let client = conn?.client else { return }
        Task {
            guard let list = try? await client.trashList(), list != trashed else { return }
            trashed = list
            trashSelection.formIntersection(list.map(\.trashID))
        }
    }
}
