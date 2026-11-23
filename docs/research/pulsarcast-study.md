# Research: PulsarCast (clean-room study, 2026-11-18)

Purpose: understand what an existing podcast app offers and how it is built, to inform our own design. We record **facts in our own words**; no code, text, icons or screenshots from the product are reused.

Sources: public website and privacy policy (pulsarcast.com), App Store and Google Play listings, the author's podcast episodes, Podcast Index PR #579, and static inspection of the macOS app bundle (v2.6.4, build 105) with REA and Apple tooling (bundle layout, Info.plist, entitlements, linked frameworks). The executable was not decompiled.

## Product

- Author: Víctor Correal (Great Heights Systems S.L.). Released May 2026; built with AI assistance in a short time.
- Platforms: iPhone, iPad, Mac, Apple Watch, CarPlay, Android, Android Auto, web player (paid tier only). **No Windows or Linux.**
- Pricing: free core player without account or ads; paid tier ~€6/month or ~€60/year (store purchases or Stripe on web).

## Feature areas

- Free: search (iTunes + Podcast Index), RSS and private feeds, OPML, coloured lists and filters, queue, background auto-downloads, speed, voice boost, per-podcast settings, chapters, sleep timer, intro/outro skip, passwordless email sync, radio, YouTube channels, RSS reader, EPUB/PDF, widgets, notifications.
- Paid: article/PDF/text to audio, AI summaries and Q&A, ad/segment skip detection, transcripts and translation, smart-list automations, personal audio upload, bookmarks with notes, email digests, smart speed, stats, themes, web player.

## Technical findings

- Apple apps share one native Swift/SwiftUI codebase; the Mac version is a Mac Catalyst build (iPad app compiled for macOS).
- Android is a separate codebase; its framework was not determined.
- Few third-party libraries: an EPUB/PDF reader toolkit, an HTML parser, a crypto library. Everything else uses Apple frameworks.
- AI summaries and transcription run **on device** using Apple's local language model and speech frameworks — near-zero cost per user on Apple hardware. This does not transfer to Android, Windows or Linux.
- Own backend for sync and paid features; push notifications; universal links; app group shared with widgets.
- Radio catalogue: radio-browser.info plus a few streams from an Apache-2.0 licensed public list.
- Privacy manifest declares no tracking.

## Feature-gap pass (2026-11-23, REA)

Source: the same installed macOS bundle, opened read-only with REA (`open_bundle_resources`, `inspect_plist` on Info.plist, `inspect_asset_catalog` for asset names only, no image bytes), plus `plutil` to read the keys of the English string tables (REA refused them because their XML header disagrees with their UTF-16 bytes), and the App Intents metadata file. About 640 string keys were grouped by topic to infer features. No code was decompiled or disassembled, and no UI text, image or icon is reproduced here.

Status is relative to our MVP (S1–S21, D9) and the listening history in progress.

| Area | What PulsarCast appears to offer (our words) | BlackholeCast |
|------|----------------------------------------------|---------------|
| History and stats | An activity view with listening time and most-listened podcasts over a chosen period (week, month, year, last N days); history filters that reach older episodes | History in progress; stats missing |
| Lists and filters | User lists with a colour, grouped into folders; filters by played state, archived state, in-progress, duration range, words to include or exclude, recent only, a cap on shown episodes; sort by podcast oldest first | Missing (planned v1.3) |
| List automation | A list can auto-download its matching episodes with a keep limit, notify about matching new episodes, and fill Up Next with its matches; a "play all" button | Missing |
| Episode selection | Multi-select episodes to add to a list, move to the top or bottom of the queue, or save as a list | Missing |
| Up Next | Save the queue as a separate list; remaining listening time shown for the queue | Partial (queue only) |
| Episode actions | Configurable swipe actions on episode rows; archive or forget an episode | Missing |
| Home | A "continue listening" card with an unfinished episode; reopen the last podcast | Missing |
| Playback | Smart speed (silence trimming) global or per podcast; voice boost; tappable timestamps in show notes that seek; show notes beside the player on wide screens | Missing |
| Podcast badges | Count of new unplayed episodes on each podcast | Check (library shows state, not a badge setting) |
| Discovery | Resolving a Spotify show link to its public RSS feed, explaining exclusives | Missing |
| Sharing | Share a podcast or episode as a web link | Missing |
| Appearance | Alternative app icons with matching accent colours | Missing |
| System integration | Siri/Shortcuts actions (play an episode, play a list, play/pause), a Now Playing widget, CarPlay, Watch | Missing (v1.1) |
| Resilience | Library and feed data recovered from a previous copy after a save failure | Not designed |
| Non-podcast content | Internet radio with favourite stations and radio lists, YouTube channels, a news/RSS reader with newspaper front pages, EPUB/PDF books, read-later lists | Out of scope (later) |
| Paid AI | Summaries, questions about an episode or the whole library, ad and segment skip detection, extracted links, articles to audio, uploads, email digests, bookmarks | Paid-tier candidates |

### Gaps worth prioritizing for a podcast-first app

1. Listening stats on top of the history (time listened, top podcasts per period).
2. Smart lists: saved filters over all episodes, then list auto-download and notifications.
3. Multi-select of episodes (queue moves, add to list).
4. Archive an episode (hide it without marking it played).
5. Continue-listening card on the library screen.
6. Tappable timestamps in show notes.
7. Smart speed and voice boost (audio processing, needs a platform audio pipeline).
8. Share links for podcasts and episodes (needs a public web page per episode).
9. Swipe actions on episode rows.
10. Siri/Shortcuts and widgets (already planned for v1.1).

## Takeaways for BlackholeCast

1. The core is built on open standards; there is no technical moat in the player itself.
2. Windows and Linux are an open gap.
3. Cross-platform AI features will need cloud services (a natural paid tier) or heavy local models.
4. Background audio, background downloads, CarPlay/Android Auto and wearables are the hard platform-specific parts.
