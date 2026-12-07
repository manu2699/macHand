# P1a report: secure pairing, stable ids, scalable grid

Date: 2026-12-07. **On-device validation of pairing, stable ids and the new grid is still pending**: the
phone and the Mac were both locked when the work finished.

## Done

| Item | Commit |
|---|---|
| Empty / failed thumbnails show a type icon (the grey `.temp-*.mp4` cells were 0-byte aborted recordings) | `9cf45dc` |
| Mutual TLS pairing with one-time codes, unpair on both sides, Keychain storage | `cc3faeb` |
| Stable file ids from MediaStore `_id`, path fallback ([005](decisions/005-file-ids.md)) | `7dc7033` |
| `NSCollectionView` grid with viewport-driven prefetch and cancel | `3b5f9fd` |

## Validated

- Phone-side tests 16/16 on the JVM: wrong pin, no certificate, unpaired client, replayed code, expired
  code, repeated guesses, unpair revoking an open connection, stable id across rename/move, root
  confinement of index ids.
- Mac tests 12/12, including the real Keychain store (`ANDMAC_KEYCHAIN_TEST=1 mac/test.sh`).
- Mac probe against the JVM server over h2: pair, reconnect, replayed code refused, wrong pin refused,
  unpair, revoked identity refused.
- On the phone (shell only): MediaStore `_id` survives file rename, move and parent-folder rename.
- APK with all changes is installed on the SM-S911B.

## Grid measurements (JVM server, 3,009 images, this Mac; NOT the phone)

Release build, warm Mac cache, screen locked.

| Measure | Value |
|---|---|
| Listing | 71 ms |
| First screen filled | 128 ms |
| Memory (footprint) | 35 MB at first screen, 171 MB peak after scrolling to the end |
| Scroll at 1,500 pt/s: main-thread work per step | p50 3.0 ms, p95 16 ms, 31 of 900 over 16.7 ms |
| Scroll at 9,000 pt/s | p50 7.8 ms, p95 37 ms, 108 of 403 over 16.7 ms |

The scroll figures are **not presented frames**: with the display asleep no frames are produced, so the bench
times forced layout and drawing per 60 Hz step. Treat them as an upper bound to re-check with the screen on.
If fast scrolling really drops frames, the next step is profiling cell drawing (debug and release builds
measured the same, so it is AppKit work).

## To finish on the phone

1. Unlock the phone and the Mac.
2. In the app: Stop/Start server, "Pair a Mac", paste the payload into the Mac app (first real Keychain use).
3. `ANDMAC_AUTOCONNECT=1 ANDMAC_START_PATH=/storage/emulated/0/DCIM/Camera ANDMAC_BENCH=1 mac/.build/release/AndMacApp`
   for time to first screen, dropped frames and memory on 3,924 items (run cold and warm).

Old P0 pairing is void: protocol v2, new QR. Mac thumbnails cached under path ids are refetched once.

## Deviations

1. Ktor's SSL connector only takes a static trust store, so its Netty `SslHandler` is replaced per connection
   with one using our pinning trust manager (`MutualTls.kt`). Depends on Ktor naming that handler `ssl`;
   recheck on Ktor upgrades. Not yet run on Android.
2. While a pairing window is open the TLS handshake accepts any client certificate; only `/pair` works for it.
3. The Mac still takes the QR payload pasted, not scanned.
4. A file-based credential store exists for tests, the probe and dev runs (`ANDMAC_STATE_DIR`). Default is the
   Keychain. Without Xcode this is the login keychain via deprecated `SecKeychain` calls, and each rebuild of
   the unsigned app will make macOS ask for Keychain access again.
5. New dependency: `apple/swift-certificates`, to create the Mac's certificate.
6. 003 velocity-aware loading is only approximated: viewport changes are coalesced over 50 ms; there is no
   T1-only mode during fast scrolls.
7. Grid thumbnails are aspect-fit (so the placeholder and image share a rectangle), not square-cropped.

## Open questions

- Does `MutualTls` negotiate h2 with Android's TLS provider? (P0 used the stock Ktor handler.)
- Do MediaStore width/height/orientation give correct placeholders for portrait photos on this device?
- Unpairing while the phone is unreachable only forgets it on the Mac; the phone keeps the Mac until removed there.
- `CLAUDE.md` does not list decision 005 yet.
- The thumbnail loader's cancel and priority logic has no unit test (needs a fake client).
