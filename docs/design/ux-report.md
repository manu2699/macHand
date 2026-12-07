# UX report: Mac app redesign

Date: 2026-12-07. Starting point `52c337a`; issues found there are in [ux-audit.md](ux-audit.md).
Tested against the desktop JVM dev server (device "Pixel 8", internal storage and SD card, about 2,500 files).
No real phone was connected.

## Product name

**macHand** (this exact casing), chosen by the user. It is used for the app menu, About box and the `.app`
bundle, and appears nowhere inside the window. It is set in `CFBundleName` and `CFBundleDisplayName` in
`mac/Sources/AndMacApp/Info.plist`, and in `mac/build-app.sh`.

The bundle id (`app.andmac.mac`) and the support folder (`and-mac`) are unchanged, so an existing pairing
survives. `mac/build-app.sh` now builds `mac/dist/macHand.app`; an old `mac/dist/and-mac.app` may still be
there and can be deleted.

## What changed

**Window.** One window titled like Finder ("Pixel 8 ▸ Camera"). Sidebar with Favorites and Locations (phone,
SD card, Trash). Toolbar: back/forward, icon/list/gallery switcher, sort and filter, share, trash, actions,
transfers (only when there are any), search. Path bar and status bar (count, selection, free space,
connection with transport and speed; Disconnect and Forget live in its menu).

**Views.** New gallery view. Middle truncation in the grid, focus-aware selection, type-to-select, drop ring,
"on this Mac" check mark, loading / empty / no-results states, list columns that fit the minimum window.

**Keyboard and menus.** ⌘1 ⌘2 ⌘4 views, ⌘↑ ⌘↓ ⌘[ ⌘], Space / ⌘Y Quick Look, ⌘I Get Info, ⌘F search,
⌘⌫ Move to Trash (Put Back in Trash; deletes text while typing), ⇧⌘O add files, ⌘S save to Mac, ⇧⌘. hidden
files, ⌘R refresh. Context menus follow Finder's order and wording.

**File types.** Icons are macOS's own type icons; image and video rows show the phone's thumbnail. Where macOS
reads a phone file wrongly or borrows from apps installed on this Mac (`.apk .bin .dat .opus .m4a .3gp .mkv
.heic .dng`), the app sets Kind and icon itself; unknown types read "XYZ file" or "Document". `.apk` has a
box on the blank page. System document icons are pale at list size, as they are in Finder.

**Preview.** Follows light and dark, uses the window material, close on the left, icon actions on the right,
position and Undo in the footer. Unsupported types and audio show icon and name.

**Trash.** A table with selection, multi-restore, context menu and ⌘⌫. The hidden folder view takes no keys
and plays nothing while Trash is open.

**Wording.** No app name in the window, permission prompts or errors; the phone is called by its name, the
other side is "the companion app on your phone". System error dumps are no longer shown raw.

## Design system

All of it is in `mac/Sources/AndMacApp/DesignSystem.swift`. Colours are only system semantic colours and the
user's accent.

| Token | Values |
|---|---|
| `Space` (4-pt grid) | xxs 2, xs 4, s 8, m 12, l 16, xl 24, xxl 32 |
| `Radius` | small 4, medium 8, large 12 |
| `Metric` | bar and list row 24, list icon 16, grid cell 120×152, film cell 72×72, text column 400 |
| `Fonts` | body, title, label (12 pt), caption |
| `Tint` | `error` (system red), the only status colour |
| `Motion`, `Contrast` | no animation with Reduce Motion; stronger fills with Increase Contrast |

| Control style | Use |
|---|---|
| `primaryButton()` | The one thing a screen asks for (accent, Return) |
| `secondaryButton()`, `smallButton()` | Every other push button; compact in bars and popovers |
| `destructiveButton()` | Removes something that cannot be undone from here |
| `inlineButton()` | Borderless actions in bars, rows and toasts |
| toolbar | Plain `Button` with a `Label`; the system draws it |
| `Controls.icon`, `Controls.secondary` | The same set for the AppKit preview |
| `StateView` | Every empty, waiting and error screen |

## Before and after

Shots are light unless named.

