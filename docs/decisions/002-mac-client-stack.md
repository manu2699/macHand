# 002 — Mac client stack

- **Status:** Accepted
- **Date:** 2026-12-04
- **Scope:** Language, UI framework, and system frameworks for the macOS client.

## Context

The product goal is iPhone-level integration on the Mac. Phase 1 (browse, preview, cleanup) is
UI-heavy and could be built with any stack. Nearly every later feature is a macOS-only API:

- Quick Look previews
- File promises (drag a phone file to Finder; download happens on drop)
- File Provider extension (phone in the Finder sidebar, Phase 2)
- Camera extension (phone as webcam, Phase 4)
- Hardware video decode for low-latency screen mirroring (Phase 4)

Windows/Linux clients are a non-goal (see CLAUDE.md).

## Options considered

| Option | Verdict |
|---|---|
| **Native Swift (SwiftUI + AppKit)** | **Chosen.** Direct access to every macOS API in the roadmap; smallest footprint; one language for app and extensions. |
| Tauri (Rust + WKWebView) | Strong for the Phase 1 UI and the network layer, but Quick Look, file promises, File Provider, and camera extension all need Swift anyway → three languages (web, Rust, Swift) plus bridges. mkv playback and RAW previews also need native code. |
| Electron | Heavier than Tauri with the same native gaps. |
| Flutter desktop | Good grid performance and mkv via media_kit, but same native gaps and non-native feel. |
| Kotlin Multiplatform core + SwiftUI | Shares client logic with Android, but the shared Protobuf schema already removes most drift; extra build complexity not worth it. |
| Rust core (UniFFI) + Swift UI | Revisit only if a Windows client becomes a goal. |

## Decision

Native macOS app in **Swift**.

| Concern | Choice |
|---|---|
| App shell, settings, sidebar, inspectors | SwiftUI |
| Large thumbnail grid (5k–50k items), list view | AppKit `NSCollectionView` / `NSTableView`, hosted in SwiftUI |
| Networking | `URLSession` (HTTP/2) + Network.framework (`NWBrowser` for Bonjour, TLS options with a custom pinning verify block) |
| Protocol types | `swift-protobuf`, generated from the shared `.proto` |
| Local cache (metadata, thumbnail index, transfer queue state) | SQLite via GRDB; thumbnails as files on disk |
| Image decode (HEIC, RAW/DNG, everything else) | ImageIO |
| Video / audio | AVFoundation (`AVPlayer`) via a resource loader or loopback proxy for self-signed TLS; **libmpv** fallback for mkv/webm/avi |
| PDF | PDFKit |
| Other documents | Quick Look (`QLPreviewPanel`) on a cached temp copy |
| Drag out to Finder | `NSFilePromiseProvider` |
| Concurrency | Swift structured concurrency (async/await, actors) |
| Phase 2: Finder integration | File Provider extension (`NSFileProviderReplicatedExtension`) |
| Phase 4: webcam | CoreMediaIO Camera Extension |
| Phase 4: mirroring | VideoToolbox hardware decode |

## Consequences

- Single Xcode project holds the app and all future extensions; one language end to end on Mac.
- No Windows/Linux reuse of the client. Accepted: non-goal.
- AppKit is needed in places (grid, drag and drop, Quick Look panel) where SwiftUI is not enough;
  keep those as wrapped components.
- libmpv adds an LGPL/GPL dependency for the fallback player; check licensing before
  distribution.

## Open

- Minimum macOS version (suggested: macOS 14, for the Observation framework and recent SwiftUI).
- Distribution: Developer ID + notarization outside the Mac App Store looks likely, because the
  app bundles and runs `adb` (see 001). Confirm before release work.
