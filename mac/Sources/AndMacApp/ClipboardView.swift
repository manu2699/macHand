import SwiftUI
import AppKit
import AndMacCore

/// The Clipboard item of the sidebar (board Mac-5): history by direction with each item's action on its row, and
/// what happens by itself beside it. A card on top offers to send the pasteboard only while the phone lacks it.
struct ClipboardView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clip: PhoneClipboard
    @AppStorage(PhoneClipboard.Pref.enabled) private var enabled = true
    @AppStorage(PhoneClipboard.Pref.toPhone) private var toPhone = true
    @AppStorage(PhoneClipboard.Pref.fromPhone) private var fromPhone = true
    @AppStorage(PhoneClipboard.Pref.autoApply) private var autoApply = false
    @AppStorage("clipboardHowOpen") private var howOpen = false
    /// An object, not `@State`: the macro that property wrapper became is missing from the command line tools.
    private final class Pick: ObservableObject {
        /// The tab: items that came from the phone, or that were copied on this Mac.
        @Published var fromPhone = true
    }
    @StateObject private var pick = Pick()

    /// The items of the open tab, newest first.
    private var entries: [ClipboardHistory.Entry] { clip.history.entries.filter { $0.fromPhone == pick.fromPhone } }

    var body: some View {
        if !clip.capable {
            StateView(symbol: "doc.on.clipboard", title: "Clipboard Needs a Newer MacHands App",
                      message: "Update the MacHands app on the phone to share the clipboard.")
        } else {
            VStack(alignment: .leading, spacing: 18) {
                if let item = clip.unsent { unsentCard(item) }
                GeometryReader { box in
                    HStack(alignment: .top, spacing: 22) {
                        history.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        ScrollView { side.padding(.bottom, 4) }.frame(width: box.size.width > 760 ? 320 : 260)
                    }
                }
            }
            .padding(24)
        }
    }

    // MARK: On this Mac, not on the phone

    private func unsentCard(_ item: ClipItem) -> some View {
        HStack(spacing: 14) {
            IconTile(symbol: item.kind == .image ? "photo" : "doc.on.clipboard", tile: .amber, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(text: "Not on your phone yet")
                Text(item.kind == .image ? "Image · \(item.width) × \(item.height)" : item.text.replacingOccurrences(of: "\n", with: " "))
                    .font(Theme.Font.cardTitle).foregroundStyle(Theme.text).lineLimit(1)
            }
            Spacer(minLength: 12)
            Button { clip.sendCurrent() } label: { Label("Send to phone", systemImage: "paperplane").lineLimit(1) }
                .buttonStyle(PrimaryButtonStyle())
                .fixedSize()
                .help("Send what is on this Mac's clipboard to \(model.deviceName)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 22, padding: 18)
    }

    // MARK: History

    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                FilterChip(title: "From phone", selected: pick.fromPhone) { pick.fromPhone = true }
                FilterChip(title: "From Mac", selected: !pick.fromPhone) { pick.fromPhone = false }
            }
            if entries.isEmpty {
                Text(!enabled ? "Clipboard sharing is off."
                     : pick.fromPhone ? "Nothing has come from the phone yet." : "Nothing has been sent from this Mac yet.")
                    .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).padding(.horizontal, 6).padding(.vertical, 8)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(entries) { ClipRow(entry: $0, canSend: enabled) }
                    }
                    .padding(2)
                }
            }
        }
    }

    // MARK: Switches

    private var side: some View {
        VStack(alignment: .leading, spacing: 16) {
            automaticCard

            if clip.phoneApplies == false && enabled && toPhone {
                Label("The phone has “Mac to phone” turned off, so copies here are not applied there. Turn it on in the app’s Clipboard tab.",
                      systemImage: "exclamationmark.triangle")
                    .font(Theme.Font.caption).foregroundStyle(Theme.warnChipText)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.warnChipFill))
            }
            if !clip.problem.isEmpty {
                Text(clip.problem).font(Theme.Font.caption).foregroundStyle(Tint.error)
            }
            howItWorks
        }
    }

    /// What happens without a tap, one switch per direction. The switch for sharing as a whole is in the toolbar.
    private var automaticCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Automatic")
            switchRow("Send Mac copies to the phone", "Copy here, paste there.", $toPhone)
            Divider()
            switchRow("Copy phone items without asking", "Off: a banner offers Copy.", $autoApply)
                .disabled(!fromPhone)
        }
        .disabled(!enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 18, padding: 16)
    }

    private func switchRow(_ title: String, _ note: String, _ isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.Font.bodyMedium).foregroundStyle(Theme.text)
                Text(note).font(Theme.Font.meta).foregroundStyle(Theme.textTertiary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn).labelsHidden().brandSwitch()
        }
    }

    /// The explanations, said once and folded until asked for: how items travel, and what is never shared.
    private var howItWorks: some View {
        DisclosureGroup(isExpanded: $howOpen) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Copy on the Mac and the phone clipboard updates by itself.")
                Text("From the phone, use **Share ▸ Copy to Mac**, the Quick Settings tile, or the button in the companion app. Android does not let apps read the clipboard in the background.")
                Text("Passwords and one-time codes are detected and never shared. History covers the last 24 hours.")
            }
            .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
        } label: {
            Label("How it works", systemImage: "info.circle").font(Theme.Font.bodyStrong).foregroundStyle(Theme.textSecondary)
        }
        .tint(Theme.textSecondary)
        .glassCard(radius: 18, padding: 14)
    }
}

