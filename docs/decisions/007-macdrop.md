# 007 — macDrop (quick send, both directions)

- **Status:** Accepted
- **Date:** 2026-12-10
- **Scope:** An AirDrop-like "send this to my Mac / my phone" that lives in the system share menu on both
  sides. Files, images, text and links. Builds on 001 (transport), 005 (ids) and the transfer queue; adds no new
  connection, no new port and no new trust.

## Decision

macDrop is **two small features that share one vocabulary**: a *share target* on each OS that stages the items,
and a *receiver* on the other side that pulls or accepts them over the existing mutually-pinned HTTP/2
connection. Nothing is pushed blindly: the sender announces, the receiver fetches with the same resumable,
hash-verified copy code the file explorer already uses.

### Direction 1 — phone → Mac (the phone is the server, so the Mac pulls)

The phone cannot open a connection to the Mac (001: phone is the server, the Mac is the client). So a
phone-initiated send is an **offer on the event stream, and the Mac pulls**:

1. **Share target (Android).** `ShareActivity` (translucent, no UI of its own) has intent filters for
   `ACTION_SEND` and `ACTION_SEND_MULTIPLE` with `*/*` and `text/plain`. It is the "macHand" entry in the system
   share sheet. A Direct Share shortcut ("Send to *Manu's MacBook*", `ShortcutManagerCompat` sharing shortcut
   with category `app.machand.companion.category.MAC_DROP`) is published for each paired Mac, so the Mac shows
   in the top row of the sheet; it is the same activity with the shortcut id as an extra.
2. **Staging.** `content://` URIs are copied (streamed, never held in memory) into
   `cacheDir/drop/<offer id>/<name>`. Staging is needed because a content URI grant dies with the sharing
   activity, while the Mac may pull seconds or minutes later. Text and URLs need no staging: they ride inside
   the offer (≤ 256 KiB).
3. **Offer.** `DropHub` (in `server-core`, behind a `DropBridge` interface like 006's `NotificationBridge`, so it
   is testable on a JVM) turns each item into a `DropOffer` and puts it on every open `/events` stream as
   `Event.drops_offered`. Offers made while no Mac listens wait (below).
4. **Pull.** The Mac downloads a file offer exactly like any phone file: `GET /file?id=<offer id>` (ranges,
   resume) and `POST /hash` for the integrity check. `DropHub` resolves ids with the prefix `drop:` before the
   file source is asked, so **no new byte path exists**: `/file` and `/hash` gain one lookup, nothing else.
   The Mac's `TransferQueue.download` is used unchanged, so progress, pause, resume after a Wi-Fi blip and the
   verify-then-place step all come for free and the item shows in the Transfers list.
5. **Ack.** When the copy is verified (or failed), the Mac calls `POST /drop/ack` with the offer ids and a
   status. The phone deletes the staged file and flips its notification from "Sending…" to "Sent to Mac" or
   "Couldn't send". An offer nobody acks is dropped with its staged file after a TTL (below).

Why not reuse `NotificationBridge`-style "reply" semantics or a WebSocket push: the event stream is already open
all day, merged per burst, and replayable; an offer is just another thing it carries.

### Direction 2 — Mac → phone (the Mac is the client, so it pushes)

1. **Share extension (Mac).** A Share Extension (`NSExtensionPointIdentifier = com.apple.share-services`)
   named "macHand" appears in every app's Share menu and in Finder's right-click ▸ Share. It accepts files,
   images, plain text and URLs (activation rule on `NSExtensionItem` attachments).
