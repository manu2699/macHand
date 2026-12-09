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
        return model.crumbs.map { c in
            let volume = model.volumes.first { $0.rootPath == c.path }
            return (c.name, volume.map(Symbol.volume) ?? Symbol.folder, .folder(c.path))
        }
    }

    var body: some View {
        let list = crumbs
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.xxs) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, crumb in
                    if i > 0 {
                        Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    Button { if i < list.count - 1 { model.go(crumb.target) } } label: {
                        HStack(spacing: Space.xs) {
                            Image(systemName: crumb.symbol)
                            Text(crumb.name).lineLimit(1)
                        }
                        .padding(.horizontal, Space.xs)
                        .contentShape(Rectangle())
                    }
                    .inlineButton()
                    .foregroundStyle(i == list.count - 1 ? .primary : .secondary)
                    .accessibilityAddTraits(i == list.count - 1 ? .isSelected : [])
                }
            }.padding(.horizontal, Space.s)
        }
        .font(.subheadline)
        .frame(height: Metric.barHeight)
        .background(.bar)
    }
}

/// Item count and free space in the middle; on the right, how the phone is connected.
struct StatusBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            HStack(spacing: Space.xs) {
                if model.loading || model.collecting { ProgressView().controlSize(.mini) }
                Text(model.statusText).lineLimit(1).truncationMode(.middle).monospacedDigit().help(model.statusText)
            }
            .padding(.horizontal, 120)
            HStack {
                Spacer()
                ConnectionMenu()
            }
            .padding(.horizontal, Space.s)
        }
        .font(.subheadline).foregroundStyle(.secondary)
        .frame(height: Metric.barHeight)
        .background(.bar)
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
            // `Text` with an image inside: a borderless menu drops a Label's icon.
            Text("\(Image(systemName: Symbol.link(model.linkName)))  \(text)")
        }
        .menuStyle(.borderlessButton)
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
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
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
            .padding(.horizontal, Space.l).padding(.vertical, Space.s)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.large))
            .overlay(RoundedRectangle(cornerRadius: Radius.large).strokeBorder(.separator))
            .shadow(radius: Space.s, y: Space.xxs)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
