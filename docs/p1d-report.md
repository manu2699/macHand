# P1d report: cleanup tools and the last Phase 1 gaps

All six items are built and committed on `main`, not pushed. They were checked against the JVM dev server only.
**Nothing here has run on the phone.** The companion APK builds but was not installed. 48 server tests and 63 Mac
tests pass.

## Built

| Item | Commit | What it does |
|---|---|---|
| Already on Mac | `cb4ffb8` | Each verified download is recorded per phone (file id, size, date, SHA-256, Mac path) in the transfer database. The mark survives Clear and relaunch. It needs the Mac copy to still be there: same size, and the same date or the same bytes. |
| Storage breakdown | `de6d7d5` | New `/storage` endpoint. Sidebar → Storage: space by type, then what is directly in a folder, largest first, with drill-down. Updates while the phone adds up. |
| Smart collections | `de6d7d5` | Largest Files, Large Videos, Screenshots, Screen Recordings, Messaging Media, Downloads, Old APKs. `/search` gained filters for minimum size, age and folder name: media index first, then a walk. |
| Review mode | `6d94e89` | ⇧⌘R, full screen. K keep, X reject, Space skip, ← → look, U or ⌘Z undo, Return for the batch actions. Move kept to Mac (original trashed only after the verified copy) and trash rejected. |
| Duplicates | `af47cdf` | Exact: same size, then SHA-256. Near: perceptual hash of the grid thumbnail, looser for shots within 10 s. Suggested keeper per group; only exact copies are ticked in advance; a group with every file ticked is left alone. |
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

## Not verified

On the phone:

- All of the above.
- The new MediaStore query (size, date and folder conditions). It has compiled but never run.
- How long Storage, a collection and a duplicate scan take on about 58,000 files. The walk behind search took
  17–51 s there (P1c), so expect similar before a list is complete.
- Whether the folder names match this phone's screen recordings and messaging apps.
- Whether duplicate thresholds suit real camera bursts. They were tried only on drawn pictures.

Anywhere:

- Mouse input: duplicate tiles, Storage double-click and menus, review buttons, Choose App.
- Video inside review mode, and review with more than one display.
- Real `.mkv`, `.avi`, `.webm` and `.3gp` files. A file that plays picture without sound would not trigger the
  fallback.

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
3. Should the phone checks be run? They need the new APK installed, and trash or move tests would use only files
   created for the test.
