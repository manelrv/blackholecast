#!/usr/bin/env bash
# Re-creates third_party/whisper.cpp (the minimal vendored subset of whisper.cpp
# and ggml) and the generated embedded Metal library from an upstream checkout.
#
#   git clone --depth 1 --branch v1.9.6 https://github.com/ggml-org/whisper.cpp /tmp/whisper.cpp-src
#   tool/vendor_whisper_cpp.sh /tmp/whisper.cpp-src
#
# The checkout must be the commit pinned in third_party/whisper.cpp/VENDORED.md
# (the script refuses anything else; to upgrade, edit TAG, TAG_OBJECT and COMMIT
# below, run the script, then update VENDORED.md and docs/architecture.md).
set -euo pipefail

TAG="v1.9.6"
TAG_OBJECT="00c1630c14fc8fc187aa4c5ae3975d81ac2e6517"
COMMIT="96ec4d9823e9d0211944172da35f9f29134af990"

repo="${1:?usage: vendor_whisper_cpp.sh <whisper.cpp checkout>}"
here="$(cd "$(dirname "$0")/.." && pwd)"
dst="$here/third_party/whisper.cpp"

actual="$(git -C "$repo" rev-parse HEAD)"
if [ "$actual" != "$COMMIT" ]; then
  echo "checkout is $actual, expected $COMMIT ($TAG)" >&2
  exit 1
fi

# Copy from the verified commit object, never from the working tree: local
# edits or untracked files in the checkout cannot reach the vendored copy.
src="$(mktemp -d)"
trap 'find "$src" -mindepth 1 -delete; rmdir "$src"' EXIT
git -C "$repo" archive "$COMMIT" LICENSE AUTHORS include src ggml | tar -x -C "$src"

# Replace only the previous vendored copy of the same tree.
if [ -d "$dst" ]; then
  find "$dst" -mindepth 1 -delete
fi
mkdir -p "$dst/include" "$dst/src" "$dst/ggml/include" "$dst/ggml/src"

cp "$src/LICENSE" "$dst/LICENSE"
cp "$src/AUTHORS" "$dst/AUTHORS"
cp "$src/include/whisper.h" "$dst/include/"
cp "$src/src/whisper.cpp" "$src/src/whisper-arch.h" "$src/src/whisper-logging.h" "$dst/src/"
# whisper.cpp includes this header unconditionally; the encoder it provides only runs
# when ANEFORGE_ENCODER is set in the environment, which the app never does.
mkdir -p "$dst/src/aneforge"
cp "$src/src/aneforge/whisper-aneforge.h" "$src/src/aneforge/whisper-aneforge.cpp" "$dst/src/aneforge/"

for h in ggml.h ggml-alloc.h ggml-backend.h ggml-cpp.h ggml-cpu.h ggml-metal.h ggml-opt.h gguf.h; do
  cp "$src/ggml/include/$h" "$dst/ggml/include/"
done

for f in ggml.c ggml.cpp ggml-alloc.c ggml-backend.cpp ggml-backend-meta.cpp \
         ggml-backend-reg.cpp ggml-backend-dl.cpp ggml-backend-dl.h \
         ggml-backend-impl.h ggml-common.h ggml-impl.h ggml-opt.cpp \
         ggml-quants.c ggml-quants.h ggml-threading.cpp ggml-threading.h \
         gguf.cpp ggml-feats.h; do
  cp "$src/ggml/src/$f" "$dst/ggml/src/"
done

# CPU backend: generic code plus the arm and x86 arch folders (the arch files
# compile to nothing on the other architecture).
mkdir -p "$dst/ggml/src/ggml-cpu/arch"
find "$src/ggml/src/ggml-cpu" -maxdepth 1 -type f -exec cp {} "$dst/ggml/src/ggml-cpu/" \;
for d in amx llamafile tiled; do
  cp -R "$src/ggml/src/ggml-cpu/$d" "$dst/ggml/src/ggml-cpu/$d"
done
for d in arm x86; do
  cp -R "$src/ggml/src/ggml-cpu/arch/$d" "$dst/ggml/src/ggml-cpu/arch/$d"
done
rm -f "$dst/ggml/src/ggml-cpu/CMakeLists.txt"

# Metal backend (Apple only), without its CMake file.
cp -R "$src/ggml/src/ggml-metal" "$dst/ggml/src/ggml-metal"
rm -f "$dst/ggml/src/ggml-metal/CMakeLists.txt"

# ggml-version.h is produced from ggml-version.h.in by upstream's CMake.
cat > "$dst/ggml/src/ggml-version.h" <<VER
// Written by tool/vendor_whisper_cpp.sh (upstream generates it with CMake).
#pragma once

#define GGML_VERSION "whisper.cpp-$TAG"
#define GGML_COMMIT  "$COMMIT"
VER

cat > "$dst/VENDORED.md" <<MD
# Vendored whisper.cpp

- Upstream: https://github.com/ggml-org/whisper.cpp
- Tag: \`$TAG\` (annotated tag object \`$TAG_OBJECT\`)
- Commit: \`$COMMIT\`
- Licence: MIT, see \`LICENSE\` (copyright The ggml authors); authors in \`AUTHORS\`.

Only what the engine needs is kept: \`include/whisper.h\`, \`src/whisper.cpp\`
(its two private headers and the small \`aneforge/\` stub it includes), the ggml core, the CPU backend (generic code,
\`arch/arm\`, \`arch/x86\`, \`amx\`, \`llamafile\`, \`tiled\`) and the Metal backend.
No other backend, example, test, binding or model is included. The files are
unmodified copies, except \`ggml/src/ggml-version.h\`, which the script writes
(upstream generates it with CMake).

Regenerate with \`tool/vendor_whisper_cpp.sh <checkout>\`; the embedded Metal
library (generated, under \`darwin/whisper_engine/Sources/whisper_engine/metal_embed/\`)
is rebuilt by \`tool/embed_metal.py\`, which the script calls.
MD

python3 -I "$here/tool/embed_metal.py" "$dst" "$here/darwin/whisper_engine/Sources/whisper_engine/metal_embed"
echo "vendored whisper.cpp $TAG ($COMMIT) into $dst"
