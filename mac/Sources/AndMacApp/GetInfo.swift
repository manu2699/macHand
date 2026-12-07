import SwiftUI
import AppKit
import AndMacCore

/// ⌘I: a small floating window per item, laid out like Finder's Get Info.
@MainActor
enum InfoPanel {
    private static var open: [String: NSPanel] = [:]

    static func show(_ e: FileEntry, model: AppModel) {
        if let panel = open[e.id], panel.isVisible { return panel.makeKeyAndOrderFront(nil) }
        let volume = model.volumes.first { $0.rootPath == e.id }
        var rows: [(String, String)] = [("Kind", volume != nil ? "Phone storage" : FileIcon.kind(of: e))]
        if let volume, volume.totalBytes > 0 {
            rows.append(("Capacity", Format.bytes(volume.totalBytes)))
            rows.append(("Available", Format.bytes(volume.freeBytes)))
        }
        // A search result is somewhere else than the folder on screen.
        let place = e.parent.isEmpty ? model.crumbs.map(\.name).joined(separator: " ▸ ") : model.place(of: e)
        if e.kind != .directory {
            rows.append(("Size", "\(Format.bytes(e.size)) (\(e.size.formatted()) bytes)"))
        }
        if volume == nil {
            rows.append(("Where", place))
        }
        if e.modifiedMs > 0 { rows.append(("Modified", Format.date(ms: e.modifiedMs))) }
        if let size = PreviewOverlay.dimensions(e) { rows.append(("Dimensions", size)) }
        if e.durationMs > 0 { rows.append(("Duration", Format.clock(ms: e.durationMs))) }
        if e.kind != .directory { rows.append(("On this Mac", model.isOnMac(e) ? "Yes" : "Not copied")) }
        let thumb = model.image(for: e.id)

        let details = InfoRows(rows)
        let view = InfoView(name: e.name, icon: FileIcon.image(for: e), thumbnail: thumb, details: details)
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "\(e.name) Info"
        panel.contentViewController = NSHostingController(rootView: view)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false     // like Finder: it stays while you work elsewhere
        panel.setContentSize(panel.contentViewController!.view.fittingSize)
        panel.center()
        let offset = CGFloat(open.values.filter(\.isVisible).count) * Space.xl
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX + offset, y: panel.frame.minY - offset))
        open[e.id] = panel
        panel.makeKeyAndOrderFront(nil)

        // The phone reads the file (or adds up the folder) while the window is already there.
        guard volume == nil, e.kind == .directory || [.image, .video, .audio].contains(e.kind) else { return }
        Task { [weak panel] in
            await model.fetchInfo([e])
            guard let info = model.knownInfo(e), let panel else { return }
            var rows = details.rows
            for row in AppModel.infoRows(info, for: e) {
                if let i = rows.firstIndex(where: { $0.0 == row.0 }) { rows[i] = row } else { rows.append(row) }
            }
            details.rows = rows
            // Grow downwards, so the title stays where it is.
            panel.layoutIfNeeded()
            let top = panel.frame.maxY
            panel.setContentSize(panel.contentViewController!.view.fittingSize)
            panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
        }
    }
}

private final class InfoRows: ObservableObject {
    @Published var rows: [(String, String)]
    init(_ rows: [(String, String)]) { self.rows = rows }
}

private struct InfoView: View {
    let name: String
    let icon: NSImage
    let thumbnail: IOSurface?
    @ObservedObject var details: InfoRows

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.m) {
                Group {
                    if let thumbnail { SurfaceView(surface: thumbnail) }
                    else { Image(nsImage: icon).resizable() }
                }
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
                Text(name).font(.headline).textSelection(.enabled).lineLimit(3)
            }
            Divider()
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.s, verticalSpacing: Space.xs) {
                ForEach(details.rows, id: \.0) { row in
                    GridRow {
                        Text("\(row.0):").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        Text(row.1).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.subheadline)
        }
        .padding(Space.l)
        .frame(width: 320, alignment: .leading)
    }

    private struct SurfaceView: NSViewRepresentable {
        let surface: IOSurface
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            view.wantsLayer = true
            view.layer?.contentsGravity = .resizeAspect
            view.layer?.contents = surface
            return view
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}