/// One clip with its one action: Copy for what came from the phone, Send again for what left this Mac.
struct ClipRow: View {
    @EnvironmentObject var clip: PhoneClipboard
    let entry: ClipboardHistory.Entry
    var canSend = true

    var body: some View {
        HStack(spacing: 14) {
            if entry.isImage, let data = entry.image, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill().frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
            } else {
                IconTile(symbol: Self.symbol(entry), tile: Self.tile(entry), size: 38)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.isImage ? "Image · \(entry.width) × \(entry.height)" : entry.text)
                    .font(Theme.Font.bodyMedium).foregroundStyle(Theme.text).lineLimit(2).truncationMode(.tail)
                Text(Self.age(entry.at)).font(Theme.Font.meta).foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 8)
            if entry.fromPhone {
                Button("Copy") { clip.copy(entry) }.smallButton()
            } else {
                Button("Send again") { clip.resend(entry) }.smallButton().disabled(!canSend)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: Theme.Radius.row, padding: 12)
        .contextMenu {
            Button("Copy to Mac") { clip.copy(entry) }
            Button("Send to phone") { clip.resend(entry) }.disabled(!canSend)
        }
    }

    static func symbol(_ e: ClipboardHistory.Entry) -> String { e.isImage ? "photo" : e.isLink ? "link" : "text.alignleft" }
    static func tile(_ e: ClipboardHistory.Entry) -> Theme.Tile { e.isImage ? .coral : e.isLink ? .softMint : e.fromPhone ? .mint : .amber }

    static func age(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        return s < 60 ? "now" : s < 3600 ? "\(s / 60) min" : "\(s / 3600) h"
    }
}

/// The toolbar on the Clipboard screen: the share switch and its settings.
struct ClipboardBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clip: PhoneClipboard
    @AppStorage(PhoneClipboard.Pref.enabled) private var enabled = true

    var body: some View {
        HStack(spacing: 10) {
            if clip.capable {
                Text("Share clipboard").font(Theme.font(Theme.Face.medium, 13, fallback: .medium)).foregroundStyle(Theme.textSecondary)
                    .help("Both directions: copies from this Mac go to the phone, and items from the phone are accepted")
                Toggle("Share clipboard with \(model.deviceName)", isOn: Binding(get: { enabled }, set: { enabled = $0; clip.setEnabled($0) }))
                    .labelsHidden().brandSwitch()
            }
            Button { UserDefaults.standard.set("clipboard", forKey: Prefs.tab)
                Lifecycle.openSettings() } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(IconChrome()).help("Clipboard settings").accessibilityLabel("Clipboard settings")
        }
    }
}

/// "Clipboard shared" in the window's status bar: a click opens the last few items and the switch.
struct ClipboardIndicator: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clip: PhoneClipboard
    /// An object, not `@State`: the macro that property wrapper became is missing from the command line tools.
    private final class Pop: ObservableObject { @Published var open = false }
    @StateObject private var pop = Pop()

    var body: some View {
        if clip.active {
            Button { pop.open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 11))
                    Text(clip.sendsToPhone || clip.takesFromPhone ? "Clipboard shared" : "Clipboard paused")
                }
            }
            .buttonStyle(.plain)
            .help("Clipboard sharing with \(model.deviceName)")
            .popover(isPresented: $pop.open, arrowEdge: .top) { ClipboardPopover(open: $pop.open) }
        }
    }
}

