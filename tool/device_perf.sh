#!/usr/bin/env bash
# Runs the device performance test of Library (app/integration_test/
# perf_library_test.dart) in profile mode on a connected Android phone and
# prints the frame timings of each phase. Not part of CI.
#
#   tool/device_perf.sh [-y] <adb-device-id>
#
# The run installs a profile build with the app's package id over the installed
# app. If the installed app was signed with another key (a Play or release
# build), Flutter uninstalls it first, which erases ITS data on the phone; the
# test itself only uses its own database file and cover cache. Without -y the
# script asks before it starts.
#
# Env: PERF_FEEDS (default 200) and PERF_SCROLL_SECONDS (default 15) change the
# test's size. Result: app/build/perf_library.json.
set -euo pipefail

assume_yes=
if [ "${1:-}" = "-y" ]; then assume_yes=1; shift; fi
device="${1:?usage: tool/device_perf.sh [-y] <adb-device-id>}"

export PATH="$PATH:$HOME/Library/Android/sdk/platform-tools"
command -v adb >/dev/null || { echo "adb not found" >&2; exit 1; }
state="$(adb -s "$device" get-state 2>/dev/null || true)"
[ "$state" = "device" ] || { echo "$device is not a connected Android device (adb devices)" >&2; exit 1; }
qemu="$(adb -s "$device" shell getprop ro.kernel.qemu | tr -d '\r')$(adb -s "$device" shell getprop ro.boot.qemu | tr -d '\r')"
case "$device" in emulator-*) qemu=1 ;; esac
if [ -n "${qemu//0/}" ]; then
  echo "$device is an emulator: profile mode needs a physical device" >&2
  exit 1
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root/app"
[ -f dart_defines.dev.json ] || { echo "app/dart_defines.dev.json is missing" >&2; exit 1; }

if [ -z "$assume_yes" ]; then
  echo "This installs a profile build over the BlackholeCast app on $device;"
  echo "if the signing key differs, the installed app and its data are erased."
  read -r -p "Continue? [y/N] " answer
  [ "$answer" = "y" ] || { echo "aborted" >&2; exit 1; }
fi

defines=(--dart-define-from-file=dart_defines.dev.json)
[ -z "${PERF_FEEDS:-}" ] || defines+=(--dart-define=PERF_FEEDS="$PERF_FEEDS")
[ -z "${PERF_SCROLL_SECONDS:-}" ] || defines+=(--dart-define=PERF_SCROLL_SECONDS="$PERF_SCROLL_SECONDS")

rm -f build/perf_library.json
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
status=0
flutter drive --profile \
  --driver=test_driver/perf_library.dart \
  --target=integration_test/perf_library_test.dart \
  -d "$device" "${defines[@]}" 2>&1 | tee "$log" || status=$?

echo
echo "== Frame timings (build/raster p50/p90/p99/worst, % over 16 ms) =="
grep -E '^(flutter: )?PERF ' "$log" | sed 's/^flutter: //' || true
if [ "$status" -ne 0 ] || [ ! -f build/perf_library.json ]; then
  echo "run failed (exit $status); no report written" >&2
  exit "${status/#0/1}"
fi
echo "JSON: $root/app/build/perf_library.json"
