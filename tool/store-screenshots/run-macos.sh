#!/usr/bin/env bash
# Takes the Mac App Store screenshots of one UI language (2880x1800, 16:10)
# and copies them to store/app-store/screenshots/<listing locale>/mac/.
#
#   tool/store-screenshots/run-macos.sh <en|es|ca>
#
# The app is built under its own bundle id (com.blackholecast.app.screenshots,
# ad-hoc signed), so it runs in its own sandbox container and never touches
# the installed BlackholeCast or its data (com.blackholecast.app). Its window
# is placed at 1440x900 pt on the built-in Retina display through the window
# frame autosave, passed as a launch argument (the NSArgumentDomain of
# UserDefaults), and each picture is the window alone (`screencapture -l`).
# Needs Xcode, Flutter, the demo content (generated on the first run, see
# run.sh), Python 3, the MacBook lid open and Screen Recording permission for
# the terminal. No Accessibility permission is needed.
set -euo pipefail

lang="${1:?usage: run-macos.sh <en|es|ca>}"
case "$lang" in
  en) listing=en-US ;;
  es) listing=es-ES ;;
  ca) listing=ca ;;
  *) echo "unknown language: $lang" >&2; exit 2 ;;
esac
want="2880 1800 "
bundle_id=com.blackholecast.app.screenshots

root="$(cd "$(dirname "$0")/../.." && pwd)"
demo="$root/tool/store-screenshots/demo"
app="$root/app/build/macos/Build/Products/Profile/BlackholeCast.app"

port="${PORT:-8765}"
base="http://localhost:$port"
if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $port is busy; free it or run with PORT=<other port>" >&2
  exit 1
fi

out="$(mktemp -d)"
cleanup() {
  kill "${server:-0}" 2>/dev/null || true
  pkill -P "${watcher:-0}" 2>/dev/null || true
  kill "${watcher:-0}" 2>/dev/null || true
  wait "${server:-}" "${watcher:-}" 2>/dev/null || true
  if [ -z "${keep_log:-}" ]; then rm -rf "$out"; fi
}
trap cleanup EXIT

swiftc -O -o "$out/macos_window" "$root/tool/store-screenshots/macos_window.swift"
frame="$("$out/macos_window" frame)"

if [ "$(cat "$demo/out/base.txt" 2>/dev/null)" != "$base" ]; then
  python3 "$demo/generate.py" --base "$base"
fi
python3 "$demo/serve.py" "$port" >/dev/null 2>&1 &
server=$!

# Own bundle id, ad-hoc signature: XCODE_XCCONFIG_FILE overrides the project's
# settings for this build only.
cat >"$out/screenshots.xcconfig" <<EOF
PRODUCT_BUNDLE_IDENTIFIER = $bundle_id
CODE_SIGN_IDENTITY = -
CODE_SIGN_STYLE = Manual
DEVELOPMENT_TEAM =
PROVISIONING_PROFILE_SPECIFIER =
EOF
export XCODE_XCCONFIG_FILE="$out/screenshots.xcconfig"

cd "$root/app"
defines=(--dart-define=SCREENSHOT_LOCALE="$lang" --dart-define=SCREENSHOT_BASE="$base")
# Build first and check the bundle id before anything launches.
flutter build macos --profile --target=integration_test/store_screenshots_test.dart \
  "${defines[@]}" >"$out/build.log" 2>&1 || { tail -40 "$out/build.log" >&2; exit 1; }
built_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
[ "$built_id" = "$bundle_id" ] || { echo "built bundle id is $built_id, want $bundle_id; not launching" >&2; exit 1; }

echo "Keep the mouse on the MacBook's built-in display and do not touch the app window until the run ends (about 2 minutes)."

# flutter drive does not exit when the test fails: watch the log, stop at the
# first failure and at 15 minutes at the latest.
log="$out/drive.log"
flutter drive --profile \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/store_screenshots_test.dart \
  -d macos \
  "--dart-entrypoint-args=-NSWindow Frame BlackholeCastMainWindow" \
  "--dart-entrypoint-args=$frame" \
  "${defines[@]}" >"$log" 2>&1 &
drive=$!
# Takes the app window whenever the test logs `SCREENSHOT <name>`; the test
# keeps the screen still for a few seconds.
(
  tail -n +1 -F "$log" 2>/dev/null | while read -r line; do
    case "$line" in
      *"SCREENSHOT "*)
        name="${line##*SCREENSHOT }"
        name="${name%%[[:space:]]*}"
        pid="$(pgrep -f "$app/Contents/MacOS/BlackholeCast" | head -n 1)"
        window="$("$out/macos_window" id "$pid")"
        screencapture -o -x -l "$window" "$out/$name.png"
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

dest="$root/store/app-store/screenshots/$listing/mac"
mkdir -p "$dest"
rm -f "$dest"/*.png
cp "$out"/*.png "$dest"/
count=0
for f in "$dest"/*.png; do
  size="$(sips -g pixelWidth -g pixelHeight "$f" | awk '/pixel/ {printf "%s ", $2}')"
  echo "$f: $size"
  [ "$size" = "$want" ] || { echo "unexpected size (want $want): was the window on the built-in display?" >&2; exit 1; }
  count=$((count + 1))
done
[ "$count" -eq 8 ] || { echo "expected 8 screenshots, got $count" >&2; exit 1; }
echo "The screenshots build has its own container: ~/Library/Containers/$bundle_id (delete it when done)."
