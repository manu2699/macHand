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
   writes a small manifest (`DropBatch` JSON) and wakes the main app with `machand://drop?batch=<id>`
   (`CFBundleURLTypes` on the app). The manifest lives in the **app group** container (`Outbox/<id>/`).
   Items that already are files on disk are referenced by path, not copied (a 4 GB video must not be copied
   twice); only data-backed items (a screenshot from the share sheet, selected text) are written into the
   group container. Fallback when no app group is available (an ad-hoc signed dev build): the manifest is
   base64 in the URL, which is enough for paths, text and links but not for data-backed items, which then fail
   with a clear message.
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

Banners use the 006 machinery (`UNUserNotificationCenter`, the `osascript` fallback on unsigned builds). The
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
- **Progress.** Sender: ongoing notification "Sending *n* items to *Mac*" (phone) or the Transfers list
  (Mac); the phone's counts come from the server's existing `TransferActivity`. Receiver: the normal
  Transfers list on the Mac; the phone shows "Receiving…" using the same activity.
- **Offline / interrupted.** Phone side: offers queue for **15 minutes**, at most 20 offers (oldest dropped); the
  next event stream gets them in its first frame, marked `replayed`. Staged files are removed when acked,
  expired, or on the next service start. A transfer cut mid-way resumes (queue behaviour); the staged file's
  TTL restarts on every byte served. Mac side: batches wait 15 minutes in memory; text/links likewise.
  After the TTL the sender's notification becomes "Not sent: your Mac was not connected" with **Try again**
  on the phone; on the Mac a banner says the same.
- **Multiple Macs.** An offer goes to every open stream; the first ack wins and later pulls get 410 Gone.

### Protocol (`proto/andmac.proto`, capability `macdrop`, all additive)

- Phone → Mac: `Event.drops_offered` (field 8): `DropOffer { id, kind (FILE|TEXT|URL), name, size, modified_ms,
  mime, text, batch, batch_index, batch_count, replayed }`; `Event.drops_withdrawn` (field 9): ids the phone
  cancelled.
- Mac → phone, unary: `/drop/ack` (`DropAck { ids, status: RECEIVED|FAILED|DECLINED, detail }`),
  `/drop/text` (`DropText { text, is_url, from }`), `/drop/received` (`DropReceived { files: [DropFile{path,name,size}], from }`).
- `/hello` capabilities gains `"macdrop"`. An older Mac ignores field 8; an older phone does not advertise it
  and the Mac hides its Share target's "send" (shows "Update the macHand app on your phone").

## Known limits

- **Share extension needs a Developer ID build** (app group + sandbox); the unsigned dev build only supports the
  file-path/URL-scheme fallback. Verified only to compile on this machine.
- **No discovery without a connection.** Like everything else in macHand, macDrop only works while the Mac is
  connected to the phone (Wi-Fi or adb). An AirDrop-style "wake and find" is out of scope (non-goal: no relay).
- Android may not show the Direct Share shortcut until the system has ranked it; the plain "macHand" entry
  always works.
- Folders are not accepted from the Android share sheet (the system does not offer them).
- Open on the phone uses a `FileProvider` URI; apps that cannot read it fall back to "no app can open this".
