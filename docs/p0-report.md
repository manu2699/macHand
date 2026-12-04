# P0 report — walking skeleton

Status: both apps build; server and client validated end to end **against a desktop-JVM build of the
server** (real Ktor/Netty/TLS/HTTP2 stack, real Swift client). **No Android device was attached**
(`adb devices` empty), so everything that needs a phone is untested and listed as such below.

## What exists

| Path | Content |
|---|---|
| `proto/andmac.proto` | Schema: hello/device info/volumes, `FileEntry`, stat, paged+streamed list, thumb batch request/frames. Ranged file read is plain HTTP (per 001), no proto. |
| `android/server-core` | Pure-JVM Kotlin module: Ktor+Netty HTTPS/HTTP2 server, self-signed EC cert (BouncyCastle), bearer-token auth, `FsFileSource` (root-confined), `ThumbService` (priority queue, bounded workers, completion-order stream, 300 MB disk LRU). JVM integration tests. |
| `android/app` | Compose UI (status, permission flow, QR + pasteable payload, "Run P0 device checks"), `connectedDevice` foreground service, MediaStore enrichment, `ThumbnailUtils`-based T2 generator. |
| `mac/` | SwiftPM package: `AndMacCore` (pinned URLSession client, frame decoder, GRDB+disk thumb cache, thumb loader, adb wrapper, pairing parser), `AndMacApp` (SwiftUI grid), `andmac-probe` (headless smoke test/measurements). |

Wire: `GET /hello`, `POST /stat`, `POST /list` (stream of `[u32 BE len][ListDirPage]`), `POST /thumbs`
(stream of `[len][ThumbFrame]`, completion order), `GET /file?id=` (Range/206). `id` = absolute phone path in P0 (opaque to clients).

## Build and test

```bash
# Android (JDK 17, Android SDK platform 35; local.properties has sdk.dir)
cd android && ./gradlew :server-core:test :app:assembleDebug     # APK: app/build/outputs/apk/debug/app-debug.apk (~40 MB debug)
# Mac (CLT only is enough; no Xcode on this machine)
cd mac && swift build && swift test
# Regenerate Swift protobuf after editing the schema
protoc -I proto --swift_out=Visibility=Public:mac/Sources/AndMacCore/Generated proto/andmac.proto
# Desktop dev server + probe
cd android && ./gradlew :server-core:runDevServer --args="<dir> 48484 devtoken"
cd mac && swift run andmac-probe --payload 'andmac://pair?v=1&id=dev&fp=<fp from READY line>&code=devtoken&addr=127.0.0.1:48484' [--adb] [--download <id>]
```

Results: `./gradlew :server-core:test` 7/7 pass; `swift test` 9/9 pass; `assembleDebug` succeeds; Mac app
launches (stays alive, not visually inspected).

## P0 checklist

### 001 — To validate
| Item | Result |
|---|---|
| Throughput Wi-Fi vs adb | **Not measured** (no device). Probe supports `--download <id>` and `--adb`. Loopback/JVM: 12.7 MB/s on a 0.4 MB file — meaningless. |
| Time to first screen of thumbnails, 5k DCIM | **Not measured on device.** Loopback/JVM, 300 × 900 px JPEGs: list 34 ms; first thumb 507 ms cold, all 300 in 1.27 s (4.6 MB, ~15 KB each, ~15 ms/thumb on JVM); same 300 from Mac cache in 101 ms (includes 300 SQLite lookups + file reads; ≤ 300 ms target looks OK). |
| Video seek latency via AVPlayer over TLS | **Not done** (out of P0 scope; needs resource-loader/proxy, see 001). Server side supports Range. |
| Server start latency per trigger | Only "app open → start" is wired; Android UI shows measured ms. Wi-Fi-join/USB/tile triggers **not implemented**. |

