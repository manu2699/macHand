# macHand design tokens (Mac app)

Source: the design artifact "macHand — Phases 1–3, light and dark" (boards `p1-mac-*` and `mac-*`, each with a
`-dark` twin). Values below were read from the boards' markup, not eyeballed. Implemented in
`mac/Sources/AndMacApp/Theme.swift`; `DesignSystem.swift` keeps the control styles and states built on it.

The boards draw a macOS window: traffic lights, a 210 pt translucent sidebar, a 52 pt toolbar, a content pane
and a 24 pt path bar and status bar. Native behaviour (vibrancy, system menus, sheets, Quick Look) is kept
where the boards are silent.

## Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| `accent` | `#0A6CF0` | `#0A84FF` | selection, links, sidebar symbols, primary buttons, focus |
| `accentTint` | accent 14 % | accent 28 % | selected sidebar row, selected list/grid plate |
| `accentChipBg` | `#E8F0FE` | `#1F2F4D` | device chip, tinted icon wells |
| `text` | `#1D1D1F` | `#F2F2F7` | primary text |
| `textSecondary` | `#6E6E73` | `#A1A1A8` | metadata, descriptions, inactive toolbar glyphs |
| `textTertiary` | `#8E8E93` | `#8E8E93` | section headers, placeholders, count badges |
| `iconGrey` | `#8A93A3` | `#8A93A3` | file-type glyphs on thumbnails |
| `success` | `#34C759` | `#34C759` | connected dot, "already on Mac" check |
| `windowGlass` | white 58 % | `#1A1A20` 60 % | window body |
| `sidebarGlass` | `#F6F6FA` 42 % | `#282830` 50 % | sidebar |
| `toolbarGlass` | white 42 % | `#242430` 42 % | toolbar, bars (title bar `#F6F6FA` 42 % / `#2E2E38` 42 %) |
| `controlBg` | white 60 % | white 10 % | bordered buttons, cards |
| `controlBorder` | `#CFCFD4` | `#48484D` | bordered buttons |
| `separator` | `#3C3C43` 14 % | white 10 % | bar and sidebar edges |
| `separatorSoft` | `#3C3C43` 8 % | `#2F2F33` | inside cards, between sections |
| `fieldBg` | `#ECECEF` | `#3A3A3E` | search field |
| `segmentTrack` | `#E6E6EA` | `#3A3A3E` | segmented control track |
| `segmentThumb` | white 60 % + 0 1 2 black 18 % | white 14 % | selected segment |
| `rowStripe` | black 2.5 % | white 3.5 % | alternate list rows |
| `scrim` | black 60 % | black 60 % | duration badge, overlays |
| `badgeBg` | `#8E8E93` | `#8E8E93` | sidebar count badge (white text) |
| `error` | `#FF6961` | `#FF6961` | failure text, destructive hints |
| `warning` | `#FF9F0A` | `#FF9F0A` | caution |
| `trafficLights` | `#FF5F57` `#FEBC2E` `#28C840` | same | system draws these |

Thumbnail placeholders (light → dark): `#C8D6CF→#35473F`, `#D9D3C7→#4A4538`, `#CFD8E6→#3A4457`,
`#D6CBD3→#473C43`, `#C9CFD9→#3C4352`, `#E2D5C5→#4D4336`.

Desktop behind the boards (not an app token): light = soft blue/violet/pink radial wash, dark = near-black wash.

## Type (system font, SF)

| Token | Size / weight | Use |
|---|---|---|
| `title` | 15 / 600 | toolbar title, path in the toolbar |
| `titleSmall` | 14 / 600 | dialog headings, sheet titles |
| `body` | 13 / 400 | sidebar rows, list cells, form labels |
| `bodyStrong` | 12.5 / 600 | device name, card titles |
| `control` | 12.5 / 500 | bordered button labels, search field |
| `caption` | 12 / 400 | grid names |
| `meta` | 11 / 400 | secondary lines, status text |
| `section` | 11 / 600 | sidebar section headers (sentence case, not caps) |
| `badge` | 11 / 600 and 10 / 600 | count badges; duration badges |
| `metaCaps` | 11.5 / 600 | "MORE INFO"-style group labels |
| `display` | 30 / 600 | big numbers (storage total) |

