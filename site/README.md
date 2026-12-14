# MacHands website

Static pages, no build step. `.github/workflows/pages.yml` publishes this folder to GitHub Pages on each push to
`main` that changes it. A Pages workflow is used because "deploy from a branch" can only serve the repository root
or `docs/`, and `docs/` holds reports and decisions.

The GitHub corner (bottom right, `github.js`) links to the repository and turns a short form into a pre-filled
new-issue page on GitHub, so posting it needs a GitHub account. Both use `repo` from `config.js`.

Preview locally:

```bash
python3 -m http.server -d site 8000
```

## Placeholders (all in `config.js`)

| Setting | Now | What to do |
|---|---|---|
| `repo` | `OWNER/REPO` | Nothing: the Pages workflow puts the real repository in on deploy. Links stay switched off locally. |
| `playUrl` / `playLive` | built from `app.machand.companion`, `false` | Not used: the page offers the APK instead. Kept for a later Play listing. |

The two download buttons point at `MacHands.dmg` and `MacHands.apk` in the latest GitHub Release
(`links.js`). The Android app is installed from that file ("sideloaded"); the `#sideload` question explains the
prompts. To switch to Google Play later, put `data-link="play"` back on the second button, set `playLive: true`,
and use Google's badge under its badge guidelines if wanted.

## To go live

1. Create the GitHub repository (public, or Releases cannot be downloaded by others) and push `main`.
   There is no remote yet.
2. Settings → Pages → Source: **GitHub Actions**. Then run "Deploy website" (Actions tab) if the first push ran
   before this was set.
3. Release both apps: check `CFBundleShortVersionString` and `CFBundleVersion` in
   `mac/Sources/AndMacApp/Info.plist`, raise `versionCode` (and `versionName`) in `android/app/build.gradle.kts`,
   add the two Android signing secrets named at the top of `.github/workflows/release.yml` (once), then push a
   matching tag:

   ```bash
   git tag v0.1
   ```

   ```bash
   git push origin v0.1
   ```

   The release workflow builds both files and publishes them together; the download buttons work once that
   release exists. The APK is signed with the upload key, so every APK must come from that key or phones refuse
   the update.
4. Play Store (later): publish the Android app, then update `config.js`. Before uploading it needs a release signing key
   and an app bundle, a real `versionName` (now `0.0.1-p0`), Google's declaration for All files access
   (`MANAGE_EXTERNAL_STORAGE`, which Google can refuse), a data safety form, and the privacy policy URL
   (`privacy.html` on this site).
5. Signing and notarization (removes the "Open Anyway" step). Needs a paid Apple Developer account and a
   "Developer ID Application" certificate. Locally, once:

   ```bash
   xcrun notarytool store-credentials macHand-notary
   ```

   For releases built on GitHub, add the secrets named at the top of `.github/workflows/release.yml`. Afterwards
   remove the "macOS will ask you to approve it" link in step 1 and the "can’t verify the app" question (`#unsigned`)
   from `index.html`, with its few lines of script.

## Building the .dmg locally

```bash
mac/scripts/make-dmg.sh
```

Output is `mac/dist/MacHands.dmg` (not in git).

## Before publishing

- Choose a licence. The repository has none, so others may read the code but not reuse it.
- Screenshots show sample files and made-up contacts only.
  - Mac (`mac-grid|preview|notifications-light|dark.webp`, 2x): a copy of the app under another bundle id, paired
    with the JVM dev server (`./gradlew :server-core:runDevServer`) over a folder of generated pictures, driven
    with `ANDMAC_DRIVE=1`. The page picks the one that matches the visitor's theme.
  - Android (`android-home-dark.webp`, dark only, used in both themes): from a real phone with the status bar
    cropped out and the paired Mac's name replaced with sample text. Never use the lock-screen shade or the app
    list.
- The page's colours, radii and type follow `docs/design/design-tokens.md` and `android-tokens.md`.
  Bricolage Grotesque and Inter are served from `fonts/` (SIL Open Font License, texts beside them).
