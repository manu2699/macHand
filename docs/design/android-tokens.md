# Android companion — design tokens

The Android app uses the **Forest + Amber** redesign. The tokens, type, shapes and component rules are defined in
[`redesign/README.md`](redesign/README.md); the boards are in [`redesign/boards/`](redesign/boards/).

Dark mode is "near black, a hint of green" (light is unchanged). Cream text and hero, the amber shadow, mint switches,
coral, the flat tiles and the launcher icon are the same as before.

| Dark token | Value |
|---|---|
| `ground` (also `@color/ground`, splash, scanner) | `#0A0E0C` |
| `secondary` / `muted` | `#C5CCC8` / `#959D99` |
| ink on cream (`onPrimary`, `heroText`, `inkTileIcon`) | `#121A16` |
| `heroSub` | `#46524C` |
| `glassFill` / `glassEdge` / `glassRing` / `glassHighlight` | `#E4F0E9` 5.5 % / 10 % / 9 % / 10 % |
| `chip` / `track` / `divider` | `#E4F0E9` 9 % / 14 % / 10 % |
| `tabFill` / `sheetFill` | `#131816` / `#121A16` (opaque) |
| `scanFill` | `#0F3B2F` (as on the Pair board) |
| brand tile | `#1F2A25` |
| glows | `#305C4A` 20 % top left, amber 7 % right, `#2C4C40` 14 % bottom left |

Implemented in `android/app/src/main/kotlin/app/machand/companion/ui/Design.kt`:

- `Tokens` (light and dark): ground, ink text levels, glass, hero, chips, switch, track, divider, tab bar.
- `Design`: flat tile colours (amber, mint, coral, forest, soft mint, soft amber, cream) and shapes
  (button 16, card 22, hero 30, sheet 26); `tileIcon()` picks the icon colour on a tile.
- `Type`: Bricolage Grotesque 700 for titles, Inter 400/500/600 for body (fonts in `res/font`). Bold is for screen and
  card titles only; list row titles are Inter Medium.

  | Style | Face, size | Use |
  |---|---|---|
  | `Hero` | Bricolage 32 | onboarding and pairing title |
  | `ScreenTitle` | Bricolage 24 (was 30) | top-level tab title (Home greeting, Notifications, Clipboard, macDrop) |
  | `Header` | Bricolage 22 (was 24) | pushed page title, Drop headline |
  | `HeroName` | Bricolage 22 (was 17) | the paired Mac on the Home hero; the largest thing on Home |
  | `CardTitle` | Bricolage 16 | card and feature tile titles |
  | `Title` / `Row` | Inter Medium 15 (was SemiBold) | list row titles, menu items |
  | `Button` | Inter SemiBold 15 | buttons |
  | `Body` / `BodyMedium` | Inter 14 / Medium 14.5 | body text, clipboard preview |
  | `Subtitle` / `Note` | Inter Medium 13 / 12.5 | secondary lines |
  | `Section` / `Chip` / `Tab` | Inter SemiBold 12.5 / 12 / 11.5 | caps labels, chips, tab labels (never below 11.5) |

  `PageHeader` costs about 20 dp less than before: top padding 6 dp (was 14), 2 dp above the subtitle (was 4).
  The clipboard preview on the Clipboard hero is a 14 sp `Body` quote box, two lines at most; the Drop art is 150 dp.
- Components: `Backdrop`, `Glass`, `HeroCard` (5 dp amber offset shadow), `PrimaryButton` (3 dp amber offset
  shadow), `SecondaryButton`, `Switch`, `Chip`, `FilterChip`, `FeatureTile`, `ListRow`, `SectionLabel`,
  `PageHeader`, `DialogSheet`, `TabBar` (Home, Alerts, Clipboard, macDrop; the Alerts tab opens the Notifications screen, its label is short to fit four tabs at 11.5sp).

Android-only notes:

- Compose has no backdrop blur, so the tab bar and dialog sheets use a more opaque fill than the boards' 72 %.
- Window background (`res/values*/themes.xml`, `@color/ground`) matches the Compose ground so there is no flash.
- Status-bar notifications use forest `#12332A` as their accent colour.
- The scanner screen (`res/layout/scan_capture.xml`) uses the near-black ground in both themes, cream text and amber corner brackets.

## Standard heading and button scale (2026-12-12)

One ladder, no per-call-site overrides. Headings: Display 28 (onboarding `Type.Hero`), Title 22 (`ScreenTitle`, `Header` is an alias),
Heading 18 (`HeroName`, `DialogTitle`, brand header), Card title 16 (`CardTitle`). Buttons: label `Type.Button` 14 semibold;
large `PrimaryButton` / `SecondaryButton` 46 dp; compact `HeroButton` 40 dp; `CircleButton` 40 dp; `SearchPill` 44 dp;
`FilterChip` vertical padding 8 dp; `TextAction` vertical padding 10 dp. Do not use `.copy(fontSize = ...)` on these styles.
