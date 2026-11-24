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

Source: `04-event-edition.html` `:root` and token sheet. No bundled font files.

| Token | Value | Usage |
| --- | --- | --- |
| `--serif` | `"Iowan Old Style", "Palatino Linotype", Palatino, "Book Antiqua", Georgia, serif` | Voice: masthead, display, headline, title large. Flutter: `fontFamily` Iowan Old Style, fallback Palatino, Georgia, serif, Noto Serif (Android uses the system serif). |
| `--sans` | `-apple-system, "SF Pro Text", "Segoe UI", Roboto, system-ui, sans-serif` | UI: body and labels. Flutter: platform default. |
| `--mono` | `ui-monospace, "SF Mono", Menlo, Consolas, monospace` | Only in the artboard annotations; not used in the app. |

| Style | Spec | Flutter slot |
| --- | --- | --- |
| Masthead | serif 42/44, 400, -0.02em | `displayLarge` |
| Display | serif 31/34, 400, -0.012em | `displayMedium`, `headlineLarge` |
| Section head | serif 19/23 (italic in the library) | `titleLarge` |
| List row title | serif 17/20 | `titleLarge` variant (call site) |
| Tile title / mini player | serif 14 / 15 | call site |
| Pull quote | serif italic 14.5/20 | call site |
| Body | sans 15/22, 400 | `bodyLarge` |
| Label | sans 13/18, 600 | `labelLarge` |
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
| `tile` | `15` | Continue-listening tile cover (ring radius 22). |
| `row` | `10` | List thumbnail. |
| `card` | `14` | Transcript quote card, chip, snackbar. |
| `mini` | `16` | Mini player, sheets, dialogs. |

## Rules, strokes, shadows

| Token | Value | Usage |
| --- | --- | --- |
| hairline | `1 px` in `--hair` | Between rows and sections. `HairlineRule`. |
| masthead rule | `1 + 2 gap + 1` in `--text` | Under the masthead. `HairlineRule(masthead: true)`. |
| ring track | `2 px` in `--hair` | `OrbitRing`. |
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

1. The ring: player progress, library tiles, new-count `RingBadge`.
2. Progress markers: scrubber marker, mini-player bar, progress indicators.
3. The one primary action: play / pause (and `FilledButton` as primary).

Links, selection, focus, switches and sliders stay in `--text`. Never use amber for decoration, headings or icons.

## Components

| Component | Rule |
| --- | --- |
| `OrbitRing` | Track in hairline, arc in amber from 12 o'clock clockwise, value clamped 0..1. Circle or rounded square (`borderRadius`). Optional 60 s satellite drift (circle), off under reduced motion. |
| `HairlineRule` | 1 px hairline; `masthead` variant is two lines in text color. |
| `RingBadge` | 24 px minimum, amber 1.5 px ring around the count, text in `--text`, `99+` cap, nothing for zero. |
| `CoverImage` | Rounded square (default radius 8; use `BhcRadius.row` / `tile`), or `circle`. Placeholder icon on missing/failed image. |
| AppBar | Flat, background color, serif title, no scroll tint. |
| ListTile / list | Hairlines between rows, 24 px edge, serif titles at call site. |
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
