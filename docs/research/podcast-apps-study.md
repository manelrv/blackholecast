# Research: the podcast app landscape and what listeners ask for (2026-11-25)

Purpose: decide how BlackholeCast becomes one of the best podcast apps, not only a complete one. This study compares the leading apps, collects what listeners request and complain about in public forums, and checks which emerging techniques are feasible for us. Clean-room: facts and ideas in our own words; no text, icons, screenshots or designs from any product.

Method and limits:
- Four research passes on public sources: official sites, help centres and release notes; press reviews; Reddit, Hacker News, MacRumors, the AntennaPod forum and GitHub issues, the Pocket Casts forum; developer documentation.
- Most forum evidence comes from search results and thread summaries, not full reads. Counts (upvotes, reactions) are directional. Items marked *(unverified)* need a full read before we rely on them.
- Forums over-represent power users and paying users of a few apps (Overcast, Pocket Casts, AntennaPod). Casual listeners who keep the default app are under-represented.
- The competitor matrix leans on one community comparison table (github.com/hbmartin/ios-podcast-player-comparison, July 2026) cross-checked with official pages where possible; it is directional, and a "?" there means not verified, not absent.

## 1. Where BlackholeCast stands

Already at or above the level of the leading apps:
- Library management: smart lists with auto-download and notifications, archive without marking played, multi-select bulk actions, play next / play last, continue with the same podcast, per-podcast speed and intro/outro skip, history, statistics (including time saved).
- Several long-standing community requests are already covered: an "ignore / archive without listening" state (open in AntennaPod since 2021), play next / at the end from any row, playing a show's episodes in order and continuing, a per-show keep limit.
- Chapters (Podcasting 2.0 and ID3), feed-provided transcripts, episode notes with tappable times.
- Cross-device sync of everything, own server, self-hostable, open source, no ads and no trackers.

Missing compared with the leaders (detail in section 5): audio processing (silence trimming, voice boost / volume levelling), car integration (CarPlay, Android Auto), widgets and lock-screen surfaces, voice assistants and shortcuts, generated transcripts and search inside them, bookmarks / clips, discovery beyond name search, tablet and desktop layouts, a few Podcasting 2.0 tags (funding, person, alternate enclosure), interoperability with gpodder-style sync.

## 2. The leading apps (as of late 2026)

| App | Platforms | Model | What it is known for |
|---|---|---|---|
| Apple Podcasts | Apple only; CarPlay, Watch | Free | Deep OS integration; transcripts since 2024; auto-generated chapters and "mentioned in this episode" links in iOS 26.2; per-show speed and dialogue enhancement in iOS 26; video podcasts announced Feb 2026. No silence trimming. |
| Spotify | Everywhere | Free / Premium | Discovery and video (Partner Program, ~500k video shows, Nov 2025); AI chapters (2025) and episode Q&A (2026). Not an audio-first player. |
| YouTube Music | Everywhere | Free / Premium | Inherited Google Podcasts users (2024); strongest for shows published as YouTube playlists; silence trimming on Android (Sep 2025). |
| Pocket Casts | iOS, Android, web, Mac, Windows, Wear OS, CarPlay, Android Auto | Free + Plus (~$39.99/yr) | Broadest platform spread and sync; trim silence and volume boost; generated transcripts (Apr 2025); AI chapters (2026); paid bookmarks; folders paid. Backlash over price (2023) and banner ads shown to paying users (Sep 2025). |
| Overcast | Apple only; CarPlay, Watch | Free with ads + Premium | Reference silence trimming and voice boost; full rewrite in 2024 that upset some long-time users (missing workflows, Watch). |
| Castro | iPhone, iPad; CarPlay, Watch | Plus (~$25/yr) | Inbox triage workflow (new episodes land in an inbox, user decides queue or archive); ownership changes in 2024 and 2026 shook trust. |
| AntennaPod | Android | Free, open source, donations | Open, private, gpodder sync; inbox; steady releases (VTT transcripts 2025). |
| Podcast Addict | Android | Free with ads + Premium | Feature breadth (radio, audiobooks, YouTube channels, backup, skip silence). |
| Snipd | iOS, Android | Free tier + Premium ($6.99/mo) | AI first: generated transcripts, AI chapters, summaries, chat with an episode, one-tap highlights from headphones. AI is cloud-based and capped on the free tier. |
| Fountain | iOS, Android | Free + payments | Podcasting 2.0 value features: tips and per-minute payments to creators, clips, social layer, video. |
| Podverse | iOS, Android, web | Open source + paid sync | Podcasting 2.0 leader (chapters, transcripts, soundbites, value), self-hostable. |
| Castbox, Player FM, Podurama, Downcast | Various | Free with ads or one-time | Long feature lists (silence skip, boost, bookmarks, video); thin review coverage. |

