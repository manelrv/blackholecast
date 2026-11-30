# Vendored whisper.cpp

- Upstream: https://github.com/ggml-org/whisper.cpp
- Tag: `v1.9.6` (annotated tag object `00c1630c14fc8fc187aa4c5ae3975d81ac2e6517`)
- Commit: `96ec4d9823e9d0211944172da35f9f29134af990`
- Licence: MIT, see `LICENSE` (copyright The ggml authors); authors in `AUTHORS`.

Only what the engine needs is kept: `include/whisper.h`, `src/whisper.cpp`
(its two private headers and the small `aneforge/` stub it includes), the ggml core, the CPU backend (generic code,
`arch/arm`, `arch/x86`, `amx`, `llamafile`, `tiled`) and the Metal backend.
No other backend, example, test, binding or model is included. The files are
unmodified copies, except `ggml/src/ggml-version.h`, which the script writes
(upstream generates it with CMake).

Regenerate with `tool/vendor_whisper_cpp.sh <checkout>`; the embedded Metal
library (generated, under `darwin/whisper_engine/Sources/whisper_engine/metal_embed/`)
is rebuilt by `tool/embed_metal.py`, which the script calls.
