import SwiftUI
import AndMacCore

/// The Notifications item of the sidebar (board Mac-4): category chips over what the phone has shown, newest first,
/// each a glass card with Reply, Dismiss and Open on phone. "App rules" in the header opens a panel on the right with
/// the per-app rules and the privacy note; it is closed until asked for, and the choice is kept.
struct NotificationsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var notes: PhoneNotifications
    @AppStorage(Prefs.showAppRules) private var showRules = false

    private var shown: [NotificationLog.Item] {
        let term = model.search
        return notes.log.items.filter {
            term.isEmpty || $0.title.localizedStandardContains(term) || $0.text.localizedStandardContains(term)
                || $0.appName.localizedStandardContains(term)
        }
    }

    private var groups: [(app: String, items: [NotificationLog.Item])] {
        var order: [String] = []
        var by: [String: [NotificationLog.Item]] = [:]
        for item in shown where notes.tab.includes(item) {
            if by[item.appName] == nil { order.append(item.appName) }
            by[item.appName, default: []].append(item)
        }
        return order.map { ($0, by[$0] ?? []) }
    }

    var body: some View {
        Group {
            if notes.access == .revoked {
                StateView(symbol: "bell.slash", title: "\(model.deviceName) stopped sharing notifications",
                          message: "Notification Access was turned off on the phone.") {
                    Button("Open Settings on Phone") { notes.openAccessOnPhone() }.primaryButton()
                }
            } else if !notes.enabled {
                StateView(symbol: "bell.slash", title: "Notifications Are Off",
                          message: "Turn them on in Settings ▸ Notifications to see the phone’s here.") {
                    Button("Turn On") { notes.setEnabled(true) }.primaryButton()
                }
            } else {
                GeometryReader { box in
                    HStack(alignment: .top, spacing: 22) {
                        VStack(alignment: .leading, spacing: 16) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(PhoneNotifications.Tab.allCases, id: \.self) { t in
                                        FilterChip(title: t.rawValue, selected: notes.tab == t) { notes.tab = t }
                                    }
                                }
                            }
                            list
                        }
                        .frame(maxWidth: .infinity)
                        if showRules {
                            ScrollView { NotificationSide(notes: notes).padding(.bottom, 4) }
                                .frame(width: box.size.width > 760 ? 300 : 260)
                        }
                    }
                    .padding(24)
                }
            }
        }
        .onAppear { notes.markAllRead() }
        .onChange(of: notes.log.unread) { _, _ in notes.markAllRead() }
        .onChange(of: model.location) { _, _ in notes.markAllRead() }
    }

    /// Settings ▸ Notifications, where every app has its switch.
    static func openAppRules() {
        UserDefaults.standard.set("notifications", forKey: Prefs.tab)
        Lifecycle.openSettings()
    }

    @ViewBuilder private var list: some View {
        let all = groups
        if all.isEmpty {
            if !model.search.isEmpty {
                StateView(symbol: "magnifyingglass", title: "No Results", message: "No notification matches “\(model.search)”.")
            } else if notes.tab != .all {
                StateView(symbol: "bell", title: "Nothing in \(notes.tab.rawValue)", message: "Other notifications are under All.")
            } else {
                StateView(symbol: "bell", title: "No Notifications", message: "The phone’s notifications show here as they arrive.")
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(all, id: \.app) { group in
                        if all.count > 1 || group.items.count > 1 {
                            Button {
                                if notes.folded.contains(group.app) { notes.folded.remove(group.app) } else { notes.folded.insert(group.app) }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: notes.folded.contains(group.app) ? "chevron.right" : "chevron.down")
                                        .font(.system(size: 9, weight: .semibold)).frame(width: 10)
                                    Text("\(group.app.uppercased()) · \(group.items.count)").font(Theme.Font.section)
                                        .tracking(Theme.sectionTracking)
                                    Spacer()
                                }
                                .foregroundStyle(Theme.textTertiary).padding(.horizontal, 6).frame(height: 24)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(group.app), \(group.items.count)")
                            .accessibilityHint(notes.folded.contains(group.app) ? "Shows them" : "Hides them")
                        }
                        if !notes.folded.contains(group.app) {
                            ForEach(group.items) { item in NotificationRow(item: item) }
                        }
                    }
                }
                .padding(.bottom, 4)
            }
        }
    }
}

