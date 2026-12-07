import Foundation

/// Rules for naming things on the phone, as Finder applies them.
public enum Names {
    /// A name the phone will take: not empty, no slash, not "." or "..", at most 255 bytes.
    public static func isUsable(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0") && name.utf8.count <= 255
    }

    /// The part a rename selects: everything before the extension. A folder, or ".name", is selected whole.
    public static func stemLength(_ name: String, isFolder: Bool) -> Int {
        let ns = name as NSString
        let ext = ns.pathExtension
        guard !isFolder, !ext.isEmpty, ns.deletingPathExtension != "" else { return ns.length }
        return ns.length - (ext as NSString).length - 1
    }

    /// The old and new extension when a rename would change what a file is; nil if there is nothing to ask about.
    public static func extensionChange(from old: String, to new: String, isFolder: Bool) -> (old: String, new: String)? {
        let a = (old as NSString).pathExtension, b = (new as NSString).pathExtension
        guard !isFolder, !a.isEmpty, a.caseInsensitiveCompare(b) != .orderedSame else { return nil }
        return (a, b)
    }

    /// `base`, else "base 2", "base 3" … skipping what is taken (Android storage ignores case).
    public static func free(_ base: String, taken: [String]) -> String {
        let used = Set(taken.map { $0.lowercased() })
        var name = base, n = 1
        while used.contains(name.lowercased()) {
            n += 1
            name = "\(base) \(n)"
        }
        return name
    }
}
