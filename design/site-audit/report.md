# BlackholeCast website: design audit with Impeccable

Read-only audit. Nothing under `site/` was changed. Date: 2026-12-12. Base: `origin/main` cc5664e6 (site at build 12). Pages: landing (en, es, ca), changelog / novedades / novetats, FAQ, privacy, press, self-host, iVoox, LaLiga blocks, 404.

## 0. How this was done

| Item | Result |
| --- | --- |
| Impeccable skill | v4.13.2, read from `/tmp/bhc-impeccable/.pi/skills/impeccable/` (SKILL.md, audit, mode-read/persuade). Nothing installed; no hooks; no global config touched. |
| `scripts/impeccable detect --json site` | **Ran** (engine 0.1.36, already cached at `~/.impeccable/bin`, no download). 149 findings over 26 files (static scan). |
| `detect --json <url> --viewport 1440x900` and `390x844` | **Ran** on 10 pages (home, es, ca, changelog, faq, privacy, press, self-host, ivoox, blocks) against a local `python3 -m http.server`. No contrast failures reported. |
| `impeccable shot` | **Ran** (1440x900 and 390x844, full page). Used instead of `gentle-browser`, which cannot resize the viewport. |
| Light theme | The site follows `prefers-color-scheme`, which `shot` cannot set. I served a temp copy of `site/` (`/tmp/bhc-site-light`) with the light media query forced to `all`. The copy is outside the worktree and `site/` is unchanged. |
| `PRODUCT.md` / `DESIGN.md` | Not used. `impeccable context` was not run (it may write files). `design/system.md` was the design context instead. |
| Not checked | Real devices, Safari, screen-reader pass, keyboard walk-through by hand, es/ca pages other than the landing at 390 px. |

Screenshots: `design/site-audit/shots/` (WebP, downscaled to 900 px wide where larger). Names are used as evidence below. Some shots catch the scroll-driven `.rise` fade or the hero crossfade half-way (for example `landing-light-1440-mid.webp`). That is a capture artifact of full-page screenshots, not a bug.

## 1. Summary

**Verdict: strong.** The site is a faithful web version of the Event edition: dark default, paper light variant, one amber primary action, hairline rules, a real-screenshot hero, no third-party code, text contrast comfortably AA in both themes. It does not need a redesign. What is left is craft: a mobile nav that hides the main call to action, line-breaking details, font weight, and some inconsistency between the landing and the content pages.

Of the detector's 149 findings, most are the system's own decisions flagged as "AI slop" patterns (font, cream paper, glow, kickers). Those are **not** to be changed (section 2). The real ones are listed per page in section 3.

### Top 5, ranked by impact versus effort

