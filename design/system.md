# BlackholeCast design system — Event edition

Source of truth for the UI. Derived from `design/visual-directions/04-event-edition.html` (token sheet) and implemented in `app/lib/ui/theme/`. Dark is the designed default; light is a variant on warm paper. The app uses `ThemeMode.system` with both themes defined.

Flutter tokens: `app/lib/ui/theme/bhc_tokens.dart` (values), `bhc_colors.dart` (`BhcColors`, `BhcMotion` theme extensions), `bhc_theme.dart` (`ThemeData`).

## Colors · dark (default)

| Token | Value | Usage |
| --- | --- | --- |
| `--void` | `#05060A` | Page background, scaffold. Source: `04-event-edition.html` `:root`. |
| `--surface` | `#0C0E15` | Sheets, dialogs, low containers. |
| `--raised` | `#131724` | Raised containers, selected chip/segment, snackbar, mini player. |
| `--hair` | `#2A3043` | 1 px rules, ring track, outlines, dividers. |
| `--text` | `#EEF0F6` | Primary text ("Starlight"), icons, focus and selection. |
| `--muted` | `#A3ABC0` | Secondary text ("Dust"). |
| `--corona` | `#FFB454` | Amber accent: ring, progress, primary action only. |
| `--on-corona` | `#1A1004` | Content on amber fill. |
| `--glow` | `255,150,60` | Default glow tint; replaced by an artwork-derived tint. |

## Colors · light variant

Source: `04-event-edition.html` `.theme-light`.

| Token | Value | Usage |
| --- | --- | --- |
| `--void` | `#F6F1E7` | Paper background. |
| `--surface` | `#FFFDF8` | Sheets, dialogs. |
| `--raised` | `#ECE5D6` | Raised containers. |
| `--hair` | `#D6CCB7` | Rules, ring track, outlines. |
| `--text` | `#14120F` | Ink (15:1 on paper). |
| `--muted` | `#5A5345` | Secondary text (6.6:1). |
| `--corona` | `#985000` | Darker amber for the ring and primary action (5.3:1). |
| `--on-corona` | `#FFFDF8` | Content on amber fill. |
| `--glow` | `255,190,120` | Softer glow. |

Flutter mapping: `primary` = corona; `surface`/`scaffold` = void; `surfaceContainerLow/Container` = surface; `surfaceContainerHigh/Highest` = raised; `outline`/`outlineVariant` = hair; `onSurface` = text; `onSurfaceVariant` = muted. Non-Material tokens (glow, ring, text levels, hairline) live in `BhcColors`.

## Typography

Source: `04-event-edition.html` `:root` and token sheet. Display font bundled (Space Grotesk); body stays on the platform sans.

| Token | Value | Usage |
| --- | --- | --- |
| `--display` | `"Space Grotesk", system-ui, sans-serif` | Voice: masthead, display, headline, title large. A modern grotesque, bundled (SIL OFL 1.1). Flutter: `fontFamily` `SpaceGrotesk` (`BhcType.display`), no platform fallbacks. Replaced the earlier serif (user: "demasiado clásica"). |
| `--sans` | `-apple-system, "SF Pro Text", "Segoe UI", Roboto, system-ui, sans-serif` | UI: body and labels. Flutter: platform default. |
| `--mono` | `ui-monospace, "SF Mono", Menlo, Consolas, monospace` | Only in the artboard annotations; not used in the app. |

| Style | Spec | Flutter slot |
| --- | --- | --- |
| Masthead | display 42/44, 700, -0.01em | `displayLarge` |
| Display | display 31/34, 500, -0.01em | `displayMedium`, `headlineLarge` |
| Section head | display 19/23, 500, -0.2 px, upright (no italic) | `titleLarge` |
| List row title | display 17/20, 500 | `titleLarge` variant (call site) |
| Tile title / mini player | display 14 / 15, 500 | call site |
| Pull quote / transcript card | display 14.5/20, 500, upright | call site |
| Body | sans 15/22, 400 | `bodyLarge` |
| Label | sans 13/18, 600 |
| Skip buttons | plain replay arrow with the seconds as a separate 11 px label under it (never on top of the arrow) | player call site | `labelLarge` |
| Kicker | sans 11/14, 600, +0.18em, caps | `labelSmall` (upper-case at call site) |
| Chapter number | sans 10, 600 | call site |

## Spacing

4 pt scale. Screen edge 24–28. Touch targets at least 44. Flutter: `BhcSpacing`.

| Token | Value | Usage |
| --- | --- | --- |
| `xs` | `4` | Tight gaps. |
| `sm` | `8` | Icon gaps. |
| `md` | `12` | Row gaps. |
| `lg` | `16` | Section padding. |
| `xl` | `24` | Screen edge. |
| `xxl` | `32` | Large separation. |

## Radius

Circle only for the player cover and the play button. Flutter: `BhcRadius`.

| Token | Value | Usage |
| --- | --- | --- |
| `hero` | `50%` | Player cover, play button. |
| `tile` | `15` | Library covers: hero, continue cards and the subscription grid. |
| `row` | `10` | List thumbnail. |
| `card` | `14` | Transcript quote card, chip, snackbar. |
| `mini` | `16` | Mini player, sheets, dialogs. |

## Rules, strokes, shadows

