import Foundation

/// A titled run of files, for the timeline and Group By.
public struct FileGroup: Equatable, Sendable {
    public let title: String
    public var items: [FileEntry]
    public init(title: String, items: [FileEntry]) { self.title = title; self.items = items }
}

public enum Grouping {
    public enum Period: String, CaseIterable, Sendable { case day = "Day", month = "Month" }

    /// When a photo or video was taken; otherwise when the file last changed.
    public static func dateMs(_ e: FileEntry) -> Int64 { e.takenMs > 0 ? e.takenMs : e.modifiedMs }

    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    private static func formatter(_ template: String, _ calendar: Calendar, _ locale: Locale) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = locale
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }

    /// Whole days between the two, by the calendar.
    private static func age(_ date: Date, _ now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }

    /// Newest first, split by day or month.
    public static func timeline(_ items: [FileEntry], by period: Period, now: Date = Date(),
                                calendar: Calendar = .current, locale: Locale = .current) -> [FileGroup] {
        let day = formatter("EEE d MMM yyyy", calendar, locale)
        let month = formatter("MMMM yyyy", calendar, locale)
        let sorted = items.map { (dateMs($0), $0) }.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.name < $1.1.name }
        var groups: [FileGroup] = []
        var current: Date?
        for (ms, e) in sorted {
            // Formatting is the slow part, so only once per group.
            let key = calendar.dateInterval(of: period == .day ? .day : .month, for: date(ms))?.start ?? date(ms)
            if key != current {
                current = key
                let days = age(key, now, calendar)
                let title = period == .month ? month.string(from: key)
                    : days == 0 ? "Today" : days == 1 ? "Yesterday" : day.string(from: key)
                groups.append(FileGroup(title: title, items: []))
            }
            groups[groups.count - 1].items.append(e)
        }
        return groups
    }

    /// Finder's date groups. Order within a group is the order given.
    public static func byDate(_ items: [FileEntry], now: Date = Date(), calendar: Calendar = .current,
                              locale: Locale = .current) -> [FileGroup] {
        let month = formatter("MMMM", calendar, locale)
        let thisYear = calendar.component(.year, from: now)
        var found: [String: (rank: Int, items: [FileEntry])] = [:]
        for e in items {
            let when = date(e.modifiedMs)
            let days = age(when, now, calendar)
            let year = calendar.component(.year, from: when)
            let (rank, title): (Int, String)
            if e.modifiedMs <= 0 { (rank, title) = (100_000, "No Date") }
            else if days <= 0 { (rank, title) = (0, "Today") }
            else if days == 1 { (rank, title) = (1, "Yesterday") }
            else if days <= 7 { (rank, title) = (2, "Previous 7 Days") }
            else if days <= 30 { (rank, title) = (3, "Previous 30 Days") }
            else if year == thisYear { (rank, title) = (4 + 12 - calendar.component(.month, from: when), month.string(from: when)) }
            else { (rank, title) = (20 + thisYear - year, String(year)) }
            found[title, default: (rank, [])].items.append(e)
        }
        return found.sorted { $0.value.rank < $1.value.rank }.map { FileGroup(title: $0.key, items: $0.value.items) }
    }

    /// Folders first, then kinds by name. Order within a group is the order given.
    public static func byKind(_ items: [FileEntry], name: (FileEntry) -> String) -> [FileGroup] {
        var found: [String: [FileEntry]] = [:]
        var folders: [FileEntry] = []
        for e in items {
            if e.kind == .directory { folders.append(e) } else { found[name(e), default: []].append(e) }
        }
        let rest = found.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map { FileGroup(title: $0.key, items: $0.value) }
        return (folders.isEmpty ? [] : [FileGroup(title: "Folders", items: folders)]) + rest
    }
}
