# Mac design pass: status per screen

Screenshots: `docs/design/screenshots/mac-<screen>-<light|dark>.png`. Tokens: `design-tokens.md`. Shared theme: `mac/Sources/AndMacApp/Theme.swift`.
Test hook screenshots are of the fixture phone (a dev server), so counts and names differ from the boards.

| Screen (board) | Status |
|---|---|
| Sidebar, device card, toolbar, path bar, status bar | Matches in light and dark. Sidebar is now Files / Locations / Cleanup with one "Smart collections" row, so Storage no longer falls off at ~680pt. Board's Messages/Clipboard rows intentionally absent. |
| Grid (`p1-mac-grid`) | Matches: left-aligned columns, selection outline + name pill, placeholder palette, video duration pill (bottom left; not exercised, the fixture has no video). |
| List, Gallery | List matches. Gallery: fonts and 56pt filmstrip cells per board, captured. Folder preview shows its name twice (existing behaviour). |
| Smart collections hub (`p1-mac-cleanup`) | Built: header, free-up bar, 268x150 cards with live item count and size, Review buttons, gradient Start review. Differences: tiles are placeholders (the board's are too, real thumbnails not wired), "Already on this Mac" card not built (no such data), "free up to" sums the collections that are not Largest/Old APKs/Downloads, which is a guess; Duplicates card shows no count (a scan is needed). |
| Trash, Storage, Duplicates | Trash columns now Name / Original Location / Date Deleted (derived: expiry minus 30 days) / Size, no empty-area stripes. Storage and Duplicates per board structure. |
| Notifications panel (`mac-notifications`) | Per-app collapsible groups, All / Messages / Calls / Other tabs, Clear all, Filter apps (opens Settings on the Notifications pane), unread dots, 28pt avatars. Captured with sample data via `host notifications` (in-memory fixture, never saved, the real notifications file is untouched). Not captured: the revoked state. |
| Get Info (`p1-mac-info`) | Restyled to the board's centred layout (thumb, name, kind and size, primary rows, MORE INFO). Title bar is the system's panel chrome. |
| Preview / Quick Look (`p1-mac-preview`) | Matches the board layout: centred title, actions top right, close top left, footer with position, key hints and "Open in Preview" / "Open in <default app>" links. Captured in both modes. Doc preview (`-doc`) captured with a text file: same chrome, footer link says "Open in TextEdit". |
| Review and summary (`p1-mac-review*`) | Rebuilt to the board: dark bar with Exit, progress, counts, Reject/Keep side targets, key hints, summary card. Captured in both modes. |
| Pairing (`p1-mac-pairing`) | Rebuilt: two columns, three steps, QR card, waiting dot, "Enter code manually". "Use a cable instead" and the "New code in" countdown are not built (no such feature). |
| Disconnected (`p1-mac-disconnected`) | Sidebar, title bar and status bar ("Not connected · retrying") kept as on the board, captured. Differences: no device card while offline, and the sidebar shows the app's own rows. |
| Transfers popover (`p1-mac-transfers`) | Restyled, with green full bars for finished copies. Captured via `host transfers`. |
| Settings panes | Tokens applied; tab bar stays the system one. General, Transfers, Delete, Notifications captured in both modes via `host settings` + `settab`. Messages and Clipboard tabs not built. |
| Name conflict (`p1-mac-conflict`) | Rebuilt as the board's sheet (own panel, modal): warning icon, title, phone-vs-Mac cards with size and date, "Apply to all (N more)", Skip / Keep Both / Replace (Merge for folders). Same choices and Return = Keep Both, Esc = Skip. Cards appear for downloads; uploads and moves show no cards (no Mac-side file to compare). Captured via `host conflict`. |
| Banner (`mac-banner`) | Not restyled: banners are drawn by macOS. Not verifiable. |
| Toasts | Restyled (radius 10, tokens, glass). Captured via the debug host window. |
| Context menus | System-drawn. |
| Messages, Clipboard | Intentionally not built. |

Debug aid: with `ANDMAC_DRIVE=1`, `host transfers|settings|toast|conflict|notifications` opens (`notiffixture` loads sample notifications, `settab` picks the settings pane) one view in its own window and `unhost` closes it, so per-window capture works.
Banners (`mac-banner`) and context menus are drawn by macOS and left as they are.

Accent is fixed to the design's (#0A6CF0 / #0A84FF), not the system accent.
Verified: `mac/test.sh` 75 tests pass; `mac/build-app.sh` builds `dist/macHand.app`.
