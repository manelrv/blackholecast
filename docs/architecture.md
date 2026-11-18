# BlackholeCast — Architecture (draft v0.1)

## Overview

```
┌──────────────────────── Flutter client (iOS, Android, later desktop) ───────────────────────┐
│ UI ─ state ─ domain                                                                           │
│  ├─ Feed engine: fetch + parse RSS / Podcasting 2.0, background refresh                       │
│  ├─ Player: background audio, media session, chapters, queue                                  │
│  ├─ Downloads: background transfers, storage limits                                           │
│  ├─ Local database (source of truth on the device)                                            │
│  └─ Sync client: pushes local changes, pulls remote changes                                   │
└──────────────────────────────────────────────┬──────────────────────────────────────────────┘
                                                │ HTTPS + JSON
                                  ┌─────────────▼─────────────┐
                                  │ Sync server (self-hostable)│
                                  │ auth (email code) · state  │
                                  │ Postgres or SQLite          │
                                  └────────────────────────────┘
External public APIs called by the client: Podcast Index, iTunes Search, podcast feeds.
```

Key principle: **the device works offline-first**. The local database is the source of truth; the server only stores and merges each user's state. In the MVP the server never fetches feeds — clients do.

## Client (D5, decided: Flutter)

Flutter is the only mature option that ships iOS, Android, macOS, Windows and Linux from one codebase with one UI.

| Concern | Candidate packages |
|---------|--------------------|
| Audio playback | `just_audio` |
| Background audio, lock screen, Android Auto (v1.1) | `audio_service` |
| Background downloads | `background_downloader` |
| Background feed refresh | `workmanager` (Android) / BGTaskScheduler via plugin (iOS) |
| Local database | `drift` (SQLite, typed queries, migrations) |
| RSS / XML parsing | `xml` (adopted: MIT, all platforms) + our own parser in `app/lib/data/feed` |
| HTTP | `http` (adopted) |
| State management | `flutter_riverpod` (adopted, no code generation) |
| CarPlay (v1.1) | `flutter_carplay` |
| i18n | Flutter `intl` / ARB files |

Native code is still needed for: Apple Watch / Wear OS companions (later), and any platform feature a plugin does not cover.

Package choices are proposals; validate each one (maintenance, platform coverage, licence) before adding it.

### Feed engine

`FeedParser` (`app/lib/data/feed/feed_parser.dart`) turns RSS 2.0 into `Podcast` / `Episode` (`app/lib/domain/podcast.dart`). It reads the iTunes, `content` and Podcasting 2.0 namespaces (`podcast:season`, `podcast:episode`, `podcast:transcript`, `podcast:chapters`), matched by namespace URI. It is lenient: items without an `http(s)` enclosure are skipped, a missing `guid` falls back to the enclosure URL, repeated guids keep the first item, invalid optional values become null. DTD entities are never expanded. `sortEpisodes` (`app/lib/domain/episode_order.dart`) orders episodes for S15: newest first for episodic podcasts, season and number for serial ones.

`FeedFetcher` (`app/lib/data/feed/feed_fetcher.dart`) downloads a feed with `package:http` and parses it with `FeedParser`. Every request sends the app's `User-Agent` (`BlackholeCast/<version>`). Only `http(s)` URLs are accepted. Private feeds use HTTP basic auth, from explicit credentials or URL userinfo (turned into an `Authorization` header and never kept in a request URL), or a token in the query string, sent unchanged. Redirects are followed manually, up to 5: `Authorization` is dropped when a redirect changes scheme, host or port (so never sent from https to http), and `movedTo` reports the final URL when every hop was permanent (301/308). Conditional GET uses `ETag` / `Last-Modified` and returns `FeedNotModified` on 304. Bodies are streamed and capped at 20 MiB, the whole fetch has a 30 s timeout, and the charset comes from `Content-Type`, then the XML declaration, then UTF-8. Failures are `FeedFetchException` with a kind (`invalidUrl`, `network`, `timeout`, `unauthorized`, `notFound`, `httpStatus`, `tooManyRedirects`, `tooLarge`, `notAFeed`); messages never contain credentials or URLs. `Podcast.feedUrl` is the URL the user subscribed with, minus userinfo.

When fetching feeds, send a specific `User-Agent` (e.g. `BlackholeCast/<version>`): some hosts reject generic or library-default agents.

Many feed hosts ignore conditional requests (e.g. they answer `Cache-Control: no-store` and always return 200), so background refresh (S13) must not rely on 304 alone: compare a hash of the body or the episode GUIDs before writing to the database.

### Local database

`AppDatabase` (`app/lib/data/database/`) is the drift database on the device, opened with `driftDatabase(name: 'blackholecast')` (`drift_flutter`: SQLite on iOS and Android, desktop later). Schema version 1:

