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
| `data/feed`, `data/library`, `data/player`, `data/downloads`, `data/database`, `data/sync` | The client modules in the overview diagram |
| `l10n/` | ARB files (en, es, ca) and generated localizations |

Subscriptions go through the `PodcastRepository` interface in `domain/` (`watchSubscriptions`, `subscribe`, `unsubscribe`; keyed by the normalized feed URL). Until `drift` arrives, `data/library/` provides an in-memory implementation, so subscriptions are lost when the app closes. Riverpod providers in `state/` wire the repository, the feed fetcher and the HTTP client; widget tests override them with fakes.

Playback goes through the `EpisodePlayer` interface in `domain/` (`PlaybackState` stream, `play`, `pause`, `resume`, `seek`); `data/player/` implements it with `just_audio` (adopted for MVP playback). It is foreground only for now: background audio, the media session and lock-screen controls come in a later slice. The mini player and the player screen read the `playbackStateProvider` in `state/`; widget tests override `episodePlayerProvider` with a fake. Android allows cleartext traffic app-wide because many enclosures are plain http (a narrower `network_security_config` would break arbitrary http feeds and CDN redirects); revisit with a just_audio proxy or a per-domain policy later.

The client uses the `material_ui` / `cupertino_ui` packages (Flutter's Material and Cupertino libraries, published outside the SDK since Flutter 3.47).

Server layout: `cmd/blackholecast-server` (entry point), `internal/httpapi` (HTTP handlers), `api/openapi.yaml` (contract). Go module path is `blackholecast/server` for now; switch to the public import path when the repository is published.

## Open questions

- Hosting provider for the official service.
- PocketBase spike: adopt as the server base or build auth/admin directly in Go.
