# and-mac (MacHand)

Connect an Android phone to a Mac with the kind of integration an iPhone gets. The core of MacHand is
**connected features between Android and Mac**: notification sync, clipboard sharing, and macDrop
quick share. The file explorer is one of those features, not the headline.

> Status: Phase 1 (file explorer) is built. **Phase 2 (Finder integration) is deferred. Phase 3 (connected
> features) is in progress**: notification sync (006) and clipboard sharing (007) exist; macDrop (quick share, 009) is
> built but not yet tested end to end; SMS after that. The product pivot: the Android app and the product story centre on what the two
> devices do together, not on "mirroring" the phone.

## Problem

An iPhone and a Mac just work together: a copy on one pastes on the other, a notification shows up in both
places, a file drops across in a second. An Android phone and a Mac get none of that without stitching tools
together, and each tool gets only part of it:

- **OpenMTP** — transfers work, but browsing/previewing is poor. Slow folder listing, weak or
  no thumbnails, no real preview. MTP on macOS is also flaky (macOS's own camera daemon grabs
  the device).
- **LocalSend** — transfers work, but it is a "send a file" tool, not an explorer. No browsing,
  no previews, nothing continuous.
- Notifications, clipboard and quick share are each a separate app (or missing) on Android↔Mac.

The owner's cleanup workflow shows the gap: explore and delete **on the phone**, then move the leftovers to
the Mac. The phone screen is the bottleneck. The goal is for the two devices to behave as one set: act on the
phone's stuff from the Mac, and move things between them without thinking about it.

## Product principles

1. **Connected, not mirrored.** Features are things the two devices do together (sync a notification, share a
   clipboard, drop a file). The phone's screen is never the interface; we do not present anything as a
   "mirror" of the phone.
2. **One pairing, every feature.** Pair once; each feature is a switch on top of the same trusted, encrypted
   connection. Wired and wireless are the same experience; transport is an implementation detail.
3. **Safe and private by default.** Nothing leaves the phone except to a paired Mac. Clipboard secrets are
   never shared; deletes go to a recoverable trash; moves verify before removing the original.
4. **Honest about Android limits.** Android restricts background clipboard reads and notification access.
   Say plainly what needs a tap and why, instead of pretending it is automatic.
5. **Browsing must feel local; preview without copying** (the file explorer). Opening DCIM with thousands of
   photos shows a usable grid immediately; images, video, audio and documents open instantly from the phone.
6. **Cleanup is a core use case** of the explorer: keyboard-first review, safe delete, batch moves.
7. **Feel native on macOS** (Finder-like interactions, Quick Look-style preview, drag and drop, notification
   banners) and on Android (the app is a status-and-settings surface, quiet by design).

## Scope — Phase 1: File exploration, preview, transfer (built)

### Connect
- Wireless: discover the phone automatically on the same network; one-time pairing (e.g. QR).
- Wired: USB cable, same features.
- Pairing is trusted and encrypted; a paired phone reconnects automatically.
- Clear connection state (connected / transport / speed indicator).

### Explore
- Browse the full phone storage (internal + SD card), folder tree + content view.
- Views: grid (thumbnails), list (details), and a media "timeline" view for photos/videos.
- Sort by name, date, size, type. Filter by type (images, videos, audio, docs, APKs, archives).
- Search by filename across the phone.
- Show metadata: size, dates, dimensions, duration, camera/EXIF info where available.
- Large folders (5k–50k items) must stay smooth.
- Live updates: if files change on the phone, the Mac view updates.

### Preview
- Images: all common formats incl. HEIC/HEIF, WebP, AVIF, PNG, GIF (animated), RAW/DNG.
- Video: play instantly with seeking, without copying the whole file first. Common + less
  common containers (mp4, mov, mkv, webm, 3gp, avi).
- Audio: play inline.
- Documents: PDF, text/code, Office docs, and anything macOS can Quick Look.
- Quick Look-style overlay (Space to open, arrows to move between items).

### File operations
- Copy / move phone → Mac and Mac → phone (drag and drop both ways).
- Delete (to a recoverable trash), rename, new folder, move within the phone.
- Multi-select, select-all, range select.
- Transfer queue: progress, speed, ETA, pause/resume/cancel, resumable after disconnect.
- Integrity check after transfer; "move" only deletes the source after a verified copy.
- Preserve original dates/metadata on copied files.
- Conflict handling: skip / rename / replace / apply-to-all.
- Files copied to the phone show up in the phone's gallery/apps immediately.

