# BlackholeCast — Product spec (draft v0.1)

BlackholeCast is an open-source podcast player for iOS, Android, macOS, Windows and Linux, built from one codebase.
This document defines the MVP and the decisions behind it. It was written after a clean-room study of PulsarCast (see `research/pulsarcast-study.md`).

## Clean-room rule

We take **ideas and public standards**, never another product's code, text, icons, screenshots, name or visual design.
Every feature here is described in our own words and built from public specifications (RSS, Podcasting 2.0, Podcast Index API, OPML).

## Decisions

| ID | Decision | Status |
|----|----------|--------|
| D1 | Mobile first: iOS and Android in the MVP. Desktop (macOS, Windows, Linux) follows from the same codebase. | Decided |
| D2 | MVP = podcast player + cross-device sync. | Decided |
| D3 | Sync through our own backend. | Decided |
| D4 | Open source, with optional paid hosted services (open-core / hosted model). | Proposed — see "Business model" |
| D5 | Client framework: Flutter. Apple Watch / Wear OS companions, when they come, are native apps. | Decided — see `architecture.md` |
| D6 | Server in Go. Own sync protocol whose data model follows gpodder (subscription changes + episode actions), so a gpodder-compatible layer can be added later. Hosting provider still open. | Decided — see `architecture.md` |
| D7 | UI languages for the MVP: English, Spanish, Catalan. More languages from the community through Weblate. No hard-coded UI strings; ARB files with ICU plurals from day one. | Decided |
| D8 | Minimum OS versions: iOS 16, Android 8.0 (API 26). App identifier `com.blackholecast.app` on both stores. | Decided — see `architecture.md` |
| D9 | Up Next queue (S9). The queue holds the episodes that play after the current one; an episode is in it at most once. Tapping another episode does not re-queue the interrupted one. When the current episode ends, the first queued episode plays (Settings switch, default on); with the queue empty, playback stops. Headset, car and AirPods next/previous either skip seconds (default) or change episode (Settings option). **Built:** "When the queue runs out, continue with the podcast" (Settings switch, on by default, synced like the other playback settings, D14) advances in publication order (oldest to newest) to the next unplayed episode after the one that finished, stops after the newest episode, and counts an in-progress episode as unplayed. It applies only when "Play next in queue automatically" is on, the queue is empty and the end-of-episode sleep timer did not stop playback; the queue always goes first, and it never applies to an unsubscribed podcast. | Decided — see `architecture.md` |
| D10 | Third-party dependencies. The core (RSS feeds fetched directly from each podcast's host, library, playback, queue, local data) never depends on a third-party service: it keeps working if Apple, Podcast Index or our own server disappear, and podcasts can always be added by feed URL (and OPML, S3). Only discovery (search, S1) uses third parties, behind a replaceable interface: Podcast Index through our server, Apple iTunes Search as fallback. Each podcast depends on the host its creator chose (e.g. ivoox); that is a dependency of the content, not of the app. **Future option**: build our own search index from Podcast Index's public data dumps on our server, removing the runtime dependency on their API and on Apple. | Decided — see `architecture.md` |
| D11 | Offline downloads (S11), user decisions: downloads use Wi-Fi only by default, with a Settings switch ("Download using mobile data", off by default) to allow mobile data; the mobile-data switch applies to downloads requested after the change (running ones keep their policy); downloads are visible both in a Downloads screen (a tile of Home's "Your activity": grouped by podcast, space used, delete, "Delete all") and in each podcast's episode list (a per-episode download control and marker). Unsubscribing from a podcast deletes its downloads without asking. Downloads are fail-closed: a download counts as complete only when the app saw the engine finish it and its response checks out, and anything it did not observe (the app was killed or restarted mid-transfer) shows as failed with Retry (user choice, L11). Also decided: deleting a download automatically after listening (Settings switch "Delete downloads after listening", on by default) was the user's choice, deferred from the first slice (user chose to simplify it, L5) and built with S12 (see D13). | Decided — see `architecture.md` |
| D12 | Feed refresh and credentials (S13), user decisions: tokenized feed URLs (a token in the query string) stay in the database, as they are the subscription's identity; explicit username and password go to the platform keychain / keystore (`flutter_secure_storage`), keyed by the normalized feed URL, and are saved only after a fetch proved them good. Feeds refresh in the foreground in the first slice (on app start, when the app returns and the last refresh is older than 15 minutes, and by pull-to-refresh on Home, in the library and in the podcast screen); background refresh (about hourly on Android, system-scheduled on iOS, no downloads from it) and the optional notification (one global switch, off by default, permission asked when turned on; only the background refresh notifies, for episodes of the last 14 days) came in the second slice, and automatic downloads of new episodes (only while the app is open) after that. A private feed that stays without a stored login shows "Sign in" on its podcast screen. | Decided — see `architecture.md` |
| D13 | Auto-downloads and delete after listening (S12), user decisions: new episodes of the podcasts the user chooses are downloaded automatically only while the app is open (on start, on resume and after a foreground refresh; the background refresh only refreshes and notifies, it never downloads); always Wi-Fi only, whatever "Download using mobile data" says, and through the same fail-closed engine path as manual downloads; per podcast: auto-download off by default and a keep limit of 1, 2, 3, 5 or 10 (default 3) that counts only automatic downloads, deletes the oldest automatic download first and never deletes a manual download or the episode being played; turning auto-download on downloads nothing that already exists (nothing retroactive), also not what appeared while it was off, and only episodes published in the last 14 days are considered; an episode is decided once (an automatic download that is deleted or fails is not requested again); the settings are per device, not synced. Settings switch "Delete downloads after listening" (on by default): when an episode is marked played (natural end or manual) its download, manual or automatic, is deleted; if the episode is still loaded in the player the deletion waits until another episode loads (or the player is closed), and is checked again then. | Decided — see `architecture.md` |
| D14 | Account and sync (S16–S20), user decisions 2026-11-20: login codes are sent with Resend from an address on blackholecast.com; the server uses Postgres from the start; private feed URLs with tokens are synced as they are (the server stores them; feed usernames and passwords are never synced); only playback settings sync (speed, skip back/forward, autoplay queue, headset buttons), the rest stays per device. Design in `architecture.md` (Account and sync). | Decided — see `architecture.md` |
| D15 | Sync client (S18), decided 2026-11-20: sync runs only while the app is open (start, resume, after sign-in, a few seconds after a change, after a refresh, and "Sync now"); the background refresh fetches feeds and notifies but does not sync, so one runner owns the sync state and the account tokens. A feed added with a username and password syncs by its URL only (never the credentials, D14); other devices show it and ask to sign in to that feed. Queue entries that cannot sync stay on the device. | Decided — see `architecture.md` |
| D16 | Per-podcast playback settings (S10), user decisions 2026-11-23: if the playing episode's podcast has its own speed, changing the speed in the player changes that podcast's speed, otherwise the global speed as before; skip intro is a per-podcast value applied only when an episode starts from the beginning, not when it resumes; reaching the last N seconds (the outro) counts as finishing the episode: marked played, the queue advances, same path as a real end including delete-after-listening and the end-of-episode sleep timer; intro and outro offer 0 to 180 seconds in steps of 5 (0 = off). The settings sync between devices (S18). Design in `architecture.md` (Playback settings, Local database, Client sync). | Decided — see `architecture.md` |
| D17 | Chapters and transcripts (S8, S14), user decisions 2026-11-23: when the feed has no `podcast:chapters`, chapters are read from the ID3 tag of the downloaded file or, when streaming, from the start of the stream with one HTTP Range request capped at 1 MiB (a bigger tag or a server that ignores Range is given up quietly); transcripts are VTT, SRT and Podcasting 2.0 JSON, time-synced (current line highlighted, follows the audio, tap a line to seek), and HTML and plain text as static text; chapters and transcript are saved with an episode download and deleted with it, and cached in memory when streaming; navigation lives in the player: chapter list with the current chapter marked, previous/next chapter buttons, the current chapter title on the lock screen / notification. Both are built: chapters (S8, design in `architecture.md`, Chapters) and transcripts (S14, design in `architecture.md`, Transcripts). | Decided — see `architecture.md` |
| D18 | Listening history (S22), user decisions 2026-11-23: one entry per episode with the time of its last listen (listening again moves it to the top); synced with the account; a History screen (a tile of Home's "Your activity") grouped by day, with search and a podcast filter; swipe to remove one entry and "Clear history" behind a confirmation, kept forever otherwise. Clearing is one tombstone per entry (no clear mark: that design kept producing races). Built: server (`history` sync kind) and app (design in `architecture.md`, Listening history). | Decided — see `architecture.md` |
| D19 | Listening statistics (S23), user decisions 2026-11-24: show time listened, most listened podcasts, episodes finished and time saved; periods week, month, year and all time; synced with the account; a screen of their own (Statistics, a tile of Home's "Your activity"). Design: per-day, per-podcast, per-device counters (`listening_stats` sync kind), episodes finished from the existing episode states, counted from this version on (no backfill). Built: server (`listening_stats` sync kind) and app (design in `architecture.md`, Listening statistics). | Decided — see `architecture.md` |
| D20 | Archive and continue listening (S24), user decisions 2026-11-24: archiving only hides the episode (from the podcast's list and from new/unplayed counts and badges), keeps its position and played state and does not touch the queue or downloads; archived episodes are never auto-downloaded and never chosen by "continue with the podcast" (D9); the archived state syncs with the account; a "Show archived" filter in the podcast screen lists them and unarchives; continue listening is a horizontal row at the top of Home. Built: server (`episode_archive` sync kind, separate from the episode state so archiving never overwrites a position) and app (design in `architecture.md`, Archive and continue listening). | Decided — see `architecture.md` |
| D21 | Smart lists (S25), user decisions 2026-11-25: only smart lists (saved filters that update themselves; no manual lists); filters: podcasts and state (unplayed, in progress, played), duration and date, words in the title, sort and limit; automation: play the list (loads it into the queue), auto-download and new-episode notifications; synced with the account (`smart_list` sync kind, whole-item last writer wins). Auto-download follows the auto-download rules (D11, D13): Wi-Fi only, only while the app is open, never an archived or played episode, keep N (1 to 100), and an episode the user deleted is never downloaded again. Notifications are folded into the existing new-episode notification and respect its global switch (D12). Design in `architecture.md`, Smart lists. | Decided — see `architecture.md` |
| D22 | Direction after the podcast apps study (`research/podcast-apps-study.md`), user decisions 2026-11-25: the goal is to be one of the best podcast apps, not to release early. Phases in order: (1) listen better (silence trimming with levels and per-podcast settings, voice boost / volume levelling, bookmarks with notes), (2) everywhere you listen (Android Auto first, then CarPlay, widgets, shortcuts, tablet and desktop), (3) understand (on-device transcripts and search), (4) find (discovery), (5) open (gpodder-compatible sync, data export, more Podcasting 2.0), with a quality track alongside (accessibility, large libraries, sync integrity). Not planned for now: video, automatic ad removal, social features. iOS builds keep using the free Apple account (7-day profiles) until the paid Apple Developer Program, likely in December 2026. | Decided |
| D23 | Sponsor segments, user decision 2026-11-25: listeners ask for skipping sponsor segments, so it will be built ("si la gente lo reclama pues adelante"). Design (user-marked per episode, shared between listeners, opt-in, how creators are treated) is decided when the feature is planned. | Decided (design open) |
| D24 | Podcast folders, user decision 2026-11-25: subscriptions can be grouped in folders for large libraries. Folders group podcasts, not episodes, so D21 (no manual episode lists) is unchanged. | Decided |
| D25 | Navigation and Home tab (UX review), user decision 2026-11-26 (option B of `design/ux-navigation/02-home-tab.html`): five tabs, Home \| Library \| Up Next \| Search \| You, and the app opens on Home. Home holds Continue listening, New episodes (episodes of the last 7 days not played, not started and not archived, newest first, grouped Today / Yesterday / Earlier, up to 5 with "See all" for the rest, each row opens the episode detail and has an add-to-end button), the smart Lists and "Your activity" (History, Downloads, Bookmarks and Statistics, each with a one-line summary or "Nothing yet"). Library is only the podcasts (folders, all-podcasts list). You is only the account card, the week strip and the App group (Settings, About). OPML import and export live in Settings > Subscriptions, and Import is also offered on the empty Library; Search no longer has an OPML button. Android back goes from any tab root to Home, then leaves the app. Consistency pass: the podcast screen opens its settings only from the gear and unsubscribes only from its menu, after a confirmation; all-podcasts rows show relative dates within a week (today, yesterday, N days ago), then the date. | Decided — see `architecture.md` |
| D26 | Sort and filter controls (UX review T4e), user decision 2026-11-27 ("Sí, uno global por pantalla"): one sort control everywhere, a quiet "Sort: X" text button with checked menu items (Library > All, the podcast screen); the filter icon is only for filters. The podcast screen's tab, order and Show archived are one choice for every podcast, History's podcast filter one choice for the screen; all are kept on the device across restarts and never synced. A podcast's own default order (newest first, listening order for a serial one) applies only until the listener picks an order. Publication order has one name in the Library, the podcast screen and the smart list editor: "Newest first" / "Oldest first". | Decided |
| D27 | Wording and search fields (UX review T4g): one action has one label everywhere (Mark as played / unplayed, Remove from Up Next, Import OPML / Export OPML; Add to end adds to Up Next and Move to end moves a queued entry). "Clear" is for lists that only drop references (Up Next, History, recent searches) and "Delete all" for Downloads, which deletes files; both confirm. Every search field is the shared filled field. See `design/system.md` (Wording). | Decided |
| D28 | Image cache (`odd/tasks/image-cache`), user decisions 2026-11-27: covers load through a disk cache of resized thumbnails (longest side 600 px, stored as JPEG quality 80, at most 600 files, 60 days unused, least recently used first, valid at least 30 days whatever the HTTP max-age; never the originals) and are decoded at the size they are drawn, with the podcasts icon as placeholder and a 150 ms fade-in. Episode images in lists stay the episode's own, else the podcast cover. After a foreground feed refresh the subscribed podcasts' covers that are not cached yet are fetched, on any network, 4 at a time (never episode images). Settings > Storage shows the cache size and clears it, no confirmation (en, es, ca). Dependencies `cached_network_image` (MIT) and `flutter_cache_manager` (MIT, already used by `audio_service`): they keep files on the device only and add no trackers or analytics (S21). | Decided |
| D29 | App shortcuts (`odd/tasks/shortcuts`, S2-S6), user decisions 2026-11-27 ("Atajos (Android + iOS)", "Sí, todo junto"): long-pressing the app icon offers, in this order, Continue listening (resumes the first Continue listening item and opens the player; the title names its podcast, e.g. "Resume: Alpha"; hidden when nothing is started, and it never plays then), Up Next (opens that tab), New episodes (opens Home's full list) and Search (opens Search with the keyboard up). Titles follow the app language (en, es, ca) and are set again when the language or the first Continue listening item changes. One Dart dispatcher runs the action for every source; an action that arrives before the app is ready (cold start) runs once it is. Siri and the iOS Shortcuts app expose the same four actions as App Shortcuts (iOS 16+ App Intents, no entitlement or paid account; they open the app and run the same dispatcher action). Siri phrases, en/es/ca, e.g. es "Seguir escuchando en BlackholeCast", "Abrir la cola de BlackholeCast", "Nuevos episodios en BlackholeCast", "Buscar en BlackholeCast". Android Assistant App Actions are out of scope. No new permission, no tracker (S21). | Decided — see `architecture.md` |
| D30 | App icon (`odd/tasks/app-icon`), user decision 2026-11-27: the orbit ring (`design/app-icon/01-orbit-ring.html`; Eclipse and Signal rings were the alternatives): a faint track, an almost full amber arc with a satellite at its end, a dark hole, on the void background with a soft amber glow. Android: adaptive icon (vector background, foreground inside the safe zone) with a monochrome layer for themed icons; iOS: light, dark and tinted (iOS 18) appearances. Generated by `tool/app-icon/icon.py`, never edited by hand. | Decided |
| D31 | Adaptive layouts (`odd/tasks/adaptive-layout`), user decisions 2026-11-27 (S5: artboard `design/adaptive-layout/02-sidebar-now-playing.html` for desktop; S6: a player-only mode): the shell follows the window width by Material size classes (compact < 600, medium 600–839, expanded 840–1199, large ≥ 1200 dp). **Compact** keeps the five-tab bottom bar and the mini player above it, unchanged. **Medium** shows a navigation rail with the same five destinations. **Expanded and large** show a 232 dp sidebar with the five destinations and the user's library: an All entry, the folders (each opens its folder screen and unfolds to its podcasts) and the podcasts in no folder; a tap opens the screen inside the Library destination. The user can fold the sidebar into the rail and unfold it again at any width that fits it (the choice is kept on the device, never synced); below 840 dp it is always the rail and there is no toggle. Each destination keeps its own navigation stack across layouts and resizes. Same features, tokens and components on every size (S3). Later slices of the task: the Now Playing column at large widths (T2b), inline episode detail in list-detail (T2c), the player-only mode (S6, T2e) and desktop platforms (T3). |

## MVP scope (v1.0, iOS + Android)

Each `S#` is a requirement the MVP must meet.

### Library
- **S1** Find podcasts by name (Podcast Index API, Apple iTunes Search API as fallback).
- **S2** Add a podcast by pasting an RSS feed URL, including private feeds (HTTP basic auth or tokenized URLs).
- **S3** Import and export subscriptions as OPML (Settings > Subscriptions; Import also on the empty Library).
- **S4** Library view: subscribed podcasts, per-podcast episode list, new/played/in-progress state, mark played/unplayed.

### Playback
- **S5** Background audio with lock-screen / notification controls and headset buttons.
- **S6** Variable speed (0.5×–3×), configurable skip back/forward, sleep timer (time or end of episode).
- **S7** Resume each episode where it was left.
- **S8** Chapters (`podcast:chapters` JSON and embedded ID3 chapters) with chapter navigation.
- **S9** Up Next queue: add next / add last / reorder / remove (see D9).
- **S10** Per-podcast settings: default speed, skip intro/outro seconds.

### Downloads and offline
- **S11** Download episodes manually; play fully offline.
- **S12** Auto-download new episodes for chosen podcasts, with a per-podcast keep limit and deletion after playing.
- **S13** Background feed refresh with an optional notification for new episodes.

### Podcasting 2.0
- **S14** Show transcripts when the feed provides `podcast:transcript`.
- **S15** Use `podcast:season` / `podcast:episode` for ordering and display.

### Account and sync
- **S16** The app works fully **without an account**.
- **S17** Optional passwordless account: sign in with a one-time code sent by email.
- **S18** Sync subscriptions, playback position, played state, queue and per-podcast settings between devices.
- **S19** Conflict rule: the most recent change wins per item (see `architecture.md`).
- **S20** Delete account and all server data from the app.

### Privacy
- **S21** No ads, no third-party trackers, no analytics SDKs in the client.

### Listening history (added 2026-11-23)
- **S22** Listening history: every episode listened to (30 s of playback), across all podcasts, one entry per episode with its last listen, kept for good; a History screen grouped by day with search and a podcast filter; remove one entry or clear it all; synced with the account (D18).

### Listening statistics (added 2026-11-24)
- **S23** Listening statistics: time listened, most listened podcasts, episodes finished and time saved (by faster playback and by skipping intros and outros), for a week, month, year or all time, with a bar chart; counted from this version on; synced with the account; on a screen of their own (Statistics) opened from Home (D19).

### Archive and continue listening (added 2026-11-24)
- **S24** Archive an episode: hide it from the podcast's list and from new/unplayed counts and badges without marking it played (position and played state kept, queue and downloads untouched, never auto-downloaded, never picked by "continue with the podcast"), unarchive it from a "Show archived" filter; synced with the account. A "Continue listening" row at the top of Home lists started, unfinished, unarchived episodes (most recently played first, up to 10) with progress; tap resumes (D20).

### Smart lists (added 2026-11-25)
- **S25** Smart lists: saved episode filters that update themselves (podcasts, state, downloaded only, archived, duration, date, title words, sort, limit), shown on Home with their count, with Play all (loads the list into the queue), auto-download (the first N unplayed, non-archived episodes of the list, on Wi-Fi, while the app is open, cleaned up when they leave the list) and a mention in the new-episode notification; synced with the account (D21).

### Multi-select and episode notes (added 2026-11-25)
- **S26** Select several episodes on the podcast and smart list screens and act on them together (play next, add to the end, download, delete download, mark played or unplayed, archive or unarchive; Undo for played and archive changes); mark a single episode unplayed; an episode notes sheet where the times written in the notes are links that seek or start playback at that moment.

Note for the future privacy policy: podcast hosts may measure downloads on their own servers. For example, ivoox redirects episode audio through Triton Digital (audience measurement and ad insertion). Those services receive what any download reveals (the device IP address and our User-Agent), nothing else: the app adds no identifiers. This is the host's choice, outside the app; proxying audio through our server would hide the listener's IP but cost bandwidth and break the creator's download statistics, so we do not do it.

## After the MVP

| Version | Content |
|---------|---------|
| v1.1 | Android Auto, CarPlay, home-screen widgets |
| v1.2 | Desktop builds: macOS, Windows, Linux (keyboard shortcuts, media keys, tray) |
| v1.3 | Live radio (radio-browser.info), smart lists / filters (saved filters with a colour, then per-list auto-download and notifications) |
| Next (picked 2026-11-23 from the PulsarCast gap study) | Listening stats on top of the history (built: S23); archive an episode without marking it played, and a continue-listening card in the library (built: S24); multi-select of episodes (queue moves, add to a list) and tappable timestamps in show notes |
| Next (picked 2026-11-25 from the podcast apps study, D22) | Phase 1, listen better: silence trimming with levels and per-podcast settings, voice boost / volume levelling, bookmarks with notes; podcast folders (D24); sponsor segments (D23) |
| Later | YouTube channels as feeds, article/RSS reader, EPUB, Apple Watch / Wear OS companions |

### Paid hosted services (candidates)

Anything that costs us money to run per user:

- AI: episode summaries, questions about an episode, chapter generation, ad/segment skip detection.
- Server-side transcription for feeds without transcripts.
- Text-to-speech: turn articles into episodes.
- Larger sync quotas, uploads of personal audio files.

## Business model (D4, proposed)

Open-core / hosted model, as used by Bitwarden, Plausible or Ghost:

1. **Everything is open source**, client and server.
2. **Anyone can self-host** the server for free and point the app to it.
3. **We sell the hosted service**: the official server, plus the costly features above.

Points to settle before the first public release:

- **Licenses.** Proposal: client under **MPL-2.0 or Apache-2.0** (GPL-style licenses conflict with App Store terms), server under **AGPL-3.0** (anyone who runs a modified hosted copy must publish their changes).
- **In-app payments.** Selling digital subscriptions inside iOS and Android apps normally goes through Apple / Google billing (15–30% fee). Web checkout links are allowed only in some regions. Decide per store before monetizing.
- **Free tier for sync.** Proposal: basic sync free on the official server (low cost), paid tier for AI and heavy features.

## Out of scope for the MVP

Video podcasts, social features, comments, creator dashboards, smart-speaker integrations, paid podcast feeds.
