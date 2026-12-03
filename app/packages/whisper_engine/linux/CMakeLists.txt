# whisper_engine native library for Linux desktop (x86-64 and arm64):
# vendored whisper.cpp and ggml (CPU backend), the FFmpeg decoder and the C API
# of src/bhc_whisper.h. Flutter builds it as an FFI plugin and installs it in
# the bundle's lib/ directory.
cmake_minimum_required(VERSION 3.13)
set(PROJECT_NAME "whisper_engine")
project(${PROJECT_NAME} LANGUAGES C CXX)

set(ENGINE_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/..")
set(WCPP "${ENGINE_ROOT}/third_party/whisper.cpp")
include(${ENGINE_ROOT}/cmake/whisper_sources.cmake)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# The decoder uses the FFmpeg libraries libmpv already depends on (media_kit).
find_package(PkgConfig REQUIRED)
pkg_check_modules(FFMPEG REQUIRED IMPORTED_TARGET libavformat libavcodec libavutil libswresample)
find_package(Threads REQUIRED)

# One CPU baseline per architecture; bhc_engine_load refuses older CPUs instead
# of crashing with SIGILL. x86-64-v3 is AVX2 + FMA + F16C (Haswell, Zen 1 and
# newer); arm64 is the Android baseline (ARMv8.2-A with fp16 and dot product).
if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|AMD64|amd64)$")
  set(BHC_CPU_ARCH_SOURCES
    ${WCPP}/ggml/src/ggml-cpu/arch/x86/quants.c
    ${WCPP}/ggml/src/ggml-cpu/arch/x86/repack.cpp
  )
  set(BHC_CPU_FLAGS -march=x86-64-v3)
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(aarch64|arm64)$")
  set(BHC_CPU_ARCH_SOURCES
    ${WCPP}/ggml/src/ggml-cpu/arch/arm/quants.c
    ${WCPP}/ggml/src/ggml-cpu/arch/arm/repack.cpp
  )
  set(BHC_CPU_FLAGS -march=armv8.2-a+fp16+dotprod)
else()
  message(FATAL_ERROR "whisper_engine: unsupported CPU ${CMAKE_SYSTEM_PROCESSOR}")
endif()

add_library(whisper_engine SHARED
  ${ENGINE_ROOT}/src/bhc_engine.cpp
  ${ENGINE_ROOT}/src/bhc_decode_linux.cpp
  ${ENGINE_ROOT}/src/bhc_resample.c
  ${BHC_WHISPER_SOURCES}
  ${BHC_CPU_ARCH_SOURCES}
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

# The C API is annotated with default visibility (BHC_API); everything else is hidden.
target_compile_options(whisper_engine PRIVATE
  -O3 -fPIC -fvisibility=hidden -ffunction-sections -fdata-sections
  ${BHC_CPU_FLAGS}
  -w
)

target_link_libraries(whisper_engine PRIVATE PkgConfig::FFMPEG Threads::Threads m)
target_link_options(whisper_engine PRIVATE -Wl,--gc-sections)

set(whisper_engine_bundled_libraries
  $<TARGET_FILE:whisper_engine>
  PARENT_SCOPE
)
