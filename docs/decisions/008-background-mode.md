# 008 — Background mode (always on, low power)

- **Status:** Accepted (Phase 3)
- **Date:** 2026-12-09
- **Scope:** Both apps run all the time. While the owner is not using macHand on the Mac they only keep three
  things in sync, as cheaply as possible: the clipboard (007), notifications from the apps the owner chose (006),
  and phone calls. The file explorer and everything else wakes up only when the Mac window is open.

## Two modes

| | **Idle** (default) | **Active** |
|---|---|---|
| When (Mac decides) | no macHand window visible and no transfer running | a macHand window is visible, or the transfer queue has work, or Review / preview is open |
| Mac UI | menu-bar icon only, no Dock icon | Dock icon and the window, as today |
| Mac work | one TLS connection, one idle event stream, pasteboard poll, banners, call panel | everything, as today |
| Phone locks | **none** (no wake lock, no Wi-Fi lock) | `PARTIAL_WAKE_LOCK` + `WIFI_MODE_FULL_HIGH_PERF`, as today |
| Phone event loop | wakes only for news; best-effort heartbeat every 90 s; no volume or trash polling; no MediaStore observer, no FileObserver | as today (1 s tick, volumes every 5 s, trash every 30 s) |
| What moves | clipboard, allowed notifications, calls, battery level | all of it |

- **Idle → Active** is immediate (window shown, transfer queued, Review opened).
- **Active → Idle** waits **30 s** after the last of those ends, so closing and reopening the window does not churn.
- The phone does not decide the mode, but it holds its locks while any transfer is moving bytes
  (`Activity.active` not empty), whatever the Mac said.

## Protocol (`proto/andmac.proto`, capabilities `background` and `calls`)

- `GET /events?watch=<dir>&mode=idle|active`. **A missing `mode` means active**, which is how older Macs ask. The
  mode belongs to the stream: the Mac changes mode by opening a new stream (it already does so for every folder
  change) and closing the old one.
