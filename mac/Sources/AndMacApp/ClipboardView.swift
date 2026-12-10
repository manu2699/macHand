import SwiftUI
import AppKit
import AndMacCore

/// The Clipboard item of the sidebar (007): how it works, the two switches, and what moved in the last day.
struct ClipboardView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clip: PhoneClipboard
    @AppStorage(PhoneClipboard.Pref.enabled) private var enabled = true
    @AppStorage(PhoneClipboard.Pref.autoApply) private var autoApply = false

    var body: some View {
        if !clip.capable {
            StateView(symbol: "doc.on.clipboard", title: "Clipboard Needs a Newer macHand App",
                      message: "Update the macHand app on the phone to share the clipboard.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "iphone.gen3").foregroundStyle(Theme.accent).padding(.top, 2).accessibilityHidden(true)
                        Text("Copy on the Mac and the phone clipboard updates by itself. From the phone, use **Share ▸ Send to Mac**, the Quick Settings tile, or the button in the companion app. Android does not let apps read the clipboard in the background.")
                            .font(Theme.Font.body).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accentChip))
                    .padding(.horizontal, 20).padding(.top, 14)

                    VStack(alignment: .leading, spacing: 2) {
                        Toggle("Share clipboard with \(model.deviceName)", isOn: Binding(get: { enabled }, set: { enabled = $0; clip.setEnabled($0) }))
                            .frame(height: 30)
                        HStack(spacing: 8) {
                            Toggle("Apply items from the phone automatically", isOn: $autoApply)
                            Text("otherwise a banner offers Copy").font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
                        }
                        .frame(height: 30).disabled(!enabled)
                    }
                    .toggleStyle(.switch).tint(Theme.success)
                    .padding(.horizontal, 20).padding(.top, 10)

                    if clip.phoneApplies == false && enabled {
                        Label("The phone has “Mac to phone” turned off, so copies here are not applied there. Turn it on in the app’s Clipboard tab.",
                              systemImage: "exclamationmark.triangle")
                            .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 20).padding(.top, 4)
                    }
                    if !clip.problem.isEmpty {
                        Text(clip.problem).font(Theme.Font.caption).foregroundStyle(Tint.error).padding(.horizontal, 20).padding(.top, 4)
                    }

                    HStack {
                        Text("HISTORY · LAST 24 HOURS").font(Theme.Font.section).foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Button("Clear history") { clip.clearHistory() }.buttonStyle(BorderedChrome()).disabled(clip.history.entries.isEmpty)
                    }
                    .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 4)

                    if clip.history.entries.isEmpty {
                        Text(enabled ? "Nothing has been shared yet." : "Clipboard sharing is off.")
                            .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).padding(.horizontal, 20).padding(.vertical, 12)
                    } else {
                        ForEach(clip.history.entries) { entry in
                            ClipRow(entry: entry)
                            Rectangle().fill(Theme.separatorSoft).frame(height: 1)
                        }
                    }
                }
            }
        }
    }
}

struct ClipRow: View {
    @EnvironmentObject var clip: PhoneClipboard
    let entry: ClipboardHistory.Entry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.fromPhone ? "arrow.down" : "arrow.up").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.accent).frame(width: 28, height: 28).background(Circle().fill(Theme.accentChip))
                .accessibilityHidden(true)
            if entry.isImage {
                Group {
                    if let data = entry.image, let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFill() }
                    else { Image(systemName: "photo").foregroundStyle(Theme.iconGrey) }
                }
                .frame(width: 44, height: 44).background(Theme.field).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(entry.fromPhone ? "From phone" : "To phone") · \(Self.age(entry.at))").font(Theme.Font.meta).foregroundStyle(Theme.textSecondary)
                Text(entry.isImage ? "Image · \(entry.width) × \(entry.height)" : entry.text)
                    .font(Theme.Font.body).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if entry.fromPhone { Button("Copy again") { clip.copy(entry) }.buttonStyle(BorderedChrome()) }
            else { Button("Send again") { clip.resend(entry) }.buttonStyle(BorderedChrome()) }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    static func age(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        return s < 60 ? "now" : s < 3600 ? "\(s / 60)m" : "\(s / 3600)h"
    }
}

/// The toolbar's buttons on the Clipboard screen.
struct ClipboardBar: View {
    @EnvironmentObject var clip: PhoneClipboard

    var body: some View {
        HStack(spacing: 10) {
            Button { clip.sendCurrent() } label: { HStack(spacing: 6) { Image(systemName: "paperplane"); Text("Send current clipboard") } }
                .buttonStyle(BorderedChrome()).disabled(!clip.capable || !clip.enabled)
            Button { UserDefaults.standard.set("clipboard", forKey: Prefs.tab)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) } label: {
                HStack(spacing: 6) { Image(systemName: "slider.horizontal.3"); Text("Settings…") }
            }.buttonStyle(BorderedChrome())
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
                .toggleStyle(.switch).tint(Theme.success)
            Divider()
            if clip.history.entries.isEmpty {
                Text("Nothing shared yet.").font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
            }
            ForEach(clip.history.entries.prefix(3)) { entry in
                HStack(spacing: 8) {
                    Image(systemName: entry.fromPhone ? "arrow.down" : "arrow.up").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.accent)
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
                Image(systemName: "doc.on.clipboard").accessibilityHidden(true)
                Text("From the phone: " + (p.isImage ? "image" : String(p.text.prefix(60)))).lineLimit(1).truncationMode(.tail)
                Button("Not Now") { clip.dismissPending() }.smallButton()
                Button("Copy") { clip.copy(p) }.smallButton()
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.s)
            .font(Theme.Font.caption).foregroundStyle(Theme.text)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .background(Theme.controlBg, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.separator))
            .shadow(radius: Space.s, y: Space.xxs)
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
            Toggle("Apply items from the phone automatically", isOn: $autoApply).disabled(!enabled || !fromPhone)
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
