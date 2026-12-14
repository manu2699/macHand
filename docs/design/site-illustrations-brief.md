# Website: illustration rework and accessibility fixes (brief)

Status: not started. Audit done on 14 December 2026 against `site/` (index.html, style.css, app.js) in light and
dark, at 1440×900 (sideways mode) and 800×600 (stacked mode).

Palette and type stay as they are (`design-tokens.md`): forest `#12332a`, cream `#fff6dd`, amber `#febc2e`,
Android green `#3ddc84`, coral `#ff6f61`, near black `#0a0e0c` in dark. Bricolage Grotesque for headings, Inter
for text. The hero's interactive Mac and phone stay; this brief is about the small drawings and the a11y gaps.

## What is wrong with the illustrations now

- They read as stock line icons: grey outlined boxes (`.dev` with `--control` fill and a `--device` stroke) that
  could belong to any product.
- In dark mode they are muddy: grey-green outlines on a near-black card, low contrast, devices hard to see.
- Several scenes show nothing until mid-animation (Notifications shows two empty devices most of the time).
- Every drawing loops forever (`infinite`). That fails WCAG 2.2.2 (Pause, Stop, Hide): moving content that starts
  by itself and runs longer than 5 s needs a way to stop it. `prefers-reduced-motion` alone does not satisfy it.

Drawings to redo: the six feature cards (`#features .art-*`), the three setup steps (`#setup .art-*`), the
connection diagram (`#private .link-art`) and the closing drawing (`#get .art-five`).

## Direction: "slab" drawings, lifted from the app icon

The app icon (`site/img/icon.svg`) is a white window with a solid dark slab offset behind it, and the buttons
carry a solid amber offset shadow. Use that as the drawing language everywhere:

1. **Objects are flat paper shapes with a hard offset slab.** Fill `--i-paper`, 1.5 px ink edge, a solid slab
   offset down-right (about 3 units in a 220-wide viewBox, 7 in the 900-wide connection diagram). No blur, no
   grey outlines-only devices.
2. **Paper is light in both themes**, like the icon's cream tile. Ink on paper is always forest `#12332a`, so one
   drawing works in light and dark. Only the slab and ground lines change with the theme.
3. **Spot colour only on the thing that travels** (the notification, the copied text, the photo, the file). Green
   = phone side / success, amber = selection and paths, coral = notification and delete.
4. **Every scene is readable at rest.** The un-animated state is the *end* of the story (notification already on
   the Mac, photo already on the desk). The animation plays from the start state to it.
5. **Spend the boldness once:** the closing drawing is a literal high five. The Mac and the phone each reach out
   an arm (Mac amber, phone green) with a mitten hand in paper, and meet with an amber spark. "Give your Mac a
   hand" is the headline beside it. Everything else stays quiet.

Suggested tokens (add to `:root` and the dark block in `style.css`):

| Token | Light | Dark |
|---|---|---|
| `--i-paper` | `#fffaf0` | `#e6dfc8` |
| `--i-ink` | `#12332a` | `#12332a` |
| `--i-slab` | `#12332a` | `#000` (check on screen; switch to a lifted green-grey if it disappears) |
| `--i-ground` | `rgb(18 51 42 / .2)` | `rgb(228 240 233 / .14)` |

Implementation notes:

- Do the slab with an SVG `<filter>` (feFlood + feComposite `in` SourceAlpha + feOffset + feMerge), defined once
  in a hidden `<svg>` at the top of `<body>` and referenced as `filter="url(#slab)"`. Not CSS
  `filter: drop-shadow()` on SVG children: Safari does not apply it, and most visitors are on Macs. Style the
  flood with CSS (`#slab feFlood { flood-color: var(--i-slab) }`) so it follows the theme. Make a second filter
  with a bigger offset for the 900-wide diagram.
- Repeated shapes (phone, laptop, mascot) can be `<symbol>`s in the same hidden sprite and placed with `<use>`.
  CSS custom properties inherit into `<use>`, so fills can use the tokens. Animate the `<use>` element, not
  its insides.
- Unify the card viewBoxes to `0 0 220 120` (cards are 220×110 now, steps 220×120).

### Scenes

