import SwiftUI
import CoreImage.CIFilterBuiltins
import AndMacCore

/// View-local switches. (`@State` is a macro in current SwiftUI, and Command Line Tools alone cannot expand it.)
private final class Toggles: ObservableObject {
    @Published var adding = false
    @Published var pasting = false
    @Published var usb = false
}

/// Everything before the files: adding a phone the first time (board Mac-1), and finding it again afterwards.
struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = Toggles()

    var body: some View {
        Group {
            if let phone = model.pairedDevices.first, !ui.adding {
                // As in the design: the window keeps its sidebar and status bar while the phone is away.
                HStack(spacing: 0) {
                    Sidebar().frame(width: Theme.Size.sidebarWidth)
                    VStack(spacing: 0) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(phone.name).font(Theme.Font.title).tracking(-0.3).foregroundStyle(Theme.text)
                                Text("Not connected").font(Theme.Font.subtitle).foregroundStyle(Theme.textTertiary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 24).frame(height: Theme.Size.toolbarHeight)
                        .background(Glass(tint: Theme.barGlass)).edge(.bottom)
                        looking(for: phone)
                        HStack(spacing: 6) {
                            StatusDot(color: Theme.error)
                            Text("Not connected" + (model.stayDisconnected ? "" : " · retrying"))
                                .font(Theme.Font.subtitle).foregroundStyle(Theme.textTertiary)
                            Spacer()
                        }
                        .padding(.horizontal, 22).frame(height: Theme.Size.statusHeight)
                        .background(Glass(tint: Theme.barGlass)).edge(.top)
                    }
                }
            } else {
                AddPhone(cancel: model.pairedDevices.isEmpty ? nil : { ui.adding = false })
            }
        }
        .background(AmbientBackground())
        .ignoresSafeArea()
    }

    private func looking(for phone: PairedDevice) -> some View {
        let connecting = model.state == .connecting
        let away = model.stayDisconnected && !connecting
        return StateView(
            symbol: Symbol.phone,
            title: away ? "Disconnected from \(phone.name)"
                : connecting && model.error == nil ? "Connecting to \(phone.name)…" : "\(phone.name) is not connected",
            message: away ? "Your files stay on the phone."
                : "Open the companion app on the phone and make sure it is on the same Wi-Fi network, or plug in a cable.",
            busy: !away
        ) {
            VStack(spacing: Space.m) {
                if let e = model.error { ErrorLine(text: e) }
                HStack(spacing: Space.s) {
                    Button(away ? "Connect" : "Reconnect") { model.connect(phone) }.primaryButton().disabled(connecting)
                    Button("Forget this phone") { model.forget(phone) }.secondaryButton()
                }
                Button("Add Another Phone…") { ui.adding = true }.buttonStyle(.plain)
                    .font(Theme.Font.caption).foregroundStyle(Theme.accentText)
            }
        }
    }
}

private struct ErrorLine: View {
    let text: String
    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
        }
        .font(Theme.Font.caption).foregroundStyle(Theme.text)
    }
}

