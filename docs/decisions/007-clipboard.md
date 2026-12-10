# 007 — Clipboard sharing

- **Status:** Accepted (Phase 3, second item)
- **Date:** 2026-12-09
- **Scope:** The Mac's clipboard onto the phone, and clips the owner sends from the phone to the Mac.

## Decision

### The constraint that shapes it
Since Android 10 an app can read the clipboard only while it has input focus (or is the default keyboard). The
companion's service cannot watch the clipboard, so the two directions are not symmetric:

- **Mac → phone is automatic.** *Writing* the clipboard from the background is allowed, so a copy on the Mac is
  put on the phone's clipboard as it happens.
- **Phone → Mac is always an explicit act of the owner**, through three doors that all end in the same send:
  1. **Share sheet:** "Send to Mac" (`ShareActivity`, `text/plain` and `image/*`). No screen of its own; it sends,
     toasts and finishes.
  2. **Quick Settings tile** "Send clipboard" (`ClipTileService`). The tile opens `ClipSendActivity`, a transparent
     activity that waits for window focus, reads the primary clip, sends, toasts and finishes. Adding the tile to
     the shade is the owner's step; an app cannot place it.
  3. **The Clipboard tab** (bottom bar: Home, Clipboard, Settings), the path for any phone where the automatic
     option below is unavailable. It shows what is on the phone's clipboard now (read when the tab opens or on
     Refresh; Android allows it only with focus and shows its "pasted from your clipboard" notice) with Send to Mac,
     and a list of the last 50 clips macHand moved in either direction, each with Send to Mac; items from the Mac also
     have Copy. The Clipboard screen reached from Home keeps the "Send clipboard now" button and the settings.
