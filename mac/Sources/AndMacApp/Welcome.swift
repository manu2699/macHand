import SwiftUI
import AVFoundation
import Vision
import AndMacCore

/// View-local switches. (`@State` is a macro in current SwiftUI, and Command Line Tools alone cannot expand it.)
private final class Toggles: ObservableObject {
    @Published var adding = false
    @Published var scanning = false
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
                : "Turn on the companion app on your phone. Use the same Wi-Fi on both, or plug in a cable.",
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
            if !ui.scanning {
                Image(systemName: Symbol.phone)
                    .font(.system(size: Metric.stateSymbol, weight: .light)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text("Add Your Android Phone").font(.title.weight(.semibold))
            VStack(alignment: .leading, spacing: Space.s) {
                step(1, "Open the companion app on your phone and turn it on.")
                step(2, "Tap **Connect a Mac**. A square code appears.")
                step(3, "Click **Scan Code** and show the phone to this Mac’s camera.")
            }
            if ui.scanning {
                CodeScanner { text in
                    guard text.hasPrefix("andmac://") else { return }
                    ui.scanning = false
                    model.payloadText = text
                    model.pair()
                }
                .frame(width: 320, height: 240).clipShape(RoundedRectangle(cornerRadius: Radius.large))
                .accessibilityLabel("Camera view for scanning the code")
            }
            if model.state == .connecting {
                ProgressView("Adding your phone…").controlSize(.small)
            } else {
                HStack(spacing: Space.s) {
                    if let cancel { Button("Cancel", action: cancel).secondaryButton().keyboardShortcut(.cancelAction) }
                    if ui.scanning { Button("Stop Camera") { ui.scanning = false }.secondaryButton() }
                    else { Button("Scan Code") { ui.scanning = true }.primaryButton() }
                }
            }
            if let e = model.error { ErrorLine(text: e) }
            VStack(spacing: Space.s) {
                Button(ui.pasting ? "Hide" : "No camera? Paste the code instead") { ui.pasting.toggle() }.inlineButton()
                if ui.pasting {
                    HStack(spacing: Space.s) {
                        TextField("On the phone, tap Copy code", text: $model.payloadText)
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
        .animation(Motion.standard, value: ui.scanning)
        .animation(Motion.standard, value: ui.pasting)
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

/// Reads a QR code off the Mac's camera. The camera runs only while this view is on screen.
struct CodeScanner: NSViewRepresentable {
    let found: (String) -> Void

    func makeNSView(context: Context) -> ScannerView { ScannerView(found: found) }
    func updateNSView(_ view: ScannerView, context: Context) {}
    static func dismantleNSView(_ view: ScannerView, coordinator: ()) { view.stop() }

    /// The text of the first QR code in the picture, if any.
    static func read(_ request: VNImageRequestHandler) -> String? {
        let detect = VNDetectBarcodesRequest()
        detect.symbologies = [.qr]
        try? request.perform([detect])
        return detect.results?.compactMap(\.payloadStringValue).first
    }

    final class ScannerView: NSView, AVCaptureVideoDataOutputSampleBufferDelegate {
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "andmac.camera")
        private let found: (String) -> Void
        private let message = NSTextField(wrappingLabelWithString: "Starting the camera…")
        private var done = false

        init(found: @escaping (String) -> Void) {
            self.found = found
            super.init(frame: .zero)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor   // behind live camera video
            message.alignment = .center
            message.textColor = .white
            addSubview(message)
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async { self?.start(granted: granted) }
            }
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        private func start(granted: Bool) {
            guard !done else { return }
            guard granted else {
                message.stringValue = "Camera access is off. Turn it on in System Settings → Privacy & Security → Camera, or paste the code."
                return
            }
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
                  session.canAddInput(input) else {
                message.stringValue = "No camera found. Paste the code instead."
                return
            }
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.setSampleBufferDelegate(self, queue: queue)
            output.alwaysDiscardsLateVideoFrames = true
            if session.canAddOutput(output) { session.addOutput(output) }
            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = bounds
            preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer?.addSublayer(preview)
            message.isHidden = true
            queue.async { [session] in session.startRunning() }
        }

        func stop() {
            done = true
            queue.async { [session] in if session.isRunning { session.stopRunning() } }
        }

        func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard let pixels = CMSampleBufferGetImageBuffer(sample),
                  let text = CodeScanner.read(VNImageRequestHandler(cvPixelBuffer: pixels)) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.done else { return }
                if text.hasPrefix("andmac://") { self.stop() }
                self.found(text)
            }
        }

        override func layout() {
            super.layout()
            message.frame = NSRect(x: 20, y: bounds.midY - 30, width: bounds.width - 40, height: 60)
        }
    }
}
