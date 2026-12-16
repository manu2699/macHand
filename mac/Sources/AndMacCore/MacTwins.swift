import Foundation

/// Phone apps that also have a Mac app. When that Mac app is open it already notifies for the same message, so a
/// MacHands banner for it would be a second copy. The phone's notification still goes in the MacHands panel.
public enum MacTwins {
    /// Android package -> bundle ids of the Mac app(s) that carry the same messages.
    public static let bundleIds: [String: [String]] = [
        "com.whatsapp": ["net.whatsapp.WhatsApp"],
        "org.telegram.messenger": ["ru.keepcoder.Telegram", "org.telegram.desktop"],
        "org.thoughtcrime.securesms": ["org.whispersystems.signal-desktop"],
        "com.slack": ["com.tinyspeck.slackmacgap"],
        "com.microsoft.teams": ["com.microsoft.teams2", "com.microsoft.teams"],
        "com.microsoft.office.outlook": ["com.microsoft.Outlook"],
        "com.discord": ["com.hnc.Discord"],
    ]

    /// True when one of the Mac apps for `package` is in `running` (bundle ids of the apps open on this Mac).
    public static func isCovered(package: String, running: Set<String>) -> Bool {
        guard let twins = bundleIds[package] else { return false }
        return twins.contains(where: running.contains)
    }
}
