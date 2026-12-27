# blackholecast_audio_engine

Local Flutter plugin: the native audio engine that trims silence and boosts
voice (listen-better, S2/S3/S5). iOS and macOS, from the same sources.

- `pigeons/messages.dart`: the API (commands, events) in **source time**.
- `lib/src/channel.dart`: Dart wrapper, `AudioEngineChannel`.
- `dsp/`: pure-Swift DSP (`SilenceDetector`, `KeepMap`, `Fade`,
  `TrimPlanner`, `CutIndex`), no UIKit or Flutter, and the AVAudioEngine
  controller on top of it (`BlackholeCastEngine`: AVFoundation only, tested
  by rendering offline). `swift test` in `dsp/` runs on macOS. The iOS plugin
  compiles the same files through the symlinks
  `ios/blackholecast_audio_engine/Sources/BlackholeCastDSP` and
  `.../BlackholeCastEngine`.
- `ios/blackholecast_audio_engine/`: Swift Package (Flutter SwiftPM plugin).
  The plugin target is only the Pigeon adapter over `AudioEngineController`.
- `macos/blackholecast_audio_engine/`: the same package for macOS. Its three
  source folders are symlinks: the two `dsp/Sources` ones as above, and the
  adapter folder of the iOS package (the adapter and `Messages.g.swift` pick
  `Flutter` or `FlutterMacOS` with `#if os(...)`). Nothing is duplicated, and
  the Pigeon output stays the one file under `ios/`.

## Regenerate the Pigeon output

After editing `pigeons/messages.dart`, from this directory:

```sh
flutter pub get
dart run pigeon --input pigeons/messages.dart
```

This rewrites `lib/src/messages.g.dart` and
`ios/blackholecast_audio_engine/Sources/blackholecast_audio_engine/Messages.g.swift`.
Commit both. CI ("Generated code is up to date") regenerates and fails when
they differ.

## DSP tests

```sh
cd dsp && swift test
```