struct ClipboardPopoverPreview: View {
    var body: some View { ClipboardPopover(open: .constant(true)) }
}

private struct ClipboardPopover: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clip: PhoneClipboard
    @Binding var open: Bool
    @AppStorage(PhoneClipboard.Pref.enabled) private var enabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Share clipboard with \(model.deviceName)", isOn: Binding(get: { enabled }, set: { enabled = $0; clip.setEnabled($0) }))
                .brandSwitch()
            Divider()
            if clip.history.entries.isEmpty {
                Text("Nothing shared yet.").font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
            }
            ForEach(clip.history.entries.prefix(3)) { entry in
                HStack(spacing: 8) {
                    Image(systemName: entry.fromPhone ? "arrow.down" : "arrow.up").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.accentText)
                    Text(entry.isImage ? "Image · \(entry.width) × \(entry.height)" : entry.text)
                        .font(Theme.Font.caption).lineLimit(1).frame(maxWidth: 200, alignment: .leading)
                    Spacer(minLength: 4)
                    Text(ClipRow.age(entry.at)).font(Theme.Font.meta).foregroundStyle(Theme.textSecondary)
                }
            }
            Divider()
            Button("Open Clipboard") { open = false; model.go(.clipboard) }.buttonStyle(BorderedChrome())
        }
        .padding(12).frame(width: 300)
    }
}

/// An item from the phone waiting for Copy, floating above the screen like the other toasts.
struct ClipToast: View {
    @EnvironmentObject var clip: PhoneClipboard

    var body: some View {
        if let p = clip.pending {
            HStack(spacing: Space.m) {
                IconTile(symbol: "doc.on.clipboard", tile: .mint, size: 30)
                Text("From the phone: " + (p.isImage ? "image" : String(p.text.prefix(60)))).lineLimit(1).truncationMode(.tail)
                Button("Not Now") { clip.dismissPending() }.smallButton()
                Button("Copy") { clip.copy(p) }.buttonStyle(BorderedChrome(prominent: true, height: 28))
            }
            .font(Theme.Font.caption).foregroundStyle(Theme.text)
            .toastSurface()
            .padding(Space.m)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Settings ▸ Clipboard.
struct ClipboardSettings: View {
    @ObservedObject var clip: PhoneClipboard
    @AppStorage(PhoneClipboard.Pref.enabled) private var enabled = true
    @AppStorage(PhoneClipboard.Pref.toPhone) private var toPhone = true
    @AppStorage(PhoneClipboard.Pref.fromPhone) private var fromPhone = true
    @AppStorage(PhoneClipboard.Pref.autoApply) private var autoApply = false
    @AppStorage(PhoneClipboard.Pref.history) private var history = false

    var body: some View {
        SettingsSection("Sharing") {
            SettingToggle("Share the clipboard with the phone",
                          isOn: Binding(get: { enabled }, set: { enabled = $0; clip.setEnabled($0) }))
            SettingToggle("Copies made on this Mac go to the phone", isOn: $toPhone).disabled(!enabled)
            SettingToggle("Accept items sent from the phone", isOn: $fromPhone).disabled(!enabled)
            SettingToggle("Copy phone items without asking",
                          "Off: a banner offers Copy and nothing changes on the pasteboard until you choose it.",
                          isOn: $autoApply).disabled(!enabled || !fromPhone)
        }
        SettingsSection("History") {
            SettingToggle("Keep clipboard history on this Mac",
                          "Off: the list in the Clipboard screen lasts until you quit MacHands and nothing is written to disk. On: text is kept for 24 hours; images never are.",
                          isOn: Binding(get: { history }, set: { history = $0; clip.setKeepsHistory($0) }))
            SettingRow("Clear history", "Removes everything in the list on this Mac.") {
                Button("Clear") { clip.clearHistory() }.formButton().disabled(clip.history.entries.isEmpty)
            }
        }
        SettingsNote("Copies marked private or one-time by the app that made them, such as passwords from a password manager, are never sent or kept.")
    }
}
