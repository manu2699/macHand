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
        VStack(spacing: 18) {
            Spacer()
            if let phone = model.pairedDevices.first, !ui.adding {
                looking(for: phone)
            } else {
                AddPhone(cancel: model.pairedDevices.isEmpty ? nil : { ui.adding = false })
            }
            Spacer()
        }
        .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("and-mac")
    }

    @ViewBuilder private func looking(for phone: PairedDevice) -> some View {
        Image(systemName: "iphone.gen3").font(.system(size: 64)).foregroundStyle(.tint)
        if model.state == .connecting && model.error == nil {
            Text("Connecting to \(phone.name)…").font(.title2.bold())
            ProgressView().controlSize(.small)
        } else {
            Text("Looking for \(phone.name)…").font(.title2.bold())
            VStack(alignment: .leading, spacing: 8) {
                Label("Open and-mac on your phone and switch it on", systemImage: "power")
                Label("Use the same Wi-Fi on both, or plug in a cable", systemImage: "wifi")
            }.foregroundStyle(.secondary)
            if let e = model.error { Text(e).font(.callout).foregroundStyle(.orange).multilineTextAlignment(.center) }
            Text("This connects by itself as soon as the phone is found.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Try Now") { model.connect(phone) }.keyboardShortcut(.defaultAction).disabled(model.state == .connecting)
                Button("Add a Different Phone") { ui.adding = true }
                Button("Forget This Phone…") { model.forget(phone) }
            }
        }
    }
}

private struct AddPhone: View {
    @EnvironmentObject var model: AppModel
    var cancel: (() -> Void)?
    @StateObject private var ui = Toggles()

    var body: some View {
        Text("Add your Android phone").font(.title.bold())
        VStack(alignment: .leading, spacing: 12) {
            step(1, "Open **and-mac** on your phone and switch it on.")
            step(2, "Tap **Connect a Mac**. A square code appears.")
            step(3, "Click **Scan Code** here and show the phone to this Mac’s camera.")
        }
        if ui.scanning {
            CodeScanner { text in
                guard text.hasPrefix("andmac://") else { return }
                ui.scanning = false
                model.payloadText = text
                model.pair()
            }
            .frame(width: 360, height: 270).clipShape(RoundedRectangle(cornerRadius: 12))
        }
        if model.state == .connecting {
            ProgressView("Adding your phone…").controlSize(.small)
        } else {
            HStack {
                Button(ui.scanning ? "Stop Camera" : "Scan Code") { ui.scanning.toggle() }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                if let cancel { Button("Cancel", action: cancel).controlSize(.large) }
            }
        }
        if let e = model.error { Text(e).foregroundStyle(.orange).multilineTextAlignment(.center) }
        DisclosureGroup("No camera? Paste the code instead", isExpanded: $ui.pasting) {
            HStack {
                TextField("On the phone, tap Copy code, then paste it here", text: $model.payloadText)
                    .textFieldStyle(.roundedBorder)
                Button("Paste") { model.payloadText = NSPasteboard.general.string(forType: .string) ?? model.payloadText }
                Button("Add") { model.pair() }.disabled(model.payloadText.isEmpty || model.state == .connecting)
            }.padding(.top, 6)
        }.frame(maxWidth: 460).font(.callout)
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Text("\(n)").font(.callout.bold()).frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor)).foregroundStyle(.white)
            Text(text)
        }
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
            layer?.backgroundColor = NSColor.black.cgColor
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
