# BlackholeCast design system — Event edition

Source of truth for the UI. Derived from `design/visual-directions/04-event-edition.html` (token sheet) and implemented in `app/lib/ui/theme/`. Dark is the designed default; light is a variant on warm paper. The app uses `ThemeMode.system` by default with both themes defined; Settings > Appearance (System · Dark · Light, device-local) can force one.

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

4 pt scale. Screen edge 24–28. Touch targets at least 44. Flutter: `BhcSpacing`. **Desktop pointer exception:** the lists that are used with a pointer and a keyboard on desktop (the Linux ☰ menu, the action palette and the shortcuts sheet, below) have **40 dp** rows, not 44: 40 dp is the desktop menu norm and these never take a finger. The window buttons and the header's icon buttons keep 44+. No other screen may use it (`desktopRowHeight` in `ui/shell/key_chips.dart`).

| Token | Value | Usage |
| --- | --- | --- |
| `xs` | `4` | Tight gaps. |
| `sm` | `8` | Icon gaps. |
| `md` | `12` | Row gaps. |
| `lg` | `16` | Section padding. |
| `xl` | `24` | Screen edge. |
| `xxl` | `32` | Large separation. |

### Readable width

Adaptive shell, S7. Detail and text screens cap their content at **720 dp** (`readableMaxWidth`, `lib/ui/widgets/readable_width.dart`), centred, so buttons and note lines do not stretch over wide windows. Phones (below 720 dp) are unaffected. The cap is made with side insets on the scroll view's padding (`ReadableInset`), so the scroll area, wheel and scrollbar keep the full width; a pinned header outside the scroll view uses `ReadableWidth`. The `ScreenHeader` sits inside the cap, on the same left edge as the content.

The full player is the exception to 720: its content column (cover, titles, chapter bar, seek bar, transport, cards, effects chip, speed / sleep row) caps at **600 dp** (`PlayerScreen.maxContentWidth`), centred; the app bar keeps the full width and phones are unaffected.

- **Capped:** episode detail, Settings, podcast settings, Account, About, You, Statistics, History, Bookmarks, Downloads, Up Next, New episodes (see all), smart list screen and editor.
- **Full width:** Home (rows and horizontal lists), Library (grid and All list), the folder screen (a grid), the podcast screen (its own wide behaviour: unfold and table), Search results, the player and the Now Playing column.

## Radius

Circle only for the player cover, the play button and person avatars (circle = person, rounded square = podcast: see `PersonAvatar`). Flutter: `BhcRadius`. A theme can switch the corner style (`round`, or `chamfer`: the radius is the cut size on exactly two corners, top-left and bottom-right, bounded to the shorter side of the box and to a quarter of width plus height, so an oversized cut still leaves an interior; bottom sheets cut only the top-left corner; hairline outlines stay) and the hero shape (`circle`, or `square`) for the player cover, play button and orbit ring (with chamfer and square together the ring is a rounded square, not chamfered); standard: round, circle.

| Token | Value | Usage |
| --- | --- | --- |
| `hero` | `50%` | Player cover, play button, person avatar. |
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

1. The ring: player progress only, in the player and in the iOS widgets that show the same progress (`design/ios-widgets/02-anillo-orbital.html`, decided 2026-12-07); the orbit ring is not used around square covers.
2. Progress markers: scrubber marker, mini-player bar, linear progress bars (library cards), progress indicators.
3. The one primary action: play / pause (and `FilledButton` as primary); in the library, the hero card's play button.

Links, selection, focus, switches and sliders stay in `--text`. Never use amber for decoration, headings or icons.

## Components