- **Optional fourth door, automatic (owner's own phone, off by default):** "Send phone copies automatically" on the
  Clipboard screen. See "Automatic phone to Mac" below.

### Automatic phone to Mac (experimental, opt-in; added 2026-12-10)
Earlier versions of this decision rejected ADB-granted `READ_LOGS`. For a personal build the owner wanted it tried,
and on the Samsung S23 (SM-S911B, Android 17 / One UI 9) it works. How:
1. `ClipboardService` logs `Denying clipboard access to <pkg>, application is not in focus nor is it a system
   service` whenever it notifies a background listener of a clip change. The line appears for our package on every
   copy made by another app, with no read from us. A clip *we* wrote is not denied to us (own writes are readable), so
   self-written test clips do not exercise this path.
2. `ClipWatcher` (started by `ServerService` when the switch is on) registers a primary-clip listener (it fires in the
   background) and tails `logcat -s ClipboardService:E` in a child process, which needs `READ_LOGS`.
3. On a match it adds a 1-pixel `TYPE_APPLICATION_OVERLAY` window (needs "Display over other apps"). A background
   `startActivity` of a transparent activity is blocked on this build, so the overlay replaced it. When the window gets
   focus (about 10 to 50 ms) the clip is read with `ClipboardReader.current`, which applies `ClipPolicy`
   (sensitive flag), then sent through `ClipboardHub.sendToMac`, and the window is removed.
4. Clips labelled `macHand` (what the Mac sent) are skipped, and an identical repeat is dropped, so nothing loops.

Setup the owner does once: `adb shell pm grant app.machand.companion android.permission.READ_LOGS` (a development
permission, declared in the manifest) and "Display over other apps" (the Clipboard screen has a button). The screen
explains both. Evidence on the S23: Chrome copy of a `machand-test-` string with macHand in the background reached the
Mac in about 60 ms from the copy; battery cost is nil (the logcat child used 0.28 s of CPU over several minutes,
the service already holds a wake lock).

Costs and limits, stated plainly:
- Android 14+ shows a log-access consent ("Allow macHand to access all device logs?", only **Allow one-time
  access** or Don't allow) the first time logs are read after each `pm grant`. Restarting the app without
  re-granting did not ask again; a reinstall or a new `pm grant` does. Not verified here: whether it expires after a
  reboot or a long idle period.
- Android shows "macHand pasted from your clipboard" on every automatic read. It cannot be suppressed.
- The overlay takes input focus for a moment, so a keyboard in the app in front may flicker.
- Missed when the screen is off or locked (no window focus); not tested under deep Doze.
- A read counts as a paste for Android's privacy indicators; a clip flagged sensitive is refused as before.
- Needs a Mac connected at the time; there is still no queue.
- Not for distribution: `READ_LOGS` is not grantable by a normal user, and Play policy forbids it.
The three tap doors stay, and are the supported path.

### Protocol (`proto/andmac.proto`, capability `clipboard`)
- Phone → Mac: `Event.clipboard` (repeated `ClipItem`) on the existing `/events` stream (001).
- Mac → phone: `POST /clipboard/set` (`ClipItem` → `ClipResult`); `POST /clipboard/state` (→ `ClipboardState`,
  the phone's "Mac to phone" switch).
- `ClipItem` is text (≤ 1,000,000 characters) or an image (PNG or JPEG bytes, ≤ 8 MB, with width and height). The
  id lets a receiver ignore a repeat. The server refuses an empty, oversized or unsupported clip before it reaches
  the phone's clipboard (`ClipPolicy`, mirrored in `ClipboardPolicy` on the Mac).
- **No queue.** Unlike notifications (006), a clip is never held for a Mac that is away: it goes to the streams
  open now, or the owner is told "Your Mac is not connected." A clip waiting around is a secret waiting around.

### Phone
- `ClipboardHub` implements `ClipboardBridge` (server-core, testable on a JVM like `NotificationBridge`). It keeps
  one setting, **Mac to phone** (on by default), and a short in-memory Recent list that records *that* something
  moved (direction, kind, time), never what it said (the Clipboard tab's list, below, is the exception). Nothing about clips is written to disk. An image from the Mac
  is written to a cache file for ten minutes and exposed to the clipboard through a `FileProvider`.
- The Clipboard tab's list (`ClipboardHub.history`) is the one place contents are kept: **in memory only**, 50 entries,
  image bytes only for the newest 5, gone when the app is killed, with a Clear list button. Reason: a Send to Mac
  button needs the thing to send. Secrets flagged sensitive never enter it (they are refused before sending or applying).
- UI: a **Clipboard tab** between Apps and Settings (the Settings tab has a row that opens it), as on the board:
  the switch, the three ways to send, Recent.

### Mac
- `PhoneClipboard` polls `NSPasteboard.changeCount` every 0.5 s (macOS has no change notification for the
  pasteboard) while a capable phone is connected. A change this app made itself is remembered by its change count
  and not sent back. What was on the pasteboard before connecting, or while sharing was off, is not news.
- Phone → Mac: **by default a banner with a Copy button, and an in-window toast with Copy / Not Now. Nothing
  touches the pasteboard until the owner chooses.** "Apply items from the phone automatically" puts the item on
  the pasteboard at once. Banners go through the same notification center as 006, so an ad-hoc-signed build falls
  back to plain `osascript` banners without a button; the toast and the Copy again button in the panel always work.
- UI: **Clipboard** item in the Phone group of the sidebar; screen with the explanation, the two switches and a
  24-hour history (Send again / Copy again); a "Clipboard shared" indicator in the window's status bar that opens
  a popover with the switch and the last three items; Settings ▸ Clipboard (on/off, the two directions,
  auto-apply, history).

### Privacy
- **Never shared, either way:** on Android a clip whose description has `EXTRA_IS_SENSITIVE` (API 33+, the flag
  password managers and Gboard use), and a share coming from a known password manager's package (the referrer;
  list in `ClipPolicy.passwordManagers`) even without the flag. On the Mac a pasteboard carrying
  `org.nspasteboard.ConcealedType` or `org.nspasteboard.TransientType` is not read, sent or remembered, and file
  copies are skipped. The owner is told when a send is refused for this reason.
- **History:** in memory only, lasting until macHand quits, unless "Keep clipboard history on this Mac" is on.
  Then text is saved to `~/Library/Application Support/macHand/clipboard.json` for 24 hours (50 entries); image
  bytes are never written. Turning history off deletes the file; so does starting the app with it off.
- Debug logs carry sizes and sources, never content.

## Known limits
- The phone → Mac doors need a tap or a share each time. The only way around Android's background rule that was
  tried is the opt-in `READ_LOGS` path above (owner's phone only); an accessibility service is not acceptable here.
- A clip flagged sensitive by an app that forgets the flag, and is not from a listed password manager, is not
  caught. The list is short and static.
- Mac images are sent as PNG (re-encoded from TIFF when needed) and an 8 MB cap applies; a larger image is skipped
  silently on the Mac, with a message only when sent by hand.
- An image sent from the Mac sits on the phone's clipboard as a content URI; apps that cannot read content URIs
  will not paste it.
- Banner buttons on the Mac need a code-signed build (see 006). Verified here through the window toast and panel.
- Quick Settings tile placement is a user action on the phone.
