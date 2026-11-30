// SwiftPM compiles every listed source for every architecture of a universal
// build, but the ggml-cpu arch/arm files are only valid for one of them: this
// wrapper includes it for the matching architecture and is empty otherwise.
#if defined(__aarch64__)
#include "whisper_cpp/ggml/src/ggml-cpu/arch/arm/repack.cpp"
#endif