| Component | Rule |
| --- | --- |
| `OrbitRing` | Player only. Track in muted at 40%, arc in amber from 12 o'clock clockwise, value clamped 0..1. Circle (a rounded-square variant exists but nothing uses it). Optional 60 s satellite drift, off under reduced motion. |
| `HairlineRule` | 1 px hairline; `masthead` variant is two lines in text color. |
| `PersonAvatar` | **Exception to "podcasts are rounded squares": a person is a circle** (circle = person, rounded square = podcast; discovery, `design/discovery/04-mezcla.html`). The image from the feed clipped to a circle, or the initials (first letter of the first and last word, `label` weight, 36% of the size) in `--muted` on `surfaceContainerHighest`, while there is no image, it loads or it fails; same disk cache as `CoverImage`. 64 px in a `PeopleRow`, 72 px in the person page header. Never amber, never a border. |
| `PeopleRow` | A horizontal row of 88 px tiles: `PersonAvatar` 64, the name in `labelLarge` (two lines at most, centred), the role in `bodySmall` muted (one line). The whole tile is a 44 px+ target that opens the person page. Under a `DiscoverySectionHeader`. Podcast screen: "People"; episode detail: "In this episode". Hidden when empty. |
| `DiscoverySectionHeader` | `titleLarge` heading with an optional muted `bodySmall` line, 24 px above and 8 below, side inset 24 (0 inside the episode detail, which pads its own content). Used by the people, recommendations, highlight and person page blocks. |
| Recommendation row | `PodrollSection` rows: a plain `ListTile` (48 px cover with the `row` radius, title up to two lines, muted subtitle: the directory's author when it resolved the item, never the feed host; none otherwise) with a muted `chevron_right`, or the muted label "Following" when the podcast is followed. Not amber: following happens in the preview. An item with only a GUID shows once the directory resolves it (its title and cover; cached 7 days) and stays out while it cannot. Hidden when no item can be shown. |
| Highlight card | `SoundbitesSection`: `--raised` card (`card` radius, hairline border, `md` padding): 40 px cover (`row` radius) and the muted line "Picked by the creator", the clip's title in `titleMedium`, a 3 px progress bar (amber, it is progress: `EpisodeProgressBar`), the muted "0:52 · from 12:40" and an outlined circular play / pause `IconButton` (32 px icon, tooltips "Play highlight" / "Pause highlight"; not amber: the episode's own Play stays the one primary action). |
| Person page "More from this person" | After the person's followed podcasts: a `DiscoverySectionHeader` and Discover result rows (`FollowableDiscoverRow`: outlined Follow that turns into the quiet "Following" label in place, the row opens the preview) for the directory podcasts that credit the same name and are not followed; found by name whatever the page matched by, so the note below stays. Nothing while the directory answers, fails or has nobody else. |
| Person page note | Under the header of `PersonScreen`: matched by link, a quiet `--raised` card with a `link` icon and one muted line; matched by name, the same card with an `info_outline` icon, `titleSmall` "By name only; it may be someone else" and a muted body. Not amber and never hidden: it is a warning, not a detail. |
| `CoverImage` | Rounded square (default radius 8; use `BhcRadius.row` / `tile`), or `circle`. Placeholder icon (podcasts, on `surfaceContainerHighest`) on missing, loading or failed image; 150 ms fade-in. Loads through the disk cache of 600 px thumbnails and decodes at size x pixel ratio (see `docs/architecture.md`, Images). |
| AppBar | Detail and editor screens only (folder, podcast, episode detail, smart list and editor, podcast settings). Flat, background color, display title, no scroll tint. The podcast screen's shows no title until the cover header scrolls out of view, then the podcast title. |
| `ScreenHeader` | Collection screens (Home, Library, Up Next, Search, You, History, Statistics, Downloads, Bookmarks and more): back arrow when pushed, display title at 30, optional end-aligned date line, muted subtitle and trailing actions. |
| Sort control | `SortMenuButton`: a quiet text button "Sort: X" (muted label, small sort icon) that opens a menu of checked items. Placed with the list controls: under the Library All search field and under the podcast screen's filter tabs. One name per meaning in every screen: *Newest first* / *Oldest first* for publication order (podcast screen, smart list editor; also *Shortest first* / *Longest first* there); the Library's *Latest episode* orders podcasts by their newest episode, so it keeps its own name. A filter icon (`filter_list`) is only for filters, never for sort. |
| `EmptyState` | Every empty collection (Library, folder, Up Next, History, Statistics, Downloads, Bookmarks, smart list, podcast tabs and archived): a 48 px muted icon, the title in `titleMedium`, an optional muted hint and an optional outlined call to action (only where the screen already has the action: the empty Library's Import OPML), centered in the space it gets. Never amber. |
| `FilledSearchField` | Every search field (Library All, History, Bookmarks, smart list editor, the podcast's episode search and the Search tab): rounded (`card` radius) field on `surfaceContainerHigh`, no border, search icon, a clear button once it has text, Search key on the keyboard. Options for the screens that need them: submit, autofocus, enabled, keyboard type, error text, a custom clear action and tooltip. Never a plain `TextField` with its own decoration for searching. |
| Navigation | Five tabs in the shell `NavigationBar`: Home · Library · Up Next · Search · You (the app opens on Home). Collection screens share `ScreenHeader`; detail and editor screens keep an AppBar. |
| Navigation rail | Medium windows (600–839 dp), and the sidebar folded at 840 dp and over: `NavigationRail` with icons and labels, background color, no indicator pill; selected = `--text` + 600, others `--muted`; a hairline on its end edge. At 840 dp and over its `leading` is the expand button (`keyboard_double_arrow_right`, tooltip "Expand sidebar"). |
| Sidebar | Expanded and large windows (840 dp and over): 232 dp wide, background color, hairline on its end edge. The app name and a collapse button (`keyboard_double_arrow_left`, tooltip "Collapse sidebar") on top; the five destinations as 44 px rows (22 px icon, body text; selected = `--text` + 600 on a `--raised` fill, `card` radius, others `--muted`); a small letter-spaced muted kicker "Your folders"; an "All" row; one row per folder (a 10 px dot in its colour like the smart list markers, the name, the podcast count, a chevron that unfolds the podcasts under a hairline) and one 44 px row per podcast (28 px cover with the `row` radius less 2, title on one line). No amber. |
| Top bar | macOS only (unified title bar, T3d): 52 dp across the whole window above the sidebar, content and Now Playing column, background color, hairline on its bottom edge; the native title bar is transparent under it. Start to end: 78 dp for the traffic lights, Back and Forward (`arrow_back`, `arrow_forward`, 44 px targets, disabled when there is nothing to go to), the search field (`FilledSearchField` in its `dense` 36 dp form, centred, at most 520 dp, hint as the Search tab's), a sync status icon (signed in only; muted, `error` colour on failure; the tooltip is the status line) and the account button (28 px circle on `surfaceContainerHigh` with the email's initial in `labelLarge`, or `person_outline`). The empty area drags the window and a double tap zooms it. Hidden in player-only mode. |
| Top bar (Linux) | `PlatformServices.clientDecorations` (design `design/desktop-linux/04-cabecera-propia-y-paleta.html`): the native window has **no title bar** (the GTK runner sets an empty zero-height title bar, so GTK still draws the shadow, corners and resize edges), so this bar is the window's only top: 56 dp, background color, hairline on its bottom edge, no room for traffic lights. Start to end: Back and Forward (as on macOS), the search field (`FilledSearchField` `dense`, centred in the free space, at most **440 dp**, with a `Ctrl` `F` hint chip while empty; focusing it opens the Discover panel and Ctrl+F focuses it), the sync status icon (signed in only), the ☰ main menu (`menu`, tooltip *Main menu (F10)*) and the minimize, maximize (`crop_square`, `filter_none` and *Restore* while maximized) and close buttons, icon buttons of 44+ dp each. No account button (You is a destination, Ctrl+5). The empty area drags the window (`gtk_window_begin_move_drag`) and a double click maximizes or restores it. Same layout and widths as the macOS bar otherwise. |
| Main menu ☰ (Linux) | `MenuAnchor` under the ☰ button (also F10): a flat list with no submenus, **40 dp rows** (desktop pointer exception, see Spacing), 280 dp wide at least, the shortcut as `KeyChips` at the row end, hairline rules between five groups: *Actions…* (Ctrl K) and *Find* (Ctrl F) · *Play/Pause* (Space), *Next episode* (Ctrl →), *Restart episode* (Ctrl ←), *Player only mode* (Ctrl Shift M), *Keep on top*, *Full screen* (F11) · *Import OPML…*, *Export OPML…* · *Settings* (Ctrl ,), *Keyboard shortcuts* (Ctrl F1), *About BlackholeCast* · *Quit* (Ctrl Q). Playback rows are disabled with nothing loaded. *Keep on top* is a switch (a check while on); where the compositor does not allow it (**Wayland**) it is disabled and its end shows the muted *Not available on Wayland*. |
| Action palette (Linux, macOS) | Ctrl+K, or ☰ › *Actions…* (`CommandPalette`); **macOS:** ⌘K, or the menu bar's View › *Action palette…* (en; es *Paleta de acciones…*, ca *Paleta d'accions…*), with the Mac shortcuts as chips (`⇧` `⌘` and the key, as the menu shows them) and without Keep on top, Full screen, Quit, About and Keyboard shortcuts (the native menus have them): a dialog at the top centre of the window (72 dp from the top), at most 560 dp wide, `Dialog` shape. A field with the `keyboard_command_key` icon and an `Esc` chip, the hint *Type an action*; under it the actions grouped by a `labelSmall` muted kicker (*Playback*, *Go to*, *View and settings*), **40 dp rows** with the name at the start and its shortcut as `KeyChips` at the end; typing filters by name (ignoring case and accents); the highlighted row is filled with `raised` (never amber) and starts on the first row. ↑ ↓ move it, Enter runs it, Esc closes; a click runs a row. Actions that need an episode are not listed without one. The footer says `↑ ↓` move · `Enter` choose · `Esc` close. Empty result: *No matching actions*. Ctrl+K opens it from anywhere, also from the search field and the mini window. |
| Shortcuts sheet (Linux) | Ctrl+F1 or ☰ › *Keyboard shortcuts* (`ShortcutsSheet`): a dialog at most 520 dp wide with the title, three groups (*Playback*, *Go to*, *Window*) of 40 dp rows (name, `KeyChips`) and the note that Space and the arrows keep typing in a text field. |
| Search action row | The Actions group of search (first, under All): a compact `SearchHitRow` (the same row as the pasted-link card: 40 px box with an outlined icon, one `titleMedium` line, no subtitle), under the group label "Actions". In the desktop panel it takes the keyboard highlight (`surfaceContainerHighest`) like any row; on the Search screen it is the same compact row. |
| Player-only view | Adaptive shell, S6: the whole window is the player (no navigation, sidebar or mini player). Top end: a *Transcript* icon button (`subject` when the episode has a readable transcript; *Transcribe this episode*, `auto_awesome_outlined`, when it is downloaded and has none; a progress ring around the icon while a job runs; nothing when it is not downloaded and has none; always opens the transcript sheet), an *Add bookmark* icon button (`bookmark_add_outlined`, saves at the current position like the full player, snack bar with *Add note*) beside an *Expand* icon button (`open_in_full`, tooltip "Expand"); both stay in the window corner. The orbit ring with the cover scales down to the room left; then the title (title large, one line) and the podcast (muted small, one line), the player's seek bar and times, the full transport (previous/restart, skip back, play-pause, skip forward, next episode), a hairline and the speed / sleep timer row (same widget as the full player). Content centred, at most 440 dp wide, over the player glow; fits down to 320x320: when the height is short the speed / sleep row goes first, then the ring (the bookmark action stays). No archive menu, queue, notes card or effects chip (Expand returns to the app for those). Entered from the *Mini player* icon button (`close_fullscreen`) in the Now Playing column header (which also shows the *Transcript* icon button when there is one) and in the full player's top bar (medium windows and up); Escape and back leave it. **Linux** (no native title bar): the window shrinks to 360 × 600 and goes back to its size when the mode ends; the top-end actions add the palette (`keyboard_command_key`, *Actions…*) before *Expand* and *Close* (`close`) after it, and the pin (*Keep on top*) is disabled with the tooltip *Keep on top is not available: on Wayland the compositor does not let an app place itself above the others.* where the compositor does not allow it. The top strip drags the window. |
| Transcript card (player) | The quiet sheet card under the notes card, in four more states for an episode with no transcript of its own (D34, S7; `TranscriptActionCard`). **Generate** (downloaded): title *Transcribe this episode* (title large 14.5), a muted `bodySmall` hint line, `subject` icon and chevron; opens the transcript sheet. **Needs download**: muted title and hint (*Download it to transcribe it*), the fill at half strength and a softer hairline, no chevron and no ink: not actionable. **Running**: *Transcribing · 38%* and the estimate; the card's border draws the progress, a 2 px track in the ring-track token and a 3 px round-cap arc in amber from 12 o'clock clockwise (the accent rule: it is progress); opens the sheet. **Paused for heat**: *Paused: the phone is hot · 52%* with the same border in `--muted` (a stopped job does not make progress) and a `pause_circle_outline` icon. Done is the normal *Transcript* card. |
| Transcribe sheet states | Inside the transcript sheet (`GenerateTranscriptPanel`): model options as two cards (selected = 1.5 px `--text` border, radio glyph), a notice line with network and free space, a filled primary button, a text button; progress as a `LinearProgressIndicator` (amber on the track) with the percent at its end; hints as icon + `bodyMedium` rows; failures in `error` colour with a filled *Try again*; cancel is an outlined button that opens a confirmation dialog. A generated transcript shows a three-line note above the list (label in `labelLarge` bold, *It may contain errors*, the searchable line muted). |
| Transcript mark | `TranscriptMarkLine` (auto-transcription, design 02 frame d): under an episode row's meta, a 14 px muted icon (`desktop_mac_outlined` for *Transcribed by your Mac*, `schedule` for *Queued on your Mac*) and a one-line `bodySmall` label in `--muted` at weight 600; nothing for an episode with neither; not pressable. |
| Episode transcript card | `EpisodeTranscriptCard` in the episode detail: `--raised` card (`card` radius, hairline border, `md` padding) with the same icon in `--text`, the mark as `titleSmall` and either a text button *Manage in Transcripts* (done) or the muted line "It will appear here by itself when it is ready." (pending, no button). |
| Transcripts row | `GeneratedTranscriptsScreen`: a list tile (48 px cover, `row` radius; title up to two lines; muted `bodySmall` "podcast · size" and "origin · date" lines) with a trailing `delete_outline` icon button (tooltip *Delete transcript*) that opens an `AlertDialog` ("Delete “title”?", "It is deleted on all your devices and from the server. The episode is not touched."). Empty state: `EmptyState` with `subtitles_outlined`. |
| Quota banner | The "server transcript space is full" notice (`transcripts-quota-banner`): `--raised` card, hairline border, `card` radius, an `info_outline` icon in `--text`, `titleSmall` title and muted `bodySmall` body. Not amber: it is a state, not an action. |
| Queue status line | `AutoTranscriptionStatusLine` (Mac, Settings and Transcripts): a 16 px icon (`sync`, or `pause_circle_outline` when paused) and a `bodySmall` line, muted (in `--text` when paused); empty while the setting is off. |
| Phone queue list | `MacQueueList` (devices that are not the Mac, Settings > Transcription and the top of Transcripts): a `titleSmall` heading "Queued on your Mac · N", under it a muted `bodySmall` line ("Waiting for your Mac", or "Mac not connected for N days" after 3 days without a sign of the Mac), then list tiles (48 px cover, `row` radius; episode title up to two lines; muted podcast line). Not pressable. |
| Model row and open-at-login (Mac Settings) | A list tile *Model* with "Standard · 190.1 MB" and a text button *Change…* (scrolls to Settings > Storage), and a `SwitchListTile` *Open BlackholeCast at login* with its muted hint; the switch is absent on macOS 12. |
| Transcripts sort | The shared `SortMenuButton` ("Sort: Newest first", icon `sort`) above the Transcripts list when there is more than one transcript. |
| `NoMatchLine` | A search or filter with no result (Library All, History, Bookmarks, podcast episode search): one muted `bodyMedium` line, centered, no icon. |
| `CollectionLoading` | The one loading style of a collection: a centered `CircularProgressIndicator`, shown until the first value arrives (never the empty state while loading). |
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
- Theme fonts (community themes T9): `app/assets/fonts/jetbrains_mono/` has `JetBrainsMono-Variable.ttf` (one variable font, wght 100-800; `FontWeight` picks the weight) and `OFL.txt`; `app/assets/fonts/chakra_petch/` has `ChakraPetch-Medium.ttf` (500), `-Bold.ttf` (700) and `OFL.txt`. Sources (github.com/google/fonts, `main`): `ofl/jetbrainsmono/JetBrainsMono[wght].ttf`, `ofl/chakrapetch/ChakraPetch-Medium.ttf`, `ofl/chakrapetch/ChakraPetch-Bold.ttf` and each folder's `OFL.txt`, downloaded from raw.githubusercontent.com. Families `JetBrainsMono` and `ChakraPetch`; a theme file may name them. Both licences are registered under "JetBrains Mono" and "Chakra Petch".
- Nothing is fetched from the network at runtime.

## Themes

Three themes ship in the app as JSON files in `app/assets/themes/` (format: `docs/architecture.md`, Visual design), chosen in Settings > Appearance > Theme and stored on the device only. Dark and light still follow System · Dark · Light inside each theme.

| Theme | File | Source artboard | Fonts | Look |
|---|---|---|---|---|
| Standard | `standard.json` | the tokens in this document | Space Grotesk display, platform sans body | The current look. |
| Phosphor terminal (`terminal-fosforo`) | `terminal-fosforo.json` | `design/era-themes/01-terminal-fosforo.html` | JetBrains Mono for display and body | Green on black (light: continuous-paper), radii 0, square ring, cover and play button, phosphor glow. |
| Cut corners (`escritorio-chaflan`) | `escritorio-chaflan.json` | `design/era-themes/04-escritorio-chaflan.html` | Chakra Petch display, platform sans body | Violet with amber, top-left and bottom-right corners cut by the radius value, glow kept. |

The two era themes are styles of an era, never another product's look (clean-room rule). Alternatives not shipped: artboards 02 and 03 of the same folder.

## Home

The Home tab (`ui/home/`), the tab the app opens on. No app-name masthead, no masthead rule and no rings.

- **Header:** `ScreenHeader`: "Home" in the display font at 30 and a small muted date line on the same baseline.
- **Continue listening:** the most recent item is a *hero card*: 128 px square cover with the `tile` radius, title in display Medium 18 up to two lines, podcast name, a thin (3 px) linear progress bar, time left and a `FilledButton` with a play icon, the only amber control of the screen. The rest (up to nine) are smaller cards in a horizontal row: 120 px cover (`tile` radius), the same thin progress bar right under the cover, a two-line display title (14) and time left. No ring and no ⋯ button over covers; the menu (Mark as played, Archive) opens on long press and is also exposed as custom semantics actions.
- **Progress bar:** `LinearProgressIndicator`, 3 px, fill in amber (`primary`), track in the ring-track token (`--muted` at 40%). Shown only when the episode length is known.
- **Time left:** "1 h 56 min", "2 h", "12 min", "< 1 min" (rounded down; ICU key `libraryTimeLeft`). Unknown length: "Listened m:ss".
- **New episodes:** episodes of the last 7 days that are not played, not started and not archived, newest first, grouped Today / Yesterday / Earlier; up to five rows (the podcast row anatomy, a tap opens the episode detail, a trailing add-to-end button) and "See all N" for the rest.
- **Lists:** under New episodes, the header "Lists" and a horizontal row of cards (164 px wide, hairline outline, `card` radius, 12 px padding): the list name in display Medium 15 (up to two lines) with its colour marker before it, and below it a muted `bodySmall` line "12 episodes · 8 h 40 min" (ICU keys `queueSummary` / `queueSummaryCount`, the total is the full length of the episodes, `+` when some have no length). The last card is "New list" (a plus icon and the label), always there, with or without lists. See Smart lists.
- **Your activity:** a 2×2 grid of tiles (History, Downloads, Bookmarks, Statistics), each with an outlined icon, its name and a one-line summary or "Nothing yet". Statistics is also reachable from the You week strip.
- **Ring:** the orbit ring appears only in the player.

## Wording

One action, one label, in every place that shows it and in en, es and ca (ARB keys are shared, never duplicated per screen).

- The queue is **Up Next** (en), **Siguiente** (es) and **Següent** (ca) wherever it is named (tab, sidebar, palette, shortcut, menus, dialogs), on every platform. Spanish does not use "A continuación" for it; the actions *Reproducir a continuación* and *Añadir al final* keep their verbs.
- *Mark as played* / *Mark as unplayed* (row menu, queue row menu, Continue listening, episode detail and the selection bar; one key each).
- *Add to end* adds an episode to Up Next; *Move to end* moves an entry that is already in Up Next. Each is used only for its meaning (the queue row menu has Move to end and no Add to end).
- *Remove from Up Next* (queue row menu and episode detail).
- *Import OPML* / *Export OPML* (Settings > Subscriptions and the empty Library).
- Destructive "remove everything" actions: **Clear** for a list that only drops references (Up Next: *Clear*, tooltip *Clear queue*; History: *Clear history*; recent searches: *Clear*), **Delete all** where files are deleted (Downloads). Both ask for confirmation first.

## Library

The Library tab (S4): the podcasts, the radio stations and the listening history, chosen with the switch below (D25 and D52 amended for I25, `design/library-history/04-historial-en-el-selector.html`). No app-name masthead, no masthead rule and no rings.

- **Header:** `ScreenHeader`: "Library" in the display font at 30 and a small muted date line on the same baseline; compact (about 50 px of height).
- **Subscriptions:** section header with the count, then a 3-column grid (24 px edge, 12 px gap): `tile`-radius cover and the title below in display Medium 14, one line with ellipsis.
- **Section switch (Podcasts · Radio · History):** a `SegmentedButton` (no check icon) under the header, full width on a phone and at most 480 dp wide, with three segments: *Podcasts* (mic icon), *Radio* (radio icon) and *History* (`Icons.history`, label `historyTitle`: Historial / History / Historial). The choice is remembered on the device (never synced); an unknown stored value opens on Podcasts. **Large text:** when the three segments do not fit side by side at the current text scale (large text, a narrow window) they drop their icons and keep the labels; when even the labels do not fit in one row (about 2x text on 320 dp) the segments stack in a column. A label is never clipped or ellipsized.
- **Historial section:** the content of the History screen (below) under the Library header and the switch, with no back arrow or title of its own and no height added to the switch. The filled search field has the podcast filter and the ⋯ menu (*Clear history*) as icon buttons at its end (the screen has them in its title row); day groups, rows, empty state, loading, swipe to remove with Undo and long-press remove are the screen's. Full width like the rest of the Library (the screen caps at 720 dp). No pull to refresh (it updates the feeds, which this list does not show), no My files row and no subscriptions header: those belong to Podcasts. Visible when empty, with the history `EmptyState`.
- **Folders | All selector:** a `SegmentedButton` (no check icon) at the top of the tab, under the header: *Folders* (folder icon) and *All* (grid icon). The choice is remembered on the device (never synced). Folders is the grid above (cards, then loose podcasts); All is one list of every subscription.
- **All list:** a filled search field (`FilledSearchField`), a muted line with the podcast count and a quiet sort button ("Sort: Latest episode", sort icon) that opens a menu with five checked items: Latest episode (default), A–Z, Most unplayed, Recently added, Most listened (remembered on the device). Rows: 56 px cover (`tile` radius), the title in display Medium 15 and a muted line "Latest episode: <date>", and at the end an unplayed-count badge (`surfaceContainerHigh`, text colour, not amber; hidden at zero). Tap opens the podcast, long press offers *Move to folder*. A search with no match shows a `NoMatchLine`.
- **New-episode dot:** 10 px dot on the cover's top corner, in `--text` with a 1.5 px ring in the page background for contrast. Not amber and not a glow: it marks neither progress nor the primary action (accent rule), and `--text` is the color the rule gives to selection and status. Shown when the newest episode was published in the last 7 days and is not played, not started and not archived.
- **Ring:** the orbit ring appears only in the player.

## Smart lists

Saved episode filters (S4). Same anatomy as the rest of the app: no new component, no new accent.

### Colour markers

A list has one of six colours, shown only as a small dot (10 px on cards, 12 px on the list screen, 24 px swatches in the editor, selected with a 1.5 px ring in `--text`). Each marker is the theme's `--muted` token turned to a hue at a low saturation (`BhcListMarkers.tones`, `BhcColors.listMarker`), so it keeps the muted lightness of the theme and reads in dark and light, and stays quiet next to text. The colour is never used for text, fills or backgrounds. None is amber: the closest hue (sand) is at 60° with 30% saturation, far from the amber 35°.

| Name | Hue | Saturation |
| --- | --- | --- |
| `mist` | 220° | 12% |
| `sky` | 205° | 55% |
| `sage` | 140° | 40% |
| `sand` | 60° | 30% |
| `rose` | 345° | 55% |
| `violet` | 265° | 50% |

The marker always has a semantic label with the colour name (en, es, ca).

**Folders (D24)** reuse this palette unchanged: a folder's colour is one of the six tokens (`BhcColors.listMarker`) with the same rules (never text, fill or background; never amber) and the same colour-name labels.

### Folder icons

A folder has one of ten icons (`BhcFolderIcons`, `ui/theme/bhc_folder_icons.dart`): `folder`, `star`, `heart`, `news`, `tech`, `sports`, `music`, `kids`, `learn`, `comedy`, the wire names of `FolderIcon`. Each maps to one Material outlined icon of our own choice, drawn in the folder's marker colour, so it sits quietly next to the text. Every icon has a localized name (en, es, ca) used as tooltip and semantic label.

### List screen

An app bar with the back arrow, **Edit** (an icon button) and a **⋯** menu with **Delete list**. Then the header: the colour marker and the name in display Medium (`displayMedium` at 28, up to two lines), the muted line "12 episodes · 8 h 40 min", and **Play all**, a `FilledButton` with a play icon: the one amber control of the screen (disabled when the list is empty). Then the rows: the podcast screen's `EpisodeRow` (thumbnail, stripped title, meta line, progress, one play control, long-press menu) with the podcast name on a muted line above the meta line, since a list mixes podcasts. A swipe archives (with Undo), except in a list that includes archived episodes. An empty list says "No episodes match this list right now.".

- **Play all** loads the list into Up Next in order and plays the first episode. When Up Next has items, a dialog asks "Replace Up Next with this list?" (body: how many queued episodes will be removed; Cancel / Replace). Cancel changes nothing.
- **Delete list** asks first (Cancel / Delete), then removes the list on every device and goes back. No episode is touched.

### Editor

A full screen: Cancel on the left of the app bar, the title ("New list" / "Edit list") and Save on the right. One scrolling form, in this order: name (up to 80 characters) and the six colour swatches; **Podcasts** (chips All podcasts / Choose podcasts; the second shows how many are chosen, a filled search field and a checkbox row per subscription); **State** (filter chips Unplayed, In progress, Played; at least one); switches Downloaded only and Include archived; **Duration** (minimum and maximum minutes); **Published within** (a switch, "Any time" when off, a days field when on); **Title includes any of** and **Title includes none of** (words as chips: type and press Done to add, the chip's close icon removes); **Sort** (choice chips Newest first, Oldest first, Shortest first, Longest first); **Limit** (a switch, "No limit" when off, an episodes field when on); **Automation**: Auto-download and Notify of new episodes, shown but disabled, each with "Coming soon", until they work.

A bar pinned under the form shows the problems of the list (in the error colour, from the same checks the server makes: name, no podcast, no state, minutes, days, words, limit, and "This list is too large to sync. Remove some podcasts or words.") and, under them, the live preview "Matches 12 episodes" (what the list would hold now). The name's message only shows once the name has text or Save was pressed; Save with any problem stays on the screen and stores nothing. **Unsaved changes:** Cancel, the system back and the back gesture ask "Discard changes?" (Keep editing / Discard) when anything differs from what was opened; without changes they leave at once. Switches and chips stay in `--text` (accent rule).

## Podcast screen

The podcast screen (S5). Layout: header, About, filter tabs, search, episode rows.

- **Header:** 168 px cover (`tile` radius) centered over a soft radial glow (`--glow` at the theme's glow opacity, like the player's tint idea but fixed and calmer; `PodcastHeaderGlow`), title in display 26 (up to three lines), author in `--muted`, then a quiet `--muted` meta line "758 episodes · 3 downloaded · 188.0 MB" (only counts the app has; the downloaded part is left out when nothing is downloaded). Action: one settings icon button (the gear, the only way to the podcast's settings), text-colour, never amber. There is no *Following* button. The app bar's ⋯ menu holds *Move to folder* and *Unsubscribe*, which asks for confirmation first (the only place to unsubscribe).
- **About:** heading "About" (section head style), the description as plain text (HTML stripped, `plainTextFromHtml`) in `--muted`, three lines, with a text button *More* / *Less* only when it is longer. Nothing when the feed has no description.
- **Filter tabs:** text tabs in label style, selected = `--text` with a 2 px underline in `--text`, others `--muted`; a hairline below the row; a *Unplayed (n)*, *In progress*, *Downloaded*, *All* order. The tabs scroll sideways on a narrow screen. A filter icon at the end opens the filter menu, which holds only *Show archived* (checkable). Under the tabs, at the end, the shared *Sort: Newest first* control (see Sort control) picks *Newest first* / *Oldest first* (a serial podcast starts in listening order until an order is picked). Tab, order and Show archived are remembered on the device, one choice for every podcast. While Show archived is on, the tabs give way to the heading "Archived episodes". Selection is never amber.
- **Search:** the shared `FilledSearchField` under the tabs ("Search episodes") that filters the list by title as you type, inside the selected tab; a clear button ("Clear search") appears when it has text.
- **Empty states:** an `EmptyState` (icon + title) per tab ("You're all caught up", "Nothing in progress", "No downloaded episodes", "No episodes") and for "No archived episodes"; a search with no match is a `NoMatchLine` ("No episodes match your search").
- **Row anatomy:** 56 px thumbnail (`row` radius; the episode image, else the podcast cover), an optional muted label (season / number), the title in display Medium 15 up to two lines with the podcast-name prefix stripped (`displayEpisodeTitle`: case-insensitive prefix followed by a space or `- – — : | # ·`; never empty, a title equal to the podcast name stays), and a muted meta line "22 Nov 2026 · 1 h 11 min" (localized date, then the length like `libraryTimeLeft`). Started (and not played): "… · 1 h 8 min left" plus a thin 3 px amber progress bar; both only when started. Played: the title and meta in `--muted` and a small check (`--muted`, not amber). Downloaded: a small download glyph in the meta line (`--muted`, not amber). Queued: a small queue glyph. Type marks, in the meta line's wrap, in the same muted text and never amber: *Preview* (iVoox serves only a preview; es *Avance*, ca *Avançament*) and *Trailer* (the feed says `itunes:episodeType` is trailer; es *Tráiler*, ca *Tràiler*). Bonus episodes have no mark. Both marks are on `EpisodeRow` only (podcast screen, smart lists), not on the episode detail header. Download in flight (queued, downloading, paused, failed) shows its status line and the one control that cancels or retries.
- **Play control:** one per row, trailing: a 36 px circle outlined 1.5 px in `--text` with a play glyph. Only the episode that is playing gets the amber fill with a pause glyph (the one primary action of the row); tapping it pauses. The row itself also plays.
- **Row actions:** no per-row ⋯ and no per-row download button. A long press opens the menu: Download (or Delete download), Mark as played, Play next, Add to end (not for the playing episode), Archive / Unarchive, Notes (also in the smart list and queue rows). A swipe toward the end archives with an Undo snackbar.
- **Accent use:** amber only for the progress bars and the playing episode's play control.
- **Selection mode:** entered from a *Select* icon in the app bar or *Select* in the row menu (starts with that row). The app bar becomes *Cancel* (left), "N selected" and *Select all* (the rows currently shown by the tab and search); each row gets a check circle before the thumbnail, drawn in `--text` (filled check when picked, outline when not), never amber; a tap toggles and a long press toggles too. Per-row play controls disappear and swiping to archive is off. A bottom bar (`surfaceContainerHigh`, hairline on top, quiet text buttons with icons, wrapping onto a second line) holds Play next, Add to end, Download, Delete download, Mark as played, Mark as unplayed and Archive and Unarchive (Archive when some selected episode is not archived, Unarchive when some is; both for a mixed selection); a button that applies to none of the selected episodes is disabled. After an action the mode ends and a snackbar says what happened, with Undo for played / unplayed and archive / unarchive (none for queue adds and downloads). System back and Cancel leave the mode first. The smart list screen uses the same pieces. Row menu: *Mark as unplayed* replaces *Mark as played* for a played episode.

- **Wide windows** (`design/adaptive-layout/02-sidebar-now-playing.html`): when the screen itself is >= 840 dp wide (not the window: the sidebar and the Now Playing column take their share), a tap on a row unfolds it in place (one row at a time; a second tap or another row collapses it) instead of opening the episode detail. The unfolded part (`EpisodeUnfold`) is a `--raised` card (`card` radius, `md` padding, `edge` side margins) under the row: the filled *Play* (the one amber control; it does not open the player) next to a text link *Full episode details*, the outlined action buttons of the detail screen, then Notes (timestamps as in the detail) and Bookmarks, side by side from 640 dp of card width. On a large window with the screen >= 900 dp, rows become a table: the date and the length move out of the meta line into 112 and 104 dp columns before the play control, under a header row (`EpisodeTableHeader`: EPISODE, DATE, DURATION in label style, letter-spaced, `--muted`). Selection mode keeps toggling on a tap.

## Episode detail

A full-height screen (`ui/episode/episode_detail_screen.dart`, `openEpisodeDetail`) that replaces the old notes sheet. A tap on an episode row opens it on the podcast screen, smart list screen, Up Next and History; the long-press menu *Notes* entry and the player's *Notes* card (same quiet card as the transcript one, above it; shown only when the episode has a description or bookmarks) open it too. The round play button of a row still plays without navigating; Continue listening cards resume, Bookmarks screen rows play from the moment, and multi-select taps toggle.

- **Header:** artwork (160), title in display (`headlineMedium`, prefix stripped with `displayEpisodeTitle`), the podcast in `--muted`, underlined, a 48 px target that opens the podcast screen (Semantics "Open {podcast}"), a muted "date · length" line, and for a started episode the thin amber progress bar with "time left".
- **Primary button:** one full-width filled *Play* (*Resume* when started; *Pause* while it plays): the only amber control besides the progress bar. Play / Resume start playback like a row tap and open the full player; Pause only pauses.
- **Actions:** outlined buttons in a wrap: Play next and Add to end (or Remove from Up Next when queued; none for the playing episode), Download / Delete download (a progress ring that cancels, with the status line, while it runs), Mark as played / unplayed, Archive / Unarchive.
- **Sections:** Support this podcast row (when the feed has funding), Bookmarks (count, three and *Show all*), then Notes: plain text (HTML stripped, entities decoded) in `--text`, body style, paragraph breaks kept. Without a description: a muted "This episode has no notes."
- **Timestamp links:** a time like `12:34` or `1:02:03` in the text is a link in the **text colour, underlined** (never amber), with the Semantics label "Play from 12:34". Only times within the episode length are links (all of them when the length is unknown). A tap seeks when the episode is the loaded one, otherwise starts the episode at that time; the screen stays open and the full player is not opened.

## Transcript sheet

A bottom sheet (`ui/player/transcript_sheet.dart`) opened from the player. A synced line shows its **start time** in a leading column: `12:34`, `1:02:03` past an hour (`formatDuration`), `bodySmall` in `onSurfaceVariant` (secondary text, never amber) with tabular figures, top-aligned with the line's first row; the current line keeps the tonal highlight and a tap anywhere on the row seeks. A static transcript (HTML, plain text) has no times and no leading column.

## Up Next (queue)

Screen S6 of `odd/tasks/ui-redesign.md`: `app/lib/ui/queue/`. Same patterns as the library and the podcast screen.

- **Header:** "Up Next" in the display font at 30 (like "Library"), a muted meta line "4 episodes · 3 h 12 min" under it (count, then the total time left of the queued episodes: each one's length, minus the position once started; formatted like `libraryTimeLeft`) and a quiet text button *Clear* at the end (text colour, tooltip "Clear queue", asks for confirmation; disabled when empty). An episode of unknown length adds nothing and the total gets a "+" ("1 h 27 min+"); when no queued length is known only the count shows. No app bar: when the queue is pushed over the shell (from the mini player or the player) a back button precedes the title.
- **Now playing card:** only when an episode is loaded, under the header. A small muted label, a 72 px cover (`row` radius), the title in display Medium 16 up to two lines, the podcast, the thin amber progress bar, "20 min left" and a filled play / pause button, the one amber control of the screen.
- **Rows:** the podcast row's anatomy: 56 px thumbnail (`row` radius), title in display Medium 15 up to two lines without the repeated podcast name (`displayEpisodeTitle`), the podcast name and a muted meta line ("1 h 11 min", or "1 h 8 min left" once started), a thin amber progress bar only when started, and the drag handle (muted) at the end. No play button: a tap plays the episode now (it leaves the queue). Swipe either way removes it with an Undo snackbar. Long press opens Play next, Move to end, Remove from Up Next, Mark as played, Archive.
- **Footer:** a quiet centered muted line at the end of the list: "Then: next episode of <podcast>" when queue playback and "continue with the podcast" (D9) are on and the last queued episode's podcast has a next unplayed, unarchived episode (the advancer's rule, `thenAfterQueue`); "Playback stops after the queue" when queue playback is on but nothing follows; nothing when queue playback is off or the queue is empty.
- **Empty state:** an `EmptyState` with an icon, "The queue is empty" and "Long press an episode and choose Play next or Add to end."; the Now playing card still shows when something is loaded.
- **Accent use:** amber only for the progress bars and the Now playing play / pause button.
- **Now Playing column** (large windows, >= 1200 dp, `design/adaptive-layout/02-sidebar-now-playing.html`): a persistent 300 dp column at the end of the shell, a hairline on its start edge, shown while an episode is loaded and replacing the mini player. Muted "Now playing" label (letter-spaced), the orbit ring at 196 dp with the cover (a tap opens the full player), title (title large, two lines) and "podcast · time left" in muted small, the player's seek bar and times, then skip back / play-pause / skip forward (no restart / next). Under a hairline, "Up Next" with the same meta line as the screen and the queue rows (drag handle reorders). Same tokens as the player and the queue; the amber rule is the player's (ring progress, seek marker, the one filled play / pause).

## Search

Screen S7 of `odd/tasks/ui-redesign.md`: `app/lib/ui/add_podcast/`. The tab root has no app bar.

- **Header and field:** "Search" in the display font at 30 (like Library and Up Next), then the shared `FilledSearchField` (rounded `card` radius, `surfaceContainerHigh`, no border, search icon, clear button once it has text) with the hint "Podcasts, or paste a feed URL"; it is focused on open, submits with the Search key and shows the invalid-URL message under itself. On macOS the top bar's field replaces it (the screen keeps the header, results, recent searches and the Add card).
- **Before typing:** under the field, the recent searches as a row of chips that scrolls sideways (`InputChip`: a history glyph, the text, a small x that removes it; a tap re-runs the search) and a quiet text button "Clear" at its end; no kicker and no help lines (the field's hint says what to type; the private-feed prompt appears when a URL is pasted, see URL mode). Nothing when there are none. Under them comes the Discover body (below). **Remote Discover lists are allowed before typing** (discovery, D22 phase 4): they show from the device cache at once and the request carries no identity; typing replaces them and never waits for them. URLs are never kept (privacy: private feed URLs can carry tokens).
- **Filters:** under the field, once there is text and it is not a link, a row of `ChoiceChip`s (compact, no check mark, scrolls sideways): *All*, *My podcasts*, *Episodes*, *Discover*. All shows the groups; a filter shows only its kind, in full. Bookmarks show under All and My podcasts; the last choice is remembered for the session.
- **Groups:** under All, in order: *Your podcasts*, *Episodes*, *Your bookmarks*, *Discover* (the `GroupLabel` kicker above its rows), each with its first five rows and a quiet text button "See all N" that expands that group in place. A link shows its Add card (below) and no groups.
- **Rows:** a podcast of yours is a 56 px cover (`row` radius), the title in display Medium 15 up to two lines and the author; an episode is its cover (the podcast's when it has none), the title and one muted line "Podcast · date"; a bookmark is a `bookmark_outline` icon in muted, the note (or the episode title), and "Podcast · episode · time" muted; a bookmark whose episode is not on the device is inert. The panel uses the compact form of the same rows (40 px cover, one-line title, 14 px, tighter insets).
- **Discover rows (results):** 56 px cover (`row` radius), title in display Medium 15 up to two lines, the author, one muted line of plain text from the description (tags stripped, entities decoded), and at the trailing edge an outlined "Follow" button or, once followed, a quiet filled "Following" label in muted text. No amber anywhere in the list. The row opens the preview; Follow subscribes and opens the podcast.
- **URL mode:** one card (hairline border, `card` radius): "Add this feed", the URL, the Private feed switch (username and password) and a `FilledButton` "Add" (the one primary action).
- **Discover result order:** the two directories (Podcast Index through our server, and iTunes) are joined in `MergedSearchRepository`. A podcast whose title has all the query's words (accents and case folded, the last word may be a prefix, anywhere in the title: `titleTier` > 0) comes before one that matches only in its description or author, because the directories also rank by description and an unrelated show can top a source (query "la competencia": a mindfulness show above "La competència - Programa sencer"). Inside each of the two groups the lists are interleaved rank by rank, Podcast Index first, and the same show from both sources is listed once. When no title matches, the order is the plain interleave. Local groups stay before Discover. The Podcasts filter shows only podcasts, never episode-like items: the directory returns podcasts only.
- **Discover status:** under the local groups, a small muted line with a 14 px spinner, "Searching the directory…", while the directory answers; when it fails, the muted failure line (offline, network or invalid text) with a quiet Retry. The local groups stay. With nothing local, loading is the placeholder rows and a failure the status line below.
- **States:** loading = five static placeholder rows (`raised` fill, no shimmer or pulse, so reduced motion needs no special case; one "Searching…" screen reader label); empty = a centered muted "No podcasts found for “query”"; error = a muted line with Retry, which says "You're offline…" when the device has no connection; the field and recents stay.
- **Discover body (before typing):** `DiscoverShelves` (`app/lib/ui/discover/`), the chosen artboard `design/discover-home/02-explorar-primero.html` ("Explorar primero"; `00-actual`, `01` and `03` were the alternatives, round of 2026-12-26). In order, each under a `DiscoverySectionHeader`: **For you** (a strip of covers: four on a phone, up to eight at 840 dp and over, each a tappable cover with the title in two lines and the author muted; a quiet "See all" turns the strip into the Discover result rows with the reason under each, up to two lines muted `bodySmall`, the followed podcast's name in `label` weight: "Because you follow *X* · History, Español" or "Recommended by *X*"; ranked on the device, followed podcasts never listed; instead of the strip, while the user follows nothing, the card "You don't follow any podcast yet"); **Explore** ("What you follow, first"; at the end of its header the language menu): **Radio** as the first, full-width card (`--raised` fill, hairline, `card` radius, 60 px high: `radio_outlined` icon, "Radio" in display Medium and the muted line "Live, and popular in your country", a muted chevron; it opens Library › Radio, with no new screen), then the **category grid** of the bundled top-level categories (`DiscoverRootCategory` in `app/lib/domain/discover_categories.dart`: 17 of them, names in en, es and ca from the ARB files; each tile is a 52 px+ `--raised` card with a hairline, a 22 px outlined icon and the name in display Medium, up to two lines; the icon is `--text` for the categories the user's own podcasts name and `--muted` for the rest, and those categories come first). The grid has two columns when it is under 440 dp wide and three above, and shows eight tiles (two columns) or twelve (three); a quiet text button "See all 17 categories" unfolds the rest in place ("See less" folds). **Trending** ("Trending · Español", muted "Updated 3 h ago" or "Saved 3 h ago", plus "device language" while the user follows nothing) and **New shows** ("Just added to the directory") close the body, three Discover result rows each with a quiet "See all" that unfolds in place; New shows is hidden when there are none. **Clips and trailers are no longer here** (they only speak about podcasts the user already follows; the creator shows them in the episode); `SoundbiteCard` and the trailer rows stay for the other screens. At 840 dp or wider (measured on the content box, so a window with Now Playing may fall below it) For you spans the width, and under it the grid (with Radio) sits at the start and Trending and New shows at the end. The category names and the reasons use the app's language (en, es, ca), falling back to the directory's own spelling for names the app does not know. **Kids & Family and Religion & Spirituality are not in the grid** on purpose: the server leaves them out of every trending ask (D38), so their tiles would always open an empty list. The Podcast Index ids of the tiles come from the podcast namespace `categories.json`.
- **Discover states:** the saved copy shows at once; while the directory is asked a muted 14 px-spinner line "Updating… Showing what is saved." above the body (just "Updating…" and three static placeholder rows in the place of Trending when nothing is saved; screen reader "Updating Discover"); offline with a copy "Offline. Saved 3 h ago." and, with a connection but a directory that does not answer, "The directory is not responding. Saved 3 h ago.", each with a quiet Try again; nothing saved: a `surfaceContainerLow` card (hairline, `card` radius) "Discover is not available offline" (or "The directory is not responding" with a connection), "Nothing is saved yet. Your podcasts, episodes and downloads work as usual, and you can search among them." and Try again, in the place of Trending and New shows; no subscriptions: the card "You don't follow any podcast yet" ("Pick a category or listen to the radio. Once you follow one, “For you” will show here. Your subscriptions never leave your device.") instead of For you, and trending in the device language. **Radio and the category grid never depend on the directory**: they show in every state, also in a build without a server (which shows only them). Choosing a language keeps the Trending list's height: the previous rows stay, dimmed and inert, with a small progress indicator by the title, until the answer replaces them in place; a failure removes them and leaves the error card and Retry. The cache (trending per language and category and new shows per language, 24 h, refreshed on opening when older than 1 h; categories and podcasts by GUID 7 days) lives in the `settings` table, never synced.
- **Language choice:** `DiscoverLanguageMenu`, an outlined 44 px button (hairline, `card` radius) in the Explore header with the chosen language in its own language ("All" first, then the device's and the most followed, at most three) and a `arrow_drop_down`; it opens a `PopupMenuButton` of checked items. One choice for Discover and the category screens.
- **Category screen:** `DiscoverCategoryScreen`, pushed on the Search tab by a grid tile (`ScreenHeader` with back, the category's name and the language menu). A muted line "Most listened to in History · Español." plus "Updated 3 h ago" / "Saved 3 h ago", then the trending of that category (`cat` = its Podcast Index id) in the chosen language as `FollowableDiscoverRow`s (outlined Follow that turns into the quiet "Following" in place, the row opens the preview). States: saved copy at once with the "Updating… Showing what is saved." line; five static placeholder rows when nothing is saved; "Offline. Saved 3 h ago." or "The directory is not responding…" with Try again over a saved copy; no copy and no answer: the card "This category needs a connection" ("Nothing is saved for it. Try another one, or try again.") with Try again and "Other categories" (back to the grid); an empty answer is one muted line. The artboard's Trending | New shows switch is not built: the directory has no new-shows-by-category ask. The rank number of the artboard rows is not shown either (the shared result row has none).
- **Accent use:** none besides the Add button as `FilledButton`: Follow stays outlined, the tiles, Radio and the language menu are never amber.

### Search panel (macOS)

Only with the unified title bar. Typing in the top bar's field opens a panel under it, in an overlay: centred on the field, at most **640 dp** wide (the window minus 16 dp each side when narrower), at most **70 %** of the window's height, scrollable; `surfaceContainerLow`, `card` radius, hairline border, elevation 8. Inside: the filter chips (same row as the screen, 12 dp insets), then the groups (4 rows each under All, 8 under a filter) with a `GroupLabel` kicker at 12 dp insets, the Discover status line, and last the row "See all results" (search icon, same compact row). A link shows one row, "Add this feed" with the URL. **Empty field with focus:** the same overlay shows compact Discover shelves instead (`DiscoverPanel`, no filter chips): `GroupLabel` "For you" then "Trending", up to three compact rows each (40 px cover, title, the reason or the author as the muted line), a podcast once, followed ones never; ↑ ↓ and Enter work as in the results; a row opens the preview (or the followed podcast). Nothing opens when Discover has nothing to show; typing replaces it with the results. No results: one muted line "No podcasts found for “query”" above See all.

The highlighted row (keyboard ↑ ↓) is filled with `surfaceContainerHighest`, never amber, and scrolls into view; there is no highlight until the first ↓. Enter opens it; Enter with none, ⌘↩ and the See all row open the Search destination; Esc closes, a second Esc clears the field; a click outside closes. The panel never shows while the Search destination is the one shown. Mobile has no panel.

## History and Statistics

Screens S8 of `odd/tasks/ui-redesign.md`: `app/lib/ui/history/`, `app/lib/ui/stats/`. Both are pushed from Home's "Your activity" tiles (Statistics also from the You week strip): no app bar, a back arrow and a display title at 30 (like Library, Up Next and Search). No amber on either screen.

History is also a **Library section** (the third segment of the Library switch, I25; see Library) and an item of the desktop sidebar: *Historial* (`Icons.history`, key `sidebar-history`) right under *My files*, opening the History screen in the Library navigator. Both show the same content (`HistoryContent`, `app/lib/ui/history/history_content.dart`); the screen adds its back arrow and title, the Library section has neither. The car is unchanged.

### History

- **No summary card:** the History screen has no week card; Statistics is reached from the Home tile and the You week strip.
- **Search and menu:** (in the Library's Historial section the filter and ⋯ buttons sit at the end of the search row instead of the title row) the filled search field of the Search tab (`FilledSearchField`: `card` radius, `surfaceContainerHigh`, no border, search icon, clear button). A quiet filter icon button at the end of the title row (only with several podcasts) opens the podcast filter: *All podcasts* and one checkable item per podcast; the choice is remembered on the device. *Clear history* (asks for confirmation) is in a separate ⋯ menu after it, never in the filter.
- **Day groups:** small letter-spaced section labels (label small, +1.2 px tracking, `--muted`): Today, Yesterday, then the localized date.
- **Row anatomy:** 56 px thumbnail (`row` radius, the snapshot image), title in display Medium 15 up to two lines without the repeated podcast name (`displayEpisodeTitle`, entities decoded), a muted line "Podcast · 9:00 AM". No per-row ⋯ and no play button: a tap plays; a swipe toward the end removes with an Undo snackbar (the removal is written when the snackbar goes); a long press opens *Remove from history*.
- **Empty state:** an `EmptyState` (history icon, "Nothing in your history yet" and its hint); no search field or menu. A search with no match is a `NoMatchLine`. Until the first value the screen shows `CollectionLoading`.

### Statistics

- **Period tabs:** text tabs in the podcast screen's style (Week · Month · Year · All time): selected = `--text` with a 2 px underline in `--text`, others `--muted`, a hairline below. Under them, the period label ("May 10 – May 16, 2026") in muted label style between the previous and next arrows (next disabled on the current period; none for All time).
- **Hero number:** the total time listened in display Medium 48, `--text`, under a muted "Time listened" label. Durations everywhere use one ICU formatter: "12 h 40 min", "2 h", "25 min", "< 1 min" ("0 min" for none).
- **Chart:** one bar per day (week, month), month (year) or year (all time); the bar of the current day, month or year in `--text`, every other bar in the ring-track token (`--muted` at 40%), small muted labels (the current one in `--text`). Amber is never used in the chart.
- **Tiles:** a row of two rounded tiles on `surfaceContainerHigh`: *Time saved* (total in display Medium 24, with the faster playback and skipped intros and outros split in muted small text) and *Episodes finished* (check glyph in `--muted`, display Medium 16).
- **Top podcasts:** section head "Top podcasts"; rows with a 48 px cover (`row` radius), the title in display Medium 15, the time listened in `--muted`, and a thin 3 px share bar (`--muted` fill on a `--hair` track) whose width is the podcast's time over the top podcast's.
- **Empty state:** an `EmptyState` (chart icon, "No statistics yet") and "Statistics count from this version on…"; the tabs and arrows stay.
- **Accent use:** none.

## You and Settings

Screens S10 of `odd/tasks/ui-redesign.md`: `app/lib/ui/you/`, `app/lib/ui/settings/`. Both use the display header (`ScreenHeader`: back arrow when pushed, display title at 30) and no app bar. Group labels are `GroupLabel` (label small, +1.2 px tracking, `--muted`) with a hairline (indented 24) between groups. No amber anywhere on these screens: switches (`--text` track when on, hairline outline), the segmented Appearance choice and any selection stay in the text colour; the only amber control that can appear is the `FilledButton` of the sign-in form inside the account details, as the primary action.

### You

- **Account card:** under the title, a rounded (`card` radius) card on `surfaceContainerHigh`. Signed in: the email (display Medium 16), the sync status line in muted small text ("Synced 2 minutes ago", "Syncing…", a failure or rate-limit line; same strings as the account details, `syncStatusText`), a quiet text button *Sync now* (disabled while syncing) and a chevron; the card opens the account details (`AccountScreen`). Signed out: the one-line optional-sync text and an outlined *Sign in* button (straight to the sign-in form). Keychain unreadable: its muted line; the card opens the details, where Try again lives. Accounts unavailable in this build: a muted line.
- **Week strip:** between hairlines, "This week · 5 h 12 min" (display Medium 16) and a chevron; the listening time of the current calendar week from the statistics, hidden when there is none; opens Statistics.
- **Support card:** Windows and Linux only (`PlatformServices.supportLink`; hidden on Android, iOS and macOS), under the week strip and above the App group (`design/support-project/04-tarjeta-en-tu.html`, chosen 2026-12-26). Outlined: 1 px hairline, `card` radius, `lg` padding, no fill and no amber. A `favorite_border` icon in the text colour, the title (display Medium 16) "BlackholeCast is free and ad-free", a muted small body ("It is kept going by the people who use it. If it is useful to you, you can support it; it unlocks nothing.") and an outlined *Support on Ko-fi* button with an open-in-new icon that opens the Ko-fi page in the browser (the same URL as the About row); on a narrow width the button wraps under the text. Wording: support, never a purchase.
- **App group:** one group, *App* (Settings, About), as list tiles with a muted outlined icon. History, Downloads, Bookmarks and Statistics are Home's "Your activity" tiles; there is no OPML entry in You.

### Settings

- Groups in order: Appearance (System · Dark · Light, then a "Theme" label and one radio row per bundled theme with a small preview: background, text and corona swatches in the theme's corner shape; applies at once, stored on this device only), Playback (speed, skip back, skip forward, autoplay queue, continue with the podcast, headset buttons), Downloads (mobile data, delete after listening), Transcription (auto-transcription: on the Mac the switch, four explanation lines, the queue status line and the link row to Transcripts; on other devices a read-only “your Mac does it” status, the sync state and the same link row), Storage, Notifications, Account (one link row to the account details: sign in or email, sync status and Sync now, Sign out, Delete account), About.
- **About:** the version, an "Open-source licenses" row that opens Flutter's licenses page (it lists the bundled Space Grotesk OFL text) and a muted privacy line ("No ads, no trackers, no analytics…"). On Windows and Linux only, a *Support the project* row (en; es *Apoyar el proyecto*, ca *Donar suport al projecte*; open-in-new icon, no subtitle) after the privacy policy row opens the Ko-fi page in the browser; Android, iOS and macOS do not show it. Wording: donating is support, never a purchase: no "premium" or "unlock". The same rows are the body of the About screen opened from You.
- **Subscriptions** (group label): *Import OPML* and *Export OPML* (the export has the privacy note). The same *Import OPML* label is the call to action of the empty Library; OPML is nowhere else.

## Transcripts section

Auto-transcription T6 (`design/auto-transcription/02-seccion-transcripciones.html`, chosen): `app/lib/ui/transcripts/generated_transcripts_screen.dart`. `ScreenHeader` titled *Transcripts*, a muted summary ("41 transcripts · 12.0 MB of 100.0 MB on the server") with a small note that the figure is estimated from the synced transcripts, on the Mac the queue status line (which carries the pause reason), the quota banner when the server is full, then a compact row of `ChoiceChip`s (no check mark, scrolls sideways): *All*, *Your Mac* (*Your computer* when the other desktop is Windows or Linux; only while a transcript comes from a desktop device other than this one) and *This device*; then the sort button, a `titleSmall` subheading "Done · N" (N = rows shown after filtering) and the rows (Transcripts row) newest first. The filter combines with the sort. The "Mac not connected for N days" notice adds a muted line "Last seen: Dec 1, 10:14 PM" (localized date and time). Entry points: the Mac sidebar item (`subtitles_outlined`, under the five destinations, only on the Mac), the link row of Settings > Transcription (the phone entry) and *Manage in Transcripts* in the episode detail. No amber: the screen has no primary action. Deleting always asks first and says it deletes everywhere. Implemented from the handoff: frames a (Mac Settings, Mac section), b (podcast settings, as a three-choice dialog instead of a segmented control), c (phone Settings and section list without the queue part, podcast settings), d (row marks, detail card, sheet label) and e (server full banner, signed out). The phone queue list, "Waiting for your Mac", "Mac not connected for N days", the sort control, the filters, and the Mac's "Open at login" and "Model" rows are implemented.

## Android widgets

`app/android/app/src/main/res/` (layouts `widget_compact`, `widget_large`). Two sizes on the `--raised` surface (dark) or `--surface` paper (light), 20 dp corners, following the system theme through colour resources (`widget_colors.xml`, `values-night`): the tokens above.

- **Compact (4×1):** 52 px artwork (8 dp corners), the title in bold 14 sp (one line), the podcast in muted 12 sp, a filled amber play / pause circle (`--corona`, glyph `--on-corona`) and an outlined forward arc in text colour with the user's skip seconds as a 9 sp number inside it.
- **Large (4×2):** the compact row with a 64 px artwork, then a 4 dp amber progress bar on the `--hair` track and a muted "Up next: <title>" line (hidden when the queue is empty).
- **Empty state:** the placeholder glyph, "Nothing playing" and "Open BlackholeCast"; no buttons or progress. The system font is used (RemoteViews), Space Grotesk is not required.
- **Accent use:** amber only for the progress bar and the play / pause button.

## iOS launch screen

`app/ios/Runner/Base.lproj/LaunchScreen.storyboard`, shown until Flutter draws its first frame. The app icon's orbit mark alone (D30: the faint track at 35%, the amber arc and the satellite; no glow, no hole, no wordmark), 96 pt, centred, on the theme background. It follows the system appearance like the app (`ThemeMode.system`): dark is `--void` with the `--muted` track and `--corona` arc; light is the `--void` paper `#F6F1E7` with the light `--muted` track and the light `--corona` `#985000`. Images (`LaunchImage.imageset`, light and dark at 1x to 3x) and the background colour (`LaunchBackground.colorset`) come from `tool/app-icon/icon.py launch`, never edited by hand. The Android launch background is unchanged (white).