Feature presence among the 15 sampled apps (approximate): CarPlay ~12, video ~10, silence trimming ~8, voice boost / levelling ~7, bookmarks ~7, clips ~6, watch app ~5, generated transcripts 4, AI chapters / summaries 4, Android Auto at least 3 (several unverified).

## 3. What listeners ask for (forums, 2023–2026)

Ranked by how often and how strongly the theme appears.

1. **Queue and triage workflows.** Play next / play last from anywhere; skip or archive without listening; an "ignored" state; keep only the latest N; play a show in order and then continue. Apple Podcasts users report the iOS 26 queue playing out of order *(unverified)*. Sources: AntennaPod issues #6727 (2023–2025), #5237 (2021–2025), #1533 (2016–2026); r/antennapod threads (Nov 2024, Sep 2025). *We already cover most of this.*
2. **Ads, ad skipping and trust.** Strong anger at ads appearing in a paid or previously purchased player (Pocket Casts, Sep 2025; HN items 45354405, 45354847). Growing demand for community-driven skipping of sponsor segments, in the spirit of SponsorBlock (r/antennapod, Feb and May 2026). Commercial apps that detect ads automatically are controversial with creators (host-read ads fund shows).
3. **Redesigns that remove workflows or density.** Pocket Casts v8 (Nov 2025): large artwork and headers reduced list density; startup view choice lost. Apple Podcasts iOS 26: home favours new releases over continuing a series *(unverified)*. Overcast 2024 rewrite: lost workflows and Watch app at first.
4. **Sync reliability.** Finished episodes returning to the queue, unfollowed shows reappearing, positions not syncing between iOS and Android (r/pocketcasts, Jan–May 2025). Ghost items are among the most damaging bugs because they erase trust in the whole library.
5. **Playback and audio processing.** Silence trimming loved but sometimes too aggressive; users want strength control per show and a visible indicator when effects are on; time saved by trimming is a hook (r/overcast, Sep–Nov 2025; r/antennapod, Dec 2025). Fine speed control (slider vs. steps).
6. **Car, watch and voice.** Android Auto playback stopping after seconds, app missing from the car dashboard (Pocket Casts, Podcast Addict, mid-2025); requests for a simple car mode; Watch background updates. Car integration is the most cited gap on Android.
7. **Stability.** Playback stopping on its own, Bluetooth disconnects (r/podcasts, Oct 2025). Public bug lists with developer replies build trust (Overcast, Sep 2025).
8. **Catching up and browsing big back catalogues.** Scrolling hundreds of episodes to find an old one; manual sort of subscriptions (AntennaPod #4210).
9. **Transcripts, chapters, highlights.** Searchable transcripts across all podcasts with jumps to the moment (MacRumors, 2024); clipping and sharing; loop an episode; "what friends listen to" is a minority wish.
10. **Pricing tolerance.** Users accept paid extras when the core stays free and development is visible; they reject steep renewals, unclear grandfathering and paying for what used to be free. "Why does a player need a paid server?" (HN, Sep 2025).
11. **Privacy.** Concern about targeted ads and tracking; open-source apps with clear privacy policies are chosen for that reason (AntennaPod privacy page).
12. **Accessibility.** Unlabelled buttons and broken double-tap with screen readers in several apps (2025); accessibility regressions after redesigns drive people away.

Surprising or under-served:
- Almost no organic demand for desktop or web players in the forum sample; the car is where users feel the gap.
- An "ignore" state requested for five years in an open-source app.
- Per-show control of audio effects: valued, rarely offered cleanly.
- Community-defined skip segments: wanted, unshipped by commercial apps.

## 4. Why people switch, and what makes them stay

Reasons to leave, by observed waves:
- Price hikes or confusing renewals (Pocket Casts 2023, Castro 2025).
- Ownership changes, shutdown rumours, silent outages (Castro 2023–2024, sold again Oct 2026).
- Platform shutdowns (Google Podcasts 2024 → YouTube Music; Stitcher 2023 → SiriusXM). Only OPML export saved users' libraries.
- Redesigns removing workflows (Overcast 2024, Pocket Casts 2025), accessibility regressions.
- Ads in a paid app (Pocket Casts 2025).

Reasons to choose:
- A free core with clearly optional paid extras.
- Purchases honoured in writing.
- Portable data: OPML in and out, open sync protocol, self-hosting.
- Accessibility done with screen-reader users.
- A stable team with visible, steady development.

Interoperability: the gpodder.net API is the de-facto open sync protocol; Nextcloud's GPodder Sync app implements it, so self-hosters can sync AntennaPod and others without a commercial service. Podcast Index is the open directory most Podcasting 2.0 apps rely on.

No public numbers were found on hosted sync costs or paid conversion for any podcast app; a cost model for D4 must be our own.

## 5. Emerging techniques and feasibility for us

| Area | State of the art | Feasibility for BlackholeCast |
|---|---|---|
| Silence trimming | Overcast, Pocket Casts, Castro, Podcast Addict, YouTube Music (Android) | Android: just_audio exposes skip-silence through ExoPlayer (cheap, with known limits). iOS: needs our own AVAudioEngine processing path (medium–high). Strength levels and per-show control are an opportunity. |
| Voice boost / volume levelling | Overcast, Pocket Casts, Apple "Enhance Dialogue" | Android LoudnessEnhancer / equaliser, iOS AVAudioEngine effects *(unverified details)*; native plugin, medium. |
| Generated transcripts | Apple (server), Pocket Casts, Snipd (cloud) | On device and private: sherpa-onnx has a Flutter package for iOS, Android, macOS, Windows, Linux with Whisper and other models; Apple SpeechAnalyzer on iOS 26+ as a faster path. Models downloaded on demand; licences and Catalan quality to verify. Medium effort, unique privacy position. |
| AI chapters, summaries, Q&A | Apple, Spotify, Pocket Casts, Snipd (all server-side) | On device only where the OS provides a model (Apple Foundation Models iOS 26+, Gemini Nano via ML Kit on recent Android). Progressive enhancement, never required. |
| Highlights / clips | Snipd (AI), Overcast, Pocket Casts, Fountain | Manual bookmarks with a note, synced, export of the clip's text when a transcript exists: low–medium. |
| Ad / sponsor skipping | Small apps; community demand | Automatic detection: legal and creator-relations risk. User-defined skip segments (per show or shared) is an option to discuss, not a default. |
| Podcasting 2.0 | Podverse, Fountain lead; Apple adopted chapters and transcripts | Next tags by value: funding (cheap, supports creators), person, alternate enclosure, soundbite, podroll (discovery), live items later; value-for-value payments last. podcast:guid as the stable podcast identity for links and sync. |
| Car | CarPlay audio templates; Android Auto media library service | Native work in both; Android Auto first (free to develop and test); CarPlay needs the paid Apple account and an entitlement request. |
| Widgets, Live Activities, shortcuts | Apple, Pocket Casts, Snipd | Native extensions (WidgetKit, App Intents, Glance); medium each. |
| Desktop media keys | — | audio_service does not cover desktop; MPRIS (Linux) and SMTC (Windows) packages exist; a newer cross-platform media-session package needs evaluation. |
| Video podcasts | Spotify, YouTube, Apple (2026) | Feasible later with media_kit / video_player; large effort for background, picture-in-picture and storage. Not a priority for an audio-first app. |

## 6. Proposed direction

Positioning: **the most respectful podcast app** — excellent at listening, everywhere you listen, private by design, open and portable, and never taking anything away from the user (no ads, no lost workflows, purchases honoured, data exportable, works if we disappear).

Proposed phases (each a sequence of reviewable features):

1. **Listen better (daily core).** Silence trimming with strength levels and per-show settings, visible effect indicator, time saved by trimming in statistics; voice boost / volume levelling; bookmarks with notes (synced), shareable link to a moment.
2. **Everywhere you listen.** Android Auto, then CarPlay; home-screen widgets and lock-screen / Live Activity; Siri, Shortcuts and Android app actions; tablet and desktop layouts; macOS app, then Windows, then Linux with media keys.
3. **Understand what you heard.** On-device transcripts (opt-in, per episode or per show), search across transcripts and notes with jumps to the moment, chapters generated from transcripts on device, optional summaries where the OS provides a local model.
4. **Find what to hear.** Trending and categories from Podcast Index, episode search across all podcasts, podcast:person pages and podroll recommendations, local recommendations computed from the library, "similar podcasts".
5. **Open and portable.** gpodder-compatible sync (server endpoint and client for Nextcloud gPodder), migration guides from the main apps, full data export, Podcasting 2.0 funding and person first, then alternate enclosure, soundbites, live items, and value-for-value last.

Running alongside every phase, a **quality track**: accessibility as a release gate (VoiceOver, TalkBack, large text), performance with 500 subscriptions and 50k episodes, sync integrity checks against ghost items, car and Bluetooth robustness, battery, a public changelog and bug tracker.

Not planned for now: video podcasts, automatic ad removal, social features.

## 7. Open decisions for the maintainer

- Order of the phases, and whether phase 2 or phase 3 goes first.
- Sponsor-segment skipping: none, user-defined per show, or community-shared segments.
- Folders for large libraries: D21 rules out manual lists; are podcast folders (grouping subscriptions, not episodes) in scope?
- When to pay for the Apple Developer Program (CarPlay entitlement, TestFlight, macOS notarisation).
- Watch apps: D5 says native; when.
- D4 positioning implied by the findings: free core, optional hosted extras, written grandfathering, a continuity promise.

## Sources

Competitors and platforms:
- Apple: support.apple.com/en-us/123075 (iOS 26, 2025); apple.com/newsroom/2024/03/apple-introduces-transcripts-for-apple-podcasts/ (Mar 2024); apple.com/newsroom/2026/02/apple-introduces-a-new-video-podcast-experience-on-apple-podcasts/ (Feb 2026); podcasters.apple.com/support/5549-iOS-26-whats-new-for-apple-podcasts; podcasters.apple.com/support/5482-using-chapters-on-apple-podcasts; macrumors.com/2025/11/04/ios-26-2-podcasts-app-update/ (Nov 2025)
- Spotify: newsroom.spotify.com/2025-05-28/its-even-easier-to-discover-your-next-favorite-podcast-on-spotify/; newsroom.spotify.com/2025-01-02/the-spotify-partner-program-is-here-…; techcrunch.com/2025/11/04/spotify-now-has-half-a-million-video-podcasts-which-nearly-400m-users-have-watched/
- YouTube Music: support.google.com/youtubemusic/thread/375076277 (Sep 2025); blog.youtube/news-and-events/migrating-your-podcasts/; 9to5google.com/2024/04/24/google-podcasts-export-2/
- Pocket Casts: support.pocketcasts.com/knowledge-base/playback-effects/; …/pocket-casts-plus-pricing/ (updated Nov 2026); …/apps/; …/video-podcasts/; 9to5google.com/2025/04/28/pocket-casts-generated-transcripts/; blog.pocketcasts.com (Nov 2025)
- Overcast: marco.org/2024/07/16/overcast-rewrite; apps.apple.com/gb/app/overcast-podcast-app/id888422857; macstories.net/reviews/overcast-review/
- Castro: techcrunch.com/2024/01/31/podcast-app-castro-now-owned-by-indie-developer-bluck-apps/; theverge.com/2024/1/7/24028955/castro-podcast-player-shut-down-rumor-ios-app; podnews.net/update/castro-maple-media (Oct 2026); 9to5mac.com/2025/08/04/castro-podcast-app-launches-on-ipad-for-the-first-time/; danielandrews.com/2025/05/03/from-overcast-to-castro-a-podcast-app-journey/; au.lifehacker.com/apps/114004/roundup/the-best-podcast-apps-of-2025 (May 2025)
- AntennaPod: github.com/AntennaPod/AntennaPod/releases (3.9.0 Aug 2025, 3.10.x Nov–Dec 2025); antennapod.org/privacy/; antennapod.org/documentation/general/synchronization; antennapod.org/contribute
- Snipd: snipd.com; snipd.com/pricing; snipd.com/blog/ai-podcast-summaries-you-can-chat-with (Sep 2025); snipd.com/blog/skip-intro-outro-lockscreen-widget-apple-shortcuts-release (Oct 2025); latent.space/reading/snipd-podcast-learning/ (Mar 2025)
- Fountain: fountain.fm/app; blog.fountain.fm. Podverse: github.com/podverse/podverse; podverse.fm/about
- Others: podcastaddict.com/app; androidauthority.com/best-podcast-apps-for-android-223536/ (Mar 2025); podurama.com; apps.apple.com/gb/app/downcast/id393858566; github.com/hbmartin/ios-podcast-player-comparison (Jul 2026)
- Market: westwoodone.com Cumulus/Signal Hill Podcast Download Fall 2024 report; colemaninsights.com/insights-studies/the-state-of-video-podcasting-2; variety.com/2023/digital/news/stitcher-shutting-down-siriusxm-podcast-app-1235655994/; theverge.com/23891397/google-podcasts-youtube-spotify-alternatives-pocket-casts

Forums:
- AntennaPod issues #6727, #5237, #1533, #4210; forum.antennapod.org/t/keep-x-latest-episodes/234
- Reddit: r/antennapod 1nkxgkm (Sep 2025), 1gmzf5s (Nov 2024), 1tme9c4 (May 2026), 1qw0c06 (Feb 2026), 1pzkoma (Dec 2025); r/pocketcasts 1nokgra, 1ntw1gn (Sep 2025), 1ibdiix (Jan 2025), 1kccw4g (May 2025), 1jgm18p (Mar 2025), 1lz1o9v (Jul 2025), 1pbzmep (Dec 2025, unverified), 1py3117 (Dec 2025); r/overcast 1onr3yt, 1otoazz (Nov 2025); r/OvercastApp 1nghxl1, 1nmpsku, 1nepzbd, 1npvzgo (Sep 2025); r/podcasts 1ohdeej (Oct 2025), 1fc6n7v (Sep 2024), 1l363bo (Jun 2025), 1cly92v (May 2024), 1kfb4ao (May 2025), 1ectgru (Jul 2024); r/podcast 1o2xdn3 (Oct 2025); r/ios 1nuqe91, 1xjlhgj (unverified), 1ftppy8 (Oct 2024); r/AndroidAuto 1lxbnq9; r/PodcastAddict 1ljbyhg (Jun 2025); r/Podcast_Republic_App 1nj7ysi, 1hrpjgy; r/UNSUBSCRIBEpodcast 1nbtx32; r/OvercastFm 1g1bdrs (single anecdote)
- Hacker News: items 45354405, 45354847, 45342397 (Sep 2025); 30454639 (2022)
- Accessibility: justtext.net/posts/castros-gradual-accessibility-improvements-completion-will-take-time/; applevis.com forum (Anytime, Apr 2024); caneandable.social/@DavidNason (Mar 2025)

Techniques:
- Speech and models: developer.apple.com/videos/play/wwdc2025/277/; developer.apple.com/documentation/speech/speechanalyzer; developer.apple.com/documentation/FoundationModels; android-developers.googleblog.com/2025/08/the-latest-gemini-nano-with-on-device-ml-kit-genai-apis.html; pub.dev/documentation/sherpa_onnx/latest/; github.com/k2-fsa/sherpa-onnx
- Audio: pub.dev/documentation/just_audio/latest/just_audio/AudioPlayer-class.html; github.com/ryanheise/just_audio/issues/161, /307; github.com/google/ExoPlayer/issues/7864
- Podcasting 2.0: podcasting2.org/apps; podcasting2.org/docs/podcast-namespace/tags/guid; …/alternate-enclosure; podcastindex.org/apps; api.podcastindex.org/developer_docs; podcast-standard.org/podcast_2_0/ (undated adoption sample); griddlecakes.com/nstrends/
- Platforms: developer.apple.com/documentation/carplay/; developer.android.com/training/cars/media; developer.apple.com/design/human-interface-guidelines/live-activities; pub.dev/packages/audio_service_mpris; github.com/krtirtho/smtc_windows; pub.dev/packages/flutter_media_session
- Ad skipping: podnews.net/article/podcastadblock-strips-ads-and-sells-shows (Jan 2026); extra.podnews.net (Adblock Podcast interview)
- Interop: apps.nextcloud.com/apps/gpoddersync; github.com/thrillfall/nextcloud-gpodder; github.com/gpodder/gpodder/issues/1251
