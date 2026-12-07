# 001 — Transport and protocol

- **Status:** Accepted
- **Date:** 2026-12-04
- **Scope:** How the Mac client and the Android phone find each other, connect, secure the link,
  and exchange control messages, file data, and events.

## Context

MTP on macOS is unreliable (macOS's `ptpcamerad` claims the device; newer macOS blocks disabling
it) and the protocol itself is slow and serial: no parallel requests, no seekable streaming, no
change notifications. Browsing, previewing, and cleaning up large folders (5k–50k items) needs
parallel requests, seekable streaming, and push events. A companion app on the phone gives us
all of that and lets the phone do work close to the data (thumbnails, indexing, trash).

## Decision

### Architecture
- **Companion Android app runs the server; the Mac app is the client.**
  - The phone holds the data; the Mac drives the UI.
  - The Mac only makes outbound connections, so no macOS firewall prompt.
- The same protocol (layers below) runs over every link. The link is only "how we get an IP
  connection to the phone".

### Links (layer 1)

| Link | Status | Notes |
|---|---|---|
| Wi-Fi, same network | **Primary** | Default for daily use. |
| USB via `adb forward` | **Wired path** | Needs Developer options + USB debugging (one-time). Mac app bundles `adb` initially; implementing the adb wire protocol natively is a possible later improvement. |
| Phone hotspot | Later (not v1) | Fallback when there is no shared network. |
| Bluetooth / BLE | Later | Never for data; possibly for presence/wake-up only. |
| **USB tethering (CDC-NCM)** | **Rejected** | macOS can route all its internet traffic through the phone, consuming the user's mobile data. Also: the app cannot toggle tethering (system-only permission), some carriers block it, and older RNDIS-only phones do not work on Apple Silicon. |
| MTP | Optional fallback adapter | Read-mostly browsing when the companion app is not installed. Not part of the core protocol. |

### Discovery and link choice (layer 2)
- Bonjour/mDNS service type `_andmac._tcp` (Android `NsdManager`, macOS `NWBrowser`).
- Fallbacks: last known IP; IP list embedded in the code the phone can show (pairing fallback).
- Device identity = device ID + certificate fingerprint, **never the IP**. The same phone seen on
  two links is one device.
- Prefer the fastest available link (USB/adb > Wi-Fi) and allow switching mid-session.
  Transfers survive a switch because every transfer is resumable by byte offset.
- Handle the macOS Local Network privacy permission.

### Security (layer 3)
- **Pairing (changed 2026-12-07):** the Mac shows a QR code, the phone scans it. Each side pins
  the other. See "Pairing flow" below.
- **Transport encryption:** TLS 1.3 with self-signed certificates and mutual pinning. No CA, no
  passwords.
- Encrypt over USB/adb as well: AES-GCM is hardware-accelerated on both sides, and one code path
  is simpler.
- Noise Protocol was considered; TLS chosen for platform tooling (Network.framework, Android
  `SSLContext`).

#### Pairing flow
1. The Mac shows `andmac://mac?v=3&fp=<Mac cert SHA-256>&code=<128-bit random>&name=<Mac name>`.
   The code is new each time, lives 2 minutes, and is replaced while the screen stays up.
2. The phone scans it with its own scanner (in the app) and **asks the owner to Allow**. For
   2 minutes it then accepts that one certificate, and only on `POST /pair/scanned`.
3. The phone cannot dial the Mac (the Mac never listens), so the Mac looks for the phone: it asks
   every `_andmac._tcp` advertisement, and the adb forward if a cable is in. Other phones refuse
   the TLS handshake.
4. The scanned phone records the Mac (once) and answers with `Pair-Proof` =
   HMAC-SHA256(code, "andmac-pair-v3\n<phone cert>\n<Mac cert>"). The Mac pins the certificate it
   actually reached only if the proof matches. The code itself never crosses the network.

- The phone knows the Mac from the QR; the Mac knows the phone from the proof. An impostor on the
  network has no code, so it cannot be pinned.
- Someone who photographs the Mac's screen within 2 minutes could pose as a phone to that Mac
  (they would receive nothing from the real phone). The reverse was true before, and worse: a
  photo of the phone's screen gave access to its files.
- No `andmac://` link handler on the phone: a web page or another app must not be able to start
  pairing.
- First pairing over Wi-Fi needs Bonjour. Without it: use a cable, or the fallback below.
- **Fallback:** the phone can still show its own code (`andmac://pair?v=2&...` with fingerprint,
  one-time code, IPs) to be pasted into the Mac, redeemed at `POST /pair`.

### Control and data protocol (layers 4–5)
- **HTTP/2 over TLS.**
- **Protobuf** for control messages: one shared `.proto` schema, generated Swift and Kotlin types.
- Listings: Protobuf, zstd-compressed, paged with a cursor.
- File data is plain HTTP bytes, not Protobuf:
  - Download/stream: `GET /file/{id}` with `Range` support (seekable video, resumable downloads).
  - Upload: `PUT` with `Content-Range`; `HEAD` reports bytes received so far (tus-style resume).
- Thumbnails: batched requests (many IDs per request) multiplexed on the control connection.
- Connection pool: one connection for control + thumbnails, 2–4 for bulk transfers, so large
  copies never starve browsing.
- `/hello` handshake exchanges protocol versions and capabilities, so the two apps can update
  independently.

### Events (layer 6)
- One long-lived phone → Mac stream (WebSocket or a streaming HTTP/2 response) for file changes,
  storage changes, transfer progress, battery, and later clipboard and notifications.
- Mac → phone actions use normal requests.

### Server lifecycle on Android
- Foreground service of type **`connectedDevice`** (not `dataSync`, which Android 15 caps at
  6 hours per 24 hours).
- Register the Mac as a companion device via `CompanionDeviceManager` for background-start
  privileges.
- **Started on demand, not always on:** on joining a trusted Wi-Fi network, on USB connection,
  from a Quick Settings tile, or by opening the app. Stops after an idle timeout once the Mac
  disconnects.
- Later: companion BLE presence to wake the phone when the Mac is near.

## Consequences

- Requires installing a companion app on the phone (accepted in the spec).
- Wired use requires Developer options/USB debugging, a one-time step for power users. Users who
  will not enable it use Wi-Fi.
- AVPlayer will not trust our self-signed certificates directly: video playback needs an
  `AVAssetResourceLoaderDelegate` or a local loopback proxy on the Mac.
- `MANAGE_EXTERNAL_STORAGE` and related permissions will matter for Play Store distribution
  (tracked separately).

## To validate in the P0 spike

- Throughput: Wi-Fi vs. adb on the owner's phone.
- Time to first screen of thumbnails in a 5k-item DCIM.
- Video seek latency through AVPlayer over TLS.
- Server start latency for each trigger (Wi-Fi join, USB, tile).

## Open

- Test device and Android version.
- Whether to replace the bundled `adb` binary with a native adb protocol implementation.