2. **Hand-over to the app.** The extension is sandboxed and short-lived; it does not talk to the phone. It
   builds a `DropBatch` (paths and links only) and wakes the main app with
   `machand://drop?b=<base64url JSON>` (`CFBundleURLTypes` on the app; the type lives in the tiny
   `MacDropShared` target so the extension needs none of the app's dependencies). Items that already are files
   on disk are passed **by path**, never copied (a 4 GB video must not be copied twice): the sandbox extension
   the system gave the share extension is not needed because the app is not sandboxed. Items that are only data
   (a screenshot from the share sheet, selected text) are written into the extension's own temp folder; the app
   moves them into `~/Library/Application Support/macHand/Outbox/<batch>/` at once and deletes them after the
   send. Reading another app's container may show macOS's one-time "access data from other apps" prompt.
   **No app group is used**: a group needs a restricted entitlement and a provisioning profile, which would make
   the app fail to launch when built without one.
3. **Send.** The main app (`MacDrop`) queues the files with the existing `TransferQueue.upload` into
   `<primary volume>/Download/MacHand` (folder made with `/mkdir`, `existing_ok`), then tells the phone with
   `POST /drop/received` so it can show its notification once the files are verified and visible. Text and
   links go as `POST /drop/text` (one unary call, ≤ 256 KiB).
4. **Offline.** If no phone is connected, the batch waits in memory in the app (15 min) and goes when the
   phone connects; the user gets a banner "macHand will send when your phone is connected".

### Build approach for the Mac extension (SwiftPM, no Xcode project)

`mac/` is a SwiftPM package assembled into an app bundle by `build-app.sh`; there is no `.xcodeproj` and this
decision does not add one. An `.appex` is just a bundle with an executable whose entry point is
`NSExtensionMain` instead of `main`, so:

- New SwiftPM `executableTarget` **`MacDropShare`** (depends on `AndMacCore` only for the shared manifest type),
  linked with `-Xlinker -e -Xlinker _NSExtensionMain`.
- `build-app.sh` builds it, places the binary in `macHand.app/Contents/PlugIns/MacDropShare.appex/Contents/MacOS/`,
  copies its `Info.plist`, and signs inside-out: the appex first with `MacDropShare.entitlements`
  (`com.apple.security.app-sandbox`, `com.apple.security.application-groups`), then the app.
- The principal class is an `NSViewController` subclass (`@objc(ShareViewController)`), no storyboard.

An extension from an ad-hoc signature is unreliable on macOS (the app group requires a real team id; pluginkit
may refuse or sandbox-deny it). Developer ID signing is the supported path, the same constraint 006 records for
banners. If SwiftPM proves too fragile for the extension later, the fallback is a tiny Xcode project that builds
only the appex; the manifest format and URL scheme do not change.

### Receive UX

| | Mac receives | Phone receives |
|---|---|---|
| Files | Saved to `~/Downloads` (setting: Settings ▸ Transfers ▸ "Received from phone"). Name clash → numbered, never replace. Banner "*N files* from *Pixel*" with **Open** and **Show in Finder**. | Saved to `Download/MacHand/` on the primary volume, scanned into MediaStore at once (shows in Gallery / Files). Notification "*name* from *MacBook*" with **Open** (`FileProvider` content URI, `ACTION_VIEW`). |
| Link | Banner "Link from *Pixel*"; clicking opens it in the default browser. Not opened automatically. | Notification "Link from *MacBook*"; tap opens it. |
| Text | Copied to the Mac clipboard and the banner says so ("Copied to clipboard"). | Notification with the text and **Copy** (a background service cannot set the clipboard on Android 10+; the action runs a no-UI activity that can). |

Banners use the 006 machinery (`PhoneNotifications.postDrop`) (`UNUserNotificationCenter`, the `osascript` fallback on unsigned builds). The
phone notification channel is its own ("macDrop", `IMPORTANCE_DEFAULT`) so the owner can silence it without
touching the connection notification. This app's own notifications are never mirrored back (006 already
excludes them).

### Accept policy, size, progress, failure

- **Auto-accept from paired devices.** A device that passed mutual TLS pinning (001) is trusted; there is no
  per-transfer prompt, since the owner owns both ends and pairing already needed a QR scan. The share sheet
  action *is* the consent on the sending side. A setting to "Ask before accepting" is deferred (not built).
- **Never overwrite.** Receiver renames on clash (`name 2.ext`); macDrop never uses `replace`.
- **Size.** No cap on files. The Mac refuses an offer if the destination volume has less free space than
  `size + 1 GiB` and acks it as failed with that reason. Text/links: 256 KiB.
- **Progress.** Phone as sender: an ongoing "Sending *n* items to *Mac*" notification (indeterminate, or
  "Waiting for *Mac*" if none is connected) that becomes "Sent to *Mac*" on the ack or "Not sent" on failure; the
  bytes themselves show in the app's existing transfer activity. Mac as sender and receiver: the normal
  Transfers list (it opens when a macDrop starts). Phone as receiver: the notification appears once the files
  are verified and in MediaStore.
