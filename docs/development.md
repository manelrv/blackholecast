# Development guide

Setup, build and check commands for BlackholeCast. For the rules of a contribution (DCO sign-off, clean-room, commit style) read [`CONTRIBUTING.md`](../CONTRIBUTING.md); for what the app does, [`product-spec.md`](product-spec.md); for how it is built, [`architecture.md`](architecture.md).

## Requirements

- **Flutter** (stable). CI pins the version in `.github/workflows/ci.yml` (`flutter-version`); use the same to reproduce CI.
- **Go**, the version in `server/go.mod`.
- `flutter doctor` must show no errors for the platforms you build.

### macOS and iOS (macOS host)

- Xcode with an iOS simulator runtime, and CocoaPods (`brew install cocoapods`).
- `brew install --cask flutter` installs Flutter; `brew install go` installs Go.
- Minimum OS: iOS 16, macOS 12.

### Android

- Android SDK (`brew install --cask android-commandlinetools`, optionally `android-studio`), JDK 17, then `flutter config --android-sdk ~/Library/Android/sdk` and `flutter doctor --android-licenses`.
- Minimum OS: Android 8.0 (API 26).

### Linux

- Build packages (Debian/Ubuntu names): `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev libmpv-dev`. Runtime: GTK 3, `libsecret-1-0`, `libmpv2`. Details: [`architecture.md`](architecture.md), Linux section.
- The first build needs network access (the `sqlite3` build hook downloads a prebuilt library).

### Windows

- Windows 11 (ARM64 or x64), Visual Studio 2022 Build Tools with the C++ desktop workload, the Windows 11 SDK and the ATL component for the target architecture. Details: [`architecture.md`](architecture.md), Windows section.

## App

```sh
cd app
flutter pub get        # also generates lib/l10n/generated from the ARB files
dart run build_runner build   # only after editing app/lib/data/database/tables.dart; *.g.dart are committed
flutter analyze
flutter test
flutter run            # pick a simulator, device or desktop target
```

Desktop builds: `flutter build macos --debug`, `flutter build linux --debug`, `flutter build windows --release`.

End-to-end smoke test on a simulator or device (needs network: subscribes to a real feed and plays an episode):

```sh
flutter test integration_test -d <device-id>   # list ids with: flutter devices
```

### Dart defines

