# whisper_engine

On-device speech-to-text for BlackholeCast: whisper.cpp (pinned, vendored) behind a
small `dart:ffi` API, with platform audio decoders. Design, build details and
decoding parameters: `docs/architecture.md`, "On-device transcription engine"
(D34 in `docs/product-spec.md`).

| Path | What |
|------|------|
| `lib/` | Dart: `WhisperBackend` (interface), `NativeWhisperBackend` (FFI, worker isolates) |
| `src/` | C API (`bhc_whisper.h`), whisper.cpp binding, decoders (AVFoundation, MediaCodec, Media Foundation on Windows, system FFmpeg on Linux: local files in self-contained audio containers only, no playlists; a distro bundle is tied to the FFmpeg major it was built against), resampler |
| `darwin/whisper_engine/` | Swift Package Manager package for iOS and macOS (Metal) |
| `android/` | Gradle and CMake build (arm64-v8a) |
| `windows/` | CMake build for Windows (ARM64 and x64, CPU only, built with clang-cl, Media Foundation decoder). `Bindings.open()` checks `IsProcessorFeaturePresent` (AVX2 on x64, the dot product on ARM64) before loading `whisper_engine.dll` (`lib/src/cpu_baseline.dart`) |
| `linux/` | CMake build for Linux (x86_64 and arm64, CPU only; FFmpeg through pkg-config). `Bindings.open()` checks `/proc/cpuinfo` against the build's CPU baseline before loading the library (`lib/src/cpu_baseline.dart`) |
| `cmake/` | `whisper_sources.cmake`, the whisper.cpp source list shared by `android/` and `linux/` |
| `third_party/whisper.cpp/` | vendored whisper.cpp and ggml, with their MIT licence (`VENDORED.md`) |
| `darwin/.../metal_embed/` | generated: the Metal kernels embedded as assembly |
| `tool/` | `vendor_whisper_cpp.sh`, `embed_metal.py`, `native_smoke.sh`, `test_resampler.c` |

The app uses it through `TranscriptionEngine` (`app/lib/domain/transcription_engine.dart`).

## Native smoke test (macOS, not in CI)

```sh
tool/native_smoke.sh <ggml-model.bin> <audio.mp3|m4a|wav|ogg> [ggml-silero-vad.bin]
SMOKE_LANGUAGE=ca tool/native_smoke.sh ...   # language of the audio, default en
```

Builds the engine for the host with Metal into a temp directory and checks
decoding, transcription, chunk times, progress, cancel, errors and (optionally) VAD.

## Upgrading whisper.cpp

Clone the new tag, edit the tag, tag object and commit at the top of
`tool/vendor_whisper_cpp.sh`, run it with the checkout, then update the version in
`darwin/whisper_engine/Package.swift` (`WHISPER_VERSION`), `android/CMakeLists.txt`,
`third_party/whisper.cpp/VENDORED.md` (the script rewrites it) and the docs; rebuild
all three platforms and run the smoke test. If ggml's source list changed, update the
lists in `Package.swift` and `CMakeLists.txt`.
