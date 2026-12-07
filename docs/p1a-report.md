# P1a report: secure pairing, stable ids, scalable grid

Date: 2026-12-07. Validated on SM-S911B (Android 17) over Wi-Fi.

## Done

| Item | Commit |
|---|---|
| Empty / failed thumbnails show a type icon (the grey `.temp-*.mp4` cells were 0-byte aborted recordings) | `9cf45dc` |
| Mutual TLS pairing with one-time codes, unpair on both sides, Keychain storage | `cc3faeb` |
| Stable file ids from MediaStore `_id`, path fallback ([005](decisions/005-file-ids.md)) | `7dc7033` |
| `NSCollectionView` grid with viewport-driven prefetch and cancel | `3b5f9fd` |
| Listing: read the MediaStore version once, not per row (regression from `7dc7033`) | `ecde00d` |

## Validated

- Phone-side tests 16/16 on the JVM: wrong pin, no certificate, unpaired client, replayed code, expired
  code, repeated guesses, unpair revoking an open connection, stable id across rename/move, root
  confinement of index ids.
- Mac tests 12/12, including the real Keychain store (`ANDMAC_KEYCHAIN_TEST=1 mac/test.sh`).
- Mac probe against the JVM server over h2: pair, reconnect, replayed code refused, wrong pin refused,
  unpair, revoked identity refused.

### On the phone

- Mutual TLS over h2 works on Android; server starts in 832 ms.
- No certificate and an unknown certificate are refused (Wi-Fi and adb).
- Pairing from the Mac app stores the identity and record in the Keychain; the phone lists the Mac.
- Replayed code refused. Unpair from the phone and from the Mac both revoke access.
- All 4,036 files in DCIM/Camera get index ids. `_id` is unchanged by rename and move (shell check). A Mac cache hit after a rename
  was not seen end to end on the device (covered by unit test only).
- Portrait and landscape placeholders and thumbnails are placed correctly; the 0-byte videos show a film icon.

## Bonjour discovery (added after the first P1a pass, `4b7dce0`)

The phone advertises `_andmac._tcp` with its device id; the Mac tries the discovered address, then the last
one that worked, then the QR addresses, and saves what succeeded. Needed because the phone's IP changed
between P0 and P1a (`.104` to `.101`).

| On SM-S911B, saved address deliberately wrong | Result |
|---|---|
| Screen on | 3 of 3 connected via Bonjour, 0.41–0.46 s |
| Locked and dozing for 2 minutes | 3 of 3, 0.49–0.61 s |

Not covered: a long deep doze on battery (the phone was charging), a real network change while the server
keeps running, and networks that block multicast (then each connect waits 2.5 s before trying saved
addresses). The Mac app embeds an `Info.plist` with the Local Network usage text; the permission prompt was
not exercised. Tests: 14/14 Mac, including a real mDNS lookup on this machine.

## Grid on the phone (DCIM/Camera, 4,036 items, release build, 120 Hz display)

| Measure | Cold Mac cache* | Warm Mac cache* | Warm, after listing fix |
|---|---|---|---|
| First screen filled | 5.8 s | 3.8 s | 2.7–3.0 s |
| Late frames, steady 1,500 pt/s for 15 s | 10 / 1,786 | 7 / 1,792 | 6–10 / ~1,790 |
| Late frames, 9,000 pt/s to the end | 70 / 1,113 | 41 / 1,105 | 3–6 / ~1,170 |
| Frames over 50 ms | 0 | 1 | 0–3 (worst 103 ms) |
| Memory at first screen / peak | 37 / 419 MB | 40 / 528 MB | 37 / 542 MB |
| Visible cells filled after scrolling stops | 9.1 s | 0.8 s | 0–0.05 s |

\* Measured before `ecde00d`. "Cold" is the Mac cache only; the phone's cache was partly warm. A cold-cache
run after the fix: first screen 2.8 s, 4 / 1,796 and 3 / 1,181 late frames, none over 50 ms, 207 MB peak,
5.5 s to fill the screen after the fast scroll, 0 failed thumbnails.

- First screen is dominated by the listing: the phone logs `readdir` at 1.4–1.8 s of about 2.4 s total, the
  same cost as P0. The 003 target (first screen under 1 s cold) is **not met**.
- Peak memory varied from about 200 MB to 540 MB between runs, above the 256 MB decoded-image limit at the
  high end; not investigated.
- With a cold cache, filling the screen after a long fast scroll took 5.5 to 9 s. Likely the phone finishing
  earlier work, since it has no priority across batches; not confirmed.

## Grid without a display (JVM server, 3,009 images)

Used while both machines were locked. First screen 128 ms, 171 MB peak; main-thread time per forced scroll
step p95 16–37 ms. The on-device frame counts above supersede the scroll figures.

Old P0 pairing is void: protocol v2, new QR. Mac thumbnails cached under path ids are refetched once.

## Deviations

1. Ktor's SSL connector only takes a static trust store, so its Netty `SslHandler` is replaced per connection
   with one using our pinning trust manager (`MutualTls.kt`). Depends on Ktor naming that handler `ssl`;
   recheck on Ktor upgrades.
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

- Unpairing while the phone is unreachable only forgets it on the Mac; the phone keeps the Mac until removed there.
- Listing time (above): stream names before `readdir` completes, or list from the index first.
- `CLAUDE.md` does not list decision 005 yet.
- The thumbnail loader's cancel and priority logic has no unit test (needs a fake client).
