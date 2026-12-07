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
        if error is URLError {
            return "Can’t reach your phone. Check that it is on the same Wi-Fi and and-mac is turned on."
        }
        if error is PairingPayload.ParseError { return "That isn’t an and-mac code. Copy it again from the phone." }
        switch error {
        case ClientError.pinMismatch: return "This isn’t the phone you added. Scan its code again."
        case ClientError.server(let text): return text.prefix(1).uppercased() + text.dropFirst()
        case ClientError.http(let status): return "The phone couldn’t do that (error \(status))."
        default: return (error as? CustomStringConvertible)?.description ?? error.localizedDescription
        }
    }
}
