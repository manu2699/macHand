# 003 — Thumbnail strategy

- **Status:** Accepted
- **Date:** 2026-12-04
- **Scope:** How thumbnails are produced, transferred, cached, and scheduled for the browse grid,
  review mode, and previews.

## Context

Opening a folder like DCIM with 5k–50k photos must feel local: a usable grid immediately, smooth
scrolling, no long-lived blank cells. The phone must not overheat or drain while doing it.

Generating thumbnails on the Mac would require pulling originals first (5k × ~4 MB ≈ 20 GB).
Generating on the phone costs roughly 5k × ~20 KB ≈ 100 MB over the wire.

## Targets (to validate in P0)

- First screen of thumbnails: ≲ 300 ms after folder open when cached; ≲ 1 s cold.
- Scrolling: no visible stall on the main thread; blank cells resolve within a few hundred ms.
- Phone: bounded CPU, throttled when hot or on low battery.

## Decision

**The phone generates; the Mac caches aggressively. Each thumbnail crosses the wire once.**

### Quality tiers

| Tier | Content | Phone cost | Used for |
|---|---|---|---|
| **T0 placeholder** | Correct-aspect grey box from listing metadata (width, height, orientation) | None | Instant layout on folder open |
| **T1 micro** | Embedded EXIF/HEIF thumbnail (~160–320 px), sent as raw bytes | Disk read only, no decode | First paint and fast scrolling |
| **T2 grid** | 384 px long edge, JPEG quality ~75 (~15–25 KB) | Decode + resize + encode unless cached | Visible cells, prefetch, folder warm-up |
| **T3 full** | Original file, decoded on the Mac (ImageIO) | Network only | Review mode, Quick Look; ±2–3 neighbours prefetched |

- JPEG over WebP for T2: fast encode on Android, fast decode on Mac.
- T1 is often 4:3 with black bars and needs orientation applied; the Mac crops/rotates using
  listing metadata.

### Phone side

**T2 source, cheapest first:**
1. Own cache of ready-to-send JPEG bytes. LRU, **default cap ~300 MB, user-configurable**.
2. Android's MediaProvider thumbnail cache via `ContentResolver.loadThumbnail(uri, size)`
   (often already populated by Gallery/Photos).
3. Decode ourselves at reduced resolution (`ImageDecoder` target size / `inSampleSize`).

**Non-image types:**

| Type | Source | Notes |
|---|---|---|
| Video | MediaProvider cached frame | Direct frame extraction (`MediaMetadataRetriever`) is expensive: max 1–2 concurrent |
| PDF | First page via `PdfRenderer` | Cheap |
| APK | App icon from the package archive | Useful for old-APK cleanup |
| Audio | Embedded album art | |
| Everything else | None requested | Mac shows the system icon for the file type |

**Scheduling:**
- Priority queue: visible > next screen > rest of open folder > background warm-up.
- Cached items are answered immediately; generation happens in parallel; replies go out in
  completion order.
- Workers: ~`min(cores / 2, 4)` for images, 1–2 for video.
- Stale work for scrolled-past cells is cancelled.
- Throttle/pause background work on elevated thermal status or battery < 20% while not charging.

### Wire format

- `POST /thumbs` with `[{id, size, priority}]`.
- Response is a stream of length-prefixed frames `{id, format, bytes}` in **completion order**.
- One stream per viewport batch; the Mac cancels a batch by closing its stream.
- Listing entries (from MediaStore, one query) carry: width, height, orientation, duration, MIME,
  modified time, size, `thumbVersion` (hash of mtime + size), and whether an embedded thumbnail
  exists. `thumbVersion` lets the Mac validate its cache without asking the phone.

### Mac side

- Memory cache of decoded images, bounded by cost.
- Disk cache of JPEG files, indexed in SQLite (GRDB) by
  `(deviceId, fileId, thumbVersion, size)`. LRU, **default cap ~2 GB**.
- Decode off the main thread.
- Prefetch 1–2 screens ahead in the scroll direction (`NSCollectionViewPrefetching`).
- Velocity-aware loading: during fast/scrollbar scrolling request T1 only (or nothing); request
  T2 when scrolling settles.
- **Folder warm-up: on.** After visible cells are done, fetch T2 for the whole open folder at low
  priority (≈100 MB for 5k photos), subject to the phone's throttling rules.
- Review mode streams T3 originals with ±2–3 neighbour prefetch.

## Deferred (not v1)

- Overnight warm-up: phone pre-generates T2 for all media while charging and idle.
- ThumbHash (~25 bytes per file) in listings for a blurred preview before any thumbnail arrives.
- Video hover-scrub frame strips, fetched on hover.

## Consequences

- Phone needs a small persistent cache and a priority scheduler with cancellation.
- Listing payload grows slightly to carry layout and cache-validation metadata.
- Thumbnail quality on first paint is low (T1) by design; T2 replaces it within moments.

## Open

- Actual decode timings (JPEG vs HEIC) and MediaProvider cache hit rate on the test device.