/// The rules panel: per-app switches (the first few; the rest are in Settings) and the privacy note.
private struct NotificationSide: View {
    @ObservedObject var notes: PhoneNotifications

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if notes.capable {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Per-app rules").font(Theme.Font.cardTitle).foregroundStyle(Theme.text)
                        Spacer()
                        Button("All apps") { NotificationsView.openAppRules() }
                        .buttonStyle(.plain).font(Theme.Font.caption).foregroundStyle(Theme.accentText)
                    }
                    .padding(.bottom, 4)
                    let apps = Array(notes.apps.sorted { a, b in
                        a.enabled != b.enabled ? a.enabled : a.name.localizedStandardCompare(b.name) == .orderedAscending
                    }.prefix(6))
                    if apps.isEmpty {
                        if notes.appsFailed {
                            HStack(spacing: 10) {
                                Text("Couldn’t load the phone’s apps.").font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
                                Spacer(minLength: 4)
                                Button("Try Again") { notes.loadApps() }.buttonStyle(BorderedChrome(height: 28))
                            }.padding(.vertical, 9)
                        } else {
                            Text(notes.appsLoaded ? "No apps yet." : "Loading apps…").font(Theme.Font.caption)
                                .foregroundStyle(Theme.textSecondary).padding(.vertical, 9)
                        }
                    }
                    ForEach(Array(apps.enumerated()), id: \.element.packageName) { i, app in
                        if i > 0 { Rectangle().fill(Theme.separatorSoft).frame(height: 1) }
                        HStack(spacing: 12) {
                            IconTile(letter: String(app.name.prefix(1)).uppercased(), tile: Theme.Tile.of(app.name), size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).font(Theme.Font.rowTitle).foregroundStyle(Theme.text).lineLimit(1)
                                if !app.enabled { Text("Off").font(Theme.Font.meta).foregroundStyle(Theme.textTertiary) }
                            }
                            Spacer(minLength: 6)
                            Toggle(app.name, isOn: Binding(get: { app.enabled }, set: { notes.setApp(app.packageName, enabled: $0) }))
                                .labelsHidden().brandSwitch()
                        }
                        .padding(.vertical, 9)
                    }
                }
                .glassCard()
            }
            HStack(spacing: 12) {
                IconTile(symbol: "shield", tile: .mint, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Private by default").font(Theme.Font.cardTitle).foregroundStyle(Theme.text)
                    Text("Only chosen apps are sent, and only to your paired Mac.").font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .glassCard()
            .accessibilityElement(children: .combine)
        }
        .onAppear { if notes.capable { notes.loadApps() } }
    }
}

private struct NotificationRow: View {
    @EnvironmentObject var notes: PhoneNotifications
    let item: NotificationLog.Item
    /// An object, not `@State`: the macro that property wrapper became is missing from the command line tools.
    @StateObject private var draft = Draft()
    @FocusState private var focused: Bool

    final class Draft: ObservableObject {
        @Published var replying = false
        @Published var text = ""
        @Published var sending = false
        @Published var failure = ""
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            IconTile(letter: String(item.appName.prefix(1)).uppercased(), tile: Theme.Tile.of(item.appName), size: 42)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(item.appName).font(Theme.font(Theme.Face.semibold, 12, fallback: .semibold)).tracking(0.24)
                        .foregroundStyle(Theme.textTertiary).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(item.posted, style: .relative).font(Theme.Font.subtitle).foregroundStyle(Theme.textTertiary)
                }
                if !item.title.isEmpty {
                    Text(item.title).font(Theme.Font.rowTitle).foregroundStyle(Theme.text)
                        .lineLimit(1).padding(.top, 3)
                }
                if !item.text.isEmpty {
                    Text(item.text).font(Theme.Font.body).foregroundStyle(Theme.textSecondary).lineLimit(4)
                        .textSelection(.enabled).padding(.top, 2)
                }
                HStack(spacing: 8) {
                    if item.canReply {
                        Button(draft.replying ? "Cancel" : "Reply") { draft.replying.toggle(); focused = draft.replying }
                            .buttonStyle(BorderedChrome(prominent: !draft.replying, height: 30))
                    }
                    Button("Dismiss") { notes.dismiss([item.key]) }.buttonStyle(BorderedChrome(height: 30))
                    if item.canOpen { Button("Open on Phone") { notes.openOnPhone(item.key) }.buttonStyle(BorderedChrome(height: 30)) }
                }
                .padding(.top, 10)
                if draft.replying {
                    HStack(spacing: 8) {
                        TextField("Reply", text: $draft.text).textFieldStyle(.roundedBorder).focused($focused).onSubmit(send)
                        Button("Send", action: send).buttonStyle(BorderedChrome(prominent: true, height: 28))
                            .disabled(draft.text.isEmpty || draft.sending)
                    }
                    .padding(.top, 8)
                }
                if !draft.failure.isEmpty {
                    Text(draft.failure).font(Theme.Font.caption).foregroundStyle(Tint.error).padding(.top, 6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 18, padding: 14)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(item.unread ? Theme.accent : Color.clear, lineWidth: 2))
        .accessibilityElement(children: .contain)
    }

    private func send() {
        guard !draft.text.isEmpty, !draft.sending else { return }
        draft.sending = true; draft.failure = ""
        Task {
            if let error = await notes.reply(item.key, draft.text) { draft.failure = error; draft.sending = false }
            else { notes.dismiss([item.key]) }
        }
    }
}