### 004 — To verify
| # | Item | Result |
|---|---|---|
| 1 | Ktor+Netty+HTTP/2 over TLS on a real device | **Unverified on device.** On desktop JVM 17: ALPN negotiates `h2` (asserted in test; Swift client reports `["h2"]`). On Android the platform JDK-provider ALPN path in Netty is the risk; see open questions. Fallback to HTTP/1.1 per 004 still available. |
| 2 | `MediaStore.Files` covers all files incl. `.nomedia` | **Code ready, not run.** "Run P0 device checks" button walks `/storage/emulated/0` and diffs against MediaStore, reporting missing and under-`.nomedia` counts. |
| 3 | Trash other apps' media without prompt (All files vs `MANAGE_MEDIA`) | **Not done** (delete/trash is not in P0 endpoint scope). |
| 4 | Setting mtime on Android 11+ storage | **Code ready, not run** (same button: writes a file in Download, `setLastModified`, reads back). |
| 5 | Self-managed companion association (Android 13+) | **Not done.** Manifest declares the `connectedDevice` prerequisites (`CHANGE_NETWORK_STATE`, `CHANGE_WIFI_MULTICAST_STATE`) but no `CompanionDeviceManager` code. |

### 003 targets (code-complete portions)
T0 placeholder (grey cell; square, not aspect-correct yet), T2 384 px JPEG q75 with phone LRU cache and
Mac GRDB/disk cache keyed `(deviceId, fileId, thumbVersion, size)`, streamed batches, priority 0 visible /
5 warm-up, dedup of in-flight ids. T1 (embedded EXIF), velocity-aware loading, scroll-cancel, memory-cost
bound, thermal/battery throttling: **not implemented**.

## Deviations from the decisions (please review)

1. **Mac build is SwiftPM, not Xcode.** Only Command Line Tools are installed (no Xcode), so `xcodebuild`
   is unavailable. SwiftPM builds the SwiftUI app as a bare executable (no bundle, Info.plist, or
   entitlements). An Xcode/XcodeGen project is needed before Quick Look/File Provider/signing work.
2. **Swift 5 language mode** in all targets (avoids Swift 6 strict-concurrency churn in the spike).
3. **SwiftUI `LazyVGrid`, not `NSCollectionView`** (002). Fine for hundreds of items; must be replaced
   to test 5k–50k smoothness and prefetch.
4. **No Conscrypt.** Adding Conscrypt as a high-priority JCA provider broke Ktor's PKCS#12 key loading on
   desktop. Core uses whatever TLS provider the platform has (on Android 10+ that is Conscrypt-backed).
   Bundling `conscrypt-android` stays an option if device testing shows ALPN problems.
5. **No zstd** on listings (001); frames are uncompressed protobuf.
6. **Pairing is minimal:** static bearer token (shown in QR/payload) + Mac pins the server cert SHA-256.
   **No Mac client certificate / mutual pinning**, no one-time code rotation. Payload is stored in
   `UserDefaults` (plain). No mDNS discovery. Token travels only inside the pinned TLS channel.
7. **No events stream (layer 6), no upload/PUT, no multi-connection pool**, no `CompanionDeviceManager`.
8. **Listing uses `java.io.File`** (works with All files access) enriched by one MediaStore query per directory;
   not yet a MediaStore-first index. `_data` column is used for matching.
9. **`loadThumbnail` not used:** T2 comes from `ThumbnailUtils.createImageThumbnail/createVideoThumbnail`
   (no MediaProvider-cache lookup; no PDF/APK/audio sources).
10. `connectedDevice` FGS type on Android 14+ needs a prerequisite permission; two normal permissions added.

## Open questions

- Test device/Android version (still open in 001/004). Plug one in and run: install APK, grant All files access,
  Start server, "Run P0 device checks", then `andmac-probe` over Wi-Fi and `--adb`.
- If Netty ALPN fails on Android: try bundling Conscrypt via a scoped `SSLContext` (not global provider
  order), or take the HTTP/1.1 fallback in 004?
- Should id stay the raw path? It makes rename/move invalidate cache keys; MediaStore `_id` does not cover directories.
- Debug APK is 40 MB (Netty + BouncyCastle + Compose); R8 will shrink it — acceptable?
- Xcode is needed for the real Mac app; install before Phase 1b?

