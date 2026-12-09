# and-mac

Connect an Android phone to a Mac with the kind of integration an iPhone gets — starting with a
genuinely good file explorer, then growing into continuity-style features.

> Status: Phase 1 is built. **Phase 2 (Finder integration) is deferred. Phase 3 is in progress**, in this
> order: notifications mirror (see 006), then clipboard, then SMS.

## Problem

Existing tools each get half of it right:

- **OpenMTP** — transfers work, but browsing/previewing is poor. Slow folder listing, weak or
  no thumbnails, no real preview. MTP on macOS is also flaky (macOS's own camera daemon grabs
  the device).
- **LocalSend** — transfers work, but it is a "send a file" tool, not an explorer. No browsing,
  no previews.

Because of this, the owner's real cleanup workflow today is:
explore and delete **on the phone** → then move the leftovers to the Mac. The phone screen is the
bottleneck. The goal is to do the whole review-delete-move loop **from the Mac**.

## Product principles

1. **Browsing must feel local.** Opening DCIM with thousands of photos should show a usable grid
   immediately, never a spinner.
2. **Preview everything without copying first.** Images, video, audio, documents — open
   instantly from the phone.
3. **Cleanup is the core use case**, not an afterthought. Keyboard-first review, safe delete,
   batch moves.
4. **Safe by default.** Deletes go to a recoverable trash; moves verify before removing the
   original.
5. **Wired and wireless are the same experience.** Transport is an implementation detail to the
   user.
6. **Feel native on macOS** (Finder-like interactions, Quick Look-style preview, drag and drop).

## Scope — Phase 1: File exploration, preview, transfer (current focus)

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

## Later phases (not now)

| Phase | Feature | Notes |
|---|---|---|
| 2 | Finder integration | Phone appears in Finder sidebar, browsable like a drive |
| 3 | Clipboard sharing | Both directions; Android restricts background clipboard access |
| 3 | Notifications mirror | See/dismiss phone notifications on Mac |
| 3 | Messaging | Read/reply SMS from Mac (RCS has no public API) |
| 4 | Phone screen mirror + control | Like iPhone Mirroring |
| 4 | Phone as webcam | Appears as a camera in every Mac app |
| 4 | Quick share | Send a file/link instantly from either side |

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

- [006 — Notifications mirror](docs/decisions/006-notifications.md): NotificationListenerService on the
  phone, events over the 001 stream, actions as unary calls, 50 / 10 min queue, Mac banners and panel.
- [007 — Clipboard sharing](docs/decisions/007-clipboard.md): Mac → phone automatic, phone → Mac by an
  explicit act (share sheet, Quick Settings tile, button), no queue, sensitive clips never shared.
- [008 — Background mode](docs/decisions/008-background-mode.md): both apps always on; Idle = menu-bar agent,
  no phone locks, one quiet stream for clipboard, chosen apps' notifications and calls; Active = full explorer
  while the window is open.

## Open decisions (to discuss before building)

- Finder integration approach — **deferred until Phase 2 starts**. Candidates: File Provider
  extension (leading), FSKit mount (macOS 26+, immature for network file systems), WebDAV/SMB
  share served by the phone.
- Minimum macOS version (suggested 14, see 002).
- Target test devices (phone model + Android version).
