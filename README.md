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

## Server

```sh
cd server
go test ./...
go run ./cmd/blackholecast-server            # listens on :8080
curl http://localhost:8080/health            # {"status":"ok"}
```

Listen address: `-addr` flag or `BLACKHOLECAST_ADDR` environment variable (default `:8080`).

API changes start in `server/api/openapi.yaml`.

## Continuous integration

`.github/workflows/ci.yml` runs on every pull request and on pushes to `main`:

- App: `flutter pub get`, generated code up to date (`build_runner`), `dart format` check, `flutter analyze`, `flutter test`.
- Server: `gofmt` check, `go vet`, `go test`.

Integration tests and iOS/Android builds need a simulator or device and are run locally (see above). Actions are pinned by commit SHA.

## License

Not chosen yet (decision D4 in the product spec).
