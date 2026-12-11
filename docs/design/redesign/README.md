# Redesign: Forest + Amber (Android and Mac)

Status: design approved, code not started. Hand-off document for whoever implements it.

**Design reference (live canvas):** https://claude.ai/artifact/1aHzmHcKaKgGumoRRGaQ1c
**Static copy of every board:** [`boards/`](boards/) (`*.dc.html`, plain HTML with inline styles; open the
canvas link for the pan/zoom view). `boards/Main.dc.html` is the foundations board.

## Decisions (made by the owner)

| Question | Decision |
|---|---|
| Palette | Cream + Forest + Amber. Navy `#0B1B3A` is replaced by forest everywhere. |
| App icon | Recolour the icon's navy shadow to forest (`brand/icon.svg`, `brand/mark.svg`, Android launcher). Dark variant: forest tile, cream window. |
| Fonts | Bundle **Bricolage Grotesque** (700, headings) and **Inter** (400/500/600, body) in both apps. |
| Rollout | One pass: restyle every screen in both apps. |
| Style | Clean and minimal, glassmorphic. Gradients only as ambient background light, never on buttons, tiles or cards. |

## Design language

1. **Flat colour, real glass.** Surfaces are solid or translucent. Cards, the Android tab bar and the Mac window
   use a translucent fill, backdrop blur and a hairline edge.
2. **Ambient light, not gradients.** Each screen has a flat ground plus two or three soft blurred glows
   (amber, mint; deep green in dark). The glass picks them up.
3. **One signature detail.** A hard offset shadow (`5px 5px 0 #FEBC2E`) on the **hero card** and a smaller one
   (`3px 3px 0 #FEBC2E`) on the **primary button**, echoing the logo window's shadow. The hero also carries a
   faint dot texture. Use nowhere else.
4. **One hero per screen** says what is connected. Everything else is glass and quieter.
5. **Feature tiles, not menus.** Files, Notifications, Clipboard, macDrop are equal tiles with a switch and a
   one-line live status.
6. **Honest about limits.** Where Android needs a tap, say so in plain words and put the tap in front.

## Tokens

### Colour

| Token | Light | Dark |
|---|---|---|
| ground | `#FFF6DD` | `#091B15` |
| ink (text) | `#12332A` | `#FFF4D6` |
| text secondary | `#3C5A4F` | `#C3D3C9` |
| text muted | `#587066` | `#93A89D` |
| glass fill | white 58 % | cream `#FFF4D6` 6 % |
| glass edge | white 60 % + 1 dp `#12332A` 7 % ring | cream 12 % + 1 dp cream 10 % ring |
| glass shadow | `0 10 28` forest 9 %, inner top highlight white 90 % | `0 12 30` black 35 %, inner top highlight cream 12 % |
| primary button | fill `#12332A`, text `#FFF4D6`, shadow `3 3 0 #FEBC2E` | fill `#FFF4D6`, text `#12332A`, shadow `3 3 0 #FEBC2E` |
| hero card | fill `#12332A` + dot texture, text `#FFF4D6`, sub `#B7CCC0`, shadow `5 5 0 #FEBC2E` | fill `#FFF4D6` + dot texture, text `#12332A`, sub `#3C5A4F`, shadow `5 5 0 #FEBC2E` |
| chip | forest 7 % | cream 10 % |
| ok chip | bg `#D3F2DF` fg `#0E5A33` | bg mint 16 % fg `#7BF0AE` |
| warn chip | bg `#FFE6A8` fg `#6F4300` | bg amber 16 % fg `#FFD27A` |
| switch on / off | `#2FBF71` / forest 20 % | `#3DDC84` / cream 24 % |
| progress track | forest 12 % | cream 16 % |
| divider | forest 10 % | cream 12 % |
| accent text | `#8A5A00` | `#FEBC2E` |
| tab bar | cream white 72 % glass, active pill `#12332A` / icon cream | `#0E261E` 72 % glass, active pill `#FFF4D6` / icon forest |

Ambient glows (ground gradient, light): amber 45 % at top-left, mint 22 % at right-middle, amber 25 % at
bottom-left. Dark: green `#1F6E54` 65 % top-left, amber 14 % right, green 50 % bottom-left.

**Flat icon tiles** (same in both themes): amber `#FEBC2E`, mint `#3DDC84`, coral `#FF6F61`, forest `#12332A`
(icon cream), soft mint `#BFE6CF`, soft amber `#F4DDA0`, cream `#FFF4D6`. Icon colour is forest (or
near-black tint for mint and coral).

Brand dots (logo): coral `#FF5F57`, amber `#FEBC2E`, green `#28C840`.

### Type

