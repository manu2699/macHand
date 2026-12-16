import SwiftUI
import AppKit
import UserNotifications
import AndMacCore

/// The phone's notifications on this Mac (006): the list behind the panel and the bell, the banners, and what
/// is done with them (dismiss, reply, open on the phone). Fed by the event stream in `Events.swift`.
@MainActor
final class PhoneNotifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    enum Pref {
        static let enabled = "notif.enabled"
        static let banners = "notif.banners"
        static let syncDismiss = "notif.syncDismiss"
        static let redact = "notif.redact"
        static let silencePhone = "notif.silencePhone"
        static let skipMacTwins = "notif.skipMacTwins"
    }

    static func register() {
        UserDefaults.standard.register(defaults: [Pref.enabled: true, Pref.banners: true, Pref.syncDismiss: true,
                                                  Pref.redact: false, Pref.silencePhone: false, Pref.skipMacTwins: true])
    }

    @Published private(set) var log: NotificationLog
    @Published private(set) var access = NotificationAccess.unknown
    /// The phone's own switch; what the Mac asked for is `Pref.enabled`.
    @Published private(set) var phoneMirrors = true
    /// The phone is new enough to mirror.
    @Published private(set) var capable = false
    @Published private(set) var apps: [Andmac_V1_NotificationApp] = []
    @Published private(set) var appsLoaded = false
    /// The last request for the app list failed or timed out (it used to leave "Loading apps…" up forever).
    @Published private(set) var appsFailed = false
    private var loadingApps = false
    /// 008: apps nobody chose are mirrored (off: only the chosen ones), and calls are shown. As the phone last said.
    @Published private(set) var newAppsOn = false
    @Published private(set) var callsEnabled = true
    /// The phone knows about the call panel and the allow-list.
    @Published private(set) var callsCapable = false
    /// A reply or action that did not get through, for the row to say.
    @Published var problem = ""
    /// Whether macOS lets this app show banners: nil until asked.
    @Published private(set) var bannersAllowed: Bool?
    /// macOS refused to even ask (a build without a developer signature): banners then show in a MacHands window (`FallbackBanner`),
    /// without the Reply, Dismiss and Open buttons.
    private var plainBanners = false

    private var client: AndMacClient?
    private let file: URL
    /// The panel is open and the window is in front: a banner would only say what is on screen.
    var panelVisible: () -> Bool = { false }
    var openPanel: () -> Void = {}
    /// The calls on the phone when it connected (`NotificationState.calls`), for `PhoneCalls`.
    var callsSnapshot: ([PhoneCall]) -> Void = { _ in }
    /// A tap on a clipboard banner or its Copy button (007): the clip's id and the action.
    var clipAction: (String, String) -> Void = { _, _ in }

    static let center: UNUserNotificationCenter? =
        Bundle.main.bundleURL.pathExtension == "app" ? UNUserNotificationCenter.current() : nil   // bare executables have none

    override init() {
        file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("macHand/notifications.json")
        log = NotificationLog.load(from: file)
        super.init()
        guard let center = Self.center else { return }
        center.delegate = self
        let dismiss = UNNotificationAction(identifier: "dismiss", title: "Dismiss", options: [])
        let open = UNNotificationAction(identifier: "open", title: "Open on phone", options: [])
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [],
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        let openFile = UNNotificationAction(identifier: "drop.open", title: "Open", options: [])
        let reveal = UNNotificationAction(identifier: "drop.reveal", title: "Show in Finder", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "drop.file", actions: [openFile, reveal], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "drop.link", actions: [openFile], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "phone.reply", actions: [reply, dismiss, open], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "phone.plain", actions: [dismiss, open], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "phone.clip", actions: [UNNotificationAction(identifier: "copy", title: "Copy", options: [])],
                                   intentIdentifiers: [], options: []),
        ])
        center.getNotificationSettings { s in
            let allowed: Bool? = s.authorizationStatus == .notDetermined ? nil : s.authorizationStatus != .denied
            Task { @MainActor in self.bannersAllowed = allowed }
        }
    }

    var enabled: Bool { UserDefaults.standard.bool(forKey: Pref.enabled) }
    var unread: Int { enabled ? log.unread : 0 }

    // MARK: Connection

    /// A phone is connected: learn how it stands, and reconcile what this Mac has with what the phone shows.
    func attach(_ client: AndMacClient, capabilities: Set<String>) {
        self.client = client
        capable = capabilities.contains("notifications")
        callsCapable = capabilities.contains("calls")
        guard capable else { return }
        Task {
            guard let state = try? await client.notificationState() else { return }
            access = state.access
            callsSnapshot(state.calls)
            phoneMirrors = state.mirrorEnabled
            let (gone, found) = log.reconcile(with: state.active, quiet: log.items.isEmpty || !enabled)
            gone.forEach(Self.clearBanner)
            if !found.isEmpty { show(Array(found.suffix(5))) }
            save()
            if enabled != state.mirrorEnabled, state.access == .granted { push(mirror: enabled) }
        }
        requestBannerAuthorization()
    }

    func detach() {
        client = nil
        capable = false
        access = .unknown
        apps = []; appsLoaded = false; appsFailed = false; loadingApps = false
        callsCapable = false
    }

    /// News from the event stream.
    func apply(_ event: Andmac_V1_Event) {
        if event.notificationAccess != .unknown { access = event.notificationAccess }
        guard enabled, !event.notificationsPosted.isEmpty || !event.notificationsRemoved.isEmpty else { return }
        let change = log.apply(event)
        for key in change.removed { Self.clearBanner(key) }
        if !change.banners.isEmpty { show(Array(change.banners.suffix(5))) }
        save()
    }

    private func save() { if !fixture { log.save(to: file) } }

    /// Which tab of the panel, and which app groups are folded.
    enum Tab: String, CaseIterable { case all = "All", messages = "Messages", calls = "Calls", other = "Other" }
    @Published var tab = Tab.all
    @Published var folded: Set<String> = []
    /// Sample notifications for screenshots: nothing of it is kept, and the real file is never touched.
    private var fixture = false

    func loadFixture() {
        fixture = true
        var l = NotificationLog()
        func make(_ key: String, _ pkg: String, _ app: String, _ title: String, _ text: String, _ cat: String,
                  reply: Bool = false, ago: Int, unread: Bool = true) -> PhoneNotification {
            var n = PhoneNotification()
            n.key = key; n.packageName = pkg; n.appName = app; n.title = title; n.text = text; n.category = cat
            n.canReply = reply; n.canOpen = true
            n.postedMs = Int64((Date().timeIntervalSince1970 - Double(ago)) * 1000)
            return n
        }
        l.post([
            make("2", "com.google.android.apps.messaging", "Messages", "Contact B", "Shorter message text", "msg", ago: 900),
            make("4", "com.google.android.gm", "Gmail", "Sender name", "Subject line — first words of the email body", "email", ago: 4000),
            make("5", "com.google.android.dialer", "Phone", "Missed call", "Contact D", "call", ago: 7000),
        ], quiet: true)
        l.post([
            make("1", "com.google.android.apps.messaging", "Messages", "Contact A", "Message text goes here and can run to two lines before it is cut off…", "msg", reply: true, ago: 120),
            make("3", "org.telegram.messenger", "Telegram", "Group name · Contact C", "Message text from a group chat", "msg", reply: true, ago: 1500),
        ])
        log = l
    }

    // MARK: Actions

    func markAllRead() {
        if fixture { return }
        guard log.unread > 0 else { return }
        log.markAllRead()
        save()
    }

    func dismiss(_ keys: [String]) {
        log.dismiss(keys)
        keys.forEach(Self.clearBanner)
        save()
        guard UserDefaults.standard.bool(forKey: Pref.syncDismiss), let client else { return }
        Task { try? await client.notificationAct(.dismiss, keys: keys) }
    }

    func clearAll() { dismiss(log.items.map(\.key)) }

    /// Sends `text` through the notification's own reply action. Returns an explanation if the phone refused.
    @discardableResult
    func reply(_ key: String, _ text: String) async -> String? {
        guard let client else { return "The phone is not connected." }
        do {
            let result = try await client.notificationAct(.reply, keys: [key], text: text)
            if let error = result.first?.error, !error.isEmpty { return error }
            return nil
        } catch { return Plain.message(error) }
    }

    func openOnPhone(_ key: String) {
        guard let client else { return }
        Task {
            let result = try? await client.notificationAct(.open, keys: [key])
            if let error = result?.first?.error, !error.isEmpty { problem = error }
        }
    }

    func openAccessOnPhone() {
        guard let client else { return }
        Task { try? await client.notificationAccessPrompt() }
    }

    func loadApps() {
        guard let client, !loadingApps else { return }
        loadingApps = true
        appsFailed = false
        Task {
            defer { loadingApps = false }
            guard let list = try? await client.notificationApps() else { appsFailed = true; return }
            apps = list.apps
            phoneMirrors = list.mirrorEnabled
            if callsCapable { newAppsOn = list.newAppsOn; callsEnabled = list.callsEnabled }
            appsLoaded = true
        }
    }

    func setApp(_ package: String, enabled: Bool) {
        guard let client else { return }
        if let at = apps.firstIndex(where: { $0.packageName == package }) { apps[at].enabled = enabled }
        Task { _ = try? await client.notificationPrefs(rules: [(package, enabled)]) }
    }

    /// Several apps at once (Select all, Turn on essentials, Undo): one request to the phone.
    func setApps(_ changes: [String: Bool]) {
        guard let client, !changes.isEmpty else { return }
        for (package, on) in changes { if let at = apps.firstIndex(where: { $0.packageName == package }) { apps[at].enabled = on } }
        Task { _ = try? await client.notificationPrefs(rules: changes.map { ($0.key, $0.value) }) }
    }

    func setNewAppsOn(_ on: Bool) {
        guard let client else { return }
        newAppsOn = on
        Task { if let list = try? await client.notificationPrefs(newAppsOn: on) { newAppsOn = list.newAppsOn } }
    }

    func setCallsEnabled(_ on: Bool) {
        guard let client else { return }
        callsEnabled = on
        Task { if let list = try? await client.notificationPrefs(callsEnabled: on) { callsEnabled = list.callsEnabled } }
    }

    /// The Mac's switch for the whole mirror, passed on so the phone stops sending.
    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Pref.enabled)
        objectWillChange.send()
        if !on { Self.center?.removeAllDeliveredNotifications() }
        push(mirror: on)
    }

    private func push(mirror: Bool) {
        guard let client else { return }
        Task { if (try? await client.notificationPrefs(mirror: mirror)) != nil { phoneMirrors = mirror } }
    }

    // MARK: Banners

    func requestBannerAuthorization() {
        guard let center = Self.center else { return }
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error { NSLog("notifications: authorization failed: \(error)") }
            Task { @MainActor in
                self.plainBanners = error != nil
                self.bannersAllowed = granted || error != nil
            }
        }
    }

    private func show(_ all: [NotificationLog.Item]) {
        guard UserDefaults.standard.bool(forKey: Pref.banners), bannersAllowed != false else { return }
        // The Mac app for the same service (WhatsApp, Slack, ...) is open and banners for it itself.
        var items = all
        if UserDefaults.standard.bool(forKey: Pref.skipMacTwins) {
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            items = all.filter { !MacTwins.isCovered(package: $0.packageName, running: running) }
        }
        guard !items.isEmpty else { return }
        let redact = UserDefaults.standard.bool(forKey: Pref.redact)
        if plainBanners || Self.center == nil {
            if panelVisible() { return }
            for item in items { Self.plainBanner(title: item.title.isEmpty ? item.appName : item.title, subtitle: item.appName,
                                                  body: redact ? "New notification" : item.text) }
            return
        }
        guard let center = Self.center else { return }
        for item in items {
            let content = UNMutableNotificationContent()
            content.title = item.title.isEmpty ? item.appName : item.title
            content.subtitle = item.title.isEmpty ? "" : item.appName
            content.body = redact ? "New notification" : item.text
            content.threadIdentifier = item.packageName
            content.categoryIdentifier = item.canReply ? "phone.reply" : "phone.plain"
            content.userInfo = ["key": item.key]
            center.add(UNNotificationRequest(identifier: item.key, content: content, trigger: nil))
        }
    }

    /// A clip from the phone is waiting for Copy (007). Shown whatever the notification switches say: the owner sent it.
    func showClip(id: String, body: String) {
        guard bannersAllowed != false else { return }
        if plainBanners || Self.center == nil {
            Self.plainBanner(title: "Clipboard from the phone", subtitle: "", body: body)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Clipboard from the phone"
        content.body = body
        content.categoryIdentifier = "phone.clip"
        content.userInfo = ["clip": id]
        Self.center?.add(UNNotificationRequest(identifier: "clip-" + id, content: content, trigger: nil))
    }

    /// A banner in MacHands' own window, for a build macOS will not deliver notifications for. Not `osascript`:
    /// macOS files those under "Script Editor".
    static func plainBanner(title: String, subtitle: String, body: String) {
        FallbackBanner.show(title: title, subtitle: subtitle, body: body)
    }

    static func clearBanner(_ key: String) {
        center?.removeDeliveredNotifications(withIdentifiers: [key])
        center?.removePendingNotificationRequests(withIdentifiers: [key])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor in done(panelVisible() ? [] : [.banner, .list]) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if info["drop"] != nil {
            Task { @MainActor in MacDrop.respond(to: info, action: response.actionIdentifier); done() }
            return
        }
        let key = info["key"] as? String ?? ""
        let clip = info["clip"] as? String
        let action = response.actionIdentifier
        if let clip {
            Task { @MainActor in clipAction(clip, action == "copy" ? "copy" : "open"); done() }
            return
        }
        let text = (response as? UNTextInputNotificationResponse)?.userText
        Task { @MainActor in
            switch action {
            case "dismiss": dismiss([key])
            case "open": openOnPhone(key)
            case "reply":
                if let text, !text.isEmpty {
                    if let error = await reply(key, text) { problem = error; Self.failed("Reply not sent", error) }
                    else { dismiss([key]) }
                }
            default:
                openPanel()
            }
            done()
        }
    }

    /// A macDrop banner (009): the same path as the phone's notifications, with its own buttons.
    func postDrop(title: String, body: String, category: String?, info: [String: String]) {
        if ProcessInfo.processInfo.environment["ANDMAC_DRIVE"] != nil { print("DROP \(title) | \(body)"); fflush(stdout) }
        guard bannersAllowed != false else { return }
        if plainBanners || Self.center == nil {
            Self.plainBanner(title: title, subtitle: "macDrop", body: body)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body
        content.threadIdentifier = "macdrop"
        if let category { content.categoryIdentifier = category }
        content.userInfo = info.merging(["drop": "1"]) { a, _ in a }
        Self.center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// A banner that says something did not work: there is nobody looking at the window.
    private static func failed(_ title: String, _ message: String) {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = message
        center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

extension AppModel {
    func openNotifications(remember: Bool = true) {
        guard conn != nil, location != .notifications else { return }
        _ = closePreview()
        record(leavingFor: .notifications, remember)
        if collection != nil { leaveCollection() }
        search = ""
        location = .notifications
        selectionCount = 0
        notice = ""; undoable = []; error = nil
        notifications.markAllRead()
    }
}

extension AppModel {
    func openClipboard(remember: Bool = true) {
        guard conn != nil, location != .clipboard else { return }
        _ = closePreview()
        record(leavingFor: .clipboard, remember)
        if collection != nil { leaveCollection() }
        search = ""
        location = .clipboard
        selectionCount = 0
        notice = ""; undoable = []; error = nil
    }
}

extension AppModel {
    func openMacDrop(remember: Bool = true) {
        guard conn != nil, location != .macDrop else { return }
        _ = closePreview()
        record(leavingFor: .macDrop, remember)
        if collection != nil { leaveCollection() }
        search = ""
        location = .macDrop
        selectionCount = 0
        notice = ""; undoable = []; error = nil
    }
}
