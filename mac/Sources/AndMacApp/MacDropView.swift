import SwiftUI
import AppKit
import AndMacCore

/// The macDrop item of the sidebar (009): quick guide, the Received folder, and what moved lately (names and times only).
struct MacDropView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var drop: MacDrop
    @AppStorage(Prefs.dropFolder) private var dropFolder = Prefs.downloads
    @AppStorage("macDropGuideOpen") private var guideOpen = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DisclosureGroup(isExpanded: $guideOpen) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("**From your Mac:** choose Share, then macHand, in Finder or any app. Files, text and links all work.")
                        Text("**From your phone:** tap Share, then your Mac in the top row (or “Send to Mac”).")
                        Text("Files from the phone are saved in the folder below; text goes to the clipboard; links show a banner. If the phone is away, items wait up to 15 minutes.")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .font(Theme.Font.body).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                } label: {
                    Text("Quick guide").font(Theme.Font.bodyStrong).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accentChip))
                .padding(.horizontal, 20).padding(.top, 14)

                header("RECEIVED FOLDER")
                HStack(spacing: Space.s) {
                    Image(nsImage: NSWorkspace.shared.icon(for: .folder)).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                    Text(FileManager.default.displayName(atPath: dropFolder)).lineLimit(1).truncationMode(.middle).help(dropFolder)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: dropFolder)) }.buttonStyle(BorderedChrome())
                    Button("Choose…") { choose() }.buttonStyle(BorderedChrome())
                }
                .font(Theme.Font.body).padding(.horizontal, 20)

                HStack {
                    Text("RECENT · LAST 50").font(Theme.Font.section).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button("Clear history") { drop.clearHistory() }.buttonStyle(BorderedChrome()).disabled(drop.history.isEmpty)
                }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 4)

                if drop.history.isEmpty {
                    Text("Nothing sent or received yet.").font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                } else {
                    ForEach(drop.history) { row($0) }
                }
            }
            .padding(.bottom, 20)
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(Theme.Font.section).foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 6)
    }

    private func row(_ e: MacDrop.Entry) -> some View {
        let canReveal = e.fromPhone && e.path.map { FileManager.default.fileExists(atPath: $0) } == true
        // Links keep their address as the name; older entries said only "Link".
        let link = e.kind == "link" ? URL(string: e.name).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil } : nil
        let hint = canReveal ? " · click to reveal" : link != nil ? " · click to open" : ""
        return Button {
            if let link { NSWorkspace.shared.open(link) }
            else if canReveal, let p = e.path { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: e.kind == "link" ? "link" : e.fromPhone ? "arrow.down.circle" : "arrow.up.circle")
                    .foregroundStyle(Theme.accent).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.name).font(Theme.Font.body).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    Text("\(e.fromPhone ? "From" : "To") \(model.deviceName) · \(e.at.formatted(.relative(presentation: .named)))\(hint)")
                        .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Text(label(e.state)).font(Theme.Font.caption)
                    .foregroundStyle(e.state == .failed ? Tint.error : Theme.textSecondary)
            }
            .padding(.horizontal, 20).frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!canReveal && link == nil)
    }

    private func label(_ s: MacDrop.Entry.State) -> String {
        switch s { case .waiting: "Waiting"; case .sent: "Sent"; case .received: "Received"; case .failed: "Failed" }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: dropFolder); panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { dropFolder = url.path }
    }
}
