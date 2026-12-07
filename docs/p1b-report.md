# P1b report: faster browsing, preview, copy, trash, upload

Date: 2026-12-07. Measured on SM-S911B (Android 17) over Wi-Fi (2.4 GHz 802.11n, link 58–65 Mbps) and adb,
release builds. Nothing pushed.

## Done

| Item | Commit |
|---|---|
| 0. Decision 005 listed in `CLAUDE.md` | `53b7aef` |
| 1. First screen from the index, bounded image memory, cross-batch thumbnail priority | `e64dd38` |
| Periodic HTTP/2 flush (Ktor stall found during item 2) | `9b3c6b0` |
| 2. Preview overlay | `5574e0f` |
| 3. Phone → Mac copy | `9d693ab` |
| 4. Trash and Mac → phone upload | `60e9fc7` |

Tests: 29/29 Mac, phone-side JVM tests all pass.

## Item 1: performance (DCIM/Camera, 4,036 items)

| Measure | Before | After |
|---|---|---|
| First screen filled, cold Mac cache | 4.7 s (P1a: 5.8 s) | 0.68 s; 0.48 s with the phone thumb cache also cleared |
| Peak decoded images | up to 542 MB total footprint (P1a) | 256 MB (cap); total footprint 305–339 MB |
| Visible cells filled after a fast scroll | over 30 s (timed out) | 0.16 s; 1.0 s with cold phone cache |
| Late frames, fast scroll | 105 / 1,007 | 2 / 1,182 |

- Listing: provisional first page in 216–303 ms, full listing 0.9–1.6 s. The very first listing after a server
  start took 1.35 s to the early page (cold MediaProvider query), over the 1 s target.
- Causes fixed: Core Animation kept a second copy of every bitmap (now IOSurface-backed); the phone's thumbnail
  cache listed its directory on every write (235 ms → 1 ms per write).
- Loader cancel/priority unit tests with a fake source are in `LoaderTests.swift`.

## Item 2: preview

Space opens, arrows move, Esc closes (checked with synthetic key events and window snapshots, not by a person).

| Video, 1,983 MB 720p mp4 | adb | Wi-Fi |
|---|---|---|
| First frame (3 runs) | 864 / 251 / 350 ms | 823 / 521 / 422 ms |
| Exact seek to frame | 131–321 ms | 359–884 ms |
| Playing again after seek | 196–707 ms | 441–1251 ms |

One run at the end of P1b, just after large uploads, was slower (adb seeks 429–1042 ms to frame). It did not
recur: A/B/A afterwards gave 162–333 ms both with and without item 4's receive-window change.

Time to ready in the app over Wi-Fi: HEIC 972 ms first, neighbours prefetched 5–68 ms (animated WebP, GIF,
WebP, DNG), video 423 ms, mp3 208 ms, m4a 454 ms, PDF 187 ms, docx 199 ms, text 154 ms.

- Video and audio use `AVAssetResourceLoaderDelegate` (001), reading 384 KB slices.
- libmpv was not added: the phone has no mkv, webm, avi, 3gp or avif files.
- `.opus` (12,017 files, Ogg container) plays: preview ready in 377 ms.
- Not verified: a still WebP (the sample was animated).

## Item 3: phone → Mac copy

| 417 MB video | Throughput |
|---|---|
| adb | 38.1 MB/s (10.9 s) |
| Wi-Fi | 3.4 MB/s (123.6 s) |

- SHA-256 matched the phone's own `sha256sum` on every checked copy (417 MB and 1,983 MB).
- Phone server killed mid-copy and restarted: waited, continued from byte 434 MB, finished, hash matched.
- Mac process killed mid-copy: next run continued from byte 123,256,823.
- Modification time kept to the millisecond. "Copy to…" and the keep both / skip / replace prompt checked in
  the app.
- Not verified: the drag gesture to Finder. The file-promise code path it calls was run from a dev hook and
  wrote the file.

## Item 4: trash and upload

**004 check 3: All files access alone moves another app's media to the MediaStore trash with no prompt.**
`MANAGE_MEDIA` is not declared or granted. Seen with shell-owned image files, plus video and audio; one
device. 004's "Android 12+: `MANAGE_MEDIA`" line can be dropped if that holds elsewhere.

**004 check 4: modification time is honoured** on uploaded files (file and MediaStore `date_modified`).

Verified on the phone, only on files created for the test:
- Media → system trash; document → `.andmac-trash/` with manifest; both listed together and restored with size
  and mtime intact.
- Restore onto a taken name gives `name (1)` and does not overwrite.
- Upload appears in MediaStore at once (`is_pending=0`); keep both, skip, replace (old file goes to trash).
- 600 MB upload with the server killed midway: resumed, SHA-256 matched, no partial file left.
- Upload throughput: adb 20–21 MB/s (200 MB), Wi-Fi 3.8 MB/s (100 MB).
- App: ⌘⌫ with the Undo notice, trash sheet, upload with the list refreshing.

Not verified: drag from Finder onto the grid (same dev-hook caveat), the Undo and Restore buttons themselves
(the calls behind them were run from the probe), 30-day purge on the device (unit test only), SD card (none),
Android 11, restoring from the phone's own Files app.

## Deviations and additions

- 002 says `QLPreviewPanel`; the overlay embeds `QLPreviewView`. PDF uses PDFKit.
- Protocol additions: `ListDirPage.provisional`, `POST /hash`, `/trash*`, `/upload`. 001 has no upload status
  codes; the server answers `202` + `Upload-Offset` until complete.
- Two workarounds inside Netty because Ktor 3.0.3 has no settings for them (`MutualTls.kt`): a flush every
  25 ms (responses could stay unsent ~15 s), and a 2 MB HTTP/2 receive window (uploads ran at 8 MB/s with the
  64 KB default).
- Listings hide `.trashed-*`, `.andmac-trash` and half-received uploads.
- Samsung Gallery's own bin (`.trash-storage/`) is left out of the trash list: restoring those through
  MediaStore may leave them in a hidden folder. Files deleted in Gallery must be restored in Gallery.

## Not built

Folder copy, upload and delete (files only; the app says so); "Move" (copy then delete); emptying the trash.

## Open questions

1. Should folders be deletable? Moving a media folder into the app trash would bypass the system trash 004
   asks for; trashing each file would leave empty folders.
2. `adb push`ed files stay `is_pending` and invisible to MediaStore queries; deleting one uses the app trash.
   Normal camera and app files are not affected.
