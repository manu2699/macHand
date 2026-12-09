# Mac design pass: status per screen

Screenshots: `docs/design/screenshots/mac-<screen>-<light|dark>.png`. Tokens: `design-tokens.md`. Shared theme: `mac/Sources/AndMacApp/Theme.swift`.
Test hook screenshots are of the fixture phone (a dev server), so counts and names differ from the boards.

| Screen (board) | Status |
|---|---|
| Sidebar, device card, toolbar, path bar, status bar | Matches in light and dark. Sidebar is now Files / Locations / Cleanup with one "Smart collections" row, so Storage no longer falls off at ~680pt. Board's Messages/Clipboard rows intentionally absent. |
| Grid (`p1-mac-grid`) | Matches: left-aligned columns, selection outline + name pill, placeholder palette, video duration pill (bottom left; not exercised, the fixture has no video). |
| List, Gallery | List matches. Gallery chrome matches; not compared pixel by pixel. |
| Smart collections hub (`p1-mac-cleanup`) | Built: header, free-up bar, 268x150 cards with live item count and size, Review buttons, gradient Start review. Differences: tiles are placeholders (the board's are too, real thumbnails not wired), "Already on this Mac" card not built (no such data), "free up to" sums the collections that are not Largest/Old APKs/Downloads, which is a guess; Duplicates card shows no count (a scan is needed). |
| Trash, Storage, Duplicates | Restyled per board structure. Trash table columns and Duplicates body not compared pixel by pixel. |
| Notifications panel | Shell matches; rows not compared pixel by pixel. |
| Get Info (`p1-mac-info`) | Restyled to the board's centred layout (thumb, name, kind and size, primary rows, MORE INFO). Title bar is the system's panel chrome. |
| Preview / Quick Look (`p1-mac-preview`, `-doc`) | Fonts, colours, position line and hint text from tokens. Layout (header, arrows, footer) unchanged and differs from the board: no centred title, arrows at the sides, no Open in Preview text link. Doc preview not checked. |
| Review and summary (`p1-mac-review*`) | Rebuilt to the board: dark bar with Exit, progress, counts, Reject/Keep side targets, key hints, summary card. Captured in both modes. |
| Pairing (`p1-mac-pairing`) | Rebuilt: two columns, three steps, QR card, waiting dot, "Enter code manually". "Use a cable instead" and the "New code in" countdown are not built (no such feature). |
| Disconnected (`p1-mac-disconnected`) | Copy, buttons and state view restyled. Shows without the sidebar and status bar, unlike the board. Not captured: capture of this state failed in the harness. |
| Transfers popover (`p1-mac-transfers`) | Restyled (header, thin accent bars, tokens, glass). Not captured: a popover is not its own window for the per-window capture, and full-screen capture was not used. Not verified visually. |
| Settings panes | Tokens and glass applied to the system tab view. Tabs stay system-drawn. Not captured. Messages and Clipboard tabs not built. |
| Name conflict (`p1-mac-conflict`) | Not restyled: it is a system alert (NSAlert), which stays system-drawn. |
| Banner (`mac-banner`) | Not restyled: banners are drawn by macOS. Not verifiable. |
| Toasts | Unchanged beyond the shared material. Not checked. |
| Context menus | System-drawn. |
| Messages, Clipboard | Intentionally not built. |

Accent is fixed to the design's (#0A6CF0 / #0A84FF), not the system accent.
Verified: `mac/test.sh` 75 tests pass; `mac/build-app.sh` builds `dist/macHand.app`.