| Where | Scene |
|---|---|
| Notifications | Phone left, Mac right. A banner (paper, coral app dot, two ink lines) hops from the phone's screen to the Mac's top-right corner along an amber arc; a small Reply pill appears on it. |
| Clipboard | Mac left with a text line selected in amber; a pill of copied text flies to a field on the phone, which fills. Echoes the hero's gate-code demo. |
| macDrop | Phone with a share sheet open; a photo (green hill, amber sun) flies along the dashed arc onto the Mac's desktop. |
| Files | Mac window with a sidebar (phone listed) and a grid of thumbnails that pop in one after another. |
| Preview | A space keycap (paper, amber slab, like `.key`) presses; one tile of a grid grows into a large preview. |
| Cleanup | Two near-identical photos side by side; one gets a coral cross and drops into a bin; a storage bar below shrinks. |
| Step 1 | Finder-style window: the app icon is dragged into an amber Applications folder. |
| Step 2 | Phone with three settings rows; the *All files access* switch flips green after a tap ripple. |
| Step 3 | Mac shows a code; the phone's camera frame scans it, then a green check. |
| Connection | Same layout and Wi-Fi/USB toggle; devices redrawn in slab style. |
| Closing | The high five described above. |

### Motion

- No `infinite` animations. Each scene plays **once**, under 5 s, when its panel becomes visible, and replays on
  hover or keyboard focus of its card.
- Gate it with a class, e.g. `.art.play .hop { animation: hop 2.4s … both }`. In `app.js`, when the
  IntersectionObserver marks a panel `seen` (going from not seen to seen), restart its drawings: remove `play`,
  force a reflow (`void el.offsetWidth`), add `play` back. Do the same on `pointerenter`/`focusin` of a card.
- Connection diagram: packets and Wi-Fi arcs run two cycles (under 5 s) when the panel arrives and again when the
  Wi-Fi/USB toggle changes, then stop.
- Remove the `.panel:not(.seen) .art * { animation-play-state: paused }` rule; it is replaced by the above.
- Keep the existing reduced-motion block: with animations off, the resting state already tells the story (rule 4).

## Accessibility fixes

Measured contrast (WCAG ratios): body text and links pass in both themes (`--faint` 4.96 on cream, link 5.50,
`--faint` 6.99 on near black). The problems:

1. **Focus ring is invisible in light mode.** `:focus-visible` uses amber `#febc2e` on cream: 1.56:1, needs 3:1.
   Add a `--focus` token: forest `#12332a` in light, amber in dark, and use it for the outline.
2. **Moving drawings with no stop** (2.2.2), covered by the motion section above.
3. **The preview has no text alternative when open.** `#look .over img` has `alt=""`. Give it an alt (for
   example "A photo from the phone open in the preview") and toggle `aria-hidden` on `.over` in `toggle()` so it
   is only exposed while open.
4. **The space key's name is cryptic.** The button's accessible name is just "space". Use
   `aria-label="Space: preview a file"` (the visible word must stay at the start of the name, WCAG 2.5.3).
5. **Unpublished download links.** `<a data-link aria-disabled="true">` without `href` is not a link to assistive
   tech, so `aria-disabled` means nothing. Add `role="link"` while there is no address, and remove it in
   `links.js` when the `href` is filled in.
6. **Weak control edges in light mode.** `.cap`/`.key` use `--line` (14 % forest) on a near-identical cream.
   Raise the border to about 30 % so the keycaps read as controls without relying on the amber shadow.
7. **Forced colours (Windows High Contrast).** `.button` has no border, only a background and box-shadow, so its
   edge vanishes. Add `border: 1px solid transparent` to `.button`, and a `@media (forced-colors: active)` block
   that gives `.cap`, `.key` and `[aria-pressed="true"]` a visible system-colour border.
8. **FAQ duplicate headings (minor).** Each answer repeats its summary as an `<h3>` that only shows side by side.
   Screen readers hear the question twice. Acceptable; if it bothers, mark the `<h3>` `aria-hidden="true"`.

Checked and fine: `lang`, heading order, image alts on screenshots, the hero's `role="status"` announcements,
keyboard reach in sideways mode (focus scrolls the panel over), the cord nav's hit size, reduced motion turning
off sideways scrolling.

## Done when

- All drawings above redone in slab style, readable at rest, legible in dark mode.
- No animation loops; each plays once under 5 s and replays on hover/focus.
- Fixes 1–7 in; focus ring visible on cream.
- Checked in a browser at 1440×900 and 800×600, light and dark, and with reduced motion on.