- Phone power state = **active** if any open stream is active or a transfer is in flight, else **idle**.
- Idle stream: no `watch`; the phone sends an empty `Event` every **90 s** as heartbeat and nothing else unless
  there is news. The heartbeat is **best-effort**: Idle holds no wake lock, so while the phone's CPU sleeps
  (screen off, Doze) its timer does not fire, and a 200 s silence timeout on the Mac killed healthy streams and
  forced a full re-sync (seen on device: two reconnects in 35 min hands-off), which costs more wakeups than the
  heartbeat saves. **The Mac drives liveness instead** (`IdleLiveness`, Core): the idle stream has no silence
  timeout (7 days, the session's own limit); when no frame has arrived for **240 s** the Mac sends
  `hello(timeout: 15)` on the same client (an incoming packet wakes the phone). Answered: keep the stream, no
  reopen, no re-sync, and the clock restarts. Not answered: `lostConnection()` and the usual backoff reconnect.
  Any frame, heartbeat or news, also restarts the clock. If the stream itself ends, the old `hello` check
  (Events.swift) applies. Active keeps its 10 s heartbeats, its 25 s read timeout and the phone's locks.
  Trace lines: `probe: hello sent after N s of silence`, `probe: answered|no answer -> keep stream|reconnect`.
- `Event.battery_percent` (9): in the first frame and whenever the level changes. The Mac drops its 60 s `hello`
  poll for the battery. Idle phone: read the sticky `ACTION_BATTERY_CHANGED` intent at each heartbeat (no
  receiver registered). Active: at the 5 s volume check.
- `Event.calls` (10) and `NotificationState.calls` (4): see Calls. `POST /calls/action` `CallActionRequest` →
  `ItemResult` (`error` non-empty = nothing happened).
- Notification rules gain `new_apps_on` and `calls_enabled` (`NotificationAppList` 3–4, `NotificationPrefsRequest`
  4–7) and `NotificationApp.suggested` (4).

## Notifications: only the apps that matter

006 mirrored every app unless switched off. Now **only chosen apps are mirrored** (`new_apps_on = false`).

- A built-in **suggested** list is switched on when the app is installed: messaging (`com.whatsapp`,
  `com.whatsapp.w4b`, `org.telegram.messenger`, `org.thoughtcrime.securesms`, `com.google.android.apps.messaging`,
  `com.samsung.android.messaging`), mail (`com.google.android.gm`, `com.microsoft.office.outlook`), work chat
  (`com.slack`, `com.microsoft.teams`), and the dialers for missed calls (`com.google.android.dialer`,
  `com.samsung.android.dialer`). The owner adds or removes others, on the phone or in the Mac's Settings.
- **Migration** of a phone that already has 006 rules: the first start of this version sets `new_apps_on = false`,
  keeps every explicit **off**, and turns **on** the suggested apps that are installed plus the apps that were
  explicitly on. Apps that were on only by default become off. Done once (a `rulesVersion` pref).
- The 006 filters (ongoing, silent, system categories, ...) still apply on top.

## Calls

- **Source: the call notification**, through the listener 006 already has. No new permission. A posted
  notification is a call when `category == CATEGORY_CALL` or its template is `Notification$CallStyle`; this
  catches the dialer (Pixel `com.google.android.dialer`, Samsung `com.samsung.android.incallui`) and VoIP apps.
- **State:** `EXTRA_CALL_TYPE` (API 31: 1 incoming → RINGING, 2 ongoing → ONGOING, 3 screening → RINGING); without
  it, a notification with a `fullScreenIntent` is RINGING, otherwise ONGOING. Removal of that key → ENDED.
- **Caller:** `EXTRA_CALL_PERSON` name, else the title. `number` only when the notification shows one apart from
  the name.
- **Actions:** `EXTRA_ANSWER_INTENT`, `EXTRA_DECLINE_INTENT`, `EXTRA_HANG_UP_INTENT` when present (CallStyle);
  otherwise the notification's actions matched by semantic action (`SEMANTIC_ACTION_CALL` for answer) and then by
  title ("Answer", "Decline", "Hang up", "End call", case-insensitive) as last resort. `can_answer` / `can_decline`
  say what was found. Answering answers **on the phone**; audio stays there.
- Calls skip the 006 exclusions (they are ongoing and foreground-service notifications), skip the per-app rules,
  and are **never queued**: a ring that waited 10 minutes is no use. `calls_enabled` (default on) turns them off.
- **Mac:** a `CallPanel`: borderless, non-activating `NSPanel` at the top-right under the menu bar, floating
  level, visible on all Spaces, about 340×84 pt: app icon/name, caller, **Decline** and **Answer on phone**. It
  shows in Idle with no window and no Dock icon. ONGOING collapses it to the menu-bar icon (a call dot and
  "On a call · 2:13" in the menu); ENDED removes it. No ringtone on the Mac; one system notification sound when
  it starts ringing. Missed calls arrive as the dialer's own missed-call notification (suggested list).

## Mac app

- **Agent lifecycle.** Runs from login (`SMAppService.mainApp`; Settings ▸ General "Open at login", on by default
  once a phone is paired). A launch as a login item (`keyAELaunchedAsLogInItem` in the open-application Apple
  event) starts in Idle with no window; any other launch opens the window. Closing the window does not quit
  (`applicationShouldTerminateAfterLastWindowClosed` = false); the activation policy goes `.regular` while a
  window is visible and `.accessory` otherwise. ⌘Q and the menu's Quit really quit.
- **Menu-bar extra** (`MenuBarExtra`, menu style), monochrome phone glyph; a dot when unread notifications or a
  call. Items: phone name · battery · link (or "Not connected" / "Looking for your phone…"); Open macHand;
  Notifications (n) → opens the window on the panel; Clipboard sharing ✓; while on a call, "On a call · 2:13";
  Settings…; Quit macHand. This replaces 006's "no menu-bar item".
- **Lean idle connection.** Split today's `AppModel.connect` in two:
  - `connectIdle`: `hello`, idle event stream, `notifications.attach`, clipboard attach, calls. Nothing else.
  - `activate()` (on Idle → Active): `ThumbCache`, `InfoCache`, `ThumbLoader`, `PreviewContext`, favorites,
    open the last location (or the first favorite), trash size, copies, transfer-queue attach, event stream in
    active mode with `watch`.
  - `deactivate()` (on Active → Idle): cancel the listing, reset the loader, empty the image LRU, release the
    caches and `PreviewContext`, drop `entries`/`all`/`byId`/metadata, reset duplicates and collections; keep the
    location and history to restore on the next activate; reopen the event stream in idle mode.
- **Loops that stop in Idle:** `lookForEdits` (2 s) runs only while Active or while `OpenedFiles` has edits to
  watch; the 60 s battery poll goes (event field); pasteboard poll is 0.5 s Active and 1.0 s Idle, on a timer with
  50% tolerance so the system can coalesce wakeups.
- **Reconnecting.** Replace the fixed 4 s retry with backoff 2, 4, 8 … 60 s. Reset the backoff and try at once on
  an `NWPathMonitor` change (satisfied / interface change), on `NSWorkspace.didWakeNotification`, and when a
  long-lived `NWBrowser` for `_andmac._tcp` sees the paired phone's TXT `id` appear. Close the connection on
  `willSleepNotification`.
- Banners (006/007) and the call panel work with no window.

## Android app

- **Always on.** After pairing, the server is wanted by default (`Prefs.wanted` true unless the owner pressed
  Stop). It starts at boot and after an update (already), when the app opens, and the service keeps a
  `ConnectivityManager` network callback to re-register the NSD advertisement when Wi-Fi changes.
- **Foreground notification:** a new channel `background` with `IMPORTANCE_MIN` (no status-bar icon, no sound)
  while Idle: "macHand · Clipboard, notifications and calls". Active keeps today's "Connected to <Mac>" text
  with Disconnect / Stop. (A channel's importance cannot be lowered in code once created, hence a new channel id.)
- **Power state** in `server-core`: `AndMacServer.power: StateFlow<Power>` (`IDLE`, `ACTIVE`), computed from open
  streams' modes and `Activity.active`. `ServerService` acquires the wake lock and Wi-Fi lock on ACTIVE and
  releases them 15 s after IDLE.
- **Idle event loop:** `woken.receive()` with a 90 s timeout instead of 1 s; no `changes.watch` (no MediaStore
  `ContentObserver`, no `FileObserver`); no volume or trash queries; battery at heartbeat.
- **Lazy start of heavy parts:** `ThumbService` (worker threads, disk cache), the trash purge thread, and the
  MediaStore enricher are created on first use by an active request, not when the service starts. Netty: small
  fixed thread groups (`connectionGroupSize = 1`, `workerGroupSize = 2`, `callGroupSize = 4`).
- **Battery optimization:** Home shows a card "Let macHand run in the background" until
  `PowerManager.isIgnoringBatteryOptimizations` is true; the button sends `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`
  (permission `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`). On Samsung the card also says to set the app to
  "Unrestricted" in Battery settings. This is the owner's step; the app cannot do it.

## Mac implementation notes

Where building it showed something the text above did not say:

- **Mode inputs.** Window visible = the main window is on screen (not closed, minimised, or hidden with the app);
  Settings does not count. Transfers count while any is queued, running or verifying. Review counts while it is open.
  `ModeGovernor` (AndMacCore) holds the 30 s grace; `AppModel.evaluateMode()` is called from each input.
- **Old phones.** Without the `background` capability the stream is asked as before (no `mode`, read timeout 25 s,
  `watch=` always present); the rest of Idle still applies (no explorer caches, no edit loop, slow pasteboard poll).
- **Opened copies.** `lookForEdits` runs while Active and, in Idle, for an hour after a file was handed to another app.
  An edit found in Idle waits for the window: there is no panel for it outside the window.
- **Bonjour browse only while the phone is missing.** 008 says long-lived; running it while connected finds nothing,
  so `PhoneWatch` starts when the connection is lost (or never made) and stops when it is up. `LinkWatch`
  (`NWPathMonitor`) and the sleep/wake observers are always on and cost nothing between events.
- **Login launch.** The `Window` scene is created by SwiftUI before the app delegate sees the launch event, so for the
  first 4 s of a login launch any main window that appears is ordered out again (a brief flash is possible). Menu
  "Open macHand" uses `openWindow`, captured by the always-present menu-bar label.
- **"Open at login" is registered once** (`login.decided`) the first time a phone connects, from the bundled app only.
  `ANDMAC_DRIVE` or `ANDMAC_NO_LOGIN_ITEM` skip it, so development runs never register anything.
- **Calls.** `CallLog` is never saved. A call already ringing when the Mac connects is shown. Answer / Decline wait for
  the phone's news (the buttons disable meanwhile); a refusal (`ItemResult.error`) shows in the panel.
- **Dev driver.** `power active|idle|auto` forces the mode; `call ring [name]|answer|end` makes up a call (the buttons
  then act on the log, no phone needed); `snap call|status|main <png> [light|dark]` writes a window's own drawing
  (the screen cannot be captured by the session that builds this; the menu-bar menu cannot be drawn this way, so
  `menubar-open` + `menubar-dump` list its entries as text); `login item`: `--login-item` or `ANDMAC_LOGIN_ITEM=1`
  starts as a login launch.

## Idle memory after Active

Footprint of the release bundle (`footprint <pid>`), connected to the phone, one trip through a 3,987-item folder
(`power active`, 20 s, `power idle`, 40 s):

| | Fresh Idle | Active | Idle after the trip |
|---|---|---|---|
| Before | 44 MB | 92 MB (peak 95) | 76–86 MB (63 MB after a long wait) |
| IOSurface cells released | 44 MB | 92 MB | 76 MB (IOSurface 11 MB → 0) |
| + `MallocSpaceEfficient=1` | 34 MB | 63 MB | **43 MB** (3 min Idle after it: CPU 0.00 %, 0.60 wakeups/s) |

What was retained, found with `footprint`, `vmmap` and `heap -s`:
- **IOSurfaces (≈ 11 MB), real.** The hidden window's grid and list cells kept their thumbnails as layer contents.
  `ThumbGrid` now clears the visible cells and re-registers the cell class when the listing is emptied.
- **Malloc pages (≈ 30 MB), fragmentation rather than a leak.** The live heap grew only 6 MB over the trip (23 → 29 MB)
  while "Malloc Small" grew 30 → 62 MB: small survivors (SwiftUI property lists, decoded metadata) sit scattered
  among the freed thumbnail and listing buffers, so no page is empty. `malloc_zone_pressure_relief` returns 0 bytes
  (kept after `deactivate()` anyway, it is cheap), and GRDB pools, file sessions and the loader were not the cause.
  `MallocSpaceEfficient=1` packs allocations tighter and fixes it; it is set through `LSEnvironment` in `Info.plist`,
  so it applies when the system launches the app (login item, Finder, `open`) but not to a binary run from a shell.
- Not found: retained `ThumbLoader`, caches or `URLSession`s; they are released in `deactivate()`.

## Budgets (how "minimal" is checked)

| | Budget | How |
|---|---|---|
| Mac, Idle, connected, 10 min | CPU ≤ 0.2 % average; memory ≤ 60 MB (top's MEM, the physical footprint, not `ps` RSS); idle wakeups ≤ 5/s | `mac/scripts/idle-budget.sh` (`top -l` samples of `%CPU`, `MEM`, `IDLEW` for the app's pid; IDLEW is a running total, the script takes its rate). Measured 2026-12-09, release bundle, connected to a phone, window closed, 10 min: CPU 0.10 %, MEM 44.4 MB, 0.73 wakeups/s. After one trip through Active (3,987-item folder, `footprint`): see Idle memory after Active below |
| Mac, Idle, network | only heartbeats and real events | the phone's server log of requests |
| Phone, Idle, screen off, 1 h | no wake lock and no Wi-Fi lock held by the app; app CPU < 5 s/h; ≤ 40 heartbeats/h | `adb shell dumpsys power`, `dumpsys wifi`, `dumpsys batterystats app.machand.companion` |

## Android implementation notes

Where reality (or testing) made the Android side differ from, or add to, the text above.

- **Suggested apps are a default, not a stored rule.** An app is mirrored if it is on, or on the suggested list and
  not explicitly off, or (with `new_apps_on`) any app but `android` / `systemui`. So a suggested app installed later
  is on without another migration. The migration (`NotificationRules.migrate`, `rulesVersion` = 1) still writes the
  suggested installed apps into `on`, as above.
- **Idle stream first frame** carries `battery_percent` and the queued notifications / access state, but no `volumes`
  or `trash`: an idle Mac does not show them.
- **Calls skip the event debounce** (200 ms) that batches notification bursts.
- **A disconnect** (`AndMacServer.disconnect`) wakes idle streams at once instead of at their next heartbeat.
- **Power** is recomputed when a stream opens or closes and when a transfer starts or ends. A stream that the Mac
  dropped without a clean close is only noticed at its next write, so the phone can stay ACTIVE for up to one
  heartbeat (10 s active, 90 s idle) after a Mac vanishes; the locks go 15 s after that.
- **Lazy parts:** `ThumbService` and the MediaStore enricher are built on first use; the trash purge thread starts the
  first time the phone goes ACTIVE (`PurgeWorker` still runs on its own schedule).
- **No timer on an idle connection.** `MutualTls.keepFlushing` (the Ktor 3.0.3 HTTP/2 flush workaround) used to run a
  250 ms timer per connection even when the client was silent: on the S23 that was 3.6 wakeups/s and about 19 CPU-s/h
  on a Netty thread with only an idle stream open. It now schedules one flush 25 ms after each write, so an idle
  connection has no timer and a heartbeat or call event still flushes itself.
- **Request log:** a debuggable build logs every request's method and path under tag `andmac-req` (`adb logcat -s andmac-req`),
  which is what the Idle network budget is checked against. Heartbeats are stream frames, not requests, and are not logged.
- **Testing aids (debug build / dev server):**
  - Fake calls on the phone, no real call: `adb shell am broadcast -n app.machand.companion/.TestNotifyReceiver -a app.machand.companion.TEST_CALL --es caller "Ann Lee" --es state ringing --es style category`
    (`--es style callstyle` for a real `Notification.CallStyle`, `--es state ongoing` for an ongoing call);
    `-a app.machand.companion.TEST_CALL_END` ends it. Answer / Decline / Hang up from the Mac (or the notification) are
    logged under tag `andmac-test`.
  - JVM dev server (`./gradlew :server-core:runDevServer`): type commands on its stdin, or append lines to
    `$TMPDIR/andmac-dev-commands`: `call ring [name]`, `call ongoing`, `call end`, `battery N`, `notify title | text`,
    `power`. Answer / Decline / Hang up requests change the fake call and are printed (`CALL ACTION ...`).

## Known limits

- Phone → Mac clipboard still needs a tap or a share (007).
- Answering from the Mac answers on the phone; audio stays on the phone (the Mac as a headset is Phase 4).
- Silencing the ringer needs the default-dialer role; not done.
- OEM battery managers (Samsung) can still stop the service if the owner does not lift battery optimization.
- The login item needs the bundled app (`mac/build-app.sh`); a bare `swift run` does not register.
- The menu's "On a call · 2:13" is read when the menu opens; a menu cannot tick.
- Banners need a code-signed build (006); an ad-hoc build falls back to `osascript` banners without buttons. The call
  panel does not depend on that.
- On a ringing call, Wi-Fi power save on the phone can delay the Mac's panel by a few hundred milliseconds.
- The S23 (One UI) lists the `background` channel at importance LOW (2) although MIN was requested, so the idle
  notification may still show a small status-bar icon; the owner can lower it in the app's notification settings.
- Samsung's in-call UI (`com.samsung.android.incallui`) posts its ongoing-call notification as `category=call` with one
  action and no CallStyle extras; it is read through the category and action-title fallbacks.