private struct AddPhone: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    var cancel: (() -> Void)?
    @StateObject private var ui = Toggles()

    var body: some View {
        HStack(spacing: 0) {
            hero
            pairing.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.standard, value: ui.pasting)
        .animation(Motion.standard, value: ui.usb)
        // A fresh one-time code for as long as this screen is up, and none after.
        .onAppear { model.offerCode() }
        .onDisappear { model.withdrawCode() }
    }

    // MARK: Hero (left)

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(nsImage: scheme == .dark ? BrandMark.image : BrandMark.onForest).resizable().scaledToFit()
                .frame(width: 64, height: 64).accessibilityHidden(true)
            Text("Your Android and your Mac, as one set.").font(Theme.Font.welcome).tracking(-1.1)
                .foregroundStyle(Theme.heroText).fixedSize(horizontal: false, vertical: true).padding(.top, 36)
                .accessibilityAddTraits(.isHeader)
            Text("Pair once. Notifications, clipboard and files follow you across both screens.")
                .font(Theme.font(Theme.Face.regular, 16, fallback: .regular)).foregroundStyle(Theme.heroSub)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 16)
            Spacer(minLength: 24)
            VStack(alignment: .leading, spacing: 14) {
                benefit("bell", "Phone notifications as Mac banners")
                benefit("doc.on.clipboard", "Copy on one, paste on the other")
                benefit("paperplane", "Drop files across in a second")
                benefit("lock", "Private, on your network only")
            }
        }
        .padding(.horizontal, 52).padding(.top, 64).padding(.bottom, 56)
        .frame(width: 500, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background { ZStack { Theme.heroFill; DotTexture() } }
    }

    private func benefit(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.heroChip).frame(width: 30, height: 30)
                .overlay(Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.heroText))
                .accessibilityHidden(true)
            Text(text).font(Theme.font(Theme.Face.medium, 14.5, fallback: .medium)).foregroundStyle(Theme.heroText)
        }
    }

    // MARK: Pairing (right)

    private var pairing: some View {
        VStack(spacing: 0) {
            Text("Pair your phone").font(Theme.Font.display).tracking(-0.6).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text("Both devices on the same Wi-Fi, or plug in a USB cable.").font(Theme.font(Theme.Face.regular, 14, fallback: .regular))
                .foregroundStyle(Theme.textSecondary).padding(.top, 6).padding(.bottom, 26).multilineTextAlignment(.center)
            code
            VStack(alignment: .leading, spacing: 0) {
                step(1, "Install MacHands on your phone")
                step(2, "Open it and choose Pair with Mac")
                step(3, "Scan this code")
            }
            .frame(width: 300, alignment: .leading).padding(.top, 24)
            HStack(spacing: 8) {
                if model.state == .connecting {
                    ProgressView().controlSize(.small)
                    Text("Adding your phone…")
                } else {
                    StatusDot(color: Theme.warning)
                    Text("Waiting for your phone…")
                }
            }
            .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).padding(.top, 14)
            HStack(spacing: 10) {
                Button(ui.pasting ? "Hide code entry" : "Enter code instead") { ui.pasting.toggle() }.secondaryButton()
                Button { ui.usb.toggle() } label: { Label("Use USB", systemImage: "cable.connector") }.secondaryButton()
                if let cancel { Button("Cancel", action: cancel).secondaryButton().keyboardShortcut(.cancelAction) }
            }
            .padding(.top, 18)
            if ui.usb {
                Text("Plug in the cable with USB debugging on: MacHands switches to it by itself once the phone is paired. Pairing still uses the code.")
                    .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 360).padding(.top, 10)
            }
            if let e = model.error { ErrorLine(text: e).frame(maxWidth: 360).padding(.top, 10) }
            if ui.pasting {
                HStack(spacing: Space.s) {
                    TextField("On the phone: Show a code instead, then Copy code", text: $model.payloadText)
                        .textFieldStyle(.roundedBorder).onSubmit { model.pair() }
                    Button("Paste") { model.payloadText = NSPasteboard.general.string(forType: .string) ?? model.payloadText }
                        .smallButton()
                    Button("Add") { model.pair() }.buttonStyle(BorderedChrome(prominent: true, height: 28))
                        .disabled(model.payloadText.isEmpty || model.state == .connecting)
                }
                .frame(maxWidth: 400).padding(.top, 12)
            }
        }
        .padding(40)
    }

    private var code: some View {
        // Scanners need dark on light: white in light, cream in dark.
        Group {
            if let offer = model.offer, let image = PairingCode.image(offer.url) {
                Image(nsImage: image).interpolation(.none).resizable()
                    .frame(width: Metric.pairingCode, height: Metric.pairingCode)
                    .accessibilityLabel("Code for your phone to scan")
            } else {
                Color.clear.frame(width: Metric.pairingCode, height: Metric.pairingCode)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
            .fill(scheme == .dark ? Theme.heroFill : Color.white)
            .shadow(color: Theme.cardShadow, radius: 14, y: 10))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).strokeBorder(Theme.cardEdge))
    }

    private func step(_ n: Int, _ title: String) -> some View {
        HStack(spacing: 12) {
            Text("\(n)").font(Theme.font(Theme.Face.display, 13, fallback: .bold)).foregroundStyle(Theme.text)
                .frame(width: 28, height: 28).background(Circle().fill(Theme.controlBg))
            Text(title).font(Theme.font(Theme.Face.medium, 14.5, fallback: .medium)).foregroundStyle(Theme.text)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

private enum PairingCode {
    /// One pixel per module; the view scales it up without smoothing.
    static func image(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: output.extent.size)
    }
}
