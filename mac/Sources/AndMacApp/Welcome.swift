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
        if let phone = model.pairedDevices.first, !ui.adding {
            looking(for: phone)
        } else {
            AddPhone(cancel: model.pairedDevices.isEmpty ? nil : { ui.adding = false })
        }
    }

    private func looking(for phone: PairedDevice) -> some View {
        let connecting = model.state == .connecting
        let away = model.stayDisconnected && !connecting
        return StateView(
            symbol: Symbol.phone,
            title: away ? "Disconnected from \(phone.name)"
                : connecting && model.error == nil ? "Connecting to \(phone.name)…" : "Looking for \(phone.name)…",
            message: away ? "Your files stay on the phone."
                : "Turn on macHand on your phone. Use the same Wi-Fi on both, or plug in a cable.",
            busy: !away
        ) {
            VStack(spacing: Space.m) {
                if let e = model.error { ErrorLine(text: e) }
                HStack(spacing: Space.s) {
                    Button("Add Another Phone…") { ui.adding = true }.secondaryButton()
                    Button(away ? "Connect" : "Try Now") { model.connect(phone) }.primaryButton().disabled(connecting)
                }
                Button("Forget This Phone…") { model.forget(phone) }.inlineButton()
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
        VStack(spacing: Space.l) {
            Text("Add Your Android Phone").font(.title.weight(.semibold))
            VStack(alignment: .leading, spacing: Space.s) {
                step(1, "Open macHand on your phone.")
                step(2, "Tap **Scan code on your Mac** and point the phone here.")
                step(3, "Tap **Allow** on the phone.")
            }
            if model.state == .connecting {
                ProgressView("Adding your phone…").controlSize(.small).frame(height: Metric.pairingCode)
            } else if let offer = model.offer, let code = PairingCode.image(offer.url) {
                Image(nsImage: code)
                    .interpolation(.none).resizable()
                    .frame(width: Metric.pairingCode, height: Metric.pairingCode)
                    .padding(Space.m)
                    .background(.white, in: RoundedRectangle(cornerRadius: Radius.large))   // scanners need dark on light
                    .accessibilityLabel("Code for your phone to scan")
            }
            if let cancel { Button("Cancel", action: cancel).secondaryButton().keyboardShortcut(.cancelAction) }
            if let e = model.error { ErrorLine(text: e) }
            VStack(spacing: Space.s) {
                Button(ui.pasting ? "Hide" : "Paste a code instead") { ui.pasting.toggle() }.inlineButton()
                if ui.pasting {
                    HStack(spacing: Space.s) {
                        TextField("On the phone: Show a code instead, then Copy code", text: $model.payloadText)
                            .textFieldStyle(.roundedBorder).onSubmit { model.pair() }
                        Button("Paste") { model.payloadText = NSPasteboard.general.string(forType: .string) ?? model.payloadText }
                            .smallButton()
                        Button("Add") { model.pair() }.smallButton()
                            .disabled(model.payloadText.isEmpty || model.state == .connecting)
                    }
                }
            }
        }
        .frame(maxWidth: Metric.textColumn + Space.xxl)
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.standard, value: ui.pasting)
        // A fresh one-time code for as long as this screen is up, and none after.
        .onAppear { model.offerCode() }
        .onDisappear { model.withdrawCode() }
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: "\(n).circle.fill").imageScale(.large).foregroundStyle(.tint)
                .accessibilityLabel("Step \(n)")
            Text(text).fixedSize(horizontal: false, vertical: true)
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