| Table | Key | Holds |
|-------|-----|-------|
| `podcasts` | normalized feed URL | all `Podcast` fields except episodes, `added_at`, `removed` (tombstone), `updated_at`, `device_id` |
| `episodes` | feed URL + guid | all `Episode` fields, `feed_index` (position in the feed), transcripts as JSON text |
| `episode_states` | feed URL + guid | `position_ms`, `played`, `played_at`, `updated_at`, `device_id` |
| `settings` | key | key/value; holds `device_id` |

- Times are stored as UTC ISO-8601 text (`store_date_time_values_as_text` in `app/build.yaml`).
- Tombstones: unsubscribing sets `removed` and `updated_at` and keeps the podcast row, its episodes and every episode state; subscribing again clears the tombstone, keeps `added_at` and replaces the episode list. `watchSubscriptions` hides tombstoned rows. Rows are never deleted for sync purposes (see Sync model).
- `subscribe` fetches first, then upserts the podcast and replaces its episodes in one transaction, so a fetch error changes nothing.
- `device_id`: 128 random bits (`Random.secure`, 32 hex digits) created on first open and kept in `settings`; every local write of `podcasts` and `episode_states` stores it with `updated_at` (client clock, UTC).
- Listening state goes through `EpisodeStateRepository` in `domain/` (`get`, `savePosition`, `markPlayed`); `markPlayed` resets the position to 0 and sets `played_at`.
- Private feeds: a tokenized feed URL is the subscription's identity (the key of `podcasts`) and is stored as-is, because the feed cannot be refreshed without it. Explicit credentials (`FeedCredentials`: username and password) are not stored. Both move to keychain-backed storage when background refresh arrives; until then the stored URL is a known exposure on the device. The podcast and its episodes still load after a restart.
- `watchSubscriptions` orders by title with Dart case folding (`toLowerCase`) in code, not SQLite `lower()`, which ignores non-ASCII letters.
- Player: while an episode's saved state is being read, audio events of the previous source are ignored and the previous source is paused; `PlaybackState.loadId` lets the progress tracker tell a reload of the same episode from rebuffering.
- Generated code (`*.g.dart`) is committed. After editing `tables.dart`, run `dart run build_runner build --delete-conflicting-outputs` from `app/`.
- Schema export and migrations policy: `app/drift_schemas/` holds one JSON file per released schema version. Any change to the tables bumps `schemaVersion`, adds an `onUpgrade` step and a new export (`dart run drift_dev make-migrations`), and migration tests run old schema to new before release. Released schema files are never edited.

## Sync model

### Entities synced

| Entity | Key | Fields |
|--------|-----|--------|
| Subscription | normalized feed URL | title, added_at, removed flag, per-podcast settings |
| Episode state | feed URL + episode GUID | position_seconds, played, played_at |
| Queue | user | ordered list of episode keys |

### Protocol

1. Every local change is stored with `updated_at` (client clock, corrected by server time offset) and a `device_id`.
2. `POST /sync` sends changes since the last sync token and receives remote changes since that token.
3. Merge rule (S19): per item, the most recent `updated_at` wins. Deletions are tombstones, not row removal.
4. The queue syncs as a whole list (last writer wins) in the MVP.

Decided (D6): our protocol is our own, but its data model follows the **gpodder.net sync API** (used by AntennaPod, gPodder desktop, Kasts and the Nextcloud gPodder Sync app): subscription changes with timestamps, and episode actions (play with position, download, delete, new). gpodder does not cover the queue, per-podcast settings or lists, and uses username/password auth, so it is not our primary protocol. Later options:

- A gpodder-compatible adapter on our server, so existing gpodder clients can sync with it.
- A "Sync with Nextcloud / gpodder" option in our client, as an alternative to our server.

### Authentication (S17)

1. User enters an email → server sends a 6-digit code (valid 10 minutes, rate-limited).
2. Client exchanges code for a long-lived refresh token + short-lived access token.
3. Tokens stored in the platform keychain / keystore.

## Server (D6, decided: Go)

Requirements: easy to self-host (one binary or one container), small footprint, Postgres for the hosted service and SQLite for self-hosters, transactional email.

| Option | Pros | Cons |
|--------|------|------|
| Go + Postgres/SQLite | Single static binary, low memory, easy self-hosting | Models not shared with the client |
| Dart (Dart Frog / Serverpod) | Shares models and validation with Flutter | Smaller ecosystem, heavier self-host story for Serverpod |
| TypeScript (Hono/Fastify) + Postgres | Large ecosystem, fast to build | Node runtime to operate |

Decided: **Go**, for the self-hosting story (one static binary, small memory footprint, SQLite embedded or Postgres). The API contract is defined in OpenAPI and the Dart client models are generated from it, so models are not written twice by hand.

