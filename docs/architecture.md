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
| OPML file picking and sharing | `file_picker` (MIT) and `share_plus` (BSD-3), behind small interfaces in `domain/opml_files.dart` |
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

### OPML import and export (S3)

Subscriptions only; episode states travel through the gpodder layer later (D6).

- **Parser** (`app/lib/data/opml/opml_parser.dart`, pure Dart, `xml` package): `parseOpml(bytes)` returns `OpmlFeed`s (`domain/opml_feed.dart`) or throws `OpmlParseException` (`tooLarge`, `notOpml`). Reads OPML 1.0/2.0 with outlines nested to any depth; the feed URL is `xmlUrl`, else `url` (attribute names match case-insensitively); the title is `title`, else `text`, else the host; `type` is ignored when a feed URL exists. Only `http(s)` URLs with a host are kept, as written (tokens and userinfo are not touched); duplicates are dropped by `normalizeFeedUrl`, first wins. Tolerates UTF-8/UTF-16 byte order marks, an ISO-8859-1 / Windows-1252 declaration, blank space before the XML declaration, HTML-only entities (`&nbsp;`, `&eacute;`...), bare `&` and double-escaped titles. Entities declared in a DTD are never expanded. Limit: 5 MiB (`opmlMaxBytes`), checked before reading when the picker reports the size.
- **Exporter** (`app/lib/data/opml/opml_exporter.dart`, pure Dart): `buildOpml` writes OPML 2.0 with head title "BlackholeCast subscriptions" and an RFC 822 `dateCreated` in GMT, and one `type="rss"` outline per active subscription (`text`, `title`, `xmlUrl`, `htmlUrl` when known), sorted by title. Tombstoned subscriptions are not part of `watchSubscriptions`, so they are not exported. The file is shared as `blackholecast-subscriptions-YYYY-MM-DD.opml` through the system share sheet.
- **Privacy:** exported `xmlUrl`s are the stored feed URLs, so private feeds keep their tokens. The settings entry says so; users should share the file only with people and apps they trust.
- **Import controller** (`app/lib/state/opml_import_controller.dart`): preview selection (already subscribed podcasts are marked and cannot be selected), then up to 4 concurrent `PodcastRepository.subscribe` calls, progress "x of N", cancel (stops starting new subscribes; those in flight finish), a summary (added, already subscribed, failed with the `FeedFetchErrorKind` reason, not imported after a cancel) and retry of the failed ones. Each podcast is stored as soon as its subscribe completes, so leaving the screen or cancelling keeps what was imported. A failure that is not a `FeedFetchException` is reported as `network`.
- **Platform access:** `OpmlFilePicker` and `FileSharer` (`domain/opml_files.dart`) are implemented in `data/opml/platform_opml_files.dart` and provided by `opmlFilePickerProvider` / `fileSharerProvider`; tests override them with fakes. The picker accepts any file type because apps export OPML as `.opml`, `.xml` or `.txt`.

### Local database

`AppDatabase` (`app/lib/data/database/`) is the drift database on the device, opened with `driftDatabase(name: 'blackholecast')` (`drift_flutter`: SQLite on iOS and Android, desktop later). Schema version 3 (v1 had the first four tables; the queue came in v2, the downloads in v3):

