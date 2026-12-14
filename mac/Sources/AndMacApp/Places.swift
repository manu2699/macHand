import Foundation
import AndMacCore

/// Sidebar shortcuts to the folders people actually look for; only the ones this phone has are shown.
struct Favorite: Identifiable, Hashable {
    let name: String
    let symbol: String
    let path: String
    var id: String { path }

    static let known: [(String, String, [String])] = [
        ("Camera", "camera", ["DCIM/Camera"]),
        ("Screenshots", "camera.viewfinder", ["DCIM/Screenshots", "Pictures/Screenshots"]),
        ("Pictures", "photo", ["Pictures"]),
        ("Videos", "film", ["Movies"]),
        ("Downloads", "arrow.down.circle", ["Download"]),
        ("Documents", "doc", ["Documents"]),
        ("Music", "music.note", ["Music"]),
        ("WhatsApp", "message", ["Android/media/com.whatsapp/WhatsApp/Media", "WhatsApp/Media"]),
    ]

    /// The usual places by their usual paths, without asking the phone (it refuses file calls while File sharing is
    /// off). Enough for the sidebar to show where the files are; opening one explains that sharing is off.
    static func guesses(root: String) -> [Favorite] {
        known.compactMap { name, symbol, candidates in
            candidates.first.map { Favorite(name: name, symbol: symbol, path: root + "/" + $0) }
        }
    }

    static func present(root: String, client: AndMacClient) async -> [Favorite] {
        var out: [Favorite] = []
        for (name, symbol, candidates) in known {
            for relative in candidates {
                let path = root + "/" + relative
                if (try? await client.stat(id: path))?.kind == .directory {
                    out.append(Favorite(name: name, symbol: symbol, path: path))
                    break
                }
            }
        }
        return out
    }
}

/// Errors in words a person can act on.
enum Plain {
    static func message(_ error: Error) -> String {
        if case ClientError.turnedAway = error {
            return "The phone disconnected this Mac. Wait a few minutes, or switch MacHands off and on again on the phone."
        }
        if error is URLError {
            return "Can’t reach your phone. Check that it is on the same Wi-Fi and MacHands is turned on."
        }
        if error is PairingPayload.ParseError { return "That isn’t a pairing code. Copy it again from your phone." }
        switch error {
        case ClientError.pinMismatch: return "This isn’t the phone you added. Forget it and pair again."
        case ClientError.server(let text): return text.prefix(1).uppercased() + text.dropFirst()
        case ClientError.http(let status): return "The phone couldn’t do that (error \(status))."
        default:
            // Every NSError "describes" itself with its whole userInfo; its localized text is the sentence.
            let ns = error as NSError
            if [NSCocoaErrorDomain, NSPOSIXErrorDomain].contains(ns.domain) { return ns.localizedDescription }
            return (error as? CustomStringConvertible)?.description ?? ns.localizedDescription
        }
    }
}
