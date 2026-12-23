# BlackholeCast

Open-source podcast player for iOS, Android, macOS, Windows and Linux. No ads, no trackers, optional sync.

Status: project skeleton ready; MVP features not started.

- [Product spec](docs/product-spec.md): MVP scope and decisions
- [Architecture](docs/architecture.md): client, sync model, server, platform targets
- [Research](docs/research/pulsarcast-study.md): clean-room study of an existing app
- [AGENTS.md](AGENTS.md): rules for AI coding agents working on this repository

## Repository

| Path | Content |
|------|---------|
| `app/` | Flutter client (iOS 16+, Android 8.0 / API 26+) |
| `server/` | Go sync server; API contract in `server/api/openapi.yaml` |
| `docs/` | Spec, architecture, research |

## Requirements

macOS with:

- Flutter (stable) — `brew install --cask flutter`
- Xcode with an iOS simulator runtime, and CocoaPods — `brew install cocoapods`
- Android SDK — `brew install --cask android-commandlinetools` (and optionally `android-studio`), JDK 17, then `flutter config --android-sdk ~/Library/Android/sdk` and `flutter doctor --android-licenses`
- Go — `brew install go`

`flutter doctor` must show no errors for Xcode and the Android toolchain.

## App

```sh
cd app
flutter pub get        # also generates lib/l10n/generated from the ARB files
dart run build_runner build   # only after editing app/lib/data/database/tables.dart; *.g.dart are committed
flutter analyze
flutter test
flutter run            # pick an iOS simulator or Android device/emulator
```

End-to-end smoke test on a simulator or device (needs network: subscribes to a real feed and plays an episode):

```sh
flutter test integration_test -d <device-id>   # list ids with: flutter devices
```

Run on a physical iPhone (free Apple ID works):

1. Xcode > Settings > Accounts: add your Apple ID.
2. Copy `app/ios/Flutter/Signing.xcconfig.example` to `app/ios/Flutter/Signing.xcconfig` (git-ignored) and set your team ID.
3. On the iPhone: connect by cable, trust the Mac, enable Settings > Privacy & Security > Developer Mode.
4. `flutter run -d <iphone-id>`; the first time, trust the developer in Settings > General > VPN & Device Management.

Build checks without a device:

```sh
flutter build ios --simulator --debug
flutter build apk --debug
```

UI strings live in `app/lib/l10n/arb/` (`app_en.arb`, `app_es.arb`, `app_ca.arb`). Add every new key to all three files; `flutter pub get` or `flutter gen-l10n` regenerates the Dart code.

### Run the app against a local server

Search goes through our server when `BLACKHOLECAST_API_URL` is set (otherwise straight to Apple's iTunes Search, which needs no setup). With the server running (see Server), from `app/`:

```sh
flutter run --dart-define=BLACKHOLECAST_API_URL=http://<mac-ip>:8080
```

Use the Mac's LAN address, not `localhost`, on a physical phone. If the server is unreachable or answers an error, the app falls back to iTunes.

## Server

```sh
cd server
go test ./...
go run ./cmd/blackholecast-server            # listens on :8080
curl http://localhost:8080/health            # {"status":"ok"} (plus "commit" in a Docker build with SOURCE_COMMIT)
```

Listen address: `-addr` flag or `BLACKHOLECAST_ADDR` environment variable (default `:8080`).

### Podcast search (`GET /v1/search/podcasts`)

The server proxies the [Podcast Index](https://api.podcastindex.org/) so its credentials never ship in the app. Set both environment variables to enable it; without them the endpoint answers `503 search_unavailable` and everything else keeps working:

```sh
export PODCASTINDEX_API_KEY=...        # your own key, from podcastindex.org
export PODCASTINDEX_API_SECRET=...
# or: source a git-ignored file of your own that exports them
go run ./cmd/blackholecast-server
curl 'http://localhost:8080/v1/search/podcasts?q=batman&limit=5'
```

Never commit credentials. Queries are not logged. Answers are cached for 5 minutes and each client IP is limited to 30 search requests per minute (`429`).

### API contract and generated Dart models

API changes start in `server/api/openapi.yaml`. The Dart models are generated from it (models only, no HTTP clients) into `app/lib/data/api/generated/` and committed. After changing the contract, run from `app/`:

```sh
dart run swagger_parser                                  # reads ../server/api/openapi.yaml (config: swagger_parser.yaml)
dart run build_runner build --delete-conflicting-outputs # json_serializable parts
```

CI runs both and fails if the generated files differ from what is committed.

## Continuous integration

`.github/workflows/ci.yml` runs on every pull request and on pushes to `main`. `.github/workflows/deploy.yml` requests a production deploy after the CI run of a push to `main` passed, when `server/` or the deploy workflow changed since the commit that production's `/health` reports, and whenever that comparison is uncertain; an app-only or site-only merge skips the deploy only when the comparison from the running commit proves that no `server/` or deploy-workflow file changed (production behind an earlier server change, or an uncertain comparison, deploys). The first run after the change deploys (today's image reports no commit). Until the maintainer turns off Coolify's own auto-deploy webhook, that webhook can also deploy a merge without waiting for CI; see the cutover in `docs/architecture.md`, Server deployment (production).

A small `changes` job decides what runs:

- Pushes to `main` always run every job.
- Pull requests run only what their changed files (git diff against the PR base, read NUL-delimited so non-ASCII paths are matched; the base is taken from the merge checkout and fetched only if missing) can affect: the app jobs when `app/**`, `server/api/openapi.yaml` or `.github/workflows/**` change; the server job when `server/**` or `.github/workflows/**` change. A docs-only PR (for example README or `docs/`) runs nothing heavy.

Jobs:

- Generated code: `swagger_parser` API models and `build_runner`, then fails on modified or untracked files under `app/lib`.
- App format and analyze: `dart format` check, `flutter analyze`.
- App tests: `flutter test` split in 2 shards (`--total-shards 2 --shard-index 0|1`) running in parallel.
- Server (Go): `gofmt` check, `go vet`, `go test`, `govulncheck` (known vulnerabilities in the Go version or modules).
- CI result: always runs and fails if any job failed or was cancelled (skipped jobs count as success). Use it as the single status to look at.

The `changes` job also runs `python3 .github/tests/test_ci.py`, which tests the filter and CI result logic extracted from the workflow.

Caching: the Flutter SDK (`flutter-action`); `~/.pub-cache` (key `pub-<os>-<hash of app/pubspec.lock>`, shared by all app jobs); and `app/.dart_tool` with `build_runner` output, cached by the generated-code job only (key `codegen-<os>-<hash of pubspec.lock, build.yaml, swagger_parser.yaml, openapi.yaml, app/lib/data/database/**>`). Correctness never depends on caches: the codegen job always reruns the generators and the porcelain check. Go caching stays off until the server has a `go.sum`.

Integration tests and iOS/Android builds need a simulator or device and are run locally (see above). Actions are pinned by commit SHA.

## Licence

The app (`app/`) is under MPL-2.0 and the server (`server/`) under AGPL-3.0; see [`LICENSE.md`](LICENSE.md) for the full map. The name and logo are covered by [`TRADEMARKS.md`](TRADEMARKS.md). To contribute (commits need a DCO sign-off, `git commit -s`), read [`CONTRIBUTING.md`](CONTRIBUTING.md).
