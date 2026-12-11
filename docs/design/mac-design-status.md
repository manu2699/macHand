# Mac design pass: status per screen (Forest + Amber)

Spec: `redesign/README.md` and the `redesign/boards/Mac-*` boards. Tokens as implemented: `design-tokens.md`.
Shared theme: `mac/Sources/AndMacApp/Theme.swift` and `DesignSystem.swift`. Screenshots from before the redesign
in `docs/design/screenshots/` show the old blue look and need retaking.

| Screen (board) | Status |
|---|---|
| Window, sidebar, toolbar, path and status bars | Ambient ground with glows under glass; 224 pt sidebar with the device card, a Phone section (Overview, Notifications with its count, Clipboard, macDrop), Files, Locations, Storage and Transfers; 60 pt toolbar with Bricolage title and subtitle; 30 pt status bar. |
| Welcome / pairing (Mac-1) | Forest hero panel with the mark, welcome line and four benefits; QR card, three numbered steps, Enter code instead, Use USB. "Use USB" shows a note (the app picks USB by itself once paired; there is no USB-only pairing). |
| Overview (Mac-2) | Hero with phone name, transport, fingerprint, battery, free space, Encrypted and Open files; feature tiles with live switches; Storage card (kinds after a Storage visit); Activity from clipboard, macDrop and notifications; Smart collections below. No latency is shown (the app has none). |
| Files (Mac-3) | Toolbar with view switcher, sort, filter, share, trash, search and "Move to Mac"; 3 pt forest (amber in dark) selection outline with accent name pill; rounded list plate. The board's in-grid folder heading and chips are not built (path bar kept). |
| Notifications (Mac-4) | Category chips, glass cards with letter tiles, Reply (primary), Dismiss, Open on Phone; per-app switches (first six) and the privacy note on the right. |
| Clipboard (Mac-5) | Share switch in the toolbar, history list, large detail card with Copy to Mac and Send to phone, privacy note. |
| macDrop (Mac-6) | Drop zone that sends to the phone, Choose files, Recent with status chips, Received folder. The board's Accept / Decline and Auto-accept are not built: files from the phone are accepted automatically, so a note says so. |
| Review, preview, Get Info, Transfers, Trash, Duplicates, Storage, Settings, conflict sheet, toasts, call panel | Recoloured to the tokens (Review on a fixed dark forest stage with mint / coral). Layouts as before. |
| Menu bar menu, banners, context menus | Drawn by macOS. |
