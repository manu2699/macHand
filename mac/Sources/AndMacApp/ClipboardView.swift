import SwiftUI
import AppKit
import AndMacCore

/// The Clipboard item of the sidebar (board Mac-5): history on the left, the chosen item large on the right with
/// Copy to Mac and Send to phone, then the switches and the privacy note.
struct ClipboardView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clip: PhoneClipboard
    @AppStorage(PhoneClipboard.Pref.enabled) private var enabled = true
    @AppStorage(PhoneClipboard.Pref.autoApply) private var autoApply = false
    @AppStorage("clipboardHowOpen") private var howOpen = false
    /// An object, not `@State`: the macro that property wrapper became is missing from the command line tools.
    private final class Pick: ObservableObject {
        @Published var id: String?
        /// The tab: items that came from the phone, or that were copied on this Mac.
        @Published var fromPhone = true
    }
    @StateObject private var pick = Pick()

    /// The items of the open tab, newest first.
    private var entries: [ClipboardHistory.Entry] { clip.history.entries.filter { $0.fromPhone == pick.fromPhone } }
    private var chosen: ClipboardHistory.Entry? { entries.first { $0.id == pick.id } ?? entries.first }

    var body: some View {
        if !clip.capable {
            StateView(symbol: "doc.on.clipboard", title: "Clipboard Needs a Newer macHand App",
                      message: "Update the macHand app on the phone to share the clipboard.")
        } else {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 8) {
                    FilterChip(title: "From phone", selected: pick.fromPhone) { pick.fromPhone = true }
                    FilterChip(title: "From Mac", selected: !pick.fromPhone) { pick.fromPhone = false }
                }
                GeometryReader { box in
                    HStack(alignment: .top, spacing: 22) {
                        history.frame(width: box.size.width > 860 ? 400 : max(260, box.size.width * 0.42))
                        ScrollView { side.padding(.bottom, 4) }.frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(24)
        }
    }

    // MARK: History

    private var history: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionLabel(text: pick.fromPhone ? "From your phone · last 24 hours" : "From this Mac · last 24 hours")
                Spacer()
                Button("Clear") { clip.clearHistory() }.buttonStyle(.plain).font(Theme.Font.caption)
                    .foregroundStyle(Theme.accentText).disabled(clip.history.entries.isEmpty)
            }
            .padding(.leading, 6).padding(.bottom, 10)
            if entries.isEmpty {
                Text(!enabled ? "Clipboard sharing is off."
                     : pick.fromPhone ? "Nothing has come from the phone yet." : "Nothing has been copied on this Mac yet.")
                    .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).padding(.horizontal, 6).padding(.vertical, 8)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(entries) { entry in
                            ClipRow(entry: entry, selected: entry.id == chosen?.id) { pick.id = entry.id }
                        }
                    }
                    .padding(2)
                }
            }
        }
    }

    // MARK: Detail and switches

    private var side: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let entry = chosen { detail(entry) }
            if pick.fromPhone { fromPhoneCard } else { toPhoneCard }

            if clip.phoneApplies == false && enabled && !pick.fromPhone {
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

    /// The explanations, said once and folded until asked for: how items travel, and what is never shared.
    private var howItWorks: some View {
        DisclosureGroup(isExpanded: $howOpen) {
            VStack(alignment: .leading, spacing: 6) {
                if pick.fromPhone {
                    Text("From the phone, use **Share ▸ Send to Mac**, the Quick Settings tile, or the button in the companion app. Android does not let apps read the clipboard in the background.")
                } else {
                    Text("Copy on the Mac and the phone clipboard updates by itself. Nothing to tap.")
                }
                Text("Passwords and one-time codes are detected and never shared.")
            }
            .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
        } label: {
            Label("How it works", systemImage: "info.circle").font(Theme.Font.bodyStrong).foregroundStyle(Theme.textSecondary)
        }
        .tint(Theme.textSecondary)
        .glassCard(radius: 18, padding: 14)
    }

    /// Phone to Mac: how items arrive, and the switch that applies them without a banner.
    private var fromPhoneCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("Copy phone items without asking").font(Theme.Font.bodyMedium).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Toggle("Copy phone items without asking", isOn: $autoApply).labelsHidden().brandSwitch()
            }
            Text("Otherwise a banner offers Copy.").font(Theme.Font.meta).foregroundStyle(Theme.textTertiary)
        }
        .disabled(!enabled)
        .glassCard(radius: 18, padding: 16)
    }

    /// Mac to phone: what happens, as a status line. The one switch for sharing lives in the toolbar, so the two
    /// tabs do not carry near-identical toggles.
    private var toPhoneCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(enabled ? "Mac to phone is automatic" : "Mac to phone is off",
                  systemImage: enabled ? "checkmark.circle" : "pause.circle")
                .font(Theme.Font.bodyMedium).foregroundStyle(Theme.text)
            Text(enabled ? "Whatever you copy here is on the phone's clipboard a moment later."
                         : "Turn on Share clipboard in the toolbar. It also stops items arriving from the phone.")
                .font(Theme.Font.meta).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 18, padding: 16)
    }

    private func detail(_ entry: ClipboardHistory.Entry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Chip(text: ClipRow.kind(entry), symbol: ClipRow.symbol(entry))
                Chip(text: entry.fromPhone ? "From phone" : "From Mac", tone: .ok)
                Spacer()
                Text(entry.at, format: .relative(presentation: .named)).font(Theme.Font.subtitle).foregroundStyle(Theme.textTertiary)
            }
            if entry.isImage {
                Group {
                    if let data = entry.image, let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFit() }
                    else { Image(systemName: "photo").font(.system(size: 34)).foregroundStyle(Theme.iconGrey) }
                }
                .frame(maxWidth: .infinity, maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.top, 22)
                Text("Image · \(entry.width) × \(entry.height)").font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).padding(.top, 10)
            } else {
                Text(entry.text).font(Theme.Font.cardTitle)
                    .foregroundStyle(Theme.text).lineLimit(8).textSelection(.enabled).padding(.top, 22)
            }
            Text(entry.fromPhone ? "Copied on \(model.deviceName). Paste anywhere on your Mac." : "Copied on this Mac and sent to \(model.deviceName).")
                .font(Theme.Font.body).foregroundStyle(Theme.textSecondary).padding(.top, 10)
            HStack(spacing: 10) {
                if entry.fromPhone {
                    Button { clip.copy(entry) } label: { Label("Copy to Mac", systemImage: "doc.on.doc") }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    Button { clip.resend(entry) } label: { Label("Send to phone again", systemImage: "paperplane") }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!enabled)
                }
            }
            .padding(.top, 22)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 24, padding: 22)
    }
}

