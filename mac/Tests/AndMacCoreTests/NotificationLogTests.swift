import Testing
import Foundation
@testable import AndMacCore

@Suite struct NotificationLogTests {
    private func note(_ key: String, _ text: String = "hi", at ms: Int64 = 1000) -> PhoneNotification {
        var n = PhoneNotification(); n.key = key; n.packageName = "chat"; n.appName = "Chat"; n.title = "Ann"; n.text = text; n.postedMs = ms
        return n
    }

    @Test func newNotificationsAreBannersAndUnread() {
        var log = NotificationLog()
        let shown = log.post([note("a", at: 1), note("b", at: 2)])
        #expect(shown.map(\.key) == ["a", "b"])
        #expect(log.items.map(\.key) == ["b", "a"])
        #expect(log.unread == 2)
        log.markAllRead()
        #expect(log.unread == 0)
    }

    @Test func updateWithSameTextIsNotNewsButChangedTextIs() {
        var log = NotificationLog()
        log.post([note("a")])
        log.markAllRead()
        #expect(log.post([note("a")]).isEmpty)
        #expect(log.unread == 0)
        #expect(log.post([note("a", "again")]).count == 1)
        #expect(log.unread == 1)
        #expect(log.items.count == 1)
    }

    @Test func dismissedHereDoesNotComeBack() {
        var log = NotificationLog()
        log.post([note("a")])
        log.dismiss(["a"])
        #expect(log.items.isEmpty)
        #expect(log.post([note("a")]).isEmpty)
        #expect(log.items.isEmpty)
        #expect(log.post([note("a", "a new message")]).count == 1, "the same chat, something new")
    }

    @Test func removedOnThePhoneIsReported() {
        var log = NotificationLog()
        log.post([note("a"), note("b")])
        var event = Andmac_V1_Event(); event.notificationsRemoved = ["a", "zzz"]
        let change = log.apply(event)
        #expect(change.removed == ["a"])
        #expect(log.items.map(\.key) == ["b"])
    }

    @Test func reconcileAddsMissedAsNewAndDropsGone() {
        var log = NotificationLog()
        log.post([note("old")])
        let (gone, found) = log.reconcile(with: [note("new")])
        #expect(gone == ["old"])
        #expect(found.map(\.key) == ["new"])
        #expect(log.unread == 1, "the Mac was away when it arrived")
    }

    @Test func firstLookAtTheShadeIsQuiet() {
        var log = NotificationLog()
        let (_, found) = log.reconcile(with: [note("a"), note("b")], quiet: true)
        #expect(found.isEmpty)
        #expect(log.items.count == 2)
        #expect(log.unread == 0)
    }

    @Test func limitAndRoundTrip() throws {
        var log = NotificationLog()
        log.post((0..<(NotificationLog.limit + 20)).map { note("k\($0)", at: Int64($0)) })
        #expect(log.items.count == NotificationLog.limit)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notif-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        log.save(to: url)
        #expect(NotificationLog.load(from: url) == log)
    }
}