| Role | Font | Size / weight |
|---|---|---|
| Screen title | Bricolage Grotesque | 30 / 700, tracking -0.02 em |
| Card title | Bricolage Grotesque | 15.5-17 / 700 |
| Hero name | Bricolage Grotesque | 17 (phone) / 28 (Mac) / 700 |
| Body | Inter | 14-14.5 / 400-500 |
| Secondary line | Inter | 12.5 / 400, muted |
| Section label | Inter | 12-12.5 / 600, caps, +0.08 em |
| Button | Inter | 14.5-15 / 600 |

### Shape and spacing

Buttons 16 dp (Mac 10-14). Cards 22. Hero 30 (Mac 26). Tab bar fully round, 68 dp, floating 18 dp from sides
and 20 dp from bottom. Tile 36-46 dp, radius 27 % of size. Phone gutter 22 dp. Mac window 1100 x 700 radius 16,
sidebar 224, toolbar 60, status bar 30.

## Screens to restyle (all in one pass)

Boards in the canvas, with the code they map to.

### Android (`android/app/src/main/kotlin/app/machand/companion/`)

| Board | Code |
|---|---|
| Pair with your Mac (scanner, steps) | onboarding and pairing in `MainActivity.kt`, `Pairing.kt`, `ScanActivity.kt` |
| Home (hero, feature tiles, recent) | home in `MainActivity.kt` |
| Alerts (category chips, per-app switches) | `NotificationsUi.kt` |
| Clipboard (share switch, send card, history) | `ClipboardUi.kt`, `ClipboardTab.kt` |
| macDrop (radar, send CTA, recent) | `MacDropUi.kt` |
| Settings (paired Mac, features, connection) | settings in `MainActivity.kt` |
| Tokens, theme, tab bar, shared components | `ui/Design.kt`, `res/values*/themes.xml` |

Also: onboarding permission pages, dialogs, the background-mode screen, and share sheets inherit the same
tokens and are not drawn yet.

### Mac (`mac/Sources/AndMacApp/`)

| Board | Code |
|---|---|
| Welcome and pairing | `Welcome.swift` |
| Overview | `Hub.swift` |
| Files grid | `ThumbGrid.swift`, `GridViews.swift`, `FileList.swift`, `Views.swift` (toolbar, path bar), `Sidebar.swift`, `Bars.swift` |
| Notifications | `NotificationsView.swift` |
| Clipboard | `ClipboardView.swift` |
| macDrop | `MacDropView.swift` |
| Tokens, glass, controls | `Theme.swift`, `DesignSystem.swift` |

Not drawn yet, restyle to the same tokens: preview overlay and gallery, Review mode, transfers panel, trash,
duplicates, storage, settings, conflict sheet, toasts, menu-bar menu, call panel.

## Implementation notes

- **Glass.** Mac: use `NSVisualEffectView` / SwiftUI `.background(.ultraThinMaterial)` tinted with the glass fill.
  Android: Compose cannot cheaply blur what is behind a composable on minSdk 30. Use the translucent fill,
  hairline edge and shadow (as `docs/design/android-tokens.md` already notes). On Android 12+ a
  `RenderEffect` blur on the background orbs layer is allowed if performance holds.
- **Ambient glows** are a background layer: radial gradients (Compose `Brush.radialGradient`, SwiftUI
  `RadialGradient`) over the flat ground. Keep them behind scrolling content.
- **Offset shadow** is a solid rounded rect drawn 5 dp right and 5 dp down behind the card. It is not a blur
  shadow, so draw it as a second shape, not elevation.
- **Fonts.** Android: put the `.ttf` files in `res/font/` and build a `FontFamily`. Mac: add to the target's
  resources, register with `ATSApplicationFontsPath` or `CTFontManagerRegisterFontsForURL`. Keep SF / Roboto as
  fallback. Both fonts are open source (SIL OFL); keep the licence files next to them.
- **Dark mode** follows the system on both. The Mac already has light and dark; keep that switch.
- **Icon.** Update `brand/icon.svg`, `brand/mark.svg`, `brand/glyph.svg` if it uses navy, regenerate the Android
  launcher assets, and update `brand/README.md` colours (`ink` becomes forest `#12332A`).
- **Contrast.** Keep muted text on glass at 4.5:1 or better. Sage-style soft tiles carry forest icons, not white.
- Replace `docs/design/design-tokens.md` and `docs/design/android-tokens.md` with this spec once implemented.

## Acceptance

- Every screen in both apps uses the tokens above in light and dark, with no leftover blue (`#0A6CF0` family)
  or navy.
- No gradient on buttons, tiles or cards. Offset shadow only on hero and primary button.
- Existing behaviour and tests unchanged; both apps still build and the Android and Mac test suites pass.
- Screenshots of each screen in light and dark replace `docs/design/screenshots/`.
