# P1c report: the rest of Phase 1

All nine items are built and committed on `main`, not pushed. **Nothing was run on the phone**: `adb devices` and
`adb mdns services` were both empty throughout. Everything marked "validated" below was checked against the JVM dev
server, which has no MediaStore, no FUSE storage and no Android permissions.

Tests: server integration tests pass, 55 Mac tests pass, the APK (`assembleDebug`) and `mac/dist/macHand.app` build.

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

These measure the protocol and the Mac app. Phone storage and MediaStore will be slower.

| Measure | Result |
|---|---|
| Search, 50,000+ files, no index (directory walk) | first results 0.11–0.17 s, complete 0.17–0.34 s, plus 0.2 s typing delay |
| Timeline, 4,540 photos | first batch 0.19–0.21 s, complete 0.27–0.32 s, first screen of thumbnails 0.39 s |
| Timeline scroll, 1,500 pt/s for 15 s | 4 of 746 frames late, none over 50 ms |
| Timeline scroll, 9,000 pt/s | 47 of 533 frames late, 27 over 50 ms |
| Event latency (file written → on screen) | 0.73–0.74 s (includes up to 0.5 s of dev-server polling) |

## Unverified on the phone

Check these first, with throwaway files only.

- **Rename and move:** MediaStore rows and ids after the change (005), gallery updating, renaming a folder through
  Android storage.
- **Folder trash:** with real MediaStore trash, media is renamed in place, so the folder stays on disk until the
  media expires. The app hides it; the phone's own file apps may still show it.
- **Trash:** restoring and deleting other apps' trashed non-media files; the daily WorkManager purge.
- **Search:** the MediaStore query (`_data LIKE`), and how long the follow-up walk of the whole storage takes.
- **Metadata:** EXIF, video and audio tags on real files; whether location is returned after "Allow photo
  locations", and whether Android shows a prompt for it at all.
- **Live updates:** whether `FileObserver` sees other apps' writes on shared storage; how often the MediaStore
  observer fires, and the battery cost.
- **SD card:** move between volumes (copy, verify, remove), removal while browsing. No card was available.
- **Mouse input:** real drags onto folders, slow-click rename, column header menu, Pause All button. These were
  driven by command, not clicked.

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
