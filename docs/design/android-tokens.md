# Android companion — design tokens

Source: design artifact "macHand — Phases 1–3, light and dark" (boards `p1-and-*`, `android-*`, each with a `-dark` twin).
Implemented in `android/app/src/main/kotlin/app/machand/companion/ui/Design.kt` (tokens, theme, icons, components).

## Colour

| Token | Light | Dark |
|---|---|---|
| Backdrop | `#f3f4fb` + radial glows `#cfe0ff` (10%,8%, r45%), `#e6d4ff` (95%,22%, r42%), `#ffd9e8` (20%,95%, r45%) | linear 170° `#0f0f12`→`#000` + glows `#2a2a30` (15%,6%, r48%), `#1d1d22` (90%,100%, r55%) |
| Text / secondary | `#1b1b1f` / `#5f6068` | `#e6e6ea` / `#b0b1b9` |
| Primary | `#0a6cf0` | `#3b82f7` |
| Brand gradient (tiles, primary button) | `#0a6cf0`→`#6a5cff` 135° | `#3b82f7`→`#7d72ff` |
| Glass card | white 60% + 1dp white 80% border + shadow `0 8 30` `rgba(60,70,140,.10)` | white 7% + white 12% border + shadow black 35% |
| Track (progress) | `#e1e2ec` | `#3a3b42` |
| Outline (outlined button, filter chip) | `#c9cad2` | `#4a4b52` |
| Chip ok | bg `#dff3e6` fg `#14592f` | `#1d3b2a` / `#8fdea9` |
| Chip idle | `#ececf2` / `#44464f` | `#2f3036` / `#c9cad4` |
| Chip error / error card | `#fde8e6` / `#8c1d18` | `#4a2220` / `#ffb4ab` |
| Info banner | `#e8eefb` / `#2b3a55` | `#26324d` / `#c5d6f5` |
| Tonal button | `#e1ebfd` / `#0b4bb3` | `#27395e` / `#a9c7ff` |
| Step badge, selected filter chip | `#dbe6fb` / `#0b4bb3` | `#2a4170` / `#a9c7ff` |
| Switch on / off | `#34c759` / `#e9e9eb`, thumb `#fefefe` | `#34c759` / `#39393d` |
| Search pill | `#ececf2` | `#2f3036` |
| Tab bar | glass, top border `#e4e4ea`; active primary, inactive `#8e8e93` | border `#34353a` |
| Pager dot | inactive `#c6c7d0`, active primary | inactive `#4a4b52` |
| Amber (needs attention) / orange tile | `#b25e00` / `#ff9f0a` | `#ffb04a` / `#ff9f0a` |
| Storage bar 2 | `#5f8f3a` | same |
| Scanner | `#1a1b1f`, 4dp white corner brackets, 50% scrim behind the pair dialog | same |

Glass note: the design uses `backdrop-filter: blur(26px)`. Android Compose cannot blur what is behind a composable cheaply on minSdk 30, so cards use the translucent fill, border and shadow without the blur.

## Typography

SF Pro is not on Android; the system sans (Roboto / Google Sans) is used with the same sizes, weights and tracking.

| Role | Size / weight | Tracking |
|---|---|---|
| Screen title (tab pages) | 24 / 600 | −0.015em |
| Page header (back pages, home) | 19 / 600 | −0.015em |
| Hero / onboarding title | 22 / 600, line 1.25 | −0.015em |
| Dialog title | 18 / 600 | −0.015em |
| Card title, button | 14.5 / 500 | |
| Secondary line | 12.5 / 400, secondary colour | |
| Body | 14 / 400, line 1.4–1.5 | |
| Settings row | 16 / 400 (+12.5 sub) | |
| Section label | 13 / 500 caps, secondary | |
| Chip | 12 / 500 | |
| Filter chip | 13 / 500 | |
| Tab label | 10.5 / 500 | |

## Shape and spacing

- Buttons 44dp high, **12dp** radius. Chips and filter chips 8dp. Banners 16dp (error card 20dp). Cards 16dp, list cards 20dp, sheets/dialog 24dp, fingerprint pill 14dp, search pill fully round (48dp high), switch 51×31.
- Screen gutter 20dp (onboarding 28dp), card gap 12dp, card padding 16dp (steps 14dp), tile 44dp radius 11dp (hero 112/27, onboarding 96/23, dialog 56/13), tab bar 88dp.
- Elevation: only the glass shadow above; nothing else is raised.

## Icons

Stroke icons on a 24 grid, 1.8dp stroke (1.7 for tab bar, 2.4 for checklist ticks), round caps and joins (lucide set). Tiles: white icon on brand gradient, orange for transfers, grey `#aeaeb2` when disabled.

## Components

Glass card · icon tile · chip · filled gradient button · outlined button · tonal button · text action · switch · pager dots · checklist row (tick + 14sp text) · info banner · error card · step card (numbered badge) · settings row (16sp + chevron, 50dp) · app row (40dp letter tile, 62dp) · search pill · filter chips · tab bar (Home / Apps / Settings).

## Foreground notification

System-drawn (Android owns the shade card). Ours: small icon = macHand glyph (brand/glyph.svg), accent colour = primary, title "Connected to <Mac>" or "macHand is on", text "Wi-Fi · browsing DCIM / Camera", actions Disconnect and Stop.

## Blur (checked)

`backdrop-filter` blur was evaluated for the glass cards. `RenderEffect` blurs a composable's own pixels, not what is behind it, and every card sits on the smooth gradient backdrop, so a blur there would change nothing visible. It would only show where content scrolls under the tab bar or a dialog sits over the camera. Not implemented; fill, border and shadow only.