| Table | Key | Holds |
|-------|-----|-------|
| `podcasts` | normalized feed URL | all `Podcast` fields except episodes, `added_at`, `removed` (tombstone), `updated_at`, `device_id` |
| `episodes` | feed URL + guid | all `Episode` fields, `feed_index` (position in the feed), transcripts as JSON text |
| `episode_states` | feed URL + guid | `position_ms`, `played`, `played_at`, `updated_at`, `device_id` |
| `settings` | key | key/value; holds `device_id`, the playback settings (speed, skips, `autoplay_queue`, `headset_buttons`) and the download options (`allow_mobile_data`, `delete_after_played`) |
| `queue_items` | feed URL + guid | the Up Next queue: `position` (0 first, always 0..n-1), `added_at`; no foreign key, because episodes are replaced on every subscribe |
| `queue_meta` | `id` (always 1) | the queue's last-writer-wins stamp: `updated_at`, `device_id`; absent until the first queue change |
| `downloads` | feed URL + guid | offline copies (S11): `local_path` (file name, relative), `bytes`, `total`, `state` (`queued`/`downloading`/`paused`/`downloaded`/`failed`), `error` (failure code), `created_at`, `completed_at`; no foreign key; no row means not downloaded |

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
- Migrations in use (v1 to v2, the queue; v2 to v3, the downloads). `AppDatabase.migration` is drift's step-by-step `stepByStep(from1To2: ...)` from the generated `app_database.steps.dart` (committed under `lib/`; `make-migrations` writes it, `build_runner` does not). Workflow for a schema change: edit `tables.dart`, bump `schemaVersion`, run `dart run build_runner build --delete-conflicting-outputs` and `dart run drift_dev make-migrations` (adds `drift_schemas/default/drift_schema_vN.json`, the `steps` file and the schema helpers in `test/drift/default/generated/`), fill in the new `fromNToN+1` step, extend `test/drift/default/migration_test.dart`. `from1To2` only creates `queue_items` and `queue_meta`; `from2To3` only creates `downloads`; the other tables are untouched. The tests open a database built at v1 (and at v2, with queue rows too) with rows in every table, migrate it through `AppDatabase`, and check each row and value, an empty queue or downloads table, and that a fresh install has exactly the v3 schema.
- Queue (S9, D9): the `QueueRepository` interface in `domain/` (`watch`, `playNext`, `addLast`, `move`, `remove`, `clear`, `takeFirst`) is implemented by `DriftQueueRepository`. `watch` joins `queue_items` with `episodes` and `podcasts` (inner joins) and emits `QueueEntry` (podcast fields without its episodes, plus the episode) in position order. Every write runs in one transaction that also renumbers positions 0..n-1 and stamps `queue_meta` (`updated_at` UTC, `device_id`); a call that changes nothing (clear of an empty queue, remove of an episode that is not queued, move to the same index, queuing an episode that is not stored) does not stamp. Adding an episode that is queued moves it. `move(old, new)` takes indexes of the list before and after the move and throws `RangeError`, changing nothing, outside the queue. Rows whose episode left the feed are hidden; the next write deletes them in its own transaction and, like any change, renumbers and stamps. `DriftPodcastRepository.unsubscribe` removes that podcast's queue rows and stamps, in the same transaction as the tombstone; the queue syncs as a whole list (see Sync model).

### Downloads (S11)

Offline copies of episodes, requested by the user one by one. Domain: `DownloadManager` (`domain/download_manager.dart`: `start`, `watchAll`, `watchPodcast`, `watchTotalBytes`, `get`, `enqueue`, `cancel`, `retry`, `delete`, `deletePodcast`, `deleteAll`; also `LocalEpisodeFiles.localPath`, which the player uses), `EpisodeDownload` with `DownloadStatus` (queued, downloading, paused = waiting for Wi-Fi, downloaded, failed) and `DownloadFailure` (`domain/download.dart`), and the `Downloader` engine interface (`domain/downloader.dart`). Data: `DriftDownloadManager` (`data/downloads/`) keeps the `downloads` table, the single source of truth for the UI, and drives a `Downloader`; `BackgroundDownloader` is the real one over `background_downloader` 9.6 (URLSession on iOS, WorkManager on Android: transfers continue in the background and survive restarts, at most 3 at a time through the native holding queue, `allowPause` so Android resumes past its 9-minute limit, 2 retries, the app User-Agent). Tests use `FakeDownloader` (`test/support/`).