| Token | Value | Usage |
| --- | --- | --- |
| hairline | `1 px` in `--hair` | Between rows and sections. `HairlineRule`. |
| masthead rule | `1 + 2 gap + 1` in `--text` | Under the masthead. `HairlineRule(masthead: true)`. |
| ring track | `2 px` in `--muted` at 40% (more contrast than `--hair`, so the full circle reads at low progress); the progress arc is never shorter than 2° once progress is above zero | `OrbitRing`. |
| ring progress | `3 px` round cap in `--corona` | `OrbitRing`. |
| cover glow | `0 0 64px 6px glow @ .42` | Player cover. Dark only. |
| play glow | `0 0 34px 3px rgba(255,180,84,.38)` | Play button. |
| background glow | radial gradient of glow at .30 (player), .13 (library) | Screen top. |

## Motion

All motion is off when `MediaQuery.disableAnimations` is true. Flutter: `BhcMotion`.

| Token | Value | Usage |
| --- | --- | --- |
| `drift` | `60 s linear` | Satellite orbiting the ring. |
| `press` | `120 ms ease-out` | Play button scale .96. |
| `chapter` | `200 ms` | Chapter label fade. |
| `glow` | `600 ms ease-in-out` | Glow tint change. |
| `enter` | `280 ms cubic(.2,.8,.2,1)`, 16 px rise | Content entering. |

## Accent rule

Amber is allowed in three places only:

1. The ring: player progress only (the orbit ring is not used around square covers).
2. Progress markers: scrubber marker, mini-player bar, linear progress bars (library cards), progress indicators.
3. The one primary action: play / pause (and `FilledButton` as primary); in the library, the hero card's play button.

Links, selection, focus, switches and sliders stay in `--text`. Never use amber for decoration, headings or icons.

## Components

| Component | Rule |
| --- | --- |
| `OrbitRing` | Player only. Track in muted at 40%, arc in amber from 12 o'clock clockwise, value clamped 0..1. Circle (a rounded-square variant exists but nothing uses it). Optional 60 s satellite drift, off under reduced motion. |
| `HairlineRule` | 1 px hairline; `masthead` variant is two lines in text color. |
| `CoverImage` | Rounded square (default radius 8; use `BhcRadius.row` / `tile`), or `circle`. Placeholder icon on missing/failed image. |
| AppBar | Flat, background color, display title, no scroll tint. |
| ListTile / list | Hairlines between rows, 24 px edge, display titles at call site. |
| Divider | 1 px `--hair`. |
| SnackBar | `--raised`, hairline outline, radius 14, floating. |
| BottomSheet / Dialog | `--surface`, hairline outline, radius 16. |
| Slider | Active track `--text`, inactive `--hair`, thumb `--text`. |
| Chip / FilterChip | Hairline outline; selected = `--raised`. |
| SegmentedButton | Hairline outline; selected = `--raised`. |
| NavigationBar | Background color, no indicator pill; selected = `--text` + 600, others `--muted`. |
| IconButton | `--text`, 44 px target. |
| FilledButton | Amber fill, on-corona text; only for the primary action. |
| Progress indicators | Amber on hairline track. |

### Font files and license

- Files: `app/assets/fonts/space_grotesk/` has `SpaceGrotesk-Regular.ttf` (400), `-Medium.ttf` (500), `-Bold.ttf` (700) and `OFL.txt`. Source: github.com/floriankarsten/space-grotesk (static TTFs). Upstream has no SemiBold, so `w600` renders as Bold; the display styles use 500 and 700 only.
- License: SIL Open Font License 1.1. `registerFontLicenses()` (`app/lib/ui/theme/bhc_licenses.dart`, called from `main`) registers the bundled `OFL.txt` with `LicenseRegistry` under the package name "Space Grotesk", so it appears on the app's licenses page.
- Nothing is fetched from the network at runtime.

## Library

The Library tab (S4). No app-name masthead, no masthead rule and no rings.

- **Header:** "Library" in the display font at 30 (`displayMedium` at 30) and a small muted date line on the same baseline; compact (about 50 px of height).
- **Continue listening:** the most recent item is a *hero card*: 128 px square cover with the `tile` radius, title in display Medium 18 up to two lines, podcast name, a thin (3 px) linear progress bar, time left and a `FilledButton` with a play icon, the only amber control of the screen. The rest (up to nine) are smaller cards in a horizontal row: 120 px cover (`tile` radius), the same thin progress bar right under the cover, a two-line display title (14) and time left. No ring and no ⋯ button over covers; the menu (Mark played, Archive) opens on long press and is also exposed as custom semantics actions.
- **Progress bar:** `LinearProgressIndicator`, 3 px, fill in amber (`primary`), track in the ring-track token (`--muted` at 40%). Shown only when the episode length is known.
- **Time left:** "1 h 56 min", "2 h", "12 min", "< 1 min" (rounded down; ICU key `libraryTimeLeft`). Unknown length: "Listened m:ss".
- **Subscriptions:** section header with the count, then a 3-column grid (24 px edge, 12 px gap): `tile`-radius cover and the title below in display Medium 14, one line with ellipsis.
- **New-episode dot:** 10 px dot on the cover's top corner, in `--text` with a 1.5 px ring in the page background for contrast. Not amber and not a glow: it marks neither progress nor the primary action (accent rule), and `--text` is the color the rule gives to selection and status. Shown when the newest episode was published in the last 7 days and is not played, not started and not archived.
- **Ring:** the orbit ring appears only in the player.
