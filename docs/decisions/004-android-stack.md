# 004 — Android companion app stack

- **Status:** Accepted
- **Date:** 2026-12-04
- **Scope:** Language, minimum OS, storage access, indexing, delete/trash, server, serialization,
  uploads, lifecycle, and distribution for the Android companion app.

## Context

The companion app runs the server (see 001), generates thumbnails (see 003), and must expose the
whole shared storage, including non-media files, for a full file explorer and cleanup tools. Its
own UI is small: pairing, status, permissions, settings.

## Decision

### Language and UI
- **Kotlin + Jetpack Compose.**
- Coroutines/Flow for concurrency; Room for local persistence; light DI (Koin or manual). No heavy
  framework.

### Minimum OS: Android 11 (API 30); target the latest API

| Capability | Min API | Effect |
|---|---|---|
| `MANAGE_EXTERNAL_STORAGE` (All files access) | 30 | Required → sets minSdk |
| MediaStore trash (`IS_TRASHED`, `createTrashRequest`) | 30 | Required |
| `ContentResolver.loadThumbnail` | 29 | Covered |
| `MANAGE_MEDIA` (trash/delete media without per-batch prompt) | 31 | Android 12+ gets the prompt-free path |
| Self-managed `CompanionDeviceManager` association | 33 | Android 13+ gets background-start privileges |

### Storage access: `MANAGE_EXTERNAL_STORAGE`
- Full shared storage via the regular file API: DCIM, Download, `Android/media` (WhatsApp,
  Telegram, etc.), everything.
- Rejected: MediaStore-only + Storage Access Framework. Cannot select the storage root or
  Download on Android 11+, and handles non-media files poorly.
- Play Store: permitted for file-management apps; requires the All files access declaration.
- `Android/data` and `Android/obb` stay inaccessible. Possible later via optional Shizuku support.

### Indexing and change detection
- **Primary index:** `MediaStore.Files` (external volume). With All files access it lists every
  shared-storage file with size, modified time, and MIME type — used for listings, search, and
  "largest files".
- **Fallback:** direct directory walk for anything MediaStore does not index (e.g. `.nomedia`
  folders), pending P0 verification.
- **Own Room DB** only for data Android does not keep: content hash (xxHash) and perceptual hash
  for duplicate detection, computed lazily in the background.
- **Change events:**
  - `ContentObserver` on MediaStore for library-wide changes (coarse).
  - `FileObserver` only on directories currently open on the Mac (inotify watch limits).
  - Both feed the event stream (001, layer 6).

### Delete and trash
- **Media files:** MediaStore trash (`IS_TRASHED`, 30-day auto-purge, restorable from the
  phone's Files app).
  - Android 12+: `MANAGE_MEDIA` → no confirmation prompt.
  - Android 11: one on-phone confirmation dialog per batch.
- **Non-media files:** app-managed trash at `/.andmac-trash/` with a manifest of original paths,
  restore support, and 30-day purge.
- **Permanent delete / Empty:** only for items already in either trash, always confirmed on the Mac. Samsung
  Gallery's own bin (`.trash-storage/`, `Android/.Trash/`) is never listed or touched
  (see `docs/research/android-trash.md`).

### HTTP server: Ktor, Netty engine, Conscrypt
- Ktor CIO does not support HTTP/2 as a server; Netty does, using Conscrypt for TLS + ALPN on
  Android.
- Range support via Ktor's PartialContent plugin (video seeking, resumable downloads).
- **Fallback if HTTP/2 + TLS is unreliable on Android:** HTTP/1.1 with 6–8 keep-alive
  connections. The streamed thumbnail batches (003) work unchanged; 001 would be amended.

### Protobuf: Wire (Square)
- Idiomatic Kotlin, small runtime. Mac uses `swift-protobuf`; both generate from the same
  `.proto` files.

### Uploads (Mac → phone)
- Write to a temp file → rename into place → `MediaScannerConnection.scanFile` so gallery apps
  see it immediately.
- Modified-time preservation may be ignored on Android 11+ FUSE storage; photos still carry their
  capture date in EXIF.

### Background lifecycle (extends 001)
- `connectedDevice` foreground service; companion-device association with the Mac; on-demand
  start (trusted Wi-Fi, USB, Quick Settings tile, app open); idle-timeout stop.
- Companion association provides the battery-optimization exemption, avoiding the Play-restricted
  `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`.
- OEM background killers (Xiaomi, Samsung, Oppo, etc.): in-app per-manufacturer setup guide.

### Distribution
- Sideload first (APK via GitHub Releases).
- Play Store later, with the All files access declaration. F-Droid optional.

## Consequences

- Android 10 and older are unsupported.
- Android 11 users see an on-phone confirmation for media deletes.
- Netty + Conscrypt add a few MB to the APK.
- Two trash mechanisms (system for media, app-managed for other files) must be presented as one
  trash on the Mac.

## To verify in P0

1. Ktor + Netty + HTTP/2 over TLS on a real device.
2. `MediaStore.Files` covers all files, including `.nomedia` folders.
3. Trashing other apps' media without a prompt: All files access alone vs. `MANAGE_MEDIA`.
4. Setting modified time on Android 11+ storage.
5. Self-managed companion association on Android 13+.

## Open

- Test device and Android version.
- Optional Shizuku integration (`Android/data` access, privileged operations).
