# P1c report: the rest of Phase 1

All nine items are built and committed on `main`, not pushed. They were first checked against the JVM dev server,
then on the phone (SM-S911B, Android 17, cable and Wi-Fi): see "On the phone". Server tests and 55 Mac tests pass.

## Validated on the dev server

| Item | What was checked |
|---|---|
| File operations | Rename (inline editor, stem selected), new folder, move with Undo, name conflicts. |
| Folders | Save a folder to the Mac, add one to the phone with dates kept, trash and restore. |
| Trash follow-ups | Size in the Trash view and status bar; `/trash/summary` test. |
| Search | This Phone and current folder, Where column, Show in Enclosing Folder, SD card results. |
| Metadata | Dimensions column and Get Info; folder size and file count. |
| Live updates | Files created and removed behind the app appear and disappear; server killed and restarted: the app notices and comes back. |
| Timeline, Group By | By day and by month on 4,540 photos; kind groups in icons; date groups in list. |
| Transfers | Pause All / Resume All across a restart of the queue (unit test). |
| SD card | Move internal → card, trash on the card, search on the card; card added or removed while running (server test). |

## Numbers (Mac to dev server on the same Mac)

These measure the protocol and the Mac app. Phone figures are in "On the phone".

| Measure | Result |
|---|---|
| Search, 50,000+ files, no index (directory walk) | first results 0.11–0.17 s, complete 0.17–0.34 s, plus 0.2 s typing delay |
| Timeline, 4,540 photos | first batch 0.19–0.21 s, complete 0.27–0.32 s, first screen of thumbnails 0.39 s |
| Timeline scroll, 1,500 pt/s for 15 s | 4 of 746 frames late, none over 50 ms |
| Timeline scroll, 9,000 pt/s | 47 of 533 frames late, 27 over 50 ms |
| Event latency (file written → on screen) | 0.73–0.74 s (includes up to 0.5 s of dev-server polling) |

## On the phone

Only files created for the test (`/sdcard/macHand-test`) were changed; they and their Trash items are gone. Real
files were only read. Most checks called the server directly with the Mac's pairing; timeline, Group By, search and
Camera listing were also run in the Mac app.

| Item | Result |
|---|---|
| Rename, move (005) | File ids and MediaStore rows survive rename, move, folder rename and folder move. 0.2 s per file, 0.4 s per folder. Uploads are indexed at once (what Gallery reads; the Gallery app itself was not opened). |
| Folder trash | Trash and restore 0.5 s each, ids kept. Media is renamed `.trashed-…` in place, so the folder stays on disk, hidden by macHand. Delete for good removes it. |
| Other apps' trashed non-media | Listed, restored and deleted. Simulated with `adb shell` marking our own files trashed. |
| Daily purge | WorkManager job is queued, about 24 h out. Its run was not observed. |
| Search | First results 0.25–2 s (media index). Complete, whole phone (about 58,000 files): 17–51 s, nearly all of it the walk. `jpg` stops at 5,000 after 3.7 s; `2024` in DCIM 5.2 s. |
| Timeline (DCIM, 4,427 items) | First batch 0.27–0.62 s, complete 1.1–1.8 s, first screen of thumbnails 0.85 s. Scroll at 1,500 pt/s: 0 of 750 frames late; at 9,000 pt/s: 27–30 of about 510 late, 3–4 over 50 ms. Peak memory 440 MB. |
| Group By | Kind and date groups correct on Camera (3,988 items). |
| Metadata | EXIF, video and audio tags are right. 100 Camera photos: 45 s before the fix below with the phone in use, 5.6 s after with it locked (the two effects were not separated). Lens is never returned, even for a test file that has one. |
| Photo location | No permission prompt appears. Without the permission, 0 of 100 Camera photos give a location (a file macHand uploaded itself does). "Allow photo locations" was not tapped, so the allowed case is unverified. |
| Live updates | Other apps' writes are seen. Event 0.33–0.39 s after the write (0.55–0.85 s before the flush fix). The media observer fired once in an idle minute. |
| Idle cost | Mac connected and idle: 4.2–5.2% of one core before the fix, 1.9–2.0% after; no Mac: 0.3–0.75%. The service holds a wake lock and a Wi-Fi lock while on. Battery drain was not measured (phone was charging). |
| SD card | The phone has none. |

Fixed during the run:

- A move between volumes now removes an original only if its size and date are still what was copied (unit test).
- Renaming only the case of a name reported success and did nothing.
- Metadata is read four files at a time.
- The 25 ms flush timer now slows down on a quiet connection.
- Search listed deleted folders that the media index still knows. Unit test only; not re-run on the phone.

Seen, not changed:

- Android's low-memory killer took the companion once, during a shortage that also took the keyboard. Android
  restarted it; it served again after about 13 s.

## Follow-up: restart after update, transfer speed

**Restart.** The companion now starts again after an app update or a phone restart if it was left on and a Mac is
paired. Seen after four `adb install -r` runs, including with the phone locked: the server answered the Mac's
client with no tap. Not yet seen: the Mac app left open across a reinstall, and a phone restart.

**Transfer speed.** 417 MB file, `andmac-probe --copy` (the app's transfer queue), MB/s.

| Build and phone state | Cable | Wi-Fi |
|---|---|---|
| P1b as reported | 38.1 | 3.4 |
| HEAD, locked | 5.3, 6.8, 7.0 | 7.4, 7.5, 7.6 |
| HEAD, macHand on screen | 17.0, 14.7, 10.5 (one profiled run: 37.3) | not measured |
| P1b `7c05885` rebuilt, same state as the row below | 7.5, 6.4, 6.7, 7.3 | |
| HEAD, same state as the row above | 9.1, 6.8, 6.5, 7.4 | |

- The slow cable speed is not a code regression: P1b and HEAD match when run side by side.
- It follows the CPU group Samsung gives the app. In `abnormal` or `moderate` it is held to slower cores (6.5–16
  MB/s); one thread does the sending, so it is bound by that core.
- Not yet done: whether pooled Netty buffers (profile: about 14% of CPU is garbage collection) or a non-debuggable
  build lower the CPU cost (now 41–43 CPU-seconds per 417 MB), and whether setting macHand's battery use to
  "Unrestricted" on the phone changes the group. The 38 MB/s target is not met on cable.

Still unverified: a camera photo as the writer for live updates, SD card, location with the permission, and mouse
input (drags onto folders, slow-click rename, column header menu, Pause All button).

## Deviations and limits

- Search stops at 5,000 results and says so. The timeline asks for up to 100,000.
- On the phone the MediaStore query is read whole before the first batch is sent.
- The timeline uses the media index, so photos in `.nomedia` folders are left out unless the index has nothing.
- Date taken comes from MediaStore. The dev server has none, so its timeline uses file dates.
- Any change in the phone's media library re-reads the open folder, search or timeline, at most every 1.5 s.
- If the event stream drops and a 4 s `hello` then fails, the app treats the phone as gone. A very busy phone could
  trigger this.
- Copying a folder onto one with the same name offers Keep Both, Skip or Merge; there is no whole-folder Replace.
- A drag-out *move* forgets its delete step if the app quits mid-copy. The copy resumes; the original stays.
- Bins on this phone (`docs/research/android-trash.md`) was left for later, as asked.

## Open questions

1. Should the timeline at a volume root be offered as its own sidebar item ("All Photos")?
2. Is 5,000 enough for search, or should results page on demand?
3. Should a hidden, still-on-disk trashed folder be explained in the Trash view?
