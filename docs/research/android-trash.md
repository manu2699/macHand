# Android trash and OEM bins

Date: 2026-12-07. Research only; no app code changed. **No phone was connected**, so nothing here was checked on
the SM-S911B in this pass. "Seen on device (P1b)" refers to `docs/p1b-report.md`.

Confidence: **High** = platform source, official docs, or seen on our device. **Medium** = one good source, a
summarized source, or inference. **Low** = forum posts, third-party guides, or memory.

## Seen on the S23 later the same day (read-only)

These supersede the "not connected" note above for the Samsung paths. **High** for this phone.

- `Android/.Trash/com.sec.android.gallery3d/`: 212 MB, 64 files. This is Gallery's private bin.
- `Android/_.Trash/com.sec.android.gallery3d/` also exists.
- `.trash-storage/<original folder>/.trashed-<expiry>-<name>`: 2 MB, 2 files. Same naming as MediaStore trash,
  in a Samsung-owned tree.
- One ordinary `.trashed-*` video in `DCIM/Camera`.
- `.andmac-trash/` holds one file and its manifest. No `.FilesByGoogleTrash`.
- `find /sdcard -name` reports nothing because `/sdcard` is a link; use `/sdcard/`.

## Short answer

- **Trash does not free space.** A trashed file is still on the phone at full size until it is permanently
  deleted or its retention ends. **High.**
- There is no single trash. Android has one (MediaStore), and several apps keep private ones beside it.
- Our design is sound for safety but incomplete for cleanup: we have no "Empty", so deleting 20 GB from the Mac
  frees nothing for about 30 days.

## 1. Platform trash (MediaStore)

| Fact | Confidence | Source |
|---|---|---|
| Added in API 30: `IS_TRASHED`, `createTrashRequest`, `QUERY_ARG_MATCH_TRASHED` | High | [MediaStore][ms] |
| The file stays in its folder, renamed `.trashed-<expiry>-<name>`; expiry is in epoch **seconds** | High | [FileUtils][fu] |
| Default retention is 30 days (`DEFAULT_DURATION_TRASHED`) | High | [FileUtils][fu] |
| Purge runs in MediaProvider's idle job: every 24 h, only while **charging and idle** | High | [IdleService][is] |
| The job deletes items that expired within the last week; older expired items (for example on a card that was out) get 7 more days. It handles a limited number of rows per run | Medium (summarized) | [MediaProvider][mp] |
| So "30 days" is a minimum; actual removal is later | Medium | follows from the above |
| Queries hide trashed items unless `QUERY_ARG_MATCH_TRASHED` is `MATCH_INCLUDE` or `MATCH_ONLY` | High | [MediaStore][ms] |
| A file whose name matches the `.trashed-` pattern is recorded as trashed when MediaStore computes its row | Medium (plain renames not traced) | [FileUtils][fu] |
| `createTrashRequest` / `createDeleteRequest` show a user prompt (trash / permanent delete) | High | [MediaStore][ms] |

### What our app can do without a prompt

| Action | Status |
|---|---|
| Trash another app's image, video, audio | **Yes**, seen on device (P1b), All files access only, no `MANAGE_MEDIA`. High for this phone |
| Restore | **Yes**, seen on device (P1b) |
| List trashed items, including ones other apps trashed | Very likely (`MATCH_ONLY` query). Medium: P1b listed test files; the permission check in AOSP was not traced |
| Permanently delete a trashed item (`ContentResolver.delete` with `MATCH_INCLUDE`) | Very likely, same write access. Medium: **not tried** |

MediaStore trash is shared, not per app. Our list therefore already includes whatever any gallery or file app
put there. **Medium.**

### Newer API worth a spike

[MediaStore][ms] now lists `trashFile(resolver, path)`, `restoreFileFromTrash` and `queryDeletedFiles`.
`trashFile` needs All files access and takes **any file or directory**, not only media. It is marked as added in
"S Extensions 22" (an SDK extension version, so check at runtime with `SdkExtensions`). Retention and on-disk
layout are not documented, and we have not tried it. **Medium** that it exists as described; **unknown** whether
our phone has it. If it does, it could replace `.andmac-trash/` and answer P1b's open question about deleting
folders.

### Storage accounting

- The bytes stay allocated; trashing is a rename. Free space does not change. **High.**
- Android has no public API that reports trash size ([StorageStatsManager][ssm], [StorageManager][sm]).
  **High.** We can compute it ourselves: sum `SIZE` over a `MATCH_ONLY` query, plus a walk of the bin folders.