| Screen | Before | After |
|---|---|---|
| Pairing | <img src="screenshots/before/welcome.png" width="380"> | <img src="screenshots/after/welcome.png" width="380"> |
| Icons | <img src="screenshots/before/grid.png" width="380"> | <img src="screenshots/after/grid.png" width="380"> |
| Icons, dark | <img src="screenshots/before/grid-dark.png" width="380"> | <img src="screenshots/after/grid-dark.png" width="380"> |
| List | <img src="screenshots/before/list.png" width="380"> | <img src="screenshots/after/list.png" width="380"> |
| Gallery | – | <img src="screenshots/after/gallery.png" width="380"> |
| Context menu | – | <img src="screenshots/after/menu.png" width="380"> |
| Preview, image | <img src="screenshots/before/pv-image.png" width="380"> | <img src="screenshots/after/pv-image.png" width="380"> |
| Preview, PDF | <img src="screenshots/before/pv-pdf.png" width="380"> | <img src="screenshots/after/pv-pdf.png" width="380"> |
| Preview, audio | <img src="screenshots/before/pv-audio.png" width="380"> | <img src="screenshots/after/pv-audio.png" width="380"> |
| Preview, no preview | <img src="screenshots/before/pv-apk.png" width="380"> | <img src="screenshots/after/pv-apk.png" width="380"> |
| Empty folder | <img src="screenshots/before/empty.png" width="380"> | <img src="screenshots/after/empty.png" width="380"> |
| Moved to Trash | <img src="screenshots/before/toast.png" width="380"> | <img src="screenshots/after/toast.png" width="380"> |
| Trash | <img src="screenshots/before/trash.png" width="380"> | <img src="screenshots/after/trash.png" width="380"> |
| Transfers | <img src="screenshots/before/transfers.png" width="380"> | <img src="screenshots/after/transfers.png" width="380"> |
| Name conflict | <img src="screenshots/before/conflict.png" width="380"> | <img src="screenshots/after/conflict.png" width="380"> |
| Get Info | – | <img src="screenshots/after/info.png" width="380"> |

Also in `screenshots/after/`: video preview, dark preview, list in dark, the 860×520 minimum, disconnected,
dark pairing, pink accent (`grid-pink.png`, `list-pink.png`), graphite (`list-graphite.png`) and the
accessibility settings (`contrast-grid.png`, `contrast-preview.png`).

## Verification

- Mac tests 28/28 pass; `mac/build-app.sh` builds.
- By driving the app: view and navigation shortcuts, ⌘I, ⌘F, type-to-select, preview keys and Undo, ⌘⌫ in
  files, Trash and the search field, automatic reconnect after a lost link, light, dark, pink accent, forced
  high-contrast appearances, minimum window size.
- Reduce Motion, Reduce Transparency, Increase Contrast and the graphite accent were set for the app's process
  only, with launch arguments (`-reduceMotion YES -reduceTransparency YES -increaseContrast YES`,
  `-AppleAccentColor '<integer>-1</integer>'`). The app reads them as on; the Mac's settings were not changed,
  so parts drawn by the system outside the app may differ under the real settings. Motion itself cannot be
  judged from still shots.
- Scrolling benchmark (`ANDMAC_BENCH`) matches the baseline; no frame over 50 ms.

## Settings (⌘,)

Three panes, in `Settings.swift`. Choices are kept in user defaults and read where each behaviour lives.

| Pane | Setting | Default | Key |
|---|---|---|---|
| General | Default view: Icons, List, Gallery (switching in the window does not change it) | what the app last used, else Icons | `view` |
| General | Show hidden files (same switch as ⇧⌘.) | off | `showHidden` |
| Transfers | Save to folder, with Choose… | Downloads | `saveFolder` |
| Transfers | Ask where to save each time (off: Save to Mac goes straight to the folder) | on | `askWhereToSave` |
| Transfers | Dragging to Finder moves or copies; ⌥ copies, ⌘ moves | move | `dragMoves` |
| Delete | ⌫ alone moves to Trash (off: ⌘⌫ only, as in Finder) | on | `deleteKeyTrashes` |
| Delete | Ask before deleting permanently (Empty Trash always asks) | on | `askBeforeDeleting` |

There is one thumbnail size, so there is no size setting. macOS titles the window after the open pane.

| General | Transfers | Delete |
|---|---|---|
| <img src="screenshots/settings/general-light.png" width="260"> | <img src="screenshots/settings/transfers-light.png" width="260"> | <img src="screenshots/settings/delete-light.png" width="260"> |
| <img src="screenshots/settings/general-dark.png" width="260"> | <img src="screenshots/settings/transfers-dark.png" width="260"> | <img src="screenshots/settings/delete-dark.png" width="260"> |