- Storage: files live in `<application support>/downloads/` (private to the app, not visible to the user), named `<first 128 bits of SHA-256(feed URL, GUID) as hex>-<8 random hex digits>.<extension>`; the extension comes from the enclosure URL, else its MIME type, else `mp3` (players need it). Every attempt (first request, retry, restart with a new network policy, restart after the engine lost the task) gets its own random part, and the name without the extension is the attempt's task id: the row's `local_path` holds the current attempt, an engine report whose task id is not the row's current one is stale and is dropped (the stale task is cancelled and forgotten, its own file removed) and can never change or unlink what a later attempt wrote. Names from before attempts existed (hash only) are still valid. The table stores only the file name, because the container path can change between launches on iOS. A file is unlinked only if its stored name is a bare name of this hashed form (`isManagedFileName`: no directory part, so it cannot leave the downloads directory); a row with any other name is dropped without touching the disk, and the start-up sweep only deletes files of that form.
- All changes (engine reports, user commands, start-up reconciliation) run through one queue in the manager. Intent is persisted before anything native or on disk is touched: `cancel`/`delete`/`deletePodcast`/`deleteAll` delete the row first, then cancel the transfer, then unlink; a new attempt is written to the row before the old one is cancelled and the new one enqueued; a failure marks the row before the partial file is unlinked. A crash in between leaves a transfer or file without a row, which reconciliation removes. Progress is written at most once per percent. `enqueue` on a pending or downloaded episode does nothing; on a failed one it retries. `cancel` only affects pending transfers; `delete` removes any state with its file.
- Wi-Fi only (S5): requests carry `requiresWifi` unless `allow_mobile_data` is on (default off). The engine holds such a task until Wi-Fi is back; it reports "enqueued" and the manager shows `paused` (waiting for Wi-Fi) when fewer than 3 transfers are running (otherwise the task is just `queued` for a free slot). Changing the setting restarts every pending transfer with the new policy.
- Reconcile on start (`bootstrapAudio` calls `start` in the background, after listening to the engine's updates): downloads of a podcast that is unsubscribed (tombstoned) or not in the library are removed (an unsubscribe interrupted before its cleanup); a downloaded record whose file is missing is dropped (not downloaded); an engine task without a record is cancelled and a managed file without a record deleted; an unfinished record is updated from the engine's record (finished or failed while away), restarted as a new attempt if the engine's task was scheduled with another network policy than `allow_mobile_data` now asks for (a policy change interrupted before rescheduling), or, if the engine lost it, enqueued again from the stored episode (dropped if the episode is not stored).
- Playback (S6): `JustAudioEpisodePlayer` asks `LocalEpisodeFiles.localPath` after reading the saved position and plays the file with `setFilePath`; when the record says downloaded but the file is gone, the manager drops the record and the player streams; a file that cannot be opened also falls back to streaming. The load-generation guards apply to the lookup too. A refresh of the feed keeps the stored episode row of every episode that has a download (any state) even when the feed dropped it (`DriftPodcastRepository.subscribe`; kept rows go after the feed's own episodes in `feed_index` and are replaced by the feed's data if the episode comes back), so the offline copy stays playable from the podcast screen and the Downloads screen and a failed download can be retried; once the download is deleted the next refresh drops the row. No "no longer in the feed" marker is shown yet.
- Auto-delete (S7): `AutoDeleteEpisodeStateRepository` wraps the episode state repository (wired in `episodeStateRepositoryProvider` and `bootstrapAudio`), so every `markPlayed` (the tracker at the end of an episode, any manual mark) deletes that episode's download when `delete_after_played` is on (default); a failing delete never fails the mark. The file of the episode that is loaded or loading in the player is never unlinked: if the player holds it (it is the loaded episode and has not just finished and stopped), the deletion is deferred and runs when the player moves to another episode, has nothing loaded, or the episode finished and is not replayed, and only if it is still wanted (the episode still played, the switch still on). This covers a completion write that lands after the user replayed the episode. `DriftPodcastRepository.unsubscribe` calls `deletePodcast` after its transaction (files cannot join it; a failure there is ignored).
- UI (S8): `downloadsProvider`, `podcastDownloadsProvider(feedUrl)` and `downloadedBytesProvider` (in `state/providers.dart`) feed the widgets; they never touch the engine. `DownloadControl` (`ui/widgets/`) is the one button for an episode's state: download; an indeterminate ring (queued) or a progress ring (downloading) with a cross that cancels; a Wi-Fi-off icon (waiting for Wi-Fi) that cancels; a check with the size as its accessibility label (downloaded, no action); a refresh button (failed) with the localized reason (`DownloadFailure` to message) in the row's subtitle. The podcast screen shows it in every row, between the queue marker and the ⋮ menu, which gets "Delete download" when downloaded. The Downloads screen (download icon in the library app bar, `ui/downloads/`) lists the downloads grouped by podcast, podcasts with unfinished downloads first and then by title, unfinished rows first inside a podcast; it shows the space used by downloaded episodes (`formatBytes`: decimal units, number formatted for the locale), plays a row on tap (when its podcast and episode are still in the library), deletes by swipe or the row menu, and has "Delete all" behind a confirmation that counts every download; an episode that left the feed shows as such and can only be deleted. Settings has a Downloads section with the two switches. Widget tests override `downloadManagerProvider` (`pumpApp` does it with `FakeDownloadManager`), so no test opens the database or the engine.
- Platform config: none beyond `INTERNET` (already declared) and Kotlin 2.1+ on Android, and nothing on iOS (background URLSession needs no entitlement; iOS 16 minimum). No notifications are configured. Open risk (to verify on a device): `NSAllowsArbitraryLoadsForMedia` covers AVFoundation media loads, not `URLSession` transfers, so on iOS an enclosure served over plain http probably fails to download (it still streams); `ios_ats_test` forbids `NSAllowsArbitraryLoads`, so relaxing this is a decision for the maintainer.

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

### Podcast search

Product spec S1 (find podcasts by name) is served by `GET /v1/search/podcasts?q=&limit=` (contract in `server/api/openapi.yaml`).

- **Server proxy.** The Go server calls Podcast Index `search/byterm`, signing each request with `X-Auth-Key`, `X-Auth-Date` and `Authorization = sha1(key + secret + date)` (hex). The key and secret come from `PODCASTINDEX_API_KEY` / `PODCASTINDEX_API_SECRET`, never ship in the app and are never logged or returned. Without them the endpoint answers `503 search_unavailable` and the rest of the server runs. Results are mapped to our schema, entries without an http(s) feed URL are dropped and results are de-duplicated by feed URL. Upstream failure or a 10 s timeout answers `502 search_upstream_failed`. Redirects from Podcast Index are never followed (they could forward the credentials), and upstream failures are logged only as fixed categories (timeout, network, redirect, status, decode): transport error text can embed the query or key, so it is never kept. A response whose `status` is not true or whose `feeds` is missing or not a list is an upstream failure (502, never cached); only `feeds: []` with a true status is an empty result. A request canceled by the caller is not logged as an upstream failure and is not cached. Query strings are parsed strictly: malformed or repeated `q`/`limit` parameters answer 400.
- **Cache.** In memory, keyed by normalized query (trimmed, lower case, collapsed whitespace) and limit; 5 minute TTL, at most 500 entries (oldest evicted). Errors are not cached. It is lost on restart and not shared between instances; that is enough to save Podcast Index quota.
- **Rate limit.** Fixed window of 30 requests per minute per client IP (`429 rate_limited` with `Retry-After`), in memory with a bounded table. The key is the TCP peer address (IPv4 and IPv4-mapped IPv6 per address, other IPv6 per /64 prefix). When the table is full, expired entries are swept first (at most once per window), then an idle client from a bounded sample is evicted, so throttled clients are not reset by churn unless the whole sample is throttled; behind a reverse proxy it must be handled there (or trusted forwarding added deliberately), otherwise all clients share one budget.
- **Privacy (S21).** Search text is never logged, stored or put in error messages; the app does not store queries either.
- **Models.** Dart models for the API are generated from the OpenAPI file with swagger_parser + json_serializable (models only; the app keeps using `package:http` by hand for calls), committed, and checked in CI.
- **App search (S7–S10).** One screen, "Search or paste URL": text with a scheme, or shaped like `host.tld/path`, subscribes by feed URL as before; other text is searched after a 400 ms pause. `SearchRepository` (domain) has three implementations: `ServerSearchRepository` (our endpoint, response parsed with the generated models), `ItunesSearchRepository` (`https://itunes.apple.com/search?media=podcast&entity=podcast&term=&limit=`, no key; results without an http(s) `feedUrl` are dropped) and `FallbackSearchRepository`, which tries the server first and uses iTunes when the server is not configured, answers non-2xx other than 400 (5xx incl. `503 search_unavailable`, 429), times out (8 s), fails at the network level or returns a body that does not match the contract. A `400` is not a fallback case: the validation error is shown. Both clients send the app User-Agent. Queries and results are never stored. Tapping a result opens a preview (episodes read from the feed without subscribing) with a Subscribe button; results can also be subscribed directly and subscribed ones are marked.
- **`BLACKHOLECAST_API_URL`.** Base URL of our server, passed with `--dart-define=BLACKHOLECAST_API_URL=http://<host>:8080`; empty (the default) means no server and search uses iTunes only. iOS allows plain-http to local-network hosts for development through `NSAllowsLocalNetworking` (ATS); Android already allows cleartext.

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
| `data/feed`, `data/opml`, `data/player`, `data/downloads`, `data/database`, `data/sync` | The client modules in the overview diagram |
| `l10n/` | ARB files (en, es, ca) and generated localizations |

Subscriptions go through the `PodcastRepository` interface in `domain/` (`watchSubscriptions`, `subscribe`, `unsubscribe`; keyed by the normalized feed URL). `data/database/` implements it on the local database (see Local database below). Riverpod providers in `state/` wire the database, the repositories, the feed fetcher and the HTTP client; widget tests override them with fakes.

Playback goes through the `EpisodePlayer` interface in `domain/` (`PlaybackState` stream, `play`, `pause`, `resume`, `seek`); `data/player/` implements it with `just_audio` (adopted for MVP playback). Background audio, the media session and lock-screen controls are described below ("Background audio"). The mini player and the player screen read the `playbackStateProvider` in `state/`; widget tests override `episodePlayerProvider` with a fake. Resume and save policy: `JustAudioEpisodePlayer` reads the episode's `EpisodeState` and starts at the saved position (from zero when the episode is played). `ListeningProgressTracker` (`data/player/`, created by `listeningProgressProvider` and disposed with the container) watches the `PlaybackState` stream and writes through `EpisodeStateRepository`: the position at most every 5 s of playback (driven by the reported position, not a timer), on pause, on seek, and for the previous episode when another starts; reaching the end calls `markPlayed` and nothing is saved for that play afterwards. An episode still loading is never saved, so a stored position is not overwritten by the unknown start. The podcast screen shows played and in-progress markers from `EpisodeStateRepository.watchPodcast`. Android allows cleartext traffic app-wide because many enclosures are plain http (a narrower `network_security_config` would break arbitrary http feeds and CDN redirects); revisit with a just_audio proxy or a per-domain policy later.

Up Next queue playback (S9, D9). `QueueAdvancer` (`domain/queue_advancer.dart`, created once: by `bootstrapAudio` in the app, by `queueAdvancerProvider` otherwise; the handler and the widgets share it) is the only object that reacts to a completion. When the player reports the episode completed (the tracker marks it played), the advancer reads the settings and, if "Play next in queue automatically" is on (default), the sleep timer is not set to end of episode, and the player is still on that load, it takes the first queued episode (`takeFirst`) and plays it; with an empty queue playback just stays stopped. It handles each `PlaybackState.loadId` once. The end-of-episode sleep timer clears itself when it fires, so `SleepTimer.firedAtEndOfEpisode(loadId)` remembers it: the timer pauses and nothing advances. `playNow` (episode tap, queue row tap) removes the episode from the queue, if queued, and then plays it, and plays even if the queue cannot be written; the episode that was playing is never queued. `playNext` (the player's "Next episode" button, headset in "change episode" mode, the Android custom control) is `takeFirst` plus play, false when the queue is empty; if another episode started (or the advancer was disposed) while the dequeue was pending, the dequeued episode is not played but put back first in the queue (best effort) and it returns false, so a stale dequeue never replaces a newer load. The episode that plays now cannot be queued (S3): `queueNext` / `queueLast` (used by the episode menu) ignore it, and the podcast screen shows no queue menu for it. All of this goes through `EpisodePlayer.play`, so the load guards, tracker writes and flush behave as for any episode change. UI: the podcast screen rows have a ⋮ menu (also on long press) with "Play next" and "Add to end" and a marker on queued episodes; the Queue screen (from the player screen and the mini player) shows "Now playing" and the queue with a drag handle, swipe to remove with an undo snackbar (undo restores the position with `playNext` / `addLast` plus `move`) and a "Clear queue" confirmation; Settings has the autoplay switch and the headset buttons option.

Playback settings, speed, skips and sleep timer (S6). `PlaybackSettings` (`domain/playback_settings.dart`: speed 0.5–3.0 in 0.1 steps, default 1.0; skip back 5/10/15/30/45/60 s, default 15; skip forward 10/15/30/45/60/90 s, default 30) is read and written through `PlaybackSettingsRepository` (`watch`, `setSpeed`, `setSkipBack`, `setSkipForward`, `setAutoplayQueue`, `setHeadsetButtons`). The drift implementation stores five keys (`playback_speed`, `skip_back_seconds`, `skip_forward_seconds`, `autoplay_queue` = `true`/`false`, default true, and `headset_buttons` = `skip`/`episode`, default skip) in the existing `settings` key/value table: no schema change. An unparsable stored value reads as its default. A missing, unparsable or out-of-range stored value reads as its default; a skip value outside the options is rejected with `ArgumentError` and nothing is written; speed is clamped and rounded. The Settings screen (gear in the library app bar) edits the speed and skips and the two queue options. Speed is global: `EpisodePlayer.setSpeed` (clamped, pitch preserved by just_audio) applies to the loaded episode at once and the player keeps it for every later `play`; `PlaybackState.speed` carries it and the media session reports it. `playbackSettingsSyncProvider` pushes the stored speed to the player on start and on every change; it is watched by `playbackStateProvider` and `episodeTapProvider`. The player screen buttons read the configured skips and label them with the seconds. `SleepTimer` (`domain/sleep_timer.dart`, `sleepTimerProvider`, disposed with the container) is off, a countdown (5/10/15/30/45/60 min, `now` injectable, a one-second ticker updates the remaining time) or end of episode. When it fires it pauses, flushes the listening position through the tracker and clears itself; end of episode fires when the player reports the episode completed and is cleared when a different episode loads; it stops playback and the queue does not advance. It is not persisted.

Background audio (`audio_service` 0.18.19, `audio_session` 0.2.4). `EpisodeAudioHandler` (`data/player/`, `BaseAudioHandler with SeekHandler`) wraps the same `EpisodePlayer`; there is no second player. It publishes the system `mediaItem` (id = enclosure URL, title, album = podcast title, artist = podcast author, art = episode image or podcast cover, duration) and `playbackState` (controls rewind, play/pause, fast-forward; system actions seek, seekBackward, seekForward; processing state idle / loading / ready / completed / error; position; speed = `PlaybackState.speed`) through the pure functions `mediaItemFor` and `playbackStateFor`. Commands: play = `resume` (ignored with nothing loaded), pause, seek, rewind = back by the configured interval (15 s by default), fastForward = ahead by the configured interval (30 s by default) (clamped to `0..duration`; the handler reads `PlaybackSettingsRepository` at each skip), headset click = toggle (audio_service default), stop = pause and flush. Buttons (S7): every system next/previous command follows the "headset buttons" setting, read at each press: `click(MediaButton.next / previous)` (headset keys; on Android 8–12 the notification buttons also arrive this way as media-key intents) and `skipToNext` / `skipToPrevious` (car and transport controls on Android, which audio_service delivers without origin, so they cannot be told apart from the others). "Skip seconds" (default: next = fast-forward, previous = rewind, as before) or "change episode" (next = `QueueAdvancer.playNext`, nothing if the queue is empty; previous = seek to 0). The visible next control of the Android notification is separate: with `nextTrackControl` (on only on Android, `defaultTargetPlatform`) and a non-empty queue the controls get a custom control `nextEpisodeControl` after fast-forward (`MediaControl.custom`, action name `nextEpisode`, handled in `customAction`), which always plays the next queued episode whatever the setting (`QueueAdvancer.hasNextChanges` republishes the state; the compact view stays on the first three controls; it is not a system action). On iOS the control is left out and system actions are unchanged: the lock screen keeps ±seconds and gets no next-track command (to be checked on a real iPhone). The system progress bar has no buffered position because `PlaybackState` does not carry one.

Audio session policy (`AudioSessionController`, `data/player/`): `AudioSession.configure(AudioSessionConfiguration.speech())`; an interruption that begins pauses, and a transient one that ends resumes only if playback was running before; an interruption of unknown type never resumes; duck interruptions are ignored (the player has no volume control). The controller is the only owner of interruptions: the production `AudioPlayer` is built with `handleInterruptions: false`, so just_audio does not also pause, resume or duck. It remembers the load (`PlaybackState.loadId`) that the interruption paused and resumes only if that same load is still current and paused; an explicit play, a new load or an error forgets it, so a replacement episode the user paused is never resumed; `becomingNoisy` (headphones unplugged) pauses and cancels a pending resume. The streams are injected, so tests need no platform.

Position flush: `ListeningProgressTracker.flush()` saves the current position at once, under the tracker's usual guards (nothing for a loading or superseded episode, nothing after the episode completed or was marked played, nothing if that position is already saved). It runs when the app goes to `paused`, `hidden` or `detached` (`LifecycleFlush`, an `AppLifecycleListener` around the app in `BlackholeCastApp`; it does nothing if playback never started) and on handler `stop`. This removes the loss of up to 5 s of progress when the OS kills the app in the background.

Initialization: `main()` calls `bootstrapAudio()` (`app/bootstrap.dart`) before `runApp`. If `AudioService.init` or the session setup throws, the app still starts with foreground-only playback: the database, player and tracker already created are reused and the handler override is omitted (only a non-sensitive line is logged). The platform pieces are injectable for tests. It opens the database, builds the player, the tracker, the sleep timer and the queue advancer, runs `AudioService.init` (Android channel `com.blackholecast.app.playback`, named "Playback", an Android system string and the one documented exception to localized strings; `androidNotificationOngoing` and `androidStopForegroundOnPause` true; small icon `mipmap/ic_launcher`; rewind 15 s, fast-forward 30 s: only the platform's own defaults, the handler reads the live settings), configures the session, and returns `ProviderScope` overrides (`databaseProvider`, `episodeStateRepositoryProvider`, `episodePlayerProvider`, `listeningProgressProvider`, `queueRepositoryProvider`, `sleepTimerProvider`, `queueAdvancerProvider`, `audioHandlerProvider`; the settings repository comes from the overridden database) so the widgets share the handler's player. `audioHandlerProvider` has no default: widget tests never build a handler, open the real database or touch a platform channel.

Platform configuration (audio_service README "Android setup" and "iOS setup"): iOS `Info.plist` `UIBackgroundModes` = `audio`. Android manifest: `WAKE_LOCK`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `POST_NOTIFICATIONS`; the `com.ryanheise.audioservice.AudioService` service (`foregroundServiceType="mediaPlayback"`, `MediaBrowserService` intent filter); the `MediaButtonReceiver` receiver (`MEDIA_BUTTON`); `MainActivity` extends `AudioServiceActivity`. The app does not request `POST_NOTIFICATIONS`: media-session notifications are exempt on Android 13+, and on the Android 16 emulator the media controls appeared with the permission denied (checked 2026-11-18). Request it only when the app adds other notifications (e.g. new episodes, S13).

The client uses the `material_ui` / `cupertino_ui` packages (Flutter's Material and Cupertino libraries, published outside the SDK since Flutter 3.47).

Server layout: `cmd/blackholecast-server` (entry point), `internal/httpapi` (HTTP handlers), `api/openapi.yaml` (contract). Go module path is `blackholecast/server` for now; switch to the public import path when the repository is published.

## Open questions

- Hosting provider for the official service.
- Podcast Index API key: signups with free email providers (Gmail, Outlook…) are not accepted, so the key waits for a project-domain address (e.g. on blackholecast.com). Until then the server answers 503 and the app searches iTunes.
- Before the search endpoint is publicly hosted: Podcast Index's terms forbid re-exposing their API as a public service, so restrict `/v1/search/podcasts` to our app (e.g. an app token) on top of the existing rate limit and cache.
- Own search index (D10 future option): import Podcast Index's public data dumps into the server and search locally, removing the runtime dependency on their API and on iTunes. Cost: storage (several GB) and periodic refresh.
- PocketBase spike: adopt as the server base or build auth/admin directly in Go.
