# Sources of whisper.cpp and the ggml CPU backend shared by the CMake builds
# (android/, linux/). The caller sets WCPP to third_party/whisper.cpp and adds
# the arch/ files of its CPU.
set(BHC_WHISPER_SOURCES
  ${WCPP}/src/whisper.cpp
  ${WCPP}/src/aneforge/whisper-aneforge.cpp
  ${WCPP}/ggml/src/ggml.c
  ${WCPP}/ggml/src/ggml.cpp
  ${WCPP}/ggml/src/ggml-alloc.c
  ${WCPP}/ggml/src/ggml-backend.cpp
  ${WCPP}/ggml/src/ggml-backend-meta.cpp
  ${WCPP}/ggml/src/ggml-backend-reg.cpp
  ${WCPP}/ggml/src/ggml-backend-dl.cpp
  ${WCPP}/ggml/src/ggml-opt.cpp
  ${WCPP}/ggml/src/ggml-quants.c
  ${WCPP}/ggml/src/ggml-threading.cpp
  ${WCPP}/ggml/src/gguf.cpp
  ${WCPP}/ggml/src/ggml-cpu/ggml-cpu.c
  ${WCPP}/ggml/src/ggml-cpu/ggml-cpu.cpp
  ${WCPP}/ggml/src/ggml-cpu/repack.cpp
  ${WCPP}/ggml/src/ggml-cpu/hbm.cpp
  ${WCPP}/ggml/src/ggml-cpu/quants.c
  ${WCPP}/ggml/src/ggml-cpu/traits.cpp
  ${WCPP}/ggml/src/ggml-cpu/amx/amx.cpp
  ${WCPP}/ggml/src/ggml-cpu/amx/mmq.cpp
  ${WCPP}/ggml/src/ggml-cpu/tiled/tiled.cpp
  ${WCPP}/ggml/src/ggml-cpu/tiled/tiled-kernel.cpp
  ${WCPP}/ggml/src/ggml-cpu/binary-ops.cpp
  ${WCPP}/ggml/src/ggml-cpu/unary-ops.cpp
  ${WCPP}/ggml/src/ggml-cpu/vec.cpp
  ${WCPP}/ggml/src/ggml-cpu/ops.cpp
  ${WCPP}/ggml/src/ggml-cpu/llamafile/sgemm.cpp
)