- **Offline / interrupted.** Phone side: offers queue for **15 minutes**, at most 20 offers (oldest dropped); the
  next event stream gets them in its first frame, marked `replayed`. Staged files are removed when acked,
  expired, or on the next service start. A transfer cut mid-way resumes (queue behaviour); the staged file's
  TTL restarts on every request the Mac makes for it. Mac side: batches wait 15 minutes in memory; text/links likewise.
  After the TTL the phone's notification becomes "Not sent: your Mac was not connected. Share it again when it
  is" (the staged copy is gone); on the Mac a waiting batch is dropped silently after its 15 minutes.
- **Multiple Macs.** An offer goes to every open stream; the first ack wins and later pulls get 410 Gone.

### Protocol (`proto/andmac.proto`, capability `macdrop`, all additive)

- Phone → Mac: `Event.drops_offered` (field 8): `DropOffer { id, kind (FILE|TEXT|URL), name, size, modified_ms,
  mime, text, batch, batch_index, batch_count, replayed }`; `Event.drops_withdrawn` (field 9): ids the phone
  cancelled.
- Mac → phone, unary: `/drop/ack` (`DropAck { ids, status: RECEIVED|FAILED|DECLINED, detail }`),
  `/drop/text` (`DropText { text, is_url, from }`), `/drop/received` (`DropReceived { files: [DropFile{path,name,size}], from }`).
- `/hello` capabilities gains `"macdrop"`. An older Mac ignores field 8; an older phone does not advertise it
  and the Mac hides its Share target's "send" (shows "Update the macHand app on your phone").

## Test plan

Automated (run, passing): `DropHubTest` (queue, replay, ack, expiry, id/name safety; `./gradlew :server-core:test`),
`DropBatchTests` (URL hand-over; `mac/test.sh --filter DropBatchTests`). Both builds compile
(`./gradlew :app:compileDebugKotlin`, `swift build`), `mac/build-app.sh` produces the app with the appex.

By hand, on a paired phone and Mac (install the debug APK; needs a tap on the phone):
1. Phone ▸ Gallery ▸ Share one photo ▸ macHand. Mac: banner "From *phone*" with Open / Show in Finder; file in
   Downloads, same bytes and date; phone notification becomes "Sent to *Mac*".
2. Share 5 photos at once: one banner "5 files"; share a 1 GB video, switch Wi-Fi off for 20 s and on: it resumes.
3. Share a link from Chrome: Mac banner, click opens it. Share selected text: Mac clipboard has it.
4. Mac disconnected (quit the app), share a file: phone says "Waiting for Mac"; start the Mac app within 15 min:
   it arrives (banner marked as replayed). Wait 15 min instead: phone says "Not sent".
5. Mac ▸ Finder ▸ right-click a file ▸ Share ▸ macHand: phone notification with Open; file in `Download/MacHand`,
   visible in Gallery/Files. Share a screenshot (data-backed) and a text selection the same way: the text
   shows with Copy; a link opens on tap.
6. Fill the Mac destination volume (or choose a tiny disk image as Received folder), send a big file: phone
   says "Not sent to *Mac*: your Mac has not got room".
7. Direct Share: pair, open any share sheet: the Mac's name is in the top row (may take a minute to rank).

## Known limits

- **The share extension is verified to build, bundle and sign (ad hoc, sandboxed) only.** Whether the system
  lists an ad-hoc extension in the Share menu, and the container-access prompt for data-backed items, need a
  look on a real build; a Developer ID signature is the supported path (same class of limit as 006's banners).
- **Mac folders are not sent** (the Share menu offers them): the app says so; sending a folder means the
  existing folder upload in the file browser.
- **No discovery without a connection.** Like everything else in macHand, macDrop only works while the Mac is
  connected to the phone (Wi-Fi or adb). An AirDrop-style "wake and find" is out of scope (non-goal: no relay).
- Android may not show the Direct Share shortcut until the system has ranked it; the plain "macHand" entry
  always works.
- Folders are not accepted from the Android share sheet (the system does not offer them).
- Open on the phone uses a `FileProvider` URI; apps that cannot read it fall back to "no app can open this".
