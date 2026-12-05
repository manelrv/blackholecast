#!/usr/bin/env bash
# Takes the Google Play phone screenshots of one UI language on the Android
# emulator and copies them to store/google-play/screenshots/<listing locale>/.
#
#   tool/store-screenshots/run.sh <en|es|ca>
#
# Needs a running Android emulator (the AVD bhc_api36: `emulator -avd bhc_api36`),
# the demo content (generated on the first run), Flutter, adb, and Python 3.
# It only ever talks to the emulator (ANDROID_SERIAL, default: the first
# emulator-* in `adb devices`), never to a physical phone.
set -euo pipefail

lang="${1:?usage: run.sh <en|es|ca>}"
case "$lang" in
  en) listing=en-US ;;
  es) listing=es-ES ;;
  ca) listing=ca ;;
  *) echo "unknown language: $lang" >&2; exit 2 ;;
esac

root="$(cd "$(dirname "$0")/../.." && pwd)"
demo="$root/tool/store-screenshots/demo"
export PATH="$PATH:$HOME/Library/Android/sdk/platform-tools"
serial="${ANDROID_SERIAL:-$(adb devices | awk '/^emulator-[0-9]+\tdevice/ {print $1; exit}')}"
[ -n "$serial" ] || { echo "no running emulator; start one: emulator -avd bhc_api36" >&2; exit 1; }
case "$serial" in emulator-*) ;; *) echo "$serial is not an emulator" >&2; exit 1 ;; esac
export ANDROID_SERIAL="$serial"
shot=(adb -s "$serial" shell)

# The emulator reaches this computer at 10.0.2.2. PORT (default 8765) must be free.
port="${PORT:-8765}"
base="http://10.0.2.2:$port"
if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $port is busy; free it or run with PORT=<other port>" >&2
  exit 1
fi

# Demo content: generated once (about two minutes), then reused while --base is the same.
if [ "$(cat "$demo/out/base.txt" 2>/dev/null)" != "$base" ]; then
  python3 "$demo/generate.py" --base "$base"
fi

python3 "$demo/serve.py" "$port" >/dev/null 2>&1 &
server=$!
out="$(mktemp -d)"

cleanup() {
  kill "$server" 2>/dev/null || true
  pkill -P "${watcher:-0}" 2>/dev/null || true
  kill "${watcher:-0}" 2>/dev/null || true
  wait "$server" "${watcher:-}" 2>/dev/null || true
  "${shot[@]}" am broadcast -a com.android.systemui.demo -e command exit >/dev/null 2>&1 || true
  "${shot[@]}" wm size reset >/dev/null 2>&1 || true
  if [ -z "${keep_log:-}" ]; then rm -rf "$out"; fi
}
trap cleanup EXIT

# 9:16 for Google Play: the AVD is 1080x2400.
"${shot[@]}" wm size 1080x1920

# Clean status bar: 9:41, full battery, Wi-Fi, no notifications.
"${shot[@]}" settings put global sysui_demo_allowed 1
demo_cmd() { "${shot[@]}" am broadcast -a com.android.systemui.demo "$@" >/dev/null; }
demo_cmd -e command enter
demo_cmd -e command clock -e hhmm 0941
demo_cmd -e command network -e wifi show -e level 4 -e fully true -e mobile hide
demo_cmd -e command battery -e level 100 -e plugged false
demo_cmd -e command notifications -e visible false
demo_cmd -e command status -e volume hide -e bluetooth hide

cd "$root/app"
# flutter drive does not exit when the test fails (the driver keeps waiting),
# so its output goes to a log that is watched: the run stops at the first
# failure, and at 15 minutes at the latest.
log="$out/drive.log"
flutter drive --profile \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/store_screenshots_test.dart \
  -d "$serial" \
  --dart-define=SCREENSHOT_LOCALE="$lang" \
  --dart-define=SCREENSHOT_BASE="$base" >"$log" 2>&1 &
drive=$!
# Takes the real screen (status bar in demo mode included) whenever the test
# logs `SCREENSHOT <name>`; the test keeps the screen still for a few seconds.
(
  tail -n +1 -F "$log" 2>/dev/null | while read -r line; do
    case "$line" in
      *"SCREENSHOT "*)
        name="${line##*SCREENSHOT }"
        adb -s "$serial" exec-out screencap -p >"$out/$name.png"
        ;;
    esac
  done
) &
watcher=$!
started=$SECONDS
while kill -0 "$drive" 2>/dev/null; do
  if grep -qE 'Test failed|\[E\]' "$log"; then
    kill "$drive" 2>/dev/null || true
    grep '^I/flutter' "$log" | tail -50 >&2
    echo "the screenshot test failed; full log: $log (kept)" >&2
    keep_log=1
    exit 1
  fi
  if [ $((SECONDS - started)) -gt 900 ]; then
    kill "$drive" 2>/dev/null || true
    tail -40 "$log" >&2
    echo "flutter drive took over 15 minutes; stopped" >&2
    keep_log=1
    exit 1
  fi
  sleep 2
done
status=0
wait "$drive" || status=$?
[ "$status" -eq 0 ] || { grep '^I/flutter' "$log" | tail -50 >&2; keep_log=1; echo "flutter drive failed ($status)" >&2; exit "$status"; }
rm -f "$log"

dest="$root/store/google-play/screenshots/$listing"
mkdir -p "$dest"
rm -f "$dest"/*.png
cp "$out"/*.png "$dest"/
for f in "$dest"/*.png; do
  size="$(sips -g pixelWidth -g pixelHeight "$f" | awk '/pixel/ {printf "%s ", $2}')"
  echo "$f: $size"
  [ "$size" = "1080 1920 " ] || { echo "unexpected size" >&2; exit 1; }
done
