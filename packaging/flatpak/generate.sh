#!/usr/bin/env bash
# Regenerates the offline manifest (com.blackholecast.BlackholeCast.yml) and everything
# under generated/ from flatpak-flutter.yml and app/pubspec.lock. Needs network,
# git and python3 (3.9+). Run it after any change to app/pubspec.lock, the
# Flutter version or flatpak-flutter.yml, and commit the result.
#
# flatpak-flutter only reads git sources, so the generation copy of the input
# manifest points at the committed tree of this repository (HEAD); the result is
# switched back to the `dir` source of the input manifest. Commit pubspec.yaml
# and pubspec.lock before running it.
set -euo pipefail

FF_URL=https://github.com/TheAppgineer/flatpak-flutter.git
FF_COMMIT=e59a96fcb0fcf48fcd46e8134cae64c26fdc3290 # 0.15.0 (2026-06-11)

here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)

if ! git -C "$root" diff --quiet HEAD -- app/pubspec.yaml app/pubspec.lock; then
  echo "app/pubspec.yaml or app/pubspec.lock has uncommitted changes: commit them first" >&2
  exit 1
fi

work=$(mktemp -d)
echo "Working in $work (delete it when done)"
git clone -q "$FF_URL" "$work/ff"
git -C "$work/ff" checkout -q "$FF_COMMIT"
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install -q --no-cache-dir -r "$work/ff/requirements.txt" certifi
# python.org builds on macOS ship no CA certificates.
SSL_CERT_FILE=$("$work/venv/bin/python" -c 'import certifi; print(certifi.where())')
export SSL_CERT_FILE

mkdir "$work/gen"
# Replaces the tool's own sqlite3 entry (it knows other sqlite3 versions).
cp "$here/foreign.json" "$work/gen/"
"$work/venv/bin/python" - "$here/flatpak-flutter.yml" "$work/gen/flatpak-flutter.yml" \
  "$root" "$(git -C "$root" rev-parse HEAD)" <<'PY'
import sys, yaml
src, dst, root, head = sys.argv[1:]
m = yaml.safe_load(open(src))
mod = next(x for x in m['modules'] if x['name'] == 'blackholecast')
mod['sources'] = [
    {'type': 'git', 'url': f'file://{root}', 'commit': head},
    # Replaced by the SDK module of this tag; keep it equal to CI's flutter-version.
    {'type': 'git', 'url': 'https://github.com/flutter/flutter.git', 'tag': '3.50.4', 'dest': 'flutter'},
]
yaml.safe_dump(m, open(dst, 'w'), sort_keys=False)
PY

(cd "$work/gen" && "$work/venv/bin/python" "$work/ff/flatpak-flutter.py" \
  --app-module blackholecast flatpak-flutter.yml)

# Back to the `dir` source (and the metadata files) of the input manifest.
"$work/venv/bin/python" - "$here/flatpak-flutter.yml" "$work/gen/com.blackholecast.BlackholeCast.yml" <<'PY'
import sys, yaml
class Dumper(yaml.Dumper):
    def increase_indent(self, flow=False, *a, **k):
        return super().increase_indent(flow=flow, indentless=False)
src, out = sys.argv[1:]
inp = yaml.safe_load(open(src))
text = open(out).read()
header = ''.join(l for l in text.splitlines(True)[:10] if l.startswith('#') or l == '\n')
m = yaml.safe_load(text)
mod = next(x for x in m['modules'] if x['name'] == 'blackholecast')
mine = next(x for x in inp['modules'] if x['name'] == 'blackholecast')['sources']
gen = mod['sources']
assert gen[0]['type'] == 'git' and gen[0]['url'].startswith('file://'), gen[0]
mod['sources'] = mine + [s for s in gen[1:] if s not in mine]
with open(out, 'w') as f:
    f.write(header)
    yaml.dump(m, f, indent=2, sort_keys=False, Dumper=Dumper)
PY

cp "$work/gen/com.blackholecast.BlackholeCast.yml" "$here/"
# A fresh generated/: files of an earlier run (a dropped patch) must not stay.
rm -rf "$here/generated"
mkdir "$here/generated"
cp -R "$work/gen/generated/." "$here/generated/"
echo "Done: review the diff of packaging/flatpak and commit it."