### Cleanup tools (Phase 1b)
- **Review mode**: full-screen, keyboard-driven cull of photos/videos
  (keep / reject / skip), then one batch action ("move kept to Mac", "trash rejected").
- Smart collections: largest files, large videos, screenshots, screen recordings,
  messaging-app media (WhatsApp, Telegram, etc.), downloads, old APKs.
- Duplicate and near-duplicate detection (exact copies, burst shots, similar photos).
- Storage breakdown view (what is using space, by folder and by type).
- "Already on Mac" marker: show which phone files have already been backed up.

## Phases and features

| Phase | Feature | Notes |
|---|---|---|
| 1 | File explorer | Built. Browse, preview, transfer, cleanup tools (scope below) |
| 2 | Finder integration | Deferred. Phone appears in Finder sidebar, browsable like a drive |
| 3 | Notification sync | Built (006). Phone notifications on the Mac, dismiss/act from the Mac; per-app rules |
| 3 | Clipboard sharing | Built (007). Mac→phone automatic; phone→Mac is one tap (Android blocks background reads) |
| 3 | macDrop (quick share) | Built (009), not yet tested end to end. Share menu on both sides; separate from clipboard's "Copy to Mac" |
| 3 | Messaging | Later. Read/reply SMS from Mac (RCS has no public API) |
| 4 | Phone screen mirror + control | Like iPhone Mirroring (the only place "mirror" is accurate) |
| 4 | Phone as webcam | Appears as a camera in every Mac app |

## Non-goals (for now)

- Windows/Linux clients.
- Cloud relay / internet connectivity — local network and USB only.
- Full backup/sync engine (one-way "already backed up" awareness is enough).
- Requiring root on the phone.

## Users and constraints

- Primary user: the owner (power user, personal use first). Play Store distribution is a later
  question.
- Must work without rooting. Needing a one-time setup step (installing a companion app,
  granting permissions) is acceptable.

## Decisions

Technical decisions live in `docs/decisions/` (one file per decision). Read the relevant one
before working on that area.

- [001 — Transport and protocol](docs/decisions/001-transport.md): companion app as server,
  Wi-Fi + adb (no USB tethering), TLS with pinned certs, HTTP/2 + Protobuf.
- [002 — Mac client stack](docs/decisions/002-mac-client-stack.md): native Swift
  (SwiftUI + AppKit), AVFoundation + libmpv fallback, GRDB cache.
- [003 — Thumbnail strategy](docs/decisions/003-thumbnails.md): phone generates, Mac caches;
  tiers T0 placeholder / T1 EXIF / T2 384px JPEG / T3 original; streamed batches.
- [004 — Android companion stack](docs/decisions/004-android-stack.md): Kotlin + Compose,
  minSdk 30, All files access, MediaStore.Files index, Ktor/Netty server, Wire protobuf.
- [005 — File ids](docs/decisions/005-file-ids.md): opaque ids; MediaStore `_id` for indexed files
  (survives rename/move), path fallback.

- [006 — Notification sync](docs/decisions/006-notifications.md) (file name and wire names keep "mirror"): NotificationListenerService on the
  phone, events over the 001 stream, actions as unary calls, 50 / 10 min queue, Mac banners and panel.
- [007 — Clipboard sharing](docs/decisions/007-clipboard.md): Mac→phone automatic, phone→Mac by share sheet /
  Quick Settings tile / button, or automatically on the owner's phone via an opt-in adb-granted READ_LOGS
  watcher (Android blocks plain background reads); no queue, secrets never shared.
- [008 — Background mode](docs/decisions/008-background-mode.md): both apps always on; Idle = menu-bar agent,
  no phone locks, one quiet stream for clipboard, chosen apps' notifications and calls; Active = full explorer
  while the window is open.
- [009 — macDrop](docs/decisions/009-macdrop.md): AirDrop-like quick send from the system share menu on
  both sides; phone → Mac is an offer on the event stream that the Mac pulls, Mac → phone reuses upload.

## Open decisions (to discuss before building)

- Finder integration approach — **deferred until Phase 2 starts**. Candidates: File Provider
  extension (leading), FSKit mount (macOS 26+, immature for network file systems), WebDAV/SMB
  share served by the phone.
- Minimum macOS version (suggested 14, see 002).
- Target test devices (phone model + Android version).
