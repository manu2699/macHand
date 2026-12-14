import AppKit
import UniformTypeIdentifiers
import MacDropShared

/// "MacHands" in every app's Share menu (009). It collects what was shared, writes anything that is not already a
/// file into this extension's temp folder, and wakes the app with `machand://drop?...`; the app does the sending
/// (the extension is sandboxed and gone in seconds, a transfer is neither).
@objc(ShareViewController)
final class ShareViewController: NSViewController {
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        Task { @MainActor in
            do {
                let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
                let batch = DropBatch(items: try await Self.items(from: providers))
                guard !batch.items.isEmpty else { throw DropBatch.Failure.nothing }
                guard NSWorkspace.shared.open(try batch.url()) else { throw CocoaError(.fileNoSuchFile) }
                extensionContext?.completeRequest(returningItems: nil)
            } catch {
                extensionContext?.cancelRequest(withError: error)
            }
        }
    }

    private static func items(from providers: [NSItemProvider]) async throws -> [DropBatch.Item] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("macdrop-\(UUID().uuidString)")
        var items: [DropBatch.Item] = []
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = try await url(p, UTType.fileURL), url.isFileURL {
                items.append(.init(kind: .file, value: url.path))
            } else if p.hasItemConformingToTypeIdentifier(UTType.url.identifier), let url = try await url(p, UTType.url) {
                items.append(url.isFileURL ? .init(kind: .file, value: url.path) : .init(kind: .link, value: url.absoluteString))
            } else if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                      let text = try await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appendingPathComponent("text-\(items.count).txt")
                try text.write(to: file, atomically: true, encoding: .utf8)
                items.append(.init(kind: .text, value: file.path, temporary: true))
            } else if let type = p.registeredTypeIdentifiers.compactMap({ UTType($0) }).first(where: { $0.conforms(to: .data) }) {
                // A screenshot or an image from the share sheet: the temp file the system gives is deleted when
                // the handler returns, so it is copied now.
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let copy = try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
                    _ = p.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                        guard let url else { return c.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                        let to = folder.appendingPathComponent(url.lastPathComponent)
                        do { try FileManager.default.copyItem(at: url, to: to); c.resume(returning: to) }
                        catch { c.resume(throwing: error) }
                    }
                }
                items.append(.init(kind: .file, value: copy.path, temporary: true))
            }
        }
        return items
    }

    private static func url(_ p: NSItemProvider, _ type: UTType) async throws -> URL? {
        switch try await p.loadItem(forTypeIdentifier: type.identifier) {
        case let u as URL: return u
        case let d as Data: return URL(dataRepresentation: d, relativeTo: nil)
        case let s as String: return URL(string: s)
        default: return nil
        }
    }
}