struct ClipRow: View {
    @EnvironmentObject var clip: PhoneClipboard
    let entry: ClipboardHistory.Entry
    var selected = false
    var choose: () -> Void = {}

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                if entry.isImage, let data = entry.image, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFill().frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
                } else {
                    IconTile(symbol: Self.symbol(entry), tile: Self.tile(entry), size: 38)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.isImage ? "Image · \(entry.width) × \(entry.height)" : entry.text)
                        .font(Theme.Font.bodyMedium).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.tail)
                    Text("\(Self.kind(entry)) · \(entry.fromPhone ? "From phone" : "From Mac") · \(Self.age(entry.at))")
                        .font(Theme.Font.meta).foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.cardGlass)
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).strokeBorder(Theme.cardEdge))
                        .shadow(color: Theme.cardShadow, radius: 14, y: 6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Copy to Mac") { clip.copy(entry) }
            Button("Send to phone") { clip.resend(entry) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    static func kind(_ e: ClipboardHistory.Entry) -> String { e.isImage ? "Image" : e.isLink ? "Link" : "Text" }
    static func symbol(_ e: ClipboardHistory.Entry) -> String { e.isImage ? "photo" : e.isLink ? "link" : "text.alignleft" }
    static func tile(_ e: ClipboardHistory.Entry) -> Theme.Tile { e.isImage ? .coral : e.isLink ? .softMint : e.fromPhone ? .mint : .amber }

    static func age(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        return s < 60 ? "now" : s < 3600 ? "\(s / 60) min" : "\(s / 3600) h"
    }
}

/// The toolbar on the Clipboard screen: the share switch, Send current clipboard, and its settings.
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
            Button { clip.sendCurrent() } label: { Image(systemName: "paperplane") }
                .buttonStyle(IconChrome()).disabled(!clip.capable || !clip.enabled)
                .help("Send current clipboard").accessibilityLabel("Send current clipboard")
            Button { UserDefaults.standard.set("clipboard", forKey: Prefs.tab)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) } label: {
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
        Form {
            Toggle("Share the clipboard with the phone", isOn: Binding(get: { enabled }, set: { enabled = $0; clip.setEnabled($0) }))
            Toggle("Copies made on this Mac go to the phone", isOn: $toPhone).disabled(!enabled)
            Toggle("Accept items sent from the phone", isOn: $fromPhone).disabled(!enabled)
            Toggle("Copy phone items without asking", isOn: $autoApply).disabled(!enabled || !fromPhone)
            SettingsNote("Off: a banner offers Copy and nothing changes on the pasteboard until you choose it.")
            Divider()
            Toggle("Keep clipboard history on this Mac", isOn: Binding(get: { history }, set: { history = $0; clip.setKeepsHistory($0) }))
            SettingsNote("Off: the list in the Clipboard screen lasts until you quit macHand and nothing is written to disk. On: text is kept for 24 hours; images never are.")
            Divider()
            SettingsNote("Copies marked private or one-time by the app that made them, such as passwords from a password manager, are never sent or kept.")
        }
        .padding(Space.xl)
    }
}
