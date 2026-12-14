import SwiftUI
import AndMacCore

/// Where you are, from the phone down. Every step but the last is a click away.
struct PathBar: View {
    @EnvironmentObject var model: AppModel

    private var crumbs: [(name: String, symbol: String, target: AppModel.Location)] {
        if model.location == .trash {
            return [(model.deviceName, Symbol.phone, .folder(model.volumes.first?.rootPath ?? "")),
                    ("Trash", "trash", .trash)]
        }
        let phone = (model.deviceName, Symbol.phone, AppModel.Location.folder(model.volumes.first?.rootPath ?? ""))
        if let c = model.collection { return [phone, (c.title, Symbol.collection(c), .collection(c))] }
        if model.location == .storage { return [phone, ("Storage", "chart.pie", .storage)] }
        if model.location == .duplicates { return [phone, ("Duplicates", "square.on.square", .duplicates)] }
        if model.location == .notifications { return [phone, ("Notifications", "bell", .notifications)] }
        if model.location == .clipboard { return [phone, ("Clipboard", "doc.on.clipboard", .clipboard)] }
        if model.location == .macDrop { return [phone, ("macDrop", "paperplane", .macDrop)] }
        return model.crumbs.map { c in
            let volume = model.volumes.first { $0.rootPath == c.path }
            return (c.name, volume.map(Symbol.volume) ?? Symbol.folder, .folder(c.path))
        }
    }

    var body: some View {
        let list = crumbs
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, crumb in
                    if i > 0 {
                        Text("›").foregroundStyle(Theme.textTertiary).padding(.horizontal, 5).accessibilityHidden(true)
                    }
                    Button { if i < list.count - 1 { model.go(crumb.target) } } label: {
                        HStack(spacing: 4) {
                            Image(systemName: crumb.symbol).font(.system(size: 11, weight: .medium))
                            Text(crumb.name).lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(i == list.count - 1 ? Theme.text : Theme.textSecondary)
                    .accessibilityAddTraits(i == list.count - 1 ? .isSelected : [])
                }
            }.padding(.horizontal, 22)
        }
        .font(Theme.Font.subtitle)
        .frame(height: Theme.Size.barHeight)
        .background(Glass(tint: Theme.barGlass))
        .edge(.top)
    }
}

/// How the phone is connected on the left, item count and free space on the right.
struct StatusBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 16) {
            ConnectionMenu()
            ClipboardIndicator()
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                if model.loading || model.collecting { ProgressView().controlSize(.mini) }
                Text(model.statusText).lineLimit(1).truncationMode(.middle).monospacedDigit().help(model.statusText)
            }
            CoffeeButton()
        }
        .padding(.horizontal, 22)
        .font(Theme.Font.subtitle).foregroundStyle(Theme.textTertiary)
        .frame(height: Theme.Size.statusHeight)
        .background(Glass(tint: Theme.barGlass))
        .edge(.top)
    }
}

/// The tip link, as a small amber pill at the right end of the status bar.
private struct CoffeeButton: View {
    var body: some View {
        Button { Support.open() } label: {
            HStack(spacing: 5) {
                Image(systemName: "cup.and.saucer.fill").font(.system(size: 10))
                Text("Buy me a coffee")
            }
            .font(Theme.Font.subtitle.weight(.semibold))
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(Capsule().fill(Theme.accentChip))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Opens buymeacoffee.com. Tips help pay for signing MacHands with Apple.")
    }
}

private struct ConnectionMenu: View {
    @EnvironmentObject var model: AppModel

    private var text: String {
        let speed = model.transferSpeed
        return speed > 0 ? "\(model.linkName) · \(Format.bytes(Int64(speed)))/s" : model.linkName
    }

    var body: some View {
        Menu {
            Text("Connected to \(model.deviceName) over \(model.linkName)")
            Divider()
            Button("Disconnect") { model.disconnectByChoice() }
            Button("Forget This Phone…") { model.forgetPhone() }
        } label: {
            HStack(spacing: 6) {
                StatusDot(color: Theme.success)
                Text("Connected · \(text)")
            }
        }
        .menuStyle(.button).buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .monospacedDigit()
        .help("Connected over \(model.linkName)")
        .accessibilityLabel("Connected to \(model.deviceName) over \(text)")
    }
}

/// What just happened, and anything that went wrong, floating above the files.
struct Toast: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: Space.s) {
            if let e = model.error {
                capsule {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        .accessibilityHidden(true)
                    Text(e).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Button { model.error = nil } label: { Image(systemName: "xmark") }
                        .inlineButton().help("Dismiss").accessibilityLabel("Dismiss")
                }
            }
            if let opening = model.opening {
                capsule {
                    ProgressView().controlSize(.small)
                    Text(opening).lineLimit(1).truncationMode(.middle)
                    Button("Cancel") { model.cancelOpening() }.smallButton()
                }
            }
            if let edit = model.edited {
                capsule {
                    Text("“\(edit.record.name)” was changed on this Mac.").lineLimit(1).truncationMode(.middle)
                    Button("Not Now") { model.notNow(edit) }.smallButton()
                    Button("Send to Phone") { model.sendBack(edit) }.smallButton()
                        .help("Replaces the file on the phone. The old version goes to the phone’s Trash.")
                }
            }
            if !model.notice.isEmpty {
                capsule {
                    Text(model.notice).lineLimit(2)
                    if model.canUndo { Button("Undo") { model.undo() }.smallButton() }
                }
            }
        }
        .padding(Space.m)
        .animation(Motion.standard, value: model.error)
        .animation(Motion.standard, value: model.notice)
        .animation(Motion.standard, value: model.opening)
        .animation(Motion.standard, value: model.edited)
    }

    private func capsule<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: Space.m, content: content)
            .font(Theme.Font.caption).foregroundStyle(Theme.text)
            .toastSurface()
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

extension View {
    /// A floating message: glass, radius 16, hairline edge and the soft card shadow.
    func toastSurface() -> some View {
        padding(.horizontal, Space.l).padding(.vertical, 10)
            .glassCard(radius: Radius.large, padding: 0)
    }
}
