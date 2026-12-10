import SwiftUI
import CoreImage.CIFilterBuiltins
import AndMacCore

/// View-local switches. (`@State` is a macro in current SwiftUI, and Command Line Tools alone cannot expand it.)
private final class Toggles: ObservableObject {
    @Published var adding = false
    @Published var pasting = false
}

/// Everything before the files: adding a phone the first time, and finding it again afterwards.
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
                            Text(phone.name).font(Theme.Font.title).foregroundStyle(Theme.text)
                            Spacer()
                        }
                        .padding(.horizontal, 14).frame(height: Theme.Size.toolbarHeight)
                        .background(Theme.barGlass).edge(.bottom)
                        looking(for: phone)
                        HStack(spacing: 6) {
                            StatusDot(color: Theme.error)
                            Text("Not connected" + (model.stayDisconnected ? "" : " · retrying"))
                                .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
                            Spacer()
                        }
                        .padding(.horizontal, 14).frame(height: 28).background(Theme.barGlass).edge(.top)
                    }
                }
            } else {
                AddPhone(cancel: model.pairedDevices.isEmpty ? nil : { ui.adding = false })
            }
        }
        .background(Glass(tint: Theme.windowGlass))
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
                Button("Add Another Phone…") { ui.adding = true }.inlineButton()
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
            Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
        }
        .font(.callout)
    }
}

private struct AddPhone: View {
    @EnvironmentObject var model: AppModel
    var cancel: (() -> Void)?
    @StateObject private var ui = Toggles()

    var body: some View {
        HStack(alignment: .center, spacing: 48) {
            VStack(alignment: .leading, spacing: 0) {
                Image(nsImage: BrandMark.image).resizable().scaledToFit()
                    .frame(width: Metric.brandMark, height: Metric.brandMark).padding(.bottom, Space.m)
                Text("Connect your Android phone").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.text)
                VStack(alignment: .leading, spacing: 12) {
                    step(1, "Install the companion app", "Get the APK from the releases page and open it on your phone.")
                    step(2, "Allow access to files", "The app asks once for All files access.")
                    step(3, "Tap Scan and point it at this code", "The phone asks you to allow this Mac.")
                }.padding(.top, 20)
                HStack(spacing: 8) {
                    if model.state == .connecting {
                        ProgressView().controlSize(.small)
                        Text("Adding your phone…")
                    } else {
                        Circle().fill(Theme.accent).frame(width: 6, height: 6)
                        Text("Waiting for your phone…")
                    }
                }.font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).padding(.top, 16)
                HStack(spacing: 14) {
                    if let cancel { Button("Cancel", action: cancel).buttonStyle(BorderedChrome()).keyboardShortcut(.cancelAction) }
                    Button(ui.pasting ? "Hide" : "Enter code manually") { ui.pasting.toggle() }
                        .buttonStyle(.plain).font(Theme.Font.caption).foregroundStyle(Theme.accent)
                }.padding(.top, 14)
                if let e = model.error { ErrorLine(text: e).padding(.top, 10) }
                if ui.pasting {
                    HStack(spacing: Space.s) {
                        TextField("On the phone: Show a code instead, then Copy code", text: $model.payloadText)
                            .textFieldStyle(.roundedBorder).onSubmit { model.pair() }
                        Button("Paste") { model.payloadText = NSPasteboard.general.string(forType: .string) ?? model.payloadText }
                            .smallButton()
                        Button("Add") { model.pair() }.smallButton()
                            .disabled(model.payloadText.isEmpty || model.state == .connecting)
                    }.padding(.top, 10)
                }
            }
            .frame(maxWidth: 360, alignment: .leading)
            VStack(spacing: 8) {
                if let offer = model.offer, let code = PairingCode.image(offer.url) {
                    Image(nsImage: code)
                        .interpolation(.none).resizable()
                        .frame(width: Metric.pairingCode, height: Metric.pairingCode)
                        .padding(Space.m)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))   // scanners need dark on light
                        .accessibilityLabel("Code for your phone to scan")
                } else {
                    RoundedRectangle(cornerRadius: 12).fill(.white).frame(width: Metric.pairingCode + 32, height: Metric.pairingCode + 32)
                }
            }
        }
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Glass(tint: Theme.windowGlass))
        .animation(Motion.standard, value: ui.pasting)
        // A fresh one-time code for as long as this screen is up, and none after.
        .onAppear { model.offerCode() }
        .onDisappear { model.withdrawCode() }
    }

    private func step(_ n: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(Theme.Font.meta).foregroundStyle(Theme.accent).frame(width: 16, alignment: .center).padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.Font.bodyStrong).foregroundStyle(Theme.text)
                Text(detail).font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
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
