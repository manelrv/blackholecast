# blackholecast_audio_engine

Local Flutter plugin: the native audio engine that trims silence and boosts
voice (listen-better, S2/S3/S5). iOS now; macOS later from the same sources.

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
