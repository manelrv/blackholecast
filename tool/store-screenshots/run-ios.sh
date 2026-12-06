#!/usr/bin/env bash
# Takes the App Store screenshots of one UI language on one iOS simulator and
# copies them to store/app-store/screenshots/<listing locale>/<iphone|ipad>/.
#
#   tool/store-screenshots/run-ios.sh <en|es|ca> <iphone|iphone-6.3|ipad>
#
# iphone     = simulator "iPhone 17 Pro Max" (6.9": 1320x2868),
# iphone-6.3 = simulator "iPhone 17 Pro" (6.3": 1206x2622; App Store Connect
#              asks for the medium Dynamic Island size),
# ipad   = simulator "iPad Pro 13-inch (M5)" (2064x2752).
# When several runtimes have a simulator of that name, the oldest runtime is used (its iPad status bar has no app name);
# SIMULATOR_UDID=<udid> picks another. Only simulators are ever touched, never
# a physical device. Needs Xcode, Flutter, the demo content (generated on the
# first run, about 2 minutes, see run.sh) and Python 3.
#
# The simulator reaches this computer at localhost (the app allows plain http
# to local hosts: NSAllowsLocalNetworking). `flutter drive` only supports debug
# builds on simulators; the test turns the debug ribbon off.
set -euo pipefail

lang="${1:?usage: run-ios.sh <en|es|ca> <iphone|iphone-6.3|ipad>}"
device="${2:?usage: run-ios.sh <en|es|ca> <iphone|iphone-6.3|ipad>}"
case "$lang" in
  en) listing=en-US ;;
  es) listing=es-ES ;;
  ca) listing=ca ;;
  *) echo "unknown language: $lang" >&2; exit 2 ;;
esac
case "$device" in
  iphone) name="iPhone 17 Pro Max"; want="1320 2868 " ;;
  iphone-6.3) name="iPhone 17 Pro"; want="1206 2622 " ;;
  ipad) name="iPad Pro 13-inch (M5)"; want="2064 2752 " ;;
  *) echo "unknown device: $device" >&2; exit 2 ;;
esac

root="$(cd "$(dirname "$0")/../.." && pwd)"
demo="$root/tool/store-screenshots/demo"

udid="${SIMULATOR_UDID:-$(xcrun simctl list devices available | grep -F "    $name (" | head -n 1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')}"
[ -n "$udid" ] || { echo "no simulator named \"$name\"" >&2; exit 1; }

port="${PORT:-8765}"
base="http://localhost:$port"
if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $port is busy; free it or run with PORT=<other port>" >&2
  exit 1
fi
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
  xcrun simctl status_bar "$udid" clear >/dev/null 2>&1 || true
  if [ -z "${keep_log:-}" ]; then rm -rf "$out"; fi
}
trap cleanup EXIT

xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi \
  --wifiMode active --wifiBars 3 --cellularMode notSupported \
  --batteryState charged --batteryLevel 100

cd "$root/app"
# flutter drive does not exit when the test fails: watch the log, stop at the
# first failure and at 15 minutes at the latest.
log="$out/drive.log"
flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/store_screenshots_test.dart \
  -d "$udid" \
  --dart-define=SCREENSHOT_LOCALE="$lang" \
  --dart-define=SCREENSHOT_BASE="$base" >"$log" 2>&1 &
drive=$!
# flutter drive does not forward the app's print output on iOS: read it from
# the simulator's log (Flutter prints to the system log in debug builds).
(
  xcrun simctl spawn "$udid" log stream --style compact \
    --predicate 'eventMessage CONTAINS "SCREENSHOT "' 2>/dev/null | while read -r line; do
    case "$line" in
      *"SCREENSHOT "*)
        name="${line##*SCREENSHOT }"
        name="${name%%[[:space:]]*}"
        # Ignore the log stream's own header line, which quotes the predicate.
        case "$name" in
          [0-9][0-9]-*) xcrun simctl io "$udid" screenshot --type=png "$out/$name.png" >/dev/null 2>&1 ;;
        esac
        ;;
    esac
  done
) &
watcher=$!
started=$SECONDS
while kill -0 "$drive" 2>/dev/null; do
  if grep -qE 'Test failed|\[E\]|Failure Details' "$log"; then
    kill "$drive" 2>/dev/null || true
    tail -50 "$log" >&2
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
[ "$status" -eq 0 ] || { tail -50 "$log" >&2; keep_log=1; echo "flutter drive failed ($status)" >&2; exit "$status"; }
rm -f "$log"

dest="$root/store/app-store/screenshots/$listing/$device"
mkdir -p "$dest"
rm -f "$dest"/*.png
cp "$out"/*.png "$dest"/
count=0
for f in "$dest"/*.png; do
  size="$(sips -g pixelWidth -g pixelHeight "$f" | awk '/pixel/ {printf "%s ", $2}')"
  echo "$f: $size"
  [ "$size" = "$want" ] || { echo "unexpected size (want $want)" >&2; exit 1; }
  count=$((count + 1))
done
[ "$count" -eq 8 ] || { echo "expected 8 screenshots, got $count" >&2; exit 1; }
