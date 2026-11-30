// SwiftPM compiles every listed source for every architecture of a universal
// build, but the ggml-cpu arch/x86 files are only valid for one of them: this
// wrapper includes it for the matching architecture and is empty otherwise.
#if defined(__x86_64__)
#include "whisper_cpp/ggml/src/ggml-cpu/arch/x86/repack.cpp"
#endif
