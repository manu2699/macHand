# Mac design pass: status per screen

Screenshots: `docs/design/screenshots/mac-<screen>-<light|dark>.png`. Tokens: `design-tokens.md`. Shared theme: `mac/Sources/AndMacApp/Theme.swift`.

| Screen (board) | Status |
|---|---|
| Sidebar, device card, toolbar, path bar, status bar (all `p1-mac-*`) | Matches in light and dark. Known diff: sidebar shows the app's real favourites and 7 collection rows, board shows Files / Locations / Cleanup with one "Smart collections" row, so the list overflows at ~680pt height. |
| Grid (`p1-mac-grid`) | Matches (cells, selection outline + name pill, placeholder palette). Diffs: columns are justified, board left-aligns; no video duration badge. |
| List (`p1-mac-list`) | Matches (stripes, solid accent selection, header). |
| Gallery (`p1-mac-gallery`) | Chrome matches; not compared pixel-by-pixel. |
| Trash, Storage, Duplicates (`p1-mac-trash`, `-storage`, `-duplicates`) | Title-only toolbar, no path bar, palette per board. Trash table columns not re-compared. |
| Notifications panel | Shell matches; panel rows not compared pixel-by-pixel. |
| Smart collections hub (`p1-mac-cleanup`) | NOT built: no hub Location, counts/thumbnails per collection unavailable. |
| Preview/Quick Look, Get Info, context menu, transfers, review, conflict, pairing, disconnected, settings, banner, toasts | NOT restyled/verified. Pick up Theme colours via shared button styles only. Native menus and Quick Look chrome stay system-drawn. |
| Messages, Clipboard | Intentionally not built. |

Accent is fixed to the design's (#0A6CF0 / #0A84FF), not the system accent.
Verified: `mac/test.sh` 75 tests pass; `mac/build-app.sh` builds `dist/macHand.app`.
