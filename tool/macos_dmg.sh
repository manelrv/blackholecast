#!/usr/bin/env bash
# Builds the macOS app and packages it as a Developer ID signed, hardened
# runtime, notarized and stapled DMG (the download outside the Mac App Store;
# D40 keeps the Mac App Store archive path separate, see docs/architecture.md).
#
#   tool/macos_dmg.sh
#
# Needs macOS with Xcode, Flutter, a "Developer ID Application" identity in the
# keychain, a notarytool keychain profile, and app/dart_defines.prod.json
# (git-excluded). Notarization uploads the app and the DMG to Apple.
#
# Env (defaults in brackets):
#   DEVELOPER_ID_IDENTITY  [Developer ID Application: Manel Romero i Vicente (CCSE48CEW3)]
#   NOTARY_PROFILE         [blackholecast-notary]  (xcrun notarytool store-credentials)
#
# Result: app/build/dmg/BlackholeCast-<version>-<build>.dmg. The Mac App Store
# build (app/build/store) is never touched.
set -euo pipefail

identity="${DEVELOPER_ID_IDENTITY:-Developer ID Application: Manel Romero i Vicente (CCSE48CEW3)}"
profile="${NOTARY_PROFILE:-blackholecast-notary}"

root="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$root/app"
out="$app_dir/build/dmg"
app="$out/derived/Build/Products/Release/BlackholeCast.app"
entitlements="$out/BlackholeCast.entitlements"

step() { printf '\n==> %s\n' "$*"; }

[ "$(uname -s)" = "Darwin" ] || { echo "macOS only" >&2; exit 1; }
[ -f "$app_dir/dart_defines.prod.json" ] || { echo "app/dart_defines.prod.json is missing" >&2; exit 1; }
security find-identity -v -p codesigning | grep -qF "\"$identity\"" ||
  { echo "signing identity not found in the keychain: $identity" >&2; exit 1; }

# Submits a file to the notary service and waits. On any status but Accepted it
# prints the log and fails.
notarize() {
  local file="$1" result id status
  result="$(xcrun notarytool submit "$file" --keychain-profile "$profile" --wait --output-format json)"
  id="$(printf '%s' "$result" | plutil -extract id raw -o - -)"
  status="$(printf '%s' "$result" | plutil -extract status raw -o - -)"
  echo "notarytool submission $id: $status ($(basename "$file"))"
  if [ "$status" != "Accepted" ]; then
    xcrun notarytool log "$id" --keychain-profile "$profile" >&2 || true
    exit 1
  fi
}

# The Release entitlements declare Associated Domains (universal links for
# share.blackholecast.com). That is a restricted entitlement: macOS only honours
# it with a provisioning profile embedded in the app, and kills a Developer ID
# app that claims it without one. The DMG app has no profile, so it is dropped
# here; share links open in the browser instead. The sandbox entitlements stay.
# The same entitlement is why `flutter build macos --release` cannot be used
# here: Xcode refuses it unless the build is signed with a development
# certificate. So Flutter only prepares the project and Xcode builds it with
# the stripped entitlements.
mkdir -p "$out"
rm -rf "$out/stage" "$out/BlackholeCast.zip" "$out/derived"
mkdir -p "$out/stage"
step "Prepare entitlements"
cp "$app_dir/macos/Runner/Release.entitlements" "$entitlements"
/usr/libexec/PlistBuddy -c "Delete :com.apple.developer.associated-domains" "$entitlements"
plutil -lint "$entitlements"

step "Build the release app"
(cd "$app_dir" && flutter build macos --config-only --release --dart-define-from-file=dart_defines.prod.json)
xcodebuild -workspace "$app_dir/macos/Runner.xcworkspace" -scheme Runner -configuration Release -quiet \
  -derivedDataPath "$out/derived" CODE_SIGN_ENTITLEMENTS="$entitlements" build
[ -d "$app" ] || { echo "build produced no app at $app" >&2; exit 1; }

# Inside-out: every nested bundle and Mach-O file is signed before the bundle
# that contains it, deepest path first. No --deep when signing.
step "Sign nested code"
nested="$(
  find "$app/Contents" \( -name '*.framework' -o -name '*.xpc' -o -name '*.app' -o -name '*.appex' \) -type d -print
  find "$app/Contents" -type f -print0 | xargs -0 file | grep -F 'Mach-O' | sed 's/ (for architecture [^)]*)//' | cut -d: -f1
)"
printf '%s\n' "$nested" | grep -v '^$' | sort -u | awk -F/ '{print NF " " $0}' | sort -rn | cut -d' ' -f2- |
  while IFS= read -r item; do
    echo "sign ${item#"$app/"}"
    codesign --force --sign "$identity" --options runtime --timestamp "$item"
  done

step "Sign the app"
codesign --force --sign "$identity" --options runtime --timestamp --entitlements "$entitlements" "$app"
codesign --verify --strict --deep --verbose=2 "$app"
codesign -d --entitlements - "$app" 2>&1 | grep -F 'com.apple.security' || true
codesign -dvv "$app" 2>&1 | grep -E 'Authority=Developer ID Application|flags=|TeamIdentifier'

step "Notarize and staple the app"
ditto -c -k --keepParent "$app" "$out/BlackholeCast.zip"
notarize "$out/BlackholeCast.zip"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl -a -t exec -vv "$app"

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")"
dmg="$out/BlackholeCast-$version-$build.dmg"
# Built under a temporary name and moved to $dmg only after notarization,
# stapling and Gatekeeper pass, so a rejected run never leaves an
# unvalidated DMG (or removes a good one) at the release path.
candidate="$out/.candidate-BlackholeCast-$version-$build.dmg"

step "Create the DMG"
rm -f "$candidate"
ditto "$app" "$out/stage/BlackholeCast.app"
ln -s /Applications "$out/stage/Applications"
hdiutil create -volname "BlackholeCast" -srcfolder "$out/stage" -ov -format UDZO "$candidate"
codesign --force --sign "$identity" --timestamp "$candidate"
codesign --verify --strict --verbose=2 "$candidate"

step "Notarize and staple the DMG"
notarize "$candidate"
xcrun stapler staple "$candidate"
xcrun stapler validate "$candidate"
spctl -a -t open --context context:primary-signature -vv "$candidate"

mv -f "$candidate" "$dmg"
rm -rf "$out/stage" "$out/BlackholeCast.zip"
step "Done"
ls -l "$dmg"
