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

## Takeaways for BlackholeCast

1. The core is built on open standards; there is no technical moat in the player itself.
2. Windows and Linux are an open gap.
3. Cross-platform AI features will need cloud services (a natural paid tier) or heavy local models.
4. Background audio, background downloads, CarPlay/Android Auto and wearables are the hard platform-specific parts.
