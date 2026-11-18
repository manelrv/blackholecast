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
| RSS / XML parsing | `xml` + our own Podcasting 2.0 parser |
| HTTP | `dio` or `http` |
| State management | `riverpod` |
| CarPlay (v1.1) | `flutter_carplay` |
| i18n | Flutter `intl` / ARB files |

Native code is still needed for: Apple Watch / Wear OS companions (later), and any platform feature a plugin does not cover.

Package choices are proposals; validate each one (maintenance, platform coverage, licence) before adding it.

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

## Repository layout (proposal)

```
blackholecast/
  app/        Flutter client
  server/     sync server
  docs/       specs, architecture, research, decisions
```

## Open questions

- Hosting provider for the official service.
- PocketBase spike: adopt as the server base or build auth/admin directly in Go.
- Minimum OS versions (proposal: iOS 16+, Android 8+).