| # | Change | Impact | Effort | Where |
| --- | --- | --- | --- | --- |
| 1 | **Mobile nav hides "Beta".** At 390 px only 4 of 5 section links show (ca: "Privadesa, Funcions, Codi obert, Plataformes"); "Beta", the page's main goal, sits off-screen in a scroller with no cue. Reorder (Beta right after Privacy) or drop the "Open source" link on phones; add an edge fade as the scroll cue. | High | Low (HTML order or 3 CSS lines, x3 languages) | `site/index.html`, `es/`, `ca/` `.mainnav`; `landing-dark-390-hero.webp`, `ca-dark-390-hero.webp` |
| 2 | **Balanced line breaks.** `text-wrap: balance` on headings and `text-wrap: pretty` on paragraphs and list items. Fixes the one-word last lines the detector found on every page (7 headings such as "Transcripts that stay with / you", about 40 stragglers). | Med-high | Very low (2 CSS rules in `site.css`) | `h1,h2,h3,.strip h3`, `.lede,.lead,p,li`; `landing-light-1440-mid.webp` ("you" alone) |
| 3 | **Beta block: calmer CTAs and clearer steps.** The Android buttons wrap (`1. Join the group`, `2. Join the test` / `3. Install` alone on a second row), the note below sits flush against the buttons (no top margin), and button "3. Install" does not match step 3 ("Stay in the test for 14 days"). Give `.bb-col .cta` a `margin-bottom`, stack the buttons at column width, rename button 3 or fold install into step 2. Also drop the outer `.bb` card border or the inner column borders (detector `nested-cards`). | Med | Low | `index.html` `#beta-android`, `.bb-col .cta`; `landing-dark-1440-beta.webp` |
| 4 | **Fonts: ship woff2 and preload the weight that is used.** Space Grotesk is two TTFs of about 116 KB each (232 KB). Only Bold is preloaded; Medium (h2, h3, FAQ questions, list titles) loads late and swaps. Convert to subset woff2 (Latin plus the accents for es and ca; OFL allows it) and add a preload for Medium. Expected saving is large (TTF to woff2 is typically 60-70% smaller); not measured here. | Med | Low-med (tooling, one change in `site.css` and the `<head>`s) | `site/assets/fonts/*.ttf`, `site.css:2-3`, `<link rel="preload">` |
| 5 | **Same column and same rules on every content page.** Press is `max-width:1000px` (left edge at x=244) while changelog, FAQ, self-host, iVoox are 72ch centred (x=404): the title jumps when you move between pages. Measure is about 87-92 characters on privacy, press, blocks and iVoox (detector `line-length`). iVoox steps and drop zone use 15 px, the rest of the page 16 px. Use one reading column (about 64ch for prose; keep 1000 px only for the screenshot grid), and set `.legal ol` text to 16/26. | Med | Low | `site.css` `.legal`, `content.css` `.press`; `press-dark-1440.webp`, `ivoox-dark-1440.webp` |

Next candidates (not in the top 5): add a section nav to the content pages' header; "On this page" list for privacy and the changelog; remove redundant kickers; heading outline fix on the landing strip. See section 3.

## 2. Detector findings

Static scan of `site/` plus URL scans at 1440 and 390. "Real?" says whether it is an issue for us. Where it conflicts with `design/system.md`, the system wins and no change is proposed.

| Rule (count) | Pages / elements | Real? | Decision |
| --- | --- | --- | --- |
| `overused-font` (26) | Every page; `site.css:2` "Space Grotesk" | **No. Conflicts with the system.** `--display` is Space Grotesk, chosen after the serif was rejected ("demasiado clásica"). Bundled and OFL. | Keep. |
| `cream-palette` (25) | Every page; light `--void` `#F6F1E7` | **No. Conflicts with the system.** Light variant "warm paper" is decided and checked (ink 15:1). Dark is the default. | Keep. |
| `dark-glow` (28) | Every page (`--glow` 255,150,60); `index.html`, `es/`, `ca/` line 90 (`.bb` box-shadow `#ffbe78`) | **Partly.** Glows are system tokens (cover glow, background glow). But system.md says the cover glow is "Dark only", and `.bb` plus `.phone::after` also render in light. | Keep in dark. Optional low fix: gate `.bb` shadow and `.phone::after` to dark (see Landing, "Color"). |
| `kicker-above-heading` (40) | 3 on landing per language, 6 landing sections, every content page | **Conflicts with the system** (Kicker is a token: sans 11/14, 600, +0.18em, caps). Real only where the kicker repeats the title: changelog "Changelog / Changelog", novedades, novetats, FAQ "FAQ / Frequently asked questions", press "Press / Press kit". | Keep the pattern on the landing. Drop the kicker where it equals the H1 (3 pages, plus the translated FAQ and press pairs if desired). |
| `hero-eyebrow-chip` (3) | `index.html:56`, `es/`, `ca/` "In beta · iOS and Android" | **Mostly no.** It states the release status, not decoration. But it duplicates the store chips and the platform line right under the CTAs. | Trim: kicker "In beta", keep chips; or drop the platform line. Low. |
| `buried-raster` (6) | `index.html:64` two `<img>` at opacity 0 | **No (false positive).** They are the crossfade layers of the hero phone (transcript, home), `alt=""` and `aria-hidden`; they are meant to be hidden at rest. Cost: two extra eager downloads (about 65 KB). | Keep. Optional: `loading="lazy"` on the two layers. |
| `cramped-padding` (9) | `.strip` and `.strip li:first-child`; `.faq` | **No (false positive).** Text aligns to the `.wrap` edge on purpose; FAQ rows are borders with no fill. | Keep. |
| `wide-tracking` (2 + URL scans) | `.plat .tag` letter-spacing .06em | **No.** Short label, not body text. Same tracking as `.store small`. | Keep. |
| `skipped-heading` (3) | `h1` then `.strip h3` "No ads, no tracking", no `h2` | **Yes (low).** Outline jumps H1 to H3 for screen-reader users. | Make the three strip titles `h2` (restyle `.strip h2` like `.strip h3`). |
| `tight-leading` (7) | FAQ `summary` 19/23 desktop (1.21), 17/21 mobile (1.24) | **Yes (low).** Only visible when a question wraps to two lines. | `.fc summary` mobile 17/22; desktop 19/24. |
| `unbalanced-heading` (URL scan) | `#tr0`, `#tr2`, `#h-more`, strip h3 3, `#delete-account` | **Yes (med).** One word on the last line. | Top 5, item 2. |
| `straggler` (about 40, URL scan) | lede, ticks, plat text, beta steps, content pages | **Yes (low-med).** Same cause. | Top 5, item 2. |
| `line-length` (URL scan) | privacy, press, blocks, iVoox, self-host | **Yes (med).** 86-92 chars per line. | Top 5, item 5. |
| `nested-cards` (URL scan) | `#beta-android` card inside `.bb` card | **Yes (low).** | Top 5, item 3. |
| Contrast (URL scan) | none reported | n/a | Verified by hand below. |

