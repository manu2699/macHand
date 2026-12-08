# P1d report: cleanup tools and the last Phase 1 gaps

All six items are built and committed on `main`, not pushed. They were checked against the JVM dev server, then on
the S23 (Android 17) over Wi-Fi on 2026-12-08, which found the near-duplicate matching badly wrong on a real
library; fixed. 48 server tests and 66 Mac tests pass.

## Built

| Item | Commit | What it does |
|---|---|---|
| Already on Mac | `cb4ffb8` | Each verified download is recorded per phone (file id, size, date, SHA-256, Mac path) in the transfer database. The mark survives Clear and relaunch. It needs the Mac copy to still be there: same size, and the same date or the same bytes. |
| Storage breakdown | `de6d7d5` | New `/storage` endpoint. Sidebar → Storage: space by type, then what is directly in a folder, largest first, with drill-down. Updates while the phone adds up. |
| Smart collections | `de6d7d5` | Largest Files, Large Videos, Screenshots, Screen Recordings, Messaging Media, Downloads, Old APKs. `/search` gained filters for minimum size, age and folder name: media index first, then a walk. |
| Review mode | `6d94e89` | ⇧⌘R, full screen. K keep, X reject, Space skip, ← → look, U or ⌘Z undo, Return for the batch actions. Move kept to Mac (original trashed only after the verified copy) and trash rejected. |
| Duplicates | `af47cdf`, `9c4f6ea` | Exact: same size, then SHA-256, six files at a time. Near: perceptual hash of the grid thumbnail and the same shape, looser for shots the camera timed within 10 s; every pair in a group must match; stickers are skipped. Suggested keeper per group; only exact copies are ticked in advance; a group with every file ticked is left alone. |
| Video fallback | `72542bd` | Not libmpv, see below. A file macOS cannot play says so, with Open in VLC / IINA and Choose App. |
| Old phone app | `ad913c5` | Storage, collections and duplicate scan ask for an update instead of running. An old app ignores the new filters, so "Screenshots" would have listed every picture as a screenshot. |

Storage and collections share one commit because they share the protocol and server changes.

## Validated on the dev server

With made-up fixtures, driving the app with `ANDMAC_DRIVE`.

| Item | What was checked |
|---|---|
| Already on Mac | Save two files, mark shown, Clear, relaunch: still marked. Unit test also covers a touched, edited and deleted copy. |
| Storage | Totals at the root and in DCIM; screenshot of the view. Server test for folder and type sums. |
| Collections | Each of the seven returns the expected files; Largest Files screenshot with the Where column. Server test for the filters. |
| Review | Keys keep, reject, skip and undo; Return; move kept copied the file and then trashed it; trash rejected trashed two. |
| Duplicates | Found two exact pairs, a three-shot burst and a half-size WhatsApp copy, with nothing else. Trashing removed exactly the two ticked files. |
| Video fallback | A broken `.mkv` shows the panel; Return opened VLC (logged, not launched). A real H.264 `.mp4` still plays. |

## On the phone

Real files were only read. Trash and move tests used a folder of made-up files uploaded for the purpose, since
removed; its Trash entries were deleted by exact id and the 22 other Trash items were left as they were.

| What | Result |
|---|---|
| Storage | 49,371 files, 57 GB. First figures after 3.8 s, complete after 19 s. DCIM, Pictures, Movies, Download and Documents counts equal the filesystem's. `Android/data` is closed to apps, so it is not counted. |
| Collections | All seven complete in 5–6 s, first results within 0.5 s. Largest 215, Large Videos 97, Screenshots 73, Screen Recordings 2, Messaging 25,257, Downloads 106, Old APKs 0. Largest, Screenshots, Screen Recordings, Downloads and APKs agree with a count over adb (leaving out `Android/data` and Samsung's own trash). |
| Duplicates, whole phone | 32,952 files listed in 6 s. 4,786 shared a size: 221 s to read one at a time, 39 s six at a time. 170 exact groups, 170 MB spare. First scan 7 minutes, of which about 3 fetching 12,500 thumbnails; about 2 minutes once they are cached. |
| Near duplicates | First scan: one group of 1,822 pictures. After the fix: about 1,070 groups, 2,460 pictures, largest 13. |
| Test folder | Exact copy, camera burst and resized copy each found. Trashing took only the ticked copy. |
| Review | Keep, reject, skip and undo; move kept (same bytes on the Mac, then trashed); trash rejected took the rejected three. |
| Already on Mac | Mark still there after Clear and relaunch. |
| Video fallback | A broken `.mkv` showed the panel and Open in VLC (logged, not launched); an H.264 `.mp4` played. |

The companion was off before the install, so it was switched on for the checks and off again afterwards.

## Not verified

- Whether the near-duplicate groups on real photos are right. Only their sizes and folders were looked at, not the
  pictures. Nothing near is ticked in advance.
- Mouse input: duplicate tiles, Storage double-click and menus, review buttons, Choose App.
- Video inside review mode, and review with more than one display.
- Real `.mkv`, `.avi`, `.webm` and `.3gp` files. A file that plays picture without sound would not trigger the
  fallback.
- USB (adb) transport, and an SD card.

## Video fallback: why not libmpv

Decision 002 names libmpv. It is not installed on this Mac, and adding it means building or vendoring a signed
dylib with FFmpeg and its other dependencies, writing a Metal or OpenGL view around its render API, feeding it
from the phone through a local proxy (it cannot use the pinned TLS client), and choosing a licence build (LGPL or
GPL) before any distribution. That is a project of its own. The fallback copies the file and opens it elsewhere,
so there is no streaming or instant seek for these formats.

## Deviations and limits

- Largest Files means over 50 MB, Large Videos over 100 MB, Old APKs over 30 days. Not adjustable.
- Collections, Storage and duplicate results do not update by themselves; ⌘R or Scan Again.
- The duplicate scan reads same-size files one at a time, stops at 100,000 files and is forgotten on disconnect.
  Near matching covers pictures only.
- In review mode Space skips, so a video is paused with its own controls.
- Already on Mac follows the file id (005): a file identified by path loses its mark when renamed, and a rebuilt
  media database loses all marks. A copy moved in Finder is no longer marked.

## Open questions

1. Is bundling libmpv worth it, or is opening in VLC enough?
2. Are the size and age limits of the collections right?
3. Should Messaging Media leave out WhatsApp stickers? They are a large share of its 25,000 files.
