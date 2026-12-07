import Foundation
import Testing
@testable import AndMacCore

@Suite struct GroupingTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private let locale = Locale(identifier: "en_US")
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    private func file(_ name: String, _ date: Date?, taken: Date? = nil, kind: Andmac_V1_FileKind = .image) -> FileEntry {
        var e = FileEntry()
        e.name = name; e.kind = kind
        e.modifiedMs = date.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
        e.takenMs = taken.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
        return e
    }
    private func shape(_ groups: [FileGroup]) -> [String] { groups.map { "\($0.title): \($0.items.map(\.name).joined(separator: " "))" } }

    @Test func timelineGroupsByWhenItWasTakenNewestFirst() {
        let now = at(2026, 12, 7)
        let items = [
            file("old", at(2025, 3, 2)),
            file("today", at(2026, 12, 7, 1)),
            // Copied yesterday, taken in November.
            file("copied", at(2026, 12, 6), taken: at(2026, 11, 30)),
            file("yesterday", at(2026, 12, 6)),
            file("earlier", at(2026, 12, 7, 0)),
        ]
        let days = Grouping.timeline(items, by: .day, now: now, calendar: calendar, locale: locale)
        #expect(days.map(\.title).prefix(2) == ["Today", "Yesterday"])
        #expect(days.map { $0.items.map(\.name) } == [["today", "earlier"], ["yesterday"], ["copied"], ["old"]])
        let months = Grouping.timeline(items, by: .month, now: now, calendar: calendar, locale: locale)
        #expect(shape(months) == ["December 2026: today earlier yesterday", "November 2026: copied", "March 2025: old"])
    }

    @Test func dateGroupsAreFindersAndKeepTheOrderGiven() {
        let items = [
            file("lastYear", at(2025, 12, 1)), file("b", at(2026, 12, 7)), file("a", at(2026, 12, 7)),
            file("none", nil), file("week", at(2026, 12, 2)), file("month", at(2026, 11, 10)),
            file("august", at(2026, 8, 1)), file("yesterday", at(2026, 12, 6)),
        ]
        let groups = Grouping.byDate(items, now: at(2026, 12, 7), calendar: calendar, locale: locale)
        #expect(shape(groups) == ["Today: b a", "Yesterday: yesterday", "Previous 7 Days: week",
                                  "Previous 30 Days: month", "August: august", "2025: lastYear", "No Date: none"])
    }

    @Test func kindGroupsPutFoldersFirst() {
        let items = [file("z.jpg", nil), file("dir", nil, kind: .directory), file("a.mp3", nil, kind: .audio), file("y.jpg", nil)]
        let groups = Grouping.byKind(items) { $0.kind == .audio ? "Audio" : "Image" }
        #expect(shape(groups) == ["Folders: dir", "Audio: a.mp3", "Image: z.jpg y.jpg"])
    }
}