## Spacing, size, radius

- Grid: 4 pt base; common gaps 4 / 6 / 8 / 12 / 16. Sidebar padding 14 × 10; toolbar padding 0 × 14, gap 12.
- Sidebar 210 wide. Sidebar row 28 tall, 8 pt side padding, icon–label gap 8. Section header 11 pt, 0 8 4 padding,
  14 pt above each section.
- Toolbar 52 tall. Bordered button 26 tall, 11 pt side padding, icon–label gap 6. Icon button 30 × 26.
  Segmented control: 2 pt track padding, segments 30 × 22. Search field 140 × 26.
- List row 24 tall, 14 pt side padding; columns `1fr 160 90 130`; icon 16 (radius 3).
- Grid cell 120 × 152; thumbnail 96 × 96 (radius 6); name 12 pt, line height 1.25; selected name sits in an
  accent pill (padding 1 × 6, radius 4); selected thumbnail has a 3 pt accent outline. Badges 16 pt (check) and
  10 pt-text duration pill (radius 4, inset 4).
- Path bar and status bar 24 tall.
- Radius: 3 icon thumbnails in lists · 4 pills and badges · 5 segments · **6 controls, rows, thumbnails** ·
  7 device chip, tabs · 8 large thumbnails · 9 count badge (full round) · 10 sidebar card · 12 window, dialogs ·
  16 backdrop frame · 18 notification banner.

## Elevation

- Window: `0 24 70` of `#1E1E50` 22 % (light), black 50 % (dark); 1 pt inner border white 60 % / white 14 %.
- Segment thumb: `0 1 2` black 18 %. Toggle knob: `0 1 2` black 30 %.
- Dialog/popover: `0 20 60` black 35 %. Menu: `0 10 30` black 25 %. Banner: `0 8 30` black 22 %.

## Components

- **Device card** (top of the sidebar): radius 10, `controlBg`, 1 pt `separator`, padding 8 6 6. Header: 28 chip
  (radius 7, `accentChipBg`, accent phone glyph), name `bodyStrong`, line `meta` with a 6 pt `success` dot and
  "Connected · 82 %". A `separatorSoft` rule, then the Phone rows (Notifications, Messages, Clipboard) with
  count badges.
- **Sidebar row**: symbol in `accent`, label `body`; selected = `accentTint`, radius 6.
- **Bordered button**: 26 tall, radius 6, `controlBg`, 1 pt `controlBorder`, `control` type, label `text`.
  Primary: accent fill, white label. Destructive: `error` label.
- **Icon button**: 30 × 26, same chrome as bordered, glyph `textSecondary`.
- **Segmented control**: track `segmentTrack` radius 7, selected segment `segmentThumb` radius 5.
- **Search field**: 26 tall, radius 6, `fieldBg`, glyph + placeholder `textTertiary`, `control` type.
- **Toggle**: 38 × 22 capsule, off `#D1D1D6`, on accent; 18 knob. **Radio**: 16 round, 5 pt accent ring when on.
- **Badge** (count): min 18 tall, radius 9, `badgeBg`, white 11/600.
- **Toast / capsule** and **banner**: radius 12 (toast), 18 (banner), blur material, shadows above.
- **List row**: 24 tall, selected row = solid accent with white text; stripes `rowStripe`.
- **Icons**: outline glyphs, 1.5 pt stroke, round caps (Lucide-like in the boards); the app uses the closest
  SF Symbols. Sizes: 13–15 sidebar, 16 list, 15 toolbar, 42 empty-state thumbnail glyph, 48 state symbol.
- **Window chrome**: traffic lights sit in the sidebar's top 12 pt; the toolbar belongs to the content column.

## Mapping notes

- The boards use `#0A6CF0` rather than the system blue. The app sets this accent for itself, so the system
  accent colour setting no longer recolours macHand (the boards define one brand accent).
- Sentence-case section headers in the sidebar, not the system's small caps.
- Native pieces kept: context menus, sheets, Quick Look window chrome, scroll bars, focus rings, text editing.
