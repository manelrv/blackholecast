# lib/ layout

Layers follow `docs/architecture.md`. Dependencies point inwards:
`ui → state → domain ← data`. `domain` imports nothing from the other layers.

| Folder | Holds |
|--------|-------|
| `app/` | Root widget, theme, routing, dependency wiring |
| `ui/` | Screens and widgets, grouped by feature (`ui/library/`, `ui/podcast/`…) |
| `state/` | Controllers / providers that connect UI to domain |
| `domain/` | Entities, value objects, repository interfaces, pure logic (sync merge rule) |
| `data/feed/` | Feed engine: fetch and parse RSS / Podcasting 2.0, background refresh |
| `data/library/` | Subscriptions store (in memory until `data/database/` exists) |
| `data/player/` | `just_audio` episode player (foreground only for now); later background audio, media session, chapters, queue |
| `data/downloads/` | Background transfers, storage limits |
| `data/database/` | Local database, the source of truth on the device |
| `data/sync/` | Sync client: push local changes, pull remote changes |
| `l10n/` | ARB files (`arb/`, en/es/ca) and generated localizations |

UI strings live only in `l10n/arb/`; every key needs en, es and ca (D7).
Run `flutter gen-l10n` (or `flutter pub get`) after editing ARB files.
