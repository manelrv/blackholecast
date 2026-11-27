#!/usr/bin/env bash
# Pure-Swift DSP tests of the audio engine plugin (silence detector, keep map,
# fades). They need macOS, so CI (Linux self-hosted runner) does not run them:
# run this before merging any change under app/packages/blackholecast_audio_engine.
set -euo pipefail
cd "$(dirname "$0")/../app/packages/blackholecast_audio_engine/dsp"
swift test