## 3. Per page

Mode (Impeccable): landing is **Persuade**; changelog, FAQ, privacy, press, self-host, iVoox, blocks are **Read**.

### 3.1 Landing (`/`, `/es/`, `/ca/`)

Evidence: `landing-dark-1440-hero.webp`, `landing-dark-390-hero.webp`, `landing-dark-1440-beta.webp`, `landing-dark-390-beta.webp`, `landing-light-1440-hero.webp`, `landing-light-1440-mid.webp`, `landing-light-390-hero.webp`, `es-dark-390-hero.webp`, `ca-dark-390-hero.webp`.

**Hierarchy.** Very clear: one H1 at 64/66, an 18 px lede, one amber button, a secondary outline button, then store chips. The three commitments strip works as proof right under the fold.
- **Med.** Hero says the same thing three times: kicker "In beta · iOS and Android", chips "iOS · TestFlight / Android · Google Play", and "iPhone, iPad and Android. Mac, Windows and Linux later." Proposal: kicker "In beta" only; keep the chips and the "later" line. Same in es and ca.
- **Low.** Three amber fills on the page (hero "Join the beta", "1. Join the group", "Join on TestFlight"). Each is a distinct step, so it fits "the one primary action" per context. Keep, but do not add more.
- **Low.** `.strip h3` are outline-level H3 under the H1 (detector `skipped-heading`). Use H2.

**Typography.** Display 64 / 48 (1000 px) / 36 (560 px) steps down well; body 15/22 and leads 17-18/26-28 are on the system scale.
- **Med.** Orphan words in headings and ledes (see Top 5 item 2). `landing-light-1440-mid.webp`: "Transcripts that stay with / you". Add `text-wrap: balance` and `pretty`.
- **Low.** `.sb/.cap/.kk/.ln` SVG text classes use 9.5-12 px: they are inside decorative SVGs (`aria-hidden`), fine.

