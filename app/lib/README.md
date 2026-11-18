# lib/ layout

Layers follow `docs/architecture.md`. Dependencies point inwards:
`ui → state → domain ← data`. `domain` imports nothing from the other layers.

| Folder | Holds |
|--------|-------|
| `app/` | Root widget, theme, routing, dependency wiring |
| `ui/` | Screens and widgets, grouped by feature (`ui/library/`, `ui/podcast/`, `ui/player/`, `ui/settings/`…) |
| `state/` | Controllers / providers that connect UI to domain |
| `domain/` | Entities, value objects, repository interfaces, pure logic (sync merge rule, sleep timer) |
| `data/feed/` | Feed engine: fetch and parse RSS / Podcasting 2.0, background refresh |
| `data/player/` | `just_audio` episode player, `audio_service` handler (lock screen, notification, headset), audio-session policy, listening-progress tracker; later chapters, queue |
| `data/downloads/` | Background transfers, storage limits |
| `data/database/` | drift database (tables, generated `*.g.dart` committed), podcast and episode-state repositories; the source of truth on the device |
| `data/sync/` | Sync client: push local changes, pull remote changes |
| `l10n/` | ARB files (`arb/`, en/es/ca) and generated localizations |

UI strings live only in `l10n/arb/`; every key needs en, es and ca (D7).
Run `flutter gen-l10n` (or `flutter pub get`) after editing ARB files.

After editing `data/database/tables.dart` run `dart run build_runner build --delete-conflicting-outputs` and, when the schema version changes, `dart run drift_dev make-migrations` (schemas in `drift_schemas/`).