- How Settings counts it differs by OEM. One report on a Galaxy S20 (Android 13) shows a "Trash" entry of
  4–6 GB in Device care → Storage, made of `.trashed-*` files that **neither Samsung Gallery nor My Files
  lists**, with no button to empty it ([Immich #33678][immich]). **Low–Medium** (one report), but it matters:
  - Our trashed media may show there, with no way to clear it on the phone.
  - Decision 004 says system-trashed media is "restorable from the phone's Files app". On Samsung that may be
    false for My Files and Gallery. Google's Files app might show them. **Unverified**; check on the S23.

## 2. OEM and app bins

"AFA" = All files access, no root.

| Bin | Where on disk | Our access with AFA | Public API / intent | Retention | Confidence |
|---|---|---|---|---|---|
| Android MediaStore trash | In place, `.trashed-*` | List, restore, delete | MediaStore | 30 days or more | High |
| Samsung Gallery bin | Reports: `Android/.Trash/com.sec.android.gallery3d/`; our code filters `.trash-storage/`; older builds used `Android/data/...gallery3d/files/.Trash` | Root-level folders: readable and deletable. `Android/data`: neither | None found | 30 days | Path: Low–Medium |
| Samsung My Files bin | Not established (same unified bin on One UI 6+) | Unknown | None found | 30 days stated for Gallery items; assumed same | Behaviour High, path unknown |
| Samsung / Google Photos cloud bins | Server | None | None for us | — | High |
| Google Photos, device items | MediaStore trash on Android 11+ | As MediaStore trash | MediaStore | 30 days | Medium |
| Google Photos, backed-up items | Cloud bin | None | None | 30 days now (was 60) | High for retention |
| Files by Google | Hidden `.FilesByGoogleTrash` on internal storage | Likely readable and deletable | None found | 30 days | High for folder and retention, access Medium |
| Pixel | No separate OEM bin; MediaStore, Photos and Files above | — | — | — | Medium |
| Xiaomi Gallery / File Manager | Forum reports of `.globalTrash`; `MIUI/Gallery/cloud/.trashBin` is from memory | Likely, if at storage root | None found | Xiaomi says up to 60 days; guides say 30 or less | Low |
| ColorOS / OxygenOS / realme | `.FileManagerRecycler` (File Manager); Gallery "Recently deleted" path unknown | Likely for that folder | None found | 30 days (OPPO support) | Low–Medium |

Sources: [Samsung One UI 6 bin][samsung] (Gallery, My Files and Voice Recorder feed one bin; it cannot be turned
off; empty it in My Files → Recycle bin → ⋮ → Empty), [Cribrum #163][cribrum] and
[forensic write-up][forensic] (Samsung paths and Gallery's database), [Google Photos help][photos],
[Files by Google help][files], [Xiaomi post][xiaomi], [Xiaomi forum search lead][miforum],
[OPPO support][oppo], [SD Maid #5139][sdmaid].

### Does touching a bin break the owner's bookkeeping?

**Yes for private bins.** Samsung Gallery keeps its own database of trashed files (numeric file names, original
path, delete time, [forensic write-up][forensic], old app version). Moving or restoring those files ourselves
leaves that database wrong; a developer reports that moving them out [breaks Gallery's restore][cribrum].
Deleting them probably leaves ghost entries. Assume the same for other private bins. **Medium.**

**No for MediaStore trash** when we go through MediaStore: it is the shared platform mechanism. **High.**

Our filter for `.trash-storage/` suggests some Samsung bin items on the S23 appear in MediaStore as trashed
rows. If so, an "Empty system trash" must exclude them, and also anything under `Android/.Trash/`. **Check on
the device before building Empty.**

## 3. Storage impact

- A bin can hold everything deleted in its retention window; there is no useful size cap to rely on. A cleanup
  session of tens of GB stays on the phone in full. **High.**
- Bins stack: one phone can have the Android trash, Samsung's bin, Files by Google's and ours at once.

| Bin | How the user empties it | Can we measure it? |
|---|---|---|
| MediaStore trash | No central screen; per app | Yes (query) |
| Ours (`.andmac-trash/`) | **No way today** | Yes (folder walk) |
| Samsung | My Files → Recycle bin → ⋮ → Empty | Yes if the folder is outside `Android/data`; verify |
| Google Photos | Photos → Collections → Bin → Empty | Local part is inside MediaStore trash; cloud no |
| Files by Google | Files → menu → Trash → delete | Probably (folder walk) |
| Xiaomi / ColorOS | The app's own Recently deleted screen | Probably, if the folder is found |

## 4. Recommendation

### (a) Keep the two-part trash, and finish it

Keep MediaStore trash for media and `.andmac-trash/` for the rest. It is recoverable, instant (a rename), and
survives our app being removed. Changes, in order:

1. **Add "Delete permanently" and "Empty trash"** on the Mac, with the count and size in the confirmation.
   Without this, cleanup does not free space.
2. **Show what the trash holds** ("12.4 GB in Trash, still using phone storage"), and say it again after a
   delete or a move.
3. **Fix purge timing of our folder.** It runs only at server start and when the trash is listed
   (`ServerService.kt:83`, `Trash.kt:53`). If the app is not run, nothing is purged. A daily WorkManager job
   would fix it; showing the size and Empty may be enough.
4. **List trashed non-media rows too.** `MediaTrash.kt` filters `MEDIA_TYPE IN (1,2,3)`, so documents trashed
   by other apps are invisible to us but still use space.
5. **Spike `trashFile`** on the S23. Adopt it only if retention, layout and restore are acceptable.
6. Note that uninstalling the app leaves `.andmac-trash/` behind as a hidden folder. Warn in the app, or make
   emptying it part of "unpair / remove".

### (b) A "Bins on this phone" view: yes, in two classes

| Class | Bins | Actions |
|---|---|---|
| **Ours to manage** | `.andmac-trash/`; MediaStore trash (minus OEM bin paths) | Browse, restore, delete permanently, Empty |
| **Report only** | Samsung bin, Files by Google, Xiaomi, ColorOS | Size and item count; "Empty it in <app>" with steps, and open the app |
| Not shown | Cloud bins, anything under `Android/data` | One line saying they exist |

- Label the system trash as shared: "includes items deleted by other apps on the phone". Emptying it destroys
  their undo too, so list the items before confirming.
- Opening the owning app: no documented intent to a bin screen was found, so launch the app. Android restricts
  starting activities from the background, so expect to post a phone notification the user taps. **Medium.**
- Detect OEM bins only by known folder paths, and show nothing when a path is absent. Do not guess sizes.
- Build order: Empty for our two bins first; then size reporting for the Samsung bin; other OEMs only when there
  is a device to test.

### (c) Risks

| Risk | Mitigation |
|---|---|
| Permanent delete cannot be undone | Explicit confirmation with count and size; never automatic; never part of "Move" |
| Emptying the shared trash removes other apps' deletions | Say so; show items |
| Corrupting an OEM bin's database, or losing its restore | Never write inside private bins; keep them report-only |
| "Empty" reaching Samsung items that MediaStore exposes | Exclude by path, test on the S23 first |
| "Move to Mac" then trash looks like freed space | State that space is freed on Empty |
| Play policy: All files access | File managers are a permitted use; needs the declaration form and review ([Play policy][play]). Emptying trash is ordinary file management. Medium–High |
| Retention varies by OEM and changes (Photos 60 → 30) | Show real `DATE_EXPIRES` for MediaStore; do not hard-code others |

## To verify on the S23 (read-only)

```bash
adb shell 'ls -la /sdcard/ /sdcard/Android/'
```

```bash
adb shell 'du -sh /sdcard/Android/.Trash /sdcard/.trash-storage /sdcard/.FilesByGoogleTrash /sdcard/.andmac-trash 2>&1'
```

```bash
adb shell 'find /sdcard -name ".trashed-*" 2>/dev/null | head -50'
```

```bash
adb shell 'content query --uri content://media/external/file --projection _data:_size:owner_package_name --where "is_trashed=1" 2>&1 | head -50'
```

The last command may return nothing even when trashed files exist, because queries hide trashed rows by default.

Needs test files and taps on the phone (not read-only): whether Gallery, My Files or Files by Google show media
we trashed; permanent delete without a prompt; where a Samsung Gallery delete lands and whether MediaStore lists
it; `trashFile` availability; what Device care → Storage shows.

[ms]: https://developer.android.com/reference/android/provider/MediaStore
[fu]: https://android.googlesource.com/platform/packages/providers/MediaProvider/+/refs/heads/main/src/com/android/providers/media/util/FileUtils.java
[mp]: https://android.googlesource.com/platform/packages/providers/MediaProvider/+/refs/heads/main/src/com/android/providers/media/MediaProvider.java
[is]: https://android.googlesource.com/platform/packages/providers/MediaProvider/+/refs/heads/main/src/com/android/providers/media/IdleService.java
[ssm]: https://developer.android.com/reference/android/app/usage/StorageStatsManager
[sm]: https://developer.android.com/reference/android/os/storage/StorageManager
[immich]: https://github.com/immich-app/immich/issues/33678
[samsung]: https://www.samsung.com/uk/support/apps-services/the-updated-recycle-bin-feature-in-my-files-on-galaxy-devices-with-one-ui-6/
[cribrum]: https://github.com/Bert0ns/cribrum/issues/163
[forensic]: http://cheeky4n6monkey.blogspot.com/2022/01/mike-monkey-dumpster-dive-into-samsung.html
[photos]: https://support.google.com/photos/answer/6128858
[files]: https://support.google.com/files/answer/10607740
[xiaomi]: https://x.com/XiaomiHyperOS_/status/1957427271364718683
[miforum]: https://new.c.mi.com/pk/post/50445
[oppo]: https://oppo.custhelp.com/app/answers/detail/a_id/7734/~/how-do-i-restore-deleted-photos-or-videos
[sdmaid]: https://github.com/d4rken-org/sdmaid/issues/5139
[play]: https://support.google.com/googleplay/android-developer/answer/10467955