Worth a spike before building auth and admin by hand: **PocketBase** (a Go single binary with email OTP auth, database, REST API and admin UI, extensible in Go). Keep it only if its data model does not constrain the sync protocol.

## Platform targets

Minimum OS versions (decided): **iOS 16** and **Android 8.0 (API 26)**.

- iOS: `IPHONEOS_DEPLOYMENT_TARGET = 16.0` in `app/ios/Runner.xcodeproj`. If a plugin ever brings back a CocoaPods `Podfile`, set `platform :ios, '16.0'` there too.
- Android: `minSdk = 26` in `app/android/app/build.gradle.kts`.
- App identifier (iOS bundle id and Android `applicationId`): **`com.blackholecast.app`**. It cannot change once the app is published in a store.

## Repository layout

```
blackholecast/
  app/        Flutter client (ios, android); code layout in app/lib/README.md
  server/     Go sync server; API contract in server/api/openapi.yaml
  docs/       specs, architecture, research, decisions
```

Client layers (`app/lib/`), dependencies pointing inwards (`ui → state → domain ← data`):

| Folder | Holds |
|--------|-------|
| `app/` | Root widget, theme, routing, dependency wiring |
| `ui/` | Screens and widgets, by feature |
| `state/` | Controllers / providers between UI and domain |
| `domain/` | Entities, repository interfaces, pure logic |
| `data/feed`, `data/player`, `data/downloads`, `data/database`, `data/sync` | The client modules in the overview diagram |
| `l10n/` | ARB files (en, es, ca) and generated localizations |

Subscriptions go through the `PodcastRepository` interface in `domain/` (`watchSubscriptions`, `subscribe`, `unsubscribe`; keyed by the normalized feed URL). `data/database/` implements it on the local database (see Local database below). Riverpod providers in `state/` wire the database, the repositories, the feed fetcher and the HTTP client; widget tests override them with fakes.

Playback goes through the `EpisodePlayer` interface in `domain/` (`PlaybackState` stream, `play`, `pause`, `resume`, `seek`); `data/player/` implements it with `just_audio` (adopted for MVP playback). Background audio, the media session and lock-screen controls are described below ("Background audio"). The mini player and the player screen read the `playbackStateProvider` in `state/`; widget tests override `episodePlayerProvider` with a fake. Resume and save policy: `JustAudioEpisodePlayer` reads the episode's `EpisodeState` and starts at the saved position (from zero when the episode is played). `ListeningProgressTracker` (`data/player/`, created by `listeningProgressProvider` and disposed with the container) watches the `PlaybackState` stream and writes through `EpisodeStateRepository`: the position at most every 5 s of playback (driven by the reported position, not a timer), on pause, on seek, and for the previous episode when another starts; reaching the end calls `markPlayed` and nothing is saved for that play afterwards. An episode still loading is never saved, so a stored position is not overwritten by the unknown start. The podcast screen shows played and in-progress markers from `EpisodeStateRepository.watchPodcast`. Android allows cleartext traffic app-wide because many enclosures are plain http (a narrower `network_security_config` would break arbitrary http feeds and CDN redirects); revisit with a just_audio proxy or a per-domain policy later.

Playback settings, speed, skips and sleep timer (S6). `PlaybackSettings` (`domain/playback_settings.dart`: speed 0.5–3.0 in 0.1 steps, default 1.0; skip back 5/10/15/30/45/60 s, default 15; skip forward 10/15/30/45/60/90 s, default 30) is read and written through `PlaybackSettingsRepository` (`watch`, `setSpeed`, `setSkipBack`, `setSkipForward`). The drift implementation stores three keys (`playback_speed`, `skip_back_seconds`, `skip_forward_seconds`) in the existing `settings` key/value table: no schema change. A missing, unparsable or out-of-range stored value reads as its default; a skip value outside the options is rejected with `ArgumentError` and nothing is written; speed is clamped and rounded. The Settings screen (gear in the library app bar) edits the three values. Speed is global: `EpisodePlayer.setSpeed` (clamped, pitch preserved by just_audio) applies to the loaded episode at once and the player keeps it for every later `play`; `PlaybackState.speed` carries it and the media session reports it. `playbackSettingsSyncProvider` pushes the stored speed to the player on start and on every change; it is watched by `playbackStateProvider` and `episodeTapProvider`. The player screen buttons read the configured skips and label them with the seconds. `SleepTimer` (`domain/sleep_timer.dart`, `sleepTimerProvider`, disposed with the container) is off, a countdown (5/10/15/30/45/60 min, `now` injectable, a one-second ticker updates the remaining time) or end of episode. When it fires it pauses, flushes the listening position through the tracker and clears itself; end of episode fires when the player reports the episode completed and is cleared when a different episode loads. It is not persisted.