/// The toolbar bell: how many are unread; a click opens the panel.
struct NotificationsButton: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var notes: PhoneNotifications

    var body: some View {
        Button { model.go(.notifications) } label: {
            Label("Notifications", systemImage: notes.unread > 0 ? "bell.badge.fill" : "bell")
        }
        .help(notes.unread > 0 ? "\(notes.unread) unread notifications" : "Notifications")
        .overlay(alignment: .topTrailing) {
            if notes.unread > 0 {
                CountBadge(count: notes.unread).offset(x: 6, y: -4).allowsHitTesting(false)
            }
        }
    }
}

/// Settings ▸ Notifications.
struct NotificationSettings: View {
    @ObservedObject var notes: PhoneNotifications
    @AppStorage(PhoneNotifications.Pref.enabled) private var enabled = true
    @AppStorage(PhoneNotifications.Pref.banners) private var banners = true
    @AppStorage(PhoneNotifications.Pref.syncDismiss) private var syncDismiss = true
    @AppStorage(PhoneNotifications.Pref.redact) private var redact = false
    @AppStorage(PhoneNotifications.Pref.skipMacTwins) private var skipTwins = true
    @AppStorage(PhoneNotifications.Pref.silencePhone) private var silence = false
    @StateObject private var search = Search()
    /// The page's own state, in a class because this target builds without SwiftUI's macros (no `@State`).
    private final class Search: ObservableObject {
        @Published var text = ""
        @Published var tab = AppTab.all
        /// The last bulk change, so it can be taken back: each app's state before it.
        @Published var undo: Undo?
    }
    struct Undo: Equatable { let text: String; let before: [String: Bool]; let id: UUID }

    /// The phone's tabs (its `group` labels), plus All, On and Essentials. Older phones send no group: only All and On.
    enum AppTab: Hashable {
        case all, on, essentials, group(String)
        var label: String {
            switch self {
            case .all: return "All"
            case .on: return "On"
            case .essentials: return "Essentials"
            // The Settings window is narrow: the long group names are shortened here only.
            case .group(let g): return ["Work & email": "Work", "Shopping & other": "Other"][g] ?? g
            }
        }
    }
    private static let groupOrder = ["Messaging", "Social", "Work & email", "Shopping & other", "System"]

    private var tabs: [AppTab] {
        let groups = Set(notes.apps.map(\.group)).subtracting([""])
        if groups.isEmpty { return [.all, .on] }
        return [.all, .on, .essentials] + Self.groupOrder.filter(groups.contains).map(AppTab.group)
    }

    private var essentials: [Andmac_V1_NotificationApp] { notes.apps.filter { !$0.essential.isEmpty } }

