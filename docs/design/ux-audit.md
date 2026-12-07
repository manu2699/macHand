# UX audit: Mac app, baseline `52c337a`

Date: 2026-12-07. Run against the JVM dev server (device "Pixel 8", internal storage + SD card, about 2,500
files). Screenshots: `screenshots/before/`. Status column: result of the redesign (details in `ux-report.md`).

## Branding

| # | Issue | Status |
|---|---|---|
| B1 | Window title "and-mac" on every pre-connection screen. | Fixed |
| B2 | "Open **and-mac** on your phone" in pairing steps and the "Looking for…" screen. | Fixed |
| B3 | "and-mac" in error messages (unreachable phone, bad code, forget fallback). | Fixed |
| B4 | "and-mac" in the camera and local-network permission prompts, the app menu and the .app name. | Fixed (name "Phone Files", needs approval) |

## Window shell

| # | Issue | Status |
|---|---|---|
| S1 | Title is the folder only; no phone context. | Fixed |
| S2 | Toolbar is a row of nine equal buttons (view, sort, look, save, add, trash, transfers, search); no share or action menu; disabled ones look like decoration. | Fixed |
| S3 | No gallery view. | Fixed |
| S4 | No filter by type (spec: images, videos, audio, docs, APKs, archives). | Fixed |
| S5 | Transfers button is always visible, also with nothing to show. | Fixed |
| S6 | Connection state sits in a sidebar footer with a hard-coded green dot; no transport icon, no speed. | Fixed |
| S7 | Path bar text is very faint (disabled style on the last crumb) and its icons differ from the sidebar's. | Fixed |
| S8 | "0 KB available" would show for a volume that reports no free space. | Fixed |

## Content views

| # | Issue | Status |
|---|---|---|
| C1 | Grid names truncate at the end, hiding the extension; Finder truncates the middle. | Fixed |
| C2 | Grid selection stays accent-coloured when the window or view is not focused. | Fixed |
| C3 | No drag-target highlight when dropping files from Finder. | Fixed; highlight not seen on screen (needs a real drag) |
| C4 | No type-to-select. | Fixed |
| C5 | List view can open without thumbnails until the first scroll. | Fixed |
| C6 | No "already on this Mac" marker. | Fixed |
| C7 | Placeholder and selection fills ignore Increase Contrast; grid items have no accessibility label. | Fixed |
| C8 | List columns: fixed widths, Name column does not take the free space; folders show "--" correctly but no item context. | Fixed |
| C9 | No loading state for a slow folder (blank area). | Fixed |

## Menus and keyboard

| # | Issue | Status |
|---|---|---|
| K1 | ⌘O adds files; in Finder it opens the selection. | Fixed |
| K2 | No ⌘↓, ⌘I (Get Info), ⌘F (search). | Fixed |
| K3 | "Move to Trash" shows no ⌘⌫ in the menu. | Fixed |
| K4 | Context menu order differs from Finder; no Get Info, Share; background menu has no view or sort submenu. | Fixed |
| K5 | No gallery shortcut (⌘4). | Fixed |

## Preview

| # | Issue | Status |
|---|---|---|
| P1 | Forced dark, hand-picked grey: ignores light mode and Reduce Transparency. | Fixed |
| P2 | Three bordered text buttons in a custom header, unlike any other control in the app. | Fixed |
| P3 | Unsupported types show a tiny icon in a large void, without name or size. | Fixed |
| P4 | Audio shows the QuickTime placeholder only. | Fixed |
| P5 | Close button on the right (Quick Look puts it on the left); chevrons are bare glyphs. | Fixed |

## Trash

| # | Issue | Status |
|---|---|---|
| T1 | Plain rows with a "Put Back" button each: no selection, no multi-restore, no keyboard, no columns. | Fixed |
| T2 | The "Moved to Trash" toast stays over the Trash itself. | Fixed |
| T3 | Path bar and toolbar still offer file actions that do nothing here. | Fixed (file actions disabled in Trash) |

## Transfers, alerts, toasts

| # | Issue | Status |
|---|---|---|
| A1 | Popover title "Copies"; rows use three different icon button looks. | Fixed |
| A2 | Forget alert makes the destructive "Forget" the default button. | Fixed |
| A3 | Error toast uses hard-coded orange and has no auto-dismiss or accessibility announcement. | Fixed |
| A4 | Upload error toast remains while browsing elsewhere. | Fixed |

## Welcome / connecting

| # | Issue | Status |
|---|---|---|
| W1 | Primary button looks secondary when the window is inactive; button sizes differ between screens. | Fixed (sizes); inactive-window dimming is system behaviour |
| W2 | Step badges are hand-drawn circles with white text (poor contrast with yellow accent). | Fixed |
| W3 | Three peer buttons on "Looking for…", one of them destructive. | Fixed |
| W4 | "Connecting" and "Looking" differ only by a line of text; the layout jumps between them. | Fixed |

## System consistency

| # | Issue | Status |
|---|---|---|
| Y1 | Spacing, radius and font sizes are literals in every file (2, 3, 6, 8, 10, 12, 14, 18…). | Fixed |
| Y2 | At least five button styles: bordered, borderedProminent, borderless, accessoryBar, custom NSButtons. | Fixed |
| Y3 | Toast and transfer animations do not consider Reduce Motion (they have no transitions at all). | Fixed; Reduce Motion setting not tried on screen |