The app reads `BLACKHOLECAST_API_URL` (our server; without it, search goes straight to Apple's iTunes Search) and `BLACKHOLECAST_APP_TOKEN` (the token the server requires on `/v1` requests) as `--dart-define` values. The maintainer keeps them in `app/dart_defines.dev.json` (development server) and `app/dart_defines.prod.json` (production, store builds); both are git-excluded, so they are not in a clone. To use your own, create a JSON file with those two keys and pass `--dart-define-from-file=<file>`. The token ships inside the app, so it is not a private secret, but never commit a real one.

### Run the app against a local server

With the server running (see Server), from `app/`:

```sh
flutter run --dart-define=BLACKHOLECAST_API_URL=http://<mac-ip>:8080
```

Use the computer's LAN address, not `localhost`, on a physical phone. If the server is unreachable or answers an error, the app falls back to iTunes.

### Run on a physical iPhone (free Apple ID works)

1. Xcode > Settings > Accounts: add your Apple ID.
2. Copy `app/ios/Flutter/Signing.xcconfig.example` to `app/ios/Flutter/Signing.xcconfig` (git-ignored) and set your team ID.
3. On the iPhone: connect by cable, trust the Mac, enable Settings > Privacy & Security > Developer Mode.
4. `flutter run -d <iphone-id>`; the first time, trust the developer in Settings > General > VPN & Device Management.

### Build checks without a device

```sh
flutter build ios --simulator --debug
flutter build apk --debug
```

### Strings

UI strings live in `app/lib/l10n/arb/` (`app_en.arb`, `app_es.arb`, `app_ca.arb`). Add every new key to all three files, with ICU plurals; `flutter pub get` or `flutter gen-l10n` regenerates the Dart code.

## Server

```sh
cd server
go test ./...
go run ./cmd/blackholecast-server            # listens on :8080
curl http://localhost:8080/health            # {"status":"ok"} (plus "commit" in a Docker build with SOURCE_COMMIT)
```

Listen address: `-addr` flag or `BLACKHOLECAST_ADDR` (default `:8080`). To run your own server for others, see [Run your own server](https://blackholecast.com/self-host/).

### Environment variables

Names only; set values in your environment, never in the repository. Without `DATABASE_URL` the server runs with accounts disabled.

| Variable | Purpose |
|----------|---------|
| `DATABASE_URL` | Postgres connection for the store |
| `BLACKHOLECAST_APP_TOKEN` | App token required on `/v1` requests (comma-separated list to rotate). Unset: every `/v1` request is allowed, development only |
| `LETTERMINT_API_TOKEN` or `RESEND_API_KEY` | Mail provider for sign-in codes (Lettermint wins when both are set) |
| `MAIL_FROM` | Sender address of those emails |
| `PODCASTINDEX_API_KEY`, `PODCASTINDEX_API_SECRET` | Podcast search (see below) |
| `BLACKHOLECAST_REVIEW_EMAIL`, `BLACKHOLECAST_REVIEW_CODE` | Fixed review account for store reviewers |
| `BLACKHOLECAST_TRUST_CF_CONNECTING_IP` | `true` behind Cloudflare, to read the client IP |

More variables (radio, share links, transcript limits, daily report, back office) are read in `server/cmd/blackholecast-server/`.

### Podcast search (`GET /v1/search/podcasts`)

The server proxies the [Podcast Index](https://api.podcastindex.org/) so its credentials never ship in the app. Set both variables to enable it; without them the endpoint answers `503 search_unavailable` and everything else keeps working:

```sh
export PODCASTINDEX_API_KEY=...        # your own key, from podcastindex.org
export PODCASTINDEX_API_SECRET=...
go run ./cmd/blackholecast-server
curl 'http://localhost:8080/v1/search/podcasts?q=batman&limit=5'
```

Queries are not logged. Answers are cached for 5 minutes and each client IP is limited to 30 search requests per minute (`429`).

### API contract and generated Dart models

API changes start in `server/api/openapi.yaml`. The Dart models are generated from it (models only, no HTTP clients) into `app/lib/data/api/generated/` and committed. After changing the contract, run from `app/`:

```sh
dart run swagger_parser                                  # reads ../server/api/openapi.yaml (config: swagger_parser.yaml)
dart run build_runner build --delete-conflicting-outputs # json_serializable parts
```

CI runs both and fails if the generated files differ from what is committed.

## Checks before you finish

- `flutter analyze` and `flutter test` in `app/`.
- `go test ./...` in `server/`.
- `tool/check_swift.sh` when the audio engine plugin changed (macOS only; CI does not run it).
- `flutter build macos --debug` in `app/` when macOS code or plugins changed (macOS only).

Enable the pre-push hook once per clone; it runs `tool/check_swift.sh` when a push may change the audio engine plugin:

```sh
git config core.hooksPath tool/git-hooks
```

## Continuous integration

- `ci.yml`: every pull request and push to `main`. A `changes` job decides what runs: pushes to `main` run everything; a pull request runs only the jobs its changed files can affect, so a docs-only PR runs nothing heavy. Jobs: generated code check, app format and analyze, app tests (2 shards), Linux build, Windows build, server (`gofmt`, `go vet`, `go test`, `govulncheck`), DCO sign-off (pull requests), and **CI result**, the single status to look at. It also runs `python3 .github/tests/test_ci.py`, which tests the filter logic.
- `deploy.yml`: after a passing CI run on `main`, requests a production deploy when `server/` or the deploy workflow changed since the commit production reports on `/health`, or when that comparison is uncertain. See `architecture.md`, Server deployment (production).
- `pages.yml`: publishes the website (`site/`) from `main`.
- `windows-msix.yml`: builds the Microsoft Store packages, by hand only.
- `flatpak.yml`, `flatpak-release.yml`: build the Linux Flatpak (on relevant changes or by hand) and attach release bundles on a version tag.
- `block-status.yml`: scheduled; publishes whether Spanish ISPs currently block the API addresses.

Caching never decides correctness: the codegen job always reruns the generators. Actions are pinned by commit SHA. Integration tests and store builds run locally or by hand.