    /// Suggested apps first, then the rest, each by name: the order does not move when a switch is turned.
    private var shownApps: [Andmac_V1_NotificationApp] {
        let list = notes.apps.filter { a in
            (search.text.isEmpty || a.name.localizedStandardContains(search.text)) && {
                switch search.tab {
                case .all: return true
                case .on: return a.enabled
                case .essentials: return !a.essential.isEmpty
                case .group(let g): return a.group == g
                }
            }()
        }
        return list.sorted { a, b in
            a.suggested != b.suggested ? a.suggested : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    private func count(_ n: Int) -> String { n == 1 ? "1 app" : "\(n) apps" }

    /// Switches every app in `apps` to `on`, with no confirm: the Undo button takes it back.
    private func bulk(_ apps: [Andmac_V1_NotificationApp], on: Bool) {
        let before = Dictionary(uniqueKeysWithValues: apps.filter { $0.enabled != on }.map { ($0.packageName, $0.enabled) })
        guard !before.isEmpty else { return }
        notes.setApps(before.mapValues { _ in on })
        let id = UUID()
        search.undo = Undo(text: (on ? "Turned on " : "Turned off ") + count(before.count), before: before, id: id)
        Task { @MainActor [search] in try? await Task.sleep(for: .seconds(8)); if search.undo?.id == id { search.undo = nil } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            SettingsSection("On this Mac") {
                SettingToggle("Show the phone’s notifications on this Mac",
                              isOn: Binding(get: { enabled }, set: { enabled = $0; notes.setEnabled($0) }))
                SettingToggle("Show banners", isOn: $banners)
                SettingRow("macOS notification settings", "Banner style and Focus are set by macOS.") {
                    Button("Open…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }.formButton()
                }
                SettingToggle("No banner when the Mac app already shows it",
                              "WhatsApp, Telegram, Signal, Slack, Teams, Outlook and Discord: while their Mac app is open it notifies by itself. The notification still appears in the MacHands list.",
                              isOn: $skipTwins)
                SettingToggle("Dismissing here also dismisses on the phone", isOn: $syncDismiss)
                SettingToggle("Hide message text in banners",
                              "Banners then say only that a notification arrived and who it is from.", isOn: $redact)
                SettingToggle("Silence the phone’s alerts while this Mac is in use",
                              "Not available yet: Android lets an app mute another app’s alert only by removing the notification.",
                              isOn: $silence).disabled(true)
            }
            if !notes.capable {
                SettingsSection("Apps") {
                    SettingsNote("Connect a phone with the MacHands app’s latest version to choose apps.")
                }
            } else {
                if notes.callsCapable {
                    SettingsSection("From the phone") {
                        SettingToggle("Show calls",
                                      "A panel with Decline and Answer on phone appears at the top right while the phone rings. Answering happens on the phone.",
                                      isOn: Binding(get: { notes.callsEnabled }, set: { notes.setCallsEnabled($0) }))
                        SettingToggle("Sync new apps",
                                      "Off: only the apps turned on below send notifications to this Mac. Apps you install later stay off until you turn them on.",
                                      isOn: Binding(get: { notes.newAppsOn }, set: { notes.setNewAppsOn($0) }))
                    }
                }
                apps
            }
        }
        .onAppear { notes.loadApps() }
    }

    private var apps: some View {
        SettingsSection("Apps") {
            if !essentials.isEmpty {
                let off = essentials.filter { !$0.enabled }.count
                SettingRow(off == 0 ? "Essentials are on" : "Recommended: \(count(essentials.count))",
                           off == 0 ? "\(count(essentials.count)) you are likely to want on this Mac" : "Messaging, calls, email and calendar · \(off) off") {
                    HStack {
                        if off > 0 { Button("Turn On Essentials") { bulk(essentials, on: true) }.formButton() }
                        Button("See Which") { search.tab = .essentials; search.text = "" }.formButton()
                    }
                }
            }
            VStack(alignment: .leading, spacing: Space.s) {
                TextField("", text: $search.text, prompt: Text("Filter apps")).textFieldStyle(.roundedBorder).labelsHidden()
                // Tabs as a scrolling row: up to eight of them never fit a segmented control in this window.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(tabs, id: \.self) { t in
                            Button(t.label) { search.tab = t }
                                .buttonStyle(.plain).font(Theme.Font.meta)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .foregroundStyle(search.tab == t ? Theme.onAccent : Theme.text)
                                .background(Capsule().fill(search.tab == t ? Theme.accent : Theme.separatorSoft))
                                .accessibilityAddTraits(search.tab == t ? .isSelected : [])
                        }
                    }
                }
                .onChange(of: notes.apps.count) { if !tabs.contains(search.tab) { search.tab = .all } }
                HStack {
                    let shown = shownApps, on = shown.filter(\.enabled).count
                    Text("\(on) of \(shown.count) on").font(Theme.Font.meta).foregroundStyle(Theme.textSecondary)
                    if let undo = search.undo {
                        Text("· \(undo.text)").font(Theme.Font.meta).foregroundStyle(Theme.textSecondary)
                        Button("Undo") { notes.setApps(undo.before); search.undo = nil }.buttonStyle(.link)
                    }
                    Spacer()
                    Button("Select All") { bulk(shown, on: true) }.formButton().disabled(on == shown.count)
                    Button("Deselect All") { bulk(shown, on: false) }.formButton().disabled(on == 0)
                }
            }
            .padding(.vertical, Space.m)
            if !notes.appsLoaded { ProgressView().controlSize(.small) }
            LazyVStack(spacing: 0) {
                ForEach(shownApps, id: \.packageName) { app in
                    let badge = search.tab == .essentials ? app.essential : (app.suggested ? "Suggested" : "")
                    SettingToggle(app.name, badge,
                                  isOn: Binding(get: { app.enabled }, set: { notes.setApp(app.packageName, enabled: $0) }))
                }
            }
            SettingsNote("Select All and Deselect All change only the apps shown. Silent, ongoing and media notifications are skipped. These choices are kept on the phone.")
                .padding(.top, Space.m)
        }
    }
}

extension PhoneNotifications.Tab {
    func includes(_ item: NotificationLog.Item) -> Bool {
        switch self {
        case .all: return true
        case .messages: return item.category == "msg"
        case .calls: return item.category == "call"
        case .other: return item.category != "msg" && item.category != "call"
        }
    }
}