**Spacing and layout.** Section rhythm (96 px) is consistent; the alternating phone art and text works at 1440.
- **Low.** `.bb` is a card (border + glow) that holds two more cards (`.bb-col`): box inside box. Proposal: remove the `.bb` border and background, keep the glow on the page background, so the two columns are the only cards.
- **Med.** `.bb-col .cta` wraps to a second row at 1440 (`landing-dark-1440-beta.webp`), and the text below touches the buttons. Add `margin-bottom: var(--lg)` to `.bb-col .cta`; below about 1200 px stack the buttons full width.
- **Low.** The iOS column has a large empty gap above its single button because the Android column is taller (`margin-top:auto` pushes the button down). Acceptable; optionally place the iOS button right after its steps.

**Color / contrast (WCAG 2.2 AA, calculated from the tokens).**

| Pair | Dark | Light | AA |
| --- | --- | --- | --- |
| text on void | 17.8:1 | 16.6:1 | pass |
| muted on void | 8.8:1 | 6.8:1 | pass |
| muted on surface | 8.4:1 | 7.5:1 | pass |
| muted on raised | 7.8:1 | 6.1:1 | pass |
| corona on void (ring, text) | 11.5:1 | 5.4:1 | pass |
| on-corona on corona (primary button) | 10.6:1 | 5.9:1 | pass |
| hair on void (borders) | 1.55:1 | 1.42:1 | below 3:1 for borders; see below |