## Device results (SM-S911B, Android 17 / SDK 37, Wi-Fi, 3,924-entry DCIM/Camera: 1,787 HEIC, 1,732 JPG, 395 MP4)

- **004 #1 HTTP/2 over TLS on device: PASS.** Netty+platform TLS negotiates `h2` (Mac `networkProtocolName`), cert pin works, server starts in ~0.6-0.9 s. Netty logs harmless kqueue/epoll native-lib warnings.
- **004 #2 MediaStore coverage: FAIL for `.nomedia`.** Walk of /storage/emulated/0: 43,130 files; MediaStore: 24,351; 18,784 missing, 18,773 under `.nomedia` dirs (WhatsApp media, thumbnails dirs). MediaStore-only index is insufficient: directory walk fallback is required (as 004 anticipated).
- **004 #4 setLastModified on shared storage: PASS** (value preserved).
- **Listing 3,924 entries:** 11.4 s -> ~2.5 s over Wi-Fi (readdir 0.6-1.0 s, index query 0.1-0.6 s, entries ~50 ms) after switching to index-first listing (size/mtime from MediaStore, one `readAttributes` only for misses; RELATIVE_PATH query).
- **Thumbnails:** bottlenecks found/fixed: (1) per-thumbnail full-directory index query in `stat` (removed), (2) Mac flooding ~82 concurrent batches (now 2), (3) software HEIC decode ~645 ms each -> MediaProvider `loadThumbnail` first: 13 ms avg on warm files (100 files in 1.6 s, screen on), (4) Wi-Fi power save with screen off cut throughput ~5x -> partial wake lock + `WIFI_MODE_FULL_HIGH_PERF` lock (42 thumbs/s screen off), (5) cache-write failure aborted the whole batch (now ignored).
- **Still open:** files without a MediaProvider thumbnail decode cold at ~12/s (4 workers): full cold 3,924 run did not finish cleanly (2,298 cached after ~15 min with screen/Wi-Fi state uncontrolled; adb disconnected mid-run) -> **no trustworthy full-folder number yet**. Next: T1 embedded-EXIF tier, retest with controlled screen state. 4/300 files fail ("Failed to create thumbnail"), cause not yet identified.
- Warm-cache Mac replay: 296 thumbs from cache in 1.1 s.

### T1 embedded-thumbnail experiment (SM-S911B, DCIM/Camera, 3,924 files, Wi-Fi)
`POST /thumbs` with tier T1 now returns `ExifInterface.thumbnailBytes` as stored (no decode, no worker permit). Whole folder: **1,628 of 3,924 files have one** (all JPEG), avg ~32-45 KB (larger than the ~160 px assumed in 003), **delivered in 16-24 s total (~170-250/s)**, first frame ~80-110 ms. **0 of the HEIC files** (1,787, the cold-decode problem) yield one: `ExifInterface.hasThumbnail()` is false and `MediaMetadataRetriever.getScaledFrameAtTime` returned null for recent HEICs (the HEIF thumbnail-item API is hidden). MP4s have none. Conclusion: T1 helps JPEGs only; HEIC cold cost still needs either parsing the HEIF `thmb` item (small HEVC image needing a decode) or accepting ~12/s cold decode + relying on MediaProvider's cache. Mac loader does not use T1 yet (probe `--t1` only).

### T1 in the Mac loader

`ThumbLoader` now fetches T1 (embedded EXIF JPEG) for `.jpg/.jpeg` files with no cached T2, at priority-1 (ahead of T2), shows it at once, then replaces it when T2 arrives. T1 is cached under size key 160, T2 under 384, so they never collide; a T1 that lands after its T2 is discarded. T1 misses are counted (`t1Misses`) and not reported as failures. HEIC and video skip T1 (0 of 1787 HEIC carry one). Unit-tested paths unchanged (9/9); the T1 flow itself is not yet verified on the device.
