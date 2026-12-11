# Android companion — design tokens

The Android app uses the **Forest + Amber** redesign. The tokens, type, shapes and component rules are defined in
[`redesign/README.md`](redesign/README.md); the boards are in [`redesign/boards/`](redesign/boards/).

Implemented in `android/app/src/main/kotlin/app/machand/companion/ui/Design.kt`:

- `Tokens` (light and dark): ground, ink text levels, glass, hero, chips, switch, track, divider, tab bar.
- `Design`: flat tile colours (amber, mint, coral, forest, soft mint, soft amber, cream) and shapes
  (button 16, card 22, hero 30, sheet 26); `tileIcon()` picks the icon colour on a tile.
- `Type`: Bricolage Grotesque 700 for titles, Inter 400/500/600 for body (fonts in `res/font`).
- Components: `Backdrop`, `Glass`, `HeroCard` (5 dp amber offset shadow), `PrimaryButton` (3 dp amber offset
  shadow), `SecondaryButton`, `Switch`, `Chip`, `FilterChip`, `FeatureTile`, `ListRow`, `SectionLabel`,
  `PageHeader`, `DialogSheet`, `TabBar` (Home, Alerts, Clipboard, Drop).

Android-only notes:

- Compose has no backdrop blur, so the tab bar and dialog sheets use a more opaque fill than the boards' 72 %.
- Window background (`res/values*/themes.xml`, `@color/ground`) matches the Compose ground so there is no flash.
- Status-bar notifications use forest `#12332A` as their accent colour.
- The scanner screen (`res/layout/scan_capture.xml`) uses the dark ground, cream text and amber corner brackets.