Checked against the dev server with throwaway files: default view and hidden files at launch; ⌫ off keeps the
file and ⌘⌫ trashes it; asking off, ⇧⌫ deletes without a dialog; Empty Trash still asks, and Esc or Return
keeps the files. The move/copy rule has unit tests both ways (`DragOutTests`). Not tried: a real drag to
Finder with ⌥ or ⌘ held, and Choose… (it opens a real folder panel).

## Sidebar

The sidebar is now an AppKit source list (`Sidebar.swift`) instead of a SwiftUI list, which ignored changes to
its icons. Measured against a Finder window at the medium setting: symbols about 19 pt wide, all accent
coloured (grey in an inactive window), 32 pt rows. The phone symbol is monochrome like the rest.

Before (small, medium, large, medium dark):

<img src="screenshots/sidebar/before.png" width="760">

After:

<img src="screenshots/sidebar/after.png" width="760">

Inactive window: `screenshots/sidebar/after-inactive.png`. Sizes were set for the app's process only
(`-NSTableViewDefaultSizeMode 1|2|3`). Only medium was compared with Finder (the Mac's own setting); small and
large keep the same proportion. The Finder crop itself is not in the repository, since it shows your desktop.

## Opening files in Mac apps

- Space / ⌘Y: Quick Look preview, as before.
- Double-click, Return, ⌘O, ⌘↓ or "Open": the file is copied to
  `~/Library/Application Support/and-mac/opened` and opened in the Mac's default app for that type
  (for example LibreOffice for `.docx`). Up to 10 files at once.
- Right-click → Open With: pick another app, or "Other…".
- A big file must finish copying first. A toast shows this, with Cancel.
- It is a copy. When the app saves it, macHand asks: "was changed on this Mac" · Not Now · Send to Phone.
  Sending replaces the phone's file; the old version goes to the phone's Trash. If the phone's file changed
  or left the folder meanwhile, the edit is added beside it ("name 2") and nothing is replaced. Nothing is
  sent without a click. Not Now lasts until the next save or until the file is opened again.
- Files that could run on the Mac (scripts, installers, disk images, links) are only previewed. So are
  types no app claims. Copies are quarantined, like downloads.
- Copies not opened for 7 days are removed at launch, unless they hold changes the phone does not have.

Checked against the dev server with launching replaced by a log line: docx, txt, json, zip chose the
default app; a shell script and an apk were only previewed; Space did not launch anything. Not checked:
a real launch, the Open With submenu entries and "Other…", cancelling a long copy.

Send back, checked the same way with the copy edited by a script: banner, replace (old version in the
dev server's trash), phone file changed meanwhile (added as "name 2"), Not Now. Not checked: a save by a
real app, a real phone, a lost connection during sending. A "Save As" under another name or format is
not noticed.

## Remaining issues

Not built:

- Group By (only Sort By and Show Only).
- Recents and smart folders: need a recursive query on the phone. Left out rather than shown dead.
- Rename, New Folder, and copy/delete/upload of folders (Return opens instead of renaming).
- Column view; dropping onto a subfolder.
- The "on this Mac" mark lasts only while the transfer list is not cleared; it needs its own record.

Not checked on screen (needs a person or a phone): drag highlight and drag to Finder, share picker, camera
scanner, progress and speed of a long transfer, the "Loading…" state, the USB indicator.

Elsewhere:

- Some error strings from `AndMacCore` are still lowercase and technical.
- The HEIC grid thumbnail is a generic icon with the dev server; check on a real phone.

## Screenshot driver (dev aid)

With `ANDMAC_DRIVE=1` the app reads one command per line from standard input.

- Window: `appearance light|dark|contrast|contrastdark`, `size W H`, `activate`, `key [cmd+|shift+]name`,
  `menus`, `responder`.
- App: `pair CODE`, `open PATH`, `mode icons|list|gallery`, `sort Name|Date Modified|Size|Kind`, `search TEXT`, `select A|B`, `menu`,
  `trashview`, `trashselect [NAME]`, `trash`, `transfers`, `upload PATH|PATH`, `save`, `forget`,
  `filter NAME`, `info`, `share`, `find`, `notice TEXT`, `error TEXT`, `disconnect`, `lose`, `emptytrash`,
  `sidebar TITLE`.

Set `ANDMAC_STATE_DIR`, `ANDMAC_CACHE_DIR` and `ANDMAC_COPY_TO` to temporary folders so a run does not touch
real pairing data and never opens a save panel.
