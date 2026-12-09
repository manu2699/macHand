import SwiftUI
import AndMacCore

/// The Notifications item of the sidebar (006): what the phone has shown, newest first, with Reply, Dismiss and
/// Open on phone on each row.
struct NotificationsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var notes: PhoneNotifications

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
            } else if shown.isEmpty {
                if model.search.isEmpty {
                    StateView(symbol: "bell", title: "No Notifications", message: "The phone’s notifications show here as they arrive.")
                } else {
                    StateView(symbol: "magnifyingglass", title: "No Results", message: "No notification matches “\(model.search)”.")
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups, id: \.app) { group in
                            Button {
                                if notes.folded.contains(group.app) { notes.folded.remove(group.app) } else { notes.folded.insert(group.app) }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: notes.folded.contains(group.app) ? "chevron.right" : "chevron.down")
                                        .font(.system(size: 9, weight: .semibold)).frame(width: 10)
                                    Text("\(group.app) · \(group.items.count)").font(Theme.Font.section)
                                    Spacer()
                                }
                                .foregroundStyle(Theme.textSecondary).padding(.horizontal, 14).frame(height: 26)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if !notes.folded.contains(group.app) {
                                ForEach(group.items) { item in
                                    NotificationRow(item: item).padding(.horizontal, 14).padding(.vertical, 6)
                                    Rectangle().fill(Theme.separatorSoft).frame(height: 1)
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { notes.markAllRead() }
        .onChange(of: notes.log.unread) { _, _ in notes.markAllRead() }
        .onChange(of: model.location) { _, _ in notes.markAllRead() }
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
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .top, spacing: Space.m) {
                Circle().fill(item.unread ? Theme.accent : .clear).frame(width: 6, height: 6).padding(.top, 11)
                    .accessibilityHidden(true)
                Text(String(item.appName.prefix(1)).uppercased())
                    .font(Theme.Font.bodyStrong).foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Self.tint(item.appName)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        Text(item.title.isEmpty ? item.appName : item.title).font(Theme.Font.bodyStrong).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer(minLength: Space.s)
                        Text(item.posted, style: .relative).font(Theme.Font.meta).foregroundStyle(Theme.textSecondary)
                    }
                    if !item.text.isEmpty { Text(item.text).font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).lineLimit(4).textSelection(.enabled) }
                }
            }
            HStack(spacing: Space.m) {
                if item.canReply { Button(draft.replying ? "Cancel" : "Reply") { draft.replying.toggle(); focused = draft.replying }.inlineButton() }
                Button("Dismiss") { notes.dismiss([item.key]) }.inlineButton()
                if item.canOpen { Button("Open on Phone") { notes.openOnPhone(item.key) }.inlineButton() }
            }
            .font(.subheadline).padding(.leading, 28 + 6 + Space.m * 2)
            if draft.replying {
                HStack {
                    TextField("Reply", text: $draft.text).textFieldStyle(.roundedBorder).focused($focused).onSubmit(send)
                    Button("Send", action: send).smallButton().disabled(draft.text.isEmpty || draft.sending)
                }
                .padding(.leading, 32 + Space.m)
            }
            if !draft.failure.isEmpty {
                Text(draft.failure).font(.subheadline).foregroundStyle(Tint.error).padding(.leading, 32 + Space.m)
            }
        }
        .padding(.vertical, Space.xs)
        .opacity(item.unread ? 1 : 0.85)
    }

    /// One steady colour per app, from the design's avatar greens, blues and reds.
    private static func tint(_ app: String) -> Color {
        let palette: [Color] = [Color(red: 0.42, green: 0.62, blue: 0.43), Color(red: 0.39, green: 0.55, blue: 0.82),
                                Color(red: 0.69, green: 0.35, blue: 0.29), Color(red: 0.55, green: 0.45, blue: 0.75)]
        return palette[abs(app.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % palette.count]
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
                Text(notes.unread > 99 ? "99+" : "\(notes.unread)").font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 4).background(Capsule().fill(Tint.error)).offset(x: 6, y: -4).allowsHitTesting(false)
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
    @AppStorage(PhoneNotifications.Pref.silencePhone) private var silence = false
    @StateObject private var search = Search()
    private final class Search: ObservableObject { @Published var text = "" }

    /// Suggested apps first, then the rest, each by name: the order does not move when a switch is turned.
    private var shownApps: [Andmac_V1_NotificationApp] {
        let list = search.text.isEmpty ? notes.apps : notes.apps.filter { $0.name.localizedStandardContains(search.text) }
        return list.sorted { a, b in
            a.suggested != b.suggested ? a.suggested : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    var body: some View {
        Form {
            Toggle("Show the phone’s notifications on this Mac", isOn: Binding(get: { enabled }, set: { enabled = $0; notes.setEnabled($0) }))
            Toggle("Show banners", isOn: $banners)
            Button("Open macOS Notification Settings…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
            }.formButton()
            Toggle("Dismissing here also dismisses on the phone", isOn: $syncDismiss)
            Toggle("Hide message text in banners", isOn: $redact)
            SettingsNote("Banners then say only that a notification arrived and who it is from.")
            Toggle("Silence the phone’s alerts while this Mac is in use", isOn: $silence).disabled(true)
            SettingsNote("Not available yet: Android lets an app mute another app’s alert only by removing the notification.")
            Divider()
            if !notes.capable {
                SettingsNote("Connect a phone with the macHand app’s latest version to choose apps.")
            } else {
                if notes.callsCapable {
                    Toggle("Show calls", isOn: Binding(get: { notes.callsEnabled }, set: { notes.setCallsEnabled($0) }))
                    SettingsNote("A panel with Decline and Answer on phone appears at the top right while the phone rings. Answering happens on the phone.")
                    Toggle("Mirror new apps", isOn: Binding(get: { notes.newAppsOn }, set: { notes.setNewAppsOn($0) }))
                    SettingsNote("Off: only the apps ticked below send notifications to this Mac. Apps you install later stay off until you tick them.")
                }
                TextField("Filter apps", text: $search.text).textFieldStyle(.roundedBorder)
                if !notes.appsLoaded { ProgressView().controlSize(.small) }
                List(shownApps, id: \.packageName) { app in
                    Toggle(isOn: Binding(get: { app.enabled }, set: { notes.setApp(app.packageName, enabled: $0) })) {
                        HStack(spacing: Space.s) {
                            Text(app.name)
                            if app.suggested {
                                Text("Suggested").font(Theme.Font.meta).foregroundStyle(Theme.textSecondary)
                                    .padding(.horizontal, 5).background(Capsule().fill(Theme.separatorSoft))
                            }
                        }
                    }
                }
                .frame(height: 180)
                SettingsNote("Silent, ongoing and media notifications are skipped. These choices are kept on the phone.")
            }
        }
        .padding(Space.xl)
        .onAppear { notes.loadApps() }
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
