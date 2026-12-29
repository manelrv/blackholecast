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
# frame autosave, written into that app's own preferences before the launch
# (the runner reads it with setFrameUsingName, which ignores launch arguments),
# while a small helper window holds the focus on the built-in display during
# the launch (AppKit places a restored frame on the focused screen, so without
# it the window opens on the display of the terminal), and each picture is the window alone (`screencapture -l`). The pictures are checked
# in a temp dir; the stored set is replaced only when all 8 are 2880x1800.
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
  if [ -n "${anchor:-}" ]; then kill "$anchor" 2>/dev/null || true; fi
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

# The runner restores its window with setFrameUsingName, which reads the saved
# preference, not the launch arguments. Seed it in the screenshots app's own
# preferences (the installed app's are another bundle id).
defaults delete "$bundle_id" "NSWindow Frame BlackholeCastMainWindow" 2>/dev/null || true
defaults write "$bundle_id" "NSWindow Frame BlackholeCastMainWindow" -string "$frame"

echo "Keep the MacBook lid open and do not touch the app window until the run ends (about 2 minutes)."

# flutter drive does not exit when the test fails: watch the log, stop at the
# first failure and at 15 minutes at the latest.
log="$out/drive.log"
"$out/macos_window" anchor &
anchor=$!
sleep 2
flutter drive --profile \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/store_screenshots_test.dart \
  -d macos \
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
  # Once the app window exists on the built-in display, the helper is not needed.
  if [ -n "$anchor" ]; then
    pid="$(pgrep -f "$app/Contents/MacOS/BlackholeCast" | head -n 1 || true)"
    if [ -n "$pid" ] && "$out/macos_window" id "$pid" >/dev/null 2>&1; then
      kill "$anchor" 2>/dev/null || true
      anchor=
    fi
  fi
  # Fail on the first wrong-sized picture instead of running to the end.
  if [ -s "$out/01-player.png" ]; then
    size="$(sips -g pixelWidth -g pixelHeight "$out/01-player.png" | awk '/pixel/ {printf "%s ", $2}')"
    if [ "$size" != "$want" ]; then
      kill "$drive" 2>/dev/null || true
      keep_log=1
      echo "01-player.png is $size, want $want: the window was not on the built-in display at 2x; stored screenshots left unchanged (log: $log)" >&2
      exit 1
    fi
  fi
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

# Check all 8 pictures before the stored set is touched.
count=0
for f in "$out"/*.png; do
  size="$(sips -g pixelWidth -g pixelHeight "$f" | awk '/pixel/ {printf "%s ", $2}')"
  echo "$(basename "$f"): $size"
  [ "$size" = "$want" ] || { echo "unexpected size (want $want): the window was not on the built-in display at 2x; stored screenshots left unchanged" >&2; exit 1; }
  count=$((count + 1))
done
[ "$count" -eq 8 ] || { echo "expected 8 screenshots, got $count; stored screenshots left unchanged" >&2; exit 1; }

dest="$root/store/app-store/screenshots/$listing/mac"
mkdir -p "$dest"
rm -f "$dest"/*.png
cp "$out"/*.png "$dest"/
echo "The screenshots build has its own container: ~/Library/Containers/$bundle_id (delete it when done)."
