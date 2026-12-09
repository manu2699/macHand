# macHand website

Static pages, no build step. `.github/workflows/pages.yml` publishes this folder to GitHub Pages on each push to
`main` that changes it. A Pages workflow is used because "deploy from a branch" can only serve the repository root
or `docs/`, and `docs/` holds reports and decisions.

Preview locally:

```bash
python3 -m http.server -d site 8000
```

## Placeholders (all in `config.js`)

| Setting | Now | What to do |
|---|---|---|
| `repo` | `OWNER/REPO` | Nothing: the Pages workflow puts the real repository in on deploy. Links stay switched off locally. |
| `playUrl` / `playLive` | built from `app.machand.companion`, `false` | When the Play listing is public, check the URL and set `playLive: true`. |

The Google Play button is a plain button, not Google's badge. To use the official badge, download it under
Google's badge guidelines and put it in place of the second button in `index.html`.

## To go live

1. Create the GitHub repository (public, or Releases cannot be downloaded by others) and push `main`.
   There is no remote yet.
2. Settings → Pages → Source: **GitHub Actions**. Then run "Deploy website" (Actions tab) if the first push ran
   before this was set.
3. Release the Mac app: check `CFBundleShortVersionString` and `CFBundleVersion` in
   `mac/Sources/AndMacApp/Info.plist`, then push a matching tag:

   ```bash
   git tag v0.1
   ```

   ```bash
   git push origin v0.1
   ```

   The download button works once that release exists.
4. Play Store: publish the Android app, then update `config.js`. Before uploading it needs a release signing key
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

Output is `mac/dist/macHand.dmg` (not in git).

## Before publishing

- Choose a licence. The repository has none, so others may read the code but not reuse it.
- Screenshots show sample files and made-up contacts only. Mac captures (`mac-*-light|dark.webp`) come from
  `docs/design/screenshots/` at 2x (2200 px wide for the full windows); the page picks the one that matches the
  visitor's theme. Android captures have the status bar cropped out. Never use the Android lock-screen shade,
  Paired Macs or the full Apps list: they show a carrier, the owner's name and installed apps. `android-mirror*`
  is only the top of the Apps tab, cropped before the first app row. Review mode is dark in both themes, so
  there is one `mac-review-dark.webp`.
- The page's colours, radii and type follow `docs/design/design-tokens.md` and `android-tokens.md`.
