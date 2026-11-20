# lib/ layout

Layers follow `docs/architecture.md`. Dependencies point inwards:
`ui → state → domain ← data`. `domain` imports nothing from the other layers.

| Folder | Holds |
|--------|-------|
| `app/` | Root widget, theme, routing, dependency wiring |
| `ui/` | Screens and widgets, grouped by feature (`ui/library/`, `ui/podcast/`, `ui/player/`, `ui/queue/`, `ui/downloads/`, `ui/settings/`…) |
| `state/` | Controllers / providers that connect UI to domain |
| `domain/` | Entities, value objects, repository interfaces, pure logic (sync merge rule, sleep timer, queue advancing) |
| `data/feed/` | Feed engine: fetch and parse RSS / Podcasting 2.0, background refresh |
| `data/opml/` | OPML import and export: parser, exporter, file picker and share sheet wrappers |
| `data/player/` | `just_audio` episode player, `audio_service` handler (lock screen, notification, headset), audio-session policy, listening-progress tracker; later chapters |
| `data/downloads/` | Episode downloads (S11): drift-backed `DownloadManager`, the `background_downloader` wrapper, file naming; `DriftAutoDownloader` (auto-downloads and the keep limit, S10-S12); storage limits later |
| `data/database/` | drift database (tables, generated `*.g.dart` and the migration `*.steps.dart` committed), podcast, episode-state, playback-settings and queue repositories; the source of truth on the device |
| `data/background/` | Background refresh (S8, S9): `workmanager` scheduler and isolate entry point, `flutter_local_notifications` notifier |
| `data/account/` | Optional account (S16-S20): `AccountApi` (auth and account routes), `AuthSession` (tokens, refresh, sign-in state), `SecureAccountTokenStore` (keychain), `ServerAccountRepository` |
| `data/credentials/` | Keychain: feed logins (`SecureCredentialStore`) and the shared `keychainStorage` options |
| `data/sync/` | Sync client: push local changes, pull remote changes |
| `l10n/` | ARB files (`arb/`, en/es/ca) and generated localizations |

UI strings live only in `l10n/arb/`; every key needs en, es and ca (D7).
Run `flutter gen-l10n` (or `flutter pub get`) after editing ARB files.

After editing `data/database/tables.dart` run `dart run build_runner build --delete-conflicting-outputs` and, when the schema version changes, `dart run drift_dev make-migrations` (schemas in `drift_schemas/`; it also writes `data/database/app_database.steps.dart` and the schema helpers in `test/drift/`, which are committed).
