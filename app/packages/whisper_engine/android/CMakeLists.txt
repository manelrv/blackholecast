# whisper_engine native library for Android (arm64-v8a): vendored whisper.cpp
# and ggml (CPU backend), the MediaCodec decoder and the C API of
# src/bhc_whisper.h. Metal is Apple-only and is not built here.
cmake_minimum_required(VERSION 3.22)
project(whisper_engine_library LANGUAGES C CXX)

set(ENGINE_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/..")
set(WCPP "${ENGINE_ROOT}/third_party/whisper.cpp")
include(${ENGINE_ROOT}/cmake/whisper_sources.cmake)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# ARMv8.2-A with fp16 arithmetic and dot product: every Android phone with a
# Cortex-A75/A55 or newer core. Older cores (A53 only) are refused at load time
# (bhc_engine_load checks AT_HWCAP) instead of crashing with SIGILL.
set(BHC_ARM_ARCH "armv8.2-a+fp16+dotprod" CACHE STRING "-march for the ggml CPU backend")

add_library(whisper_engine SHARED
  ${ENGINE_ROOT}/src/bhc_engine.cpp
  ${ENGINE_ROOT}/src/bhc_decode_android.cpp
  ${ENGINE_ROOT}/src/bhc_resample.c
  ${BHC_WHISPER_SOURCES}
  ${WCPP}/ggml/src/ggml-cpu/arch/arm/quants.c
  ${WCPP}/ggml/src/ggml-cpu/arch/arm/repack.cpp
)

target_include_directories(whisper_engine PRIVATE
  ${ENGINE_ROOT}/src
  ${WCPP}/include
  ${WCPP}/src
  ${WCPP}/ggml/include
  ${WCPP}/ggml/src
  ${WCPP}/ggml/src/ggml-cpu
)

target_compile_definitions(whisper_engine PRIVATE
  GGML_USE_CPU
  GGML_USE_LLAMAFILE
  GGML_SCHED_MAX_COPIES=4
  _GNU_SOURCE
  WHISPER_VERSION="1.9.6"
  NDEBUG
)

target_compile_options(whisper_engine PRIVATE
  -O3 -fvisibility=hidden -ffunction-sections -fdata-sections
  -march=${BHC_ARM_ARCH}
  -w
)

# The C API is annotated with default visibility (BHC_API); everything else is hidden.
target_link_libraries(whisper_engine PRIVATE mediandk log android)
target_link_options(whisper_engine PRIVATE
  -Wl,--gc-sections
  # Android 15+ 16 KB page size
  -Wl,-z,max-page-size=16384
)
