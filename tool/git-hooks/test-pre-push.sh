#!/usr/bin/env bash
# Tests tool/git-hooks/pre-push with real pushes to a scratch remote; the Swift
# check is a stub that prints SWIFT_CHECK and the content it tested.
set -euo pipefail
hook="$(cd "$(dirname "$0")" && pwd)/pre-push"
s="$(mktemp -d)"
trap 'rm -rf "$s"' EXIT
p=app/packages/blackholecast_audio_engine
fail() { echo "FAIL: $*" >&2; exit 1; }

git init -q --bare --initial-branch=main "$s/remote.git"
git clone -q "$s/remote.git" "$s/peer" 2>/dev/null
cd "$s/peer"
git config user.name Test
git config user.email test@example.invalid
mkdir -p "$p" tool
printf '#!/bin/sh\necho "SWIFT_CHECK $(cat "$(dirname "$0")/../%s/code")"\n' "$p" \
  > tool/check_swift.sh
chmod +x tool/check_swift.sh
echo stock > "$p/code"
git add .
git commit -qm base
git push -q origin main
git clone -q "$s/remote.git" "$s/client" 2>/dev/null
# Branches the client never fetches: one changes the plugin, one only docs.
for kind in plugin docs; do
  git switch -q -C "remote-$kind" main
  file=README
  [ "$kind" = plugin ] && file="$p/code"
  echo "remote-$kind" > "$file"
  git add "$file"
  git commit -qm "remote $kind"
  git push -q origin "remote-$kind"
done

cd "$s/client"
git config user.name Test
git config user.email test@example.invalid
# Outside the work tree, so switching branches never removes it.
mkdir -p "$s/hooks"
cp "$hook" "$s/hooks/pre-push"
git config core.hooksPath "$s/hooks"

push() { git push "$@" 2>&1; }
expect_check() { [[ "$1" == *SWIFT_CHECK* ]] || fail "$2: no check"; }
expect_none() { [[ "$1" != *SWIFT_CHECK* ]] || fail "$2: unexpected check"; }

# Force-push over a remote tip this clone lacks: unknown, always tested (R3-001).
for kind in plugin docs; do
  git cat-file -e "$(git ls-remote origin "refs/heads/remote-$kind" | cut -f1)^{commit}" \
    2>/dev/null && fail "remote-$kind tip should be missing locally"
  out="$(push --force origin "main:refs/heads/remote-$kind")"
  expect_check "$out" "force over unknown remote-$kind"
done

# New branch, docs only: no check. Plugin change: checked.
git switch -q -c docs-only main
echo docs > README && git add README && git commit -qm docs
expect_none "$(push origin docs-only)" "new docs branch"
git switch -q -c plugin-change main
echo changed > "$p/code" && git add . && git commit -qm plugin
out="$(push origin plugin-change)"
expect_check "$out" "new plugin branch"
# The pushed commit is tested, not the working tree.
[[ "$out" == *"SWIFT_CHECK changed"* ]] || fail "tested the wrong tree: $out"

# Fast-forward with an edit then a revert of the plugin: still checked.
echo temp > "$p/code" && git commit -qam "plugin edit"
echo changed > "$p/code" && git commit -qam "plugin revert"
expect_check "$(push origin plugin-change)" "edit then revert"
# Fast-forward, docs only: no check.
echo more >> README && git add README && git commit -qm docs2
expect_none "$(push origin plugin-change)" "fast-forward docs"

# Two refs at the same tip that needs the check: one check, push accepted.
git branch twin-a plugin-change && git branch twin-b plugin-change
echo twin > "$p/code" && git commit -qam "plugin twin" && git branch -f twin-a && git branch -f twin-b
out="$(push origin twin-a twin-b)" || fail "two refs at one tip rejected: $out"
expect_check "$out" "two refs at one tip"

# A force-push back to an ancestor that changes the plugin: checked.
git switch -q plugin-change
out="$(push --force origin "main:refs/heads/plugin-change")"
expect_check "$out" "rollback to an ancestor"

# A failing check rejects the push.
git switch -q -c broken main
printf '#!/bin/sh\nexit 27\n' > tool/check_swift.sh
echo broken > "$p/code" && git add . && git commit -qm broken
if out="$(push origin broken)"; then fail "a failing check did not reject the push: $out"; fi
git ls-remote --exit-code origin refs/heads/broken >/dev/null && fail "broken was pushed"

echo "pre-push hook: all cases pass"
