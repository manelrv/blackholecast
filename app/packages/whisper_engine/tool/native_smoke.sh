#!/usr/bin/env bash
# Builds the engine for the macOS host (Metal on) as a dylib in a temp directory
# and runs tool/native_smoke.dart against it. Not part of CI.
#
#   tool/native_smoke.sh <model.bin> <audio file> [silero-vad.bin]
#
# Set SMOKE_LANGUAGE (default "en") to the language of the audio.
# SMOKE_SCRIPT=tool/job_loop.dart runs the app-like multi-chunk job loop instead.
# BHC_WHISPER_LOG=1 prints whisper.cpp / ggml logs.
set -euo pipefail
model="${1:?model path}"; audio="${2:?audio path}"; vad="${3:-}"
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'find "$tmp" -mindepth 1 -delete; rmdir "$tmp"' EXIT

swift build -c release --package-path "$here/darwin/whisper_engine" --scratch-path "$tmp/build" >&2
lib="$tmp/libwhisper_engine.dylib"
clang++ -dynamiclib -arch "$(uname -m)" -o "$lib" \
  -Wl,-force_load,"$tmp/build/release/libwhisper-engine.a" \
  -framework Foundation -framework Metal -framework MetalKit \
  -framework AVFoundation -framework CoreMedia -lc++
cd "$here"
WHISPER_ENGINE_LIB="$lib" dart run "${SMOKE_SCRIPT:-tool/native_smoke.dart}" "$model" "$audio" ${vad:+"$vad"}
