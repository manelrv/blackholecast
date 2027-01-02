<p align="center">
  <img src="site/assets/apple-touch-icon.png" alt="BlackholeCast logo" width="120" height="120">
</p>

<h1 align="center">BlackholeCast</h1>

<p align="center">
  <strong>Listen to podcasts without anyone listening to you.</strong><br>
  An open-source podcast player with no ads, no trackers and transcription on your own device.
</p>

<p align="center">
  <a href="https://github.com/manelrv/blackholecast/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/manelrv/blackholecast/ci.yml?branch=main&label=CI"></a>
  <a href="app/LICENSE"><img alt="App licence: MPL-2.0" src="https://img.shields.io/badge/app-MPL--2.0-blue"></a>
  <a href="server/LICENSE"><img alt="Server licence: AGPL-3.0" src="https://img.shields.io/badge/server-AGPL--3.0-blue"></a>
  <img alt="Platforms: iOS, iPadOS, Android, macOS, Windows, Linux" src="https://img.shields.io/badge/platforms-iOS%20%C2%B7%20Android%20%C2%B7%20macOS%20%C2%B7%20Windows%20%C2%B7%20Linux-informational">
  <a href="https://ko-fi.com/blackholecast"><img alt="Support on Ko-fi" src="https://img.shields.io/badge/Support%20on-Ko--fi-FF5E5B?logo=ko-fi&logoColor=white"></a>
</p>

<p align="center">
  <a href="https://blackholecast.com">Website</a> ·
  <a href="#get-it">Get it</a> ·
  <a href="#features">Features</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="docs/development.md">Development guide</a> ·
  <a href="#support">Support</a>
</p>

<table align="center">
  <tr>
    <td><img src="site/assets/screens/en/home.webp" alt="Home" width="180"></td>
    <td><img src="site/assets/screens/en/player.webp" alt="Player" width="180"></td>
    <td><img src="site/assets/screens/en/transcript.webp" alt="Transcript" width="180"></td>
    <td><img src="site/assets/screens/en/library.webp" alt="Library" width="180"></td>
  </tr>
</table>

## Features

- **Private by design.** No ads, no third-party trackers, no analytics SDKs in the client.
- **Works without an account.** Your library lives on your device. An optional passwordless account (a one-time code by email) syncs subscriptions, positions, played state, queue and per-podcast settings between devices.
- **Open and self-hostable server.** The sync server is a small Go program under AGPL-3.0; see [Run your own server](https://blackholecast.com/self-host/).
- **Transcripts on your device.** Shows `podcast:transcript` from feeds and can transcribe episodes locally with Whisper, so audio never leaves your device.
- **Listen better.** Speed from 0.5× to 3×, silence trimming and voice boost, chapters, sleep timer, bookmarks with notes, Up Next queue, per-podcast settings.
- **Offline.** Manual and automatic downloads, background refresh and new-episode notifications (on mobile).
- **Bring your stuff.** Add any RSS feed, including private ones; import and export subscriptions as OPML; export all your data.
- **Live radio** next to your podcasts.
- **In the car and on the home screen.** Android Auto and CarPlay, plus home-screen widgets where the platform allows.
- **Everywhere.** One Flutter codebase for iOS, iPadOS, Android, macOS, Windows and Linux. In English, Spanish and Catalan.

## Get it

Version 1.0.0 is in store review, so the stores are not public yet. Until launch, join the public beta:

| Platform | How |
|----------|-----|
| iPhone, iPad and Mac | [TestFlight](https://testflight.apple.com/join/vKBy5XaR) |
| Android | Join the [testers group](https://groups.google.com/g/blackholecast-testers), then [opt in on Google Play](https://play.google.com/apps/testing/com.blackholecast.app) |
| Windows | At launch, in the Microsoft Store |
| Linux | At launch, as a Flatpak |

<!-- On launch day the private draft odd/marketing/launch-1.0/readme-downloads.md replaces this section with the store links. -->

More at [blackholecast.com](https://blackholecast.com).

## Privacy

There is no tracking in the app and no listening data leaves your device, apart from fetching the feeds and audio you ask for and, if you create an account, the state that syncs. Read the [privacy policy](https://blackholecast.com/privacy/).

## Build from source

You need [Flutter](https://docs.flutter.dev/get-started/install) (CI pins 3.50.4) for the app and Go (see `server/go.mod`) for the server. Platform toolchains and the full checklist are in the [development guide](docs/development.md).

```sh
git clone https://github.com/manelrv/blackholecast.git
cd blackholecast

# App
cd app
flutter pub get
flutter analyze
flutter test
flutter run                      # pick a simulator, device or desktop target

# Server
cd ../server
go test ./...
go run ./cmd/blackholecast-server   # listens on :8080
```

Minimum OS: iOS 16, Android 8 (API 26), macOS 12, Windows 11, Linux with GTK 3.

## Contributing

Contributions are welcome. Read [`CONTRIBUTING.md`](CONTRIBUTING.md) first: commits need a DCO sign-off (`git commit -s`), the product is defined in [`docs/product-spec.md`](docs/product-spec.md), and the clean-room rule applies (we never copy another product's code, text or design). More docs: [architecture](docs/architecture.md), [development guide](docs/development.md), [`AGENTS.md`](AGENTS.md) for AI coding agents.

## Support

BlackholeCast is free and built by one maintainer. You can [support it on Ko-fi](https://ko-fi.com/blackholecast).

## Licence and trademarks

The app (`app/`) is under [MPL-2.0](app/LICENSE) and the server (`server/`) under [AGPL-3.0](server/LICENSE); [`LICENSE.md`](LICENSE.md) has the full map. The name and logo are covered by [`TRADEMARKS.md`](TRADEMARKS.md).