- **Low.** Outline buttons, store chips, language switch and the iVoox drop zone have `--hair` borders at about 1.4-1.5:1. Every one of these has visible text, so the border is not the only cue and 1.4.11 is not failed for them. The exception is the dashed paste zone on iVoox (`.ivoox-paste`, 1.47:1 on surface): its edge is the control. Proposal: border `--muted` at 40% (the system's ring-track value) for that zone only.
- **Low.** Glows in light: system says cover glow "Dark only", but `.phone::after` (peach halo, `landing-light-1440-hero.webp`) and `.bb` shadow render in light too. Wrap them in `@media (prefers-color-scheme: dark)` or set `--glow` alpha to 0 in light.

**Motion.** All animation sits in `prefers-reduced-motion: no-preference`, plus a blanket `reduce` fallback; the hero crossfade is one bounded 8.7 s cycle and the base image is never animated. Good.
- **Low.** The satellite (`.orbit .sat`, 60 s) and the beta ring (`.spin`, 60 s) turn forever. They are decorative and slow, but WCAG 2.2.2 asks for a way to stop movement longer than 5 s that sits next to content. They are token motion (`drift 60s linear`), so the system keeps them; a low-cost option is `animation-iteration-count: 3` or pausing when the tab is hidden. Maintainer's call.

**Mobile (390).** The stack is clean, buttons are full width, touch targets 44-48 px, no horizontal scroll, footer links in a 2-column grid.
- **High.** Section nav: "Beta" is cut off (Top 5 item 1). In ca "Beta" is cut too; in es the fourth link is cut mid-word ("Plataf…") and "Beta" is hidden (`es-dark-390-hero.webp`). The `lang` switch and brand row look good.
- **Low.** Hero phone is below the fold at 844 px; the scroll-driven crossfade covers that. Fine.

**Accessibility.** `lang` is set on all pages (en, es, ca) and each language link has `lang` and `hreflang`. Skip link present (`#content`); landmarks: header, three named navs, main, footer. One H1, headings otherwise ordered except the strip. All screenshots have specific alt text; decorative images use `alt=""`. Focus ring is 2 px `--text`, visible on dark and light.
- **Low.** Two `nav` landmarks named "Language" (header and footer). Rename the footer one "Language (footer)" or leave; harmless.
- **Low.** Copy of the Android button numbers (1, 2, 3) is out of step with the step list (3 is "Stay in the test for 14 days", the button is "Install").

**Performance.** Six WebP screenshots at 540x1173, 18-34 KB each, with `width`/`height` set, `fetchpriority="high"` on the hero image, lazy on the rest. Good. OG images 87 KB. No JS on the landing. Fonts: see Top 5 item 4. No `theme-color` meta (cosmetic).

**Copy clarity.** Headline, lede and the three commitments are clear and specific. "Real app screenshots, with demo data." is honest and well placed. Strip title 3 ("Open source, and your own server if you want") wraps to two lines at 1440 and unbalances the three columns; shorten to "Open source, self-hostable".

### 3.2 Changelog (`/changelog/`, `/es/novedades/`, `/ca/novetats/`)

Evidence: `changelog-dark-1440.webp`, `changelog-dark-390.webp`.

- **Hierarchy (Read mode).** Version H2 (31/34 display), date as muted `time`, bullets at 16/26. Clear and scannable; version numbers read the same ("0.1.0 (12)"). **Med:** twelve builds are one long page with no way to jump. Proposal: a compact "Builds" line under the lede (links `#b12 … #b1`, hairline style) or fold builds older than the last 3 under `<details>` like the FAQ.
- **Low.** Kicker "Changelog" above H1 "Changelog" (same in es, ca): drop the kicker.
- **Typography.** Version titles in Space Grotesk Medium look good; `0.1.0 (12)` at 31 px is large for a list item. Use the system's Section head (19/23) for build titles so the page title stays the one big thing. Within system.
- **Spacing.** Good rhythm: hairline between builds, text-coloured rule on top.
- **Color.** Muted lede and dates pass. PR links (`.pr`) are muted 13 px; fine.
- **Motion.** None.
- **Mobile.** Fine; only stragglers (see 2).
- **Accessibility.** `time datetime` present; sections have `aria-labelledby`. The header has no section nav (see 3.7).
- **Copy.** Entries are plain-language and user-facing. The lede explains the version scheme; good.

### 3.3 FAQ (`/faq/`, `/es/preguntas/`, `/ca/preguntes/`)

Evidence: `faq-dark-1440.webp`, `faq-dark-390.webp`.

- **Hierarchy.** Excellent: native `<details>`, 56 px rows, one chevron, a text-coloured top rule. Keyboard and screen-reader behaviour is native.
- **Low.** Kicker "FAQ" above "Frequently asked questions": redundant. Drop.
- **Low.** `summary` line-height 1.21-1.24 when a question wraps (tight-leading). Set 19/24 and 17/22.
- **Low.** "How do I join the beta?" is the most valuable answer for a visitor; check it links to `/#beta` (not verified here). Consider moving it up.
- **Spacing/mobile.** Good. Chevron margin differs between open and closed states, but there is no visible jump.
- **Accessibility.** `summary:focus-visible` is an inset 2 px outline; visible.

### 3.4 Privacy (`/privacy/`, `/es/privacidad/`, `/ca/privadesa/`)

Evidence: `privacy-dark-1440.webp`.

- **Hierarchy.** Clear H1, 12 H2 sections, lists. **Med:** very long (about 4300 px at 1440, 6200 px at 390) with no "On this page". Proposal: a hairline list of the section links under the lede (the same pattern as the iVoox steps counter, no new component colours).
- **Typography.** 16/26 prose is comfortable. Line length is about 87 characters (72ch with a sans that is wider than the measure suggests): use 64ch (about 70 chars).
- **Low.** Lede colour: the privacy and iVoox intro paragraphs are `--text`, the changelog / FAQ / self-host / press ledes are `--muted`. Pick one (muted lede, as on the others).
- **Accessibility.** Header has no section nav, same as other content pages; "Skip to content" present.

### 3.5 Press (`/press/`, `/es/prensa/`, `/ca/premsa/`)

Evidence: `press-dark-1440.webp`, `press-dark-390.webp`.

- **Hierarchy.** Contact, Icon, Descriptions, Screenshots: a usable asset page. Download buttons are clearly labelled with format.
- **Med.** Column mismatch: `.press{max-width:1000px}` puts the title at x=244 versus x=404 elsewhere (Top 5 item 5). Prose already caps at 72ch, so only the screenshot grid needs the width; keep the column centred and let `.shots` break out.
- **Low.** Descriptions copy blocks (tagline, short, full) are the thing press wants to copy. A "Copy" button would help but needs JS, which the site avoids; skip.
- **Perf.** `assets/press/` ships full-resolution JPG/PNG for downloads (by design); check the grid uses thumbnails, not the full file (not verified).
- **Mobile.** Buttons go full width; grid to 2 columns at 900 and 560. Fine.

### 3.6 Self-host (`/self-host/`, `/es/servidor-propio/`, `/ca/servidor-propi/`)

Evidence: `selfhost-dark-1440.webp`.

- **Hierarchy.** Needs, Run it, Settings, as a definition list of variables with `code` chips. Clear for the target reader.
- **Typography.** `code` uses a system monospace stack. `design/system.md` says mono is "only in the artboard annotations; not used in the app". On a developer guide code blocks are a reasonable web-only exception; keep, but note it in `system.md` when convenient.
- **Low.** `pre` text is 13 px with a `# comment` column aligned by spaces; on 390 px it scrolls horizontally (`overflow-x:auto`), which is the right fallback; `tabindex` for keyboard scroll of the `pre` is not set (Chrome now focuses scrollable regions; Safari does not). Add `tabindex="0"` and an `aria-label` if you want to cover it.
- **Copy.** "This is the short version; the repository has the details." sets expectations well.

### 3.7 iVoox (`/ivoox/`, `/es/ivoox/`, `/ca/ivoox/`)

Evidence: `ivoox-dark-1440.webp`, `ivoox-dark-390.webp`.

- **Hierarchy.** Three steps, paste zone, three import steps, "Your data". Good flow; the numbered steps use the kicker style as counters.
- **Med.** Step text is 15 px and the bullets below are 16 px (`.legal p,.legal ul` set 16/26 but `ol.ivoox-steps` does not); the page looks as if it changes size mid-way. Set `.ivoox-steps li` 16/26.
- **Low.** The paste zone border is dashed `--hair` at 1.47:1 and the label is muted (see Color).
- **Accessibility.** Paste zone is focusable with a corona focus ring (an amber ring on focus; the system says links and focus stay in `--text`. Small conflict; use `--text`, or keep amber since it is a primary action target. Maintainer's call). Messages use `ivoox-msg`; check that it is an `aria-live` region (not verified).
- **Copy.** "programmes" (British) versus "podcasts" elsewhere on the site; pick one term.

### 3.8 Blocks, 404

`blocks/index.html` has the same structure as the other Read pages (kicker "Information" above an H1 with a long title). The 404 has a "404" kicker above "Page not found", so the kicker rule applies the same way. No separate findings.

### 3.9 Cross-page

- **Med.** Header on content pages is just logo and language: no way to reach "Home", "Beta", "FAQ" except the footer. Proposal: reuse `.mainnav` with 3 links (Home, FAQ, Changelog) or add a visible "Home" on every page. The landing's anchor nav stays.
- **Low.** Inline `style="margin-left:auto"` on the language wrapper (`faq/index.html`); move to a class.
- **Low.** Two `<main>` ids (`content` on the landing, `main` elsewhere): fine, but make the skip link target consistent.

## 4. What NOT to change

- Dark as default, warm paper as light variant, all colour tokens (`--corona` only for primary actions and progress). Contrast passes everywhere that carries text.
- Space Grotesk for display and the platform sans for body: decided in the system; the detector's "overused font" flag is a false alarm for us.
- Hero composition: H1 + lede + one primary + real screenshots in a phone frame with an honest caption. The orbit ring as the single decorative motif.
- Hairline rules, the masthead-style double rule, 4 pt spacing, 14-16 px radii.
- The commitments strip right under the hero.
- Motion discipline: CSS only, inside `prefers-reduced-motion: no-preference`, one bounded hero cycle, base image static.
- No cookies, trackers, analytics or third-party fonts. Zero JS on the landing.
- Accessibility basics: skip link, named landmarks, `lang` and `hreflang`, descriptive alt text, 44 px targets, visible focus.
- Image delivery: WebP with `width` and `height`, `fetchpriority` on the hero, lazy below the fold.
- FAQ as native `<details>`; changelog structure (`section`, `time datetime`).
- Trilingual parity: es and ca pages mirror the structure of the English page.

## 5. Suggested order for the design change

1. Quick CSS pass (one commit): `text-wrap`, `.bb-col .cta` margin, FAQ leading, `.legal ol` size, press column, strip headings to H2.
2. Mobile nav order/cue in the three landings.
3. Fonts to woff2 plus preload.
4. Content-page header nav, "On this page" lists, build jump list, kicker removal.
5. Optional: light-mode glow gating, paste-zone border.

Each change stays inside `design/system.md` and `site/assets/*.css`; none needs a new token.

## After (2026-12-12)

Applied the four groups of section 5 (items 1 to 4) on branch `chore/site-audit`, one commit each. Item 5 (light-mode glow gating, paste-zone border) and everything in section 4 were left alone.

| Group | Commit | What changed |
| --- | --- | --- |
| 1. CSS pass | `fix(site): balance headings and tidy spacing` | `text-wrap: balance` on headings and FAQ questions, `pretty` on `p, li, dd`; beta column buttons stacked with space below; FAQ question leading 19/24 and 17/22; `.legal ol` at 16/26 (iVoox steps); press screenshot grid breaks out of the reading column (centred, 1000 px from 1100 px up); the three commitments are `h2`. |
| 2. Mobile nav | `fix(site): keep every nav link reachable on mobile` | Section links wrap onto a second row up to 900 px instead of scrolling. At 390 px all five links, Beta included, show whole in en, es and ca (`after-landing-dark-390.webp`, `after-es-dark-390.webp`, `after-ca-dark-390.webp`). |
| 3. Fonts | `perf(site): serve fonts as woff2 and preload Medium` | Space Grotesk Medium and Bold converted with fontTools: 232 KB TTF to 85 KB woff2 (no subsetting, same glyphs). `@font-face` is woff2 only; the landings preload Bold and Medium. `OFL.txt` stays beside them. |
| 4. Content pages | `feat(site): on-page navigation for content pages` | Home / FAQ / Changelog menu (es: Inicio / Preguntas / Novedades; ca: Inici / Preguntes / Novetats) on the 7 content pages in each language; "On this page" list with ids on the 12 privacy sections; "Builds" list (`#b12` to `#b1`) in the changelogs; prose column 64ch; kickers that repeated the title removed on changelog, FAQ and press (9 pages); the inline `margin-left:auto` wrapper is gone. |

Detector (`impeccable detect --json site`): **149 before, 137 after**. `skipped-heading` 3 to 0, `kicker-above-heading` 40 to 31; the rest are the system decisions in section 2 and unchanged. URL scans at 1440 and 390 on home, es, ca, privacy, press and iVoox no longer report `unbalanced-heading`, `straggler`, `tight-leading` or `line-length`; `nested-cards` (not part of the chosen groups) and the system flags remain.

After shots (`design/site-audit/shots/`, full page, cropped to 4200 px, palette-reduced): `after-landing-dark-1440.webp`, `after-landing-dark-390.webp`, `after-landing-light-1440.webp`, `after-landing-light-390.webp`, `after-es-dark-390.webp`, `after-ca-dark-390.webp`, `after-changelog-dark-1440.webp`, `after-changelog-dark-390.webp`, `after-faq-dark-1440.webp`, `after-faq-dark-390.webp`, `after-privacy-dark-1440.webp`, `after-privacy-dark-390.webp`, `after-press-dark-1440.webp`, `after-press-dark-390.webp`, `after-ivoox-dark-1440.webp`, `after-ivoox-dark-390.webp`.

Not applied: the beta block's outer card border and button 3 rename; strip title 3 copy; changelog build titles at 19/23; muted ledes on privacy and iVoox; iVoox "programmes" wording; the 404 kicker (it is a status code, not a repeat); the old TTFs are unreferenced but still in `site/assets/fonts/` (not deleted).