Background audio (`audio_service` 0.18.19, `audio_session` 0.2.4). `EpisodeAudioHandler` (`data/player/`, `BaseAudioHandler with SeekHandler`) wraps the same `EpisodePlayer`; there is no second player. It publishes the system `mediaItem` (id = enclosure URL, title, album = podcast title, artist = podcast author, art = episode image or podcast cover, duration) and `playbackState` (controls rewind, play/pause, fast-forward; system actions seek, seekBackward, seekForward; processing state idle / loading / ready / completed / error; position; speed = `PlaybackState.speed`) through the pure functions `mediaItemFor` and `playbackStateFor`. Commands: play = `resume` (ignored with nothing loaded), pause, seek, rewind and `skipToPrevious` = back by the configured interval (15 s by default), fastForward and `skipToNext` = ahead by the configured interval (30 s by default) (the headset next/previous buttons; clamped to `0..duration`; the handler reads `PlaybackSettingsRepository` at each skip), headset click = toggle (audio_service default), stop = pause and flush. The system progress bar has no buffered position because `PlaybackState` does not carry one.

Audio session policy (`AudioSessionController`, `data/player/`): `AudioSession.configure(AudioSessionConfiguration.speech())`; an interruption that begins pauses, and a transient one that ends resumes only if playback was running before; an interruption of unknown type never resumes; duck interruptions are ignored (the player has no volume control). The controller is the only owner of interruptions: the production `AudioPlayer` is built with `handleInterruptions: false`, so just_audio does not also pause, resume or duck. It remembers the load (`PlaybackState.loadId`) that the interruption paused and resumes only if that same load is still current and paused; an explicit play, a new load or an error forgets it, so a replacement episode the user paused is never resumed; `becomingNoisy` (headphones unplugged) pauses and cancels a pending resume. The streams are injected, so tests need no platform.

Position flush: `ListeningProgressTracker.flush()` saves the current position at once, under the tracker's usual guards (nothing for a loading or superseded episode, nothing after the episode completed or was marked played, nothing if that position is already saved). It runs when the app goes to `paused`, `hidden` or `detached` (`LifecycleFlush`, an `AppLifecycleListener` around the app in `BlackholeCastApp`; it does nothing if playback never started) and on handler `stop`. This removes the loss of up to 5 s of progress when the OS kills the app in the background.

Initialization: `main()` calls `bootstrapAudio()` (`app/bootstrap.dart`) before `runApp`. If `AudioService.init` or the session setup throws, the app still starts with foreground-only playback: the database, player and tracker already created are reused and the handler override is omitted (only a non-sensitive line is logged). The platform pieces are injectable for tests. It opens the database, builds the player and the tracker, runs `AudioService.init` (Android channel `com.blackholecast.app.playback`, named "Playback", an Android system string and the one documented exception to localized strings; `androidNotificationOngoing` and `androidStopForegroundOnPause` true; small icon `mipmap/ic_launcher`; rewind 15 s, fast-forward 30 s: only the platform's own defaults, the handler reads the live settings), configures the session, and returns `ProviderScope` overrides (`databaseProvider`, `episodeStateRepositoryProvider`, `episodePlayerProvider`, `listeningProgressProvider`, `audioHandlerProvider`; the settings repository comes from the overridden database) so the widgets share the handler's player. `audioHandlerProvider` has no default: widget tests never build a handler, open the real database or touch a platform channel.

Platform configuration (audio_service README "Android setup" and "iOS setup"): iOS `Info.plist` `UIBackgroundModes` = `audio`. Android manifest: `WAKE_LOCK`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `POST_NOTIFICATIONS`; the `com.ryanheise.audioservice.AudioService` service (`foregroundServiceType="mediaPlayback"`, `MediaBrowserService` intent filter); the `MediaButtonReceiver` receiver (`MEDIA_BUTTON`); `MainActivity` extends `AudioServiceActivity`. The app does not request `POST_NOTIFICATIONS`: media-session notifications are exempt on Android 13+, and on the Android 16 emulator the media controls appeared with the permission denied (checked 2026-11-18). Request it only when the app adds other notifications (e.g. new episodes, S13).

The client uses the `material_ui` / `cupertino_ui` packages (Flutter's Material and Cupertino libraries, published outside the SDK since Flutter 3.47).

Server layout: `cmd/blackholecast-server` (entry point), `internal/httpapi` (HTTP handlers), `api/openapi.yaml` (contract). Go module path is `blackholecast/server` for now; switch to the public import path when the repository is published.

## Open questions

- Hosting provider for the official service.
- PocketBase spike: adopt as the server base or build auth/admin directly in Go.
