# macHand design tokens (Mac app)

The spec is the "Forest + Amber" redesign: [`redesign/README.md`](redesign/README.md) and the boards next to it
(`redesign/boards/Mac-*`). This page lists the Mac values **as implemented** in
`mac/Sources/AndMacApp/Theme.swift`; `DesignSystem.swift` builds the components on them. Every colour is a dynamic
colour (light / dark), so call sites never branch. There is no blue or navy anywhere, and the system accent colour
is not used.

## Palette

| Name | Hex | Role |
|---|---|---|
| Forest | `#12332A` | text and primary fill in light; hero in light; selection in light |
| Cream | `#FFF4D6` | text and primary fill in dark; hero in dark |
| Amber | `#FEBC2E` | offset shadows, selection in dark, warm glow |
| Mint | `#3DDC84` | success in dark, switches in dark, glow |
| Coral | `#FF6F61` | icon tiles, Review's Reject |
| Soft mint / soft amber | `#BFE6CF` / `#F4DDA0` | icon tiles |
| Dot red | `#FF5F57` | sidebar count badges |

## Colour tokens (light / dark)

| Token | Light | Dark | Use |
|---|---|---|---|
| `ground` | `#FFF6DD` | `#091B15` | flat window ground under the glows |
| `glowA` / `glowB` / `glowC` | amber 45 % / mint 22 % / amber 25 % | deep green 65 % / amber 14 % / deep green 50 % | ambient radial glows (dropped with Reduce Transparency) |
| `windowGlass` | `#FFFBEE` 68 % | `#0A1F19` 62 % | content pane |
| `sidebarGlass` | `#FFF0C8` 45 % | `#030C09` 40 % | sidebar |
| `barGlass` | `#FFFAEB` 55 % | `#091B15` 55 % | toolbar, path bar, status bar |
| `cardGlass` / `cardEdge` | white 58 % / white 60 % | cream 6 % / cream 12 % | cards, plus a forest 7 % ring and a forest 9 % shadow (0 10 28) |
| `text` | `#12332A` | `#FFF4D6` | primary text |
| `textSecondary` | `#3C5A4F` | `#C3D3C9` | body copy, descriptions |
| `textTertiary` | `#587066` | `#93A89D` | meta, section labels, times |
| `accentText` | `#8A5A00` | `#FEBC2E` | links and text buttons |
| `accent` | forest | amber | selection outline (3 pt), list plate, focus, drop ring |
| `onAccent` | cream | forest | text on `accent` |
| `accentTint` | forest 9 % | cream 12 % | selected sidebar plate |
| `primaryFill` / `primaryText` | forest / cream | cream / forest | primary button, selected filter chip |
| `controlBg` | forest 7 % | cream 10 % | secondary buttons, step numbers |
| `success` / `switchOn` | `#2FBF71` | `#3DDC84` | progress bars, switches, connected dot |
| `warning` | `#8A5A00` | `#FEBC2E` | warning glyphs |
| `error` | `#B3392C` | `#FF8F84` | failures, destructive buttons |
| ok chip | `#D3F2DF` on `#0E5A33` | mint 16 % on `#7BF0AE` | Delivered, Live, privacy note |
| warn chip | `#FFE6A8` on `#6F4300` | amber 16 % on `#FFD27A` | Waiting, Incoming |
| `heroFill` / `heroText` / `heroSub` | forest / cream / `#B7CCC0` | cream / forest / `#3C5A4F` | the one hero per screen, Welcome's left panel |
| `selectionInactive` | `#587066` 55 % | `#93A89D` 55 % | grid selection without keyboard focus |
| `Stage` | `#071510`, cream text | same | Review and other media stages (fixed dark) |

Thumbnail placeholders are six warm pairs (no greys or blues). Storage chart colours: `#FFB45A`, `#FF7A6B`,
`#3DDC84`, `#2F6B52`, `#C2576B`, `#F4DDA0`, `#8F8A7A`, `#1F6E54`.

## Type

Bundled in `mac/Resources/Fonts` (SIL OFL), registered at launch; the system font is the fallback.

| Token | Face, size | Use |
|---|---|---|
| `welcome` | Bricolage Grotesque Bold 44 | Welcome line |
| `display` | Bricolage 30 | Pair your phone |
| `hero` | Bricolage 28 | phone name on the Overview hero |
| `title` | Bricolage 20, tracking -0.3 | toolbar title |
| `cardTitle` | Bricolage 16 | card titles |
| `body` / `bodyMedium` | Inter 13.5 regular / medium | body, sidebar rows |
| `rowTitle` | Inter SemiBold 13.5 | list and card row titles |
| `button` / `control` | Inter SemiBold 14 / 13 | buttons |
| `caption` / `subtitle` / `meta` | Inter 12.5 / Medium 12 / 11.5 | secondary lines |
| `section` | Inter SemiBold 11, caps, +0.08 em | section labels |

## Metrics

Sidebar 224 pt (rows 32, plate radius 9); toolbar 60 pt (padding 24); path bar 26 pt; status bar 30 pt; controls
34 pt (radius 10). Radii: card 22, hero 26, notification card 18, row 16, large 14, thumb 12, chip pill.

## Components (DesignSystem.swift)

- **Glass card** (`glassCard()`): radius 22, padding 18, card glass + edge + ring + shadow; opaque `cardSolid`
  with Reduce Transparency, a stronger edge with Increase Contrast.
- **Hero** (`HeroCard`): radius 26, 14 pt dot texture, hard 5 pt amber offset shadow drawn as a second shape.
- **Primary button**: 40 pt, radius 12, primary fill, hard 3 pt amber offset (a second shape). Secondary: control
  fill with a hairline edge. Toolbar buttons: `BorderedChrome` (34 pt; `prominent` is the solid primary without
  the offset).
- **Chip** (neutral / ok / warn / error / hero), **FilterChip**, **IconTile** (flat amber, mint, coral, forest,
  soft mint, soft amber, cream tiles), **FeatureTile**, **SectionLabel**, **ProgressBar**, **CountBadge**.
- **Switch**: the system switch tinted `switchOn`.
- Reduce Motion turns animations off (`Motion.standard`).
