# macHand design tokens (Mac app)

The spec is the "Forest + Amber" redesign: [`redesign/README.md`](redesign/README.md) and the boards next to it
(`redesign/boards/Mac-*`). This page lists the Mac values **as implemented** in
`mac/Sources/AndMacApp/Theme.swift`; `DesignSystem.swift` builds the components on them. Every colour is a dynamic
colour (light / dark), so call sites never branch. There is no blue or navy anywhere, and the system accent colour
is not used.

## Palette

| Name | Hex | Role |
|---|---|---|
| Forest | `#12332A` | text and primary fill in light; hero in light; selection in light; the forest icon tile |
| Night | `#121A16` | dark only: solid surface, and the ink on cream and amber |
| Haze | `#E4F0E9` | dark only: the tint of translucent fills and borders |
| Cream | `#FFF4D6` | text and primary fill in dark; hero in dark |
| Amber | `#FEBC2E` | offset shadows, selection in dark, warm glow |
| Mint | `#3DDC84` | success in dark, switches in dark, glow |
| Coral | `#FF6F61` | icon tiles, Review's Reject |
| Soft mint / soft amber | `#BFE6CF` / `#F4DDA0` | icon tiles |
| Dot red | `#FF5F57` | sidebar count badges |

## Colour tokens (light / dark)

Dark is "near black, a hint of green". Cream text, the amber shadow, mint switches, coral and the flat tiles are the
same as before. `cardSolid` / `panelSolid` (Reduce Transparency) are `#161D1A` / `#121A16` in dark.

| Token | Light | Dark | Use |
|---|---|---|---|
| `ground` | `#FFF6DD` | `#0A0E0C` | flat window ground under the glows |
| `glowA` / `glowB` / `glowC` | amber 45 % / mint 22 % / amber 25 % | `#305C4A` 20 % / amber 7 % / `#2C4C40` 14 % | ambient radial glows (dropped with Reduce Transparency) |
| `windowGlass` | `#FFFBEE` 68 % | `#101513` 66 % | content pane |
| `sidebarGlass` | `#FFF0C8` 45 % | `#020303` 42 % | sidebar |
| `barGlass` | `#FFFAEB` 55 % | `#0A0E0C` 55 % | toolbar, path bar, status bar |
| `cardGlass` / `cardEdge` | white 58 % / white 60 % | haze 5.5 % / haze 10 % | cards, plus a ring (forest 7 %, haze 9 % in dark) and a shadow (0 10 28) |
| `text` | `#12332A` | `#FFF4D6` | primary text |
| `textSecondary` | `#3C5A4F` | `#C5CCC8` | body copy, descriptions |
| `textTertiary` | `#587066` | `#959D99` | meta, section labels, times |
| `accentText` | `#8A5A00` | `#FEBC2E` | links and text buttons |
| `accent` | forest | amber | selection outline (3 pt), list plate, focus, drop ring |
| `onAccent` | cream | night | text on `accent` |
| `accentTint` | forest 9 % | haze 10 % | selected sidebar plate |
| `primaryFill` / `primaryText` | forest / cream | cream / night | primary button, selected filter chip |
| `controlBg` | forest 7 % | haze 9 % | secondary buttons, step numbers |
| `success` / `switchOn` | `#2FBF71` | `#3DDC84` | progress bars, switches, connected dot |
| `warning` | `#8A5A00` | `#FEBC2E` | warning glyphs |
| `error` | `#B3392C` | `#FF8F84` | failures, destructive buttons |
| ok chip | `#D3F2DF` on `#0E5A33` | mint 16 % on `#7BF0AE` | Delivered, Live, privacy note |
| warn chip | `#FFE6A8` on `#6F4300` | amber 16 % on `#FFD27A` | Waiting, Incoming |
| `heroFill` / `heroText` / `heroSub` | forest / cream / `#B7CCC0` | cream / night / `#46524C` | the one hero per screen, Welcome's left panel |
| `selectionInactive` | `#587066` 55 % | `#959D99` 55 % | grid selection without keyboard focus |
| `Stage` | `#080B0A`, cream text | same | Review and other media stages (fixed dark) |

Thumbnail placeholders are six warm pairs (no greys or blues). Storage chart colours: `#FFB45A`, `#FF7A6B`,
`#3DDC84`, `#2F6B52`, `#C2576B`, `#F4DDA0`, `#8F8A7A`, `#1F6E54`.

## Type

Bundled in `mac/Resources/Fonts` (SIL OFL), registered at launch; the system font is the fallback.

| Token | Face, size | Use |
|---|---|---|
| `welcome` | Bricolage Grotesque Bold 44 | Welcome line |
| `display` | Bricolage 30 | Pair your phone |
| `hero` | Bricolage 22 | phone name on the Overview hero (was 28) |
| `title` | Bricolage 20, tracking -0.3 | toolbar title |
| `cardTitle` | Bricolage 16 | card titles |
| `body` / `bodyMedium` | Inter 13.5 regular / medium | body, sidebar rows |
| `rowTitle` | Inter SemiBold 13.5 | list and card row titles |
| `button` / `control` | Inter SemiBold 14 / 13 | buttons |
| `caption` / `subtitle` / `meta` | Inter 12.5 / Medium 12 / 12 | secondary lines (nothing below 12 except the 10.5 duration on thumbnails and the 11 count badge) |
| `section` | Inter SemiBold 12, caps, +0.08 em | section labels |
| `chip` | Inter SemiBold 12 | chips |

## Metrics

Sidebar 224 pt (rows 32, plate radius 9); toolbar 60 pt (padding 24); path bar 26 pt; status bar 30 pt; toolbar controls
30 pt (radius 10). Radii: card 22, hero 26, notification card 18, row 16, large 14, thumb 12, chip pill.

## Components (DesignSystem.swift)

- **Glass card** (`glassCard()`): radius 22, padding 18, card glass + edge + ring + shadow; opaque `cardSolid`
  with Reduce Transparency, a stronger edge with Increase Contrast.
- **Hero** (`HeroCard`): radius 26, 14 pt dot texture, hard 5 pt amber offset shadow drawn as a second shape.
- **Primary button**: 34 pt, radius 10, primary fill, hard 2 pt amber offset (a second shape). Secondary: control
  fill with a hairline edge. Toolbar buttons: `BorderedChrome` (30 pt; `prominent` is the solid primary without
  the offset).
- **Chip** (neutral / ok / warn / error / hero), **FilterChip**, **IconTile** (flat amber, mint, coral, forest,
  soft mint, soft amber, cream tiles), **FeatureTile**, **SectionLabel**, **ProgressBar**, **CountBadge**.
- **Switch**: the system switch tinted `switchOn`.
- Reduce Motion turns animations off (`Motion.standard`).

## Standard heading and button scale (2026-12-12)

Headings: Display 28 (`Theme.Font.display`, pairing screens), Welcome 36, Hero 20 (`Theme.Font.hero`, also large stats), Title 18
(`Theme.Font.title`: toolbar page title, zone headlines), Card title 15 (`cardTitle` / `titleSmall`). Buttons: label `Theme.Font.button` 13
semibold; `PrimaryButtonStyle` / `SecondaryButtonStyle` 34 pt, radius 10; `HeroButtonStyle` 34 pt; the call banner's buttons 34 pt; toolbar controls
(`Theme.Size.controlHeight` / `iconButtonWidth`) 30 pt; segmented items 32 x 26; form/small buttons 26 pt. No inline `Theme.font(..., size)`
for headings: use the scale.
