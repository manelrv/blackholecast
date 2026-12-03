# whisper_engine native library for Windows desktop (ARM64 and x64):
# vendored whisper.cpp and ggml (CPU backend), the Media Foundation decoder and
# the C API of src/bhc_whisper.h. Flutter builds it as an FFI plugin and puts
# whisper_engine.dll next to the app's executable.
cmake_minimum_required(VERSION 3.14)
set(PROJECT_NAME "whisper_engine")
project(${PROJECT_NAME} LANGUAGES C CXX)

set(ENGINE_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/..")
set(WCPP "${ENGINE_ROOT}/third_party/whisper.cpp")
include(${ENGINE_ROOT}/cmake/whisper_sources.cmake)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# ggml is unusable without optimization, so Debug builds use the Release flags
# (the library has no debug experience worth a 50x slower transcription).
set(CMAKE_C_FLAGS_DEBUG "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_DEBUG "${CMAKE_CXX_FLAGS_RELEASE}")

# One CPU baseline per architecture; bhc_engine_load (and Bindings.open before
# the DLL is loaded) refuses older CPUs instead of crashing with an illegal
# instruction. x86-64-v3 is AVX2 + FMA + F16C + BMI2 (Haswell, Zen 1 and
# newer); ARM64 is the Android and Linux baseline (ARMv8.2-A with fp16 and dot
# product). The ggml CPU kernels only use those instructions when the compiler
# defines the GCC and Clang feature macros (__ARM_FEATURE_DOTPROD, __AVX2__...),
# and MSVC defines neither on ARM64, so the DLL is built with clang-cl
# ("C++ Clang tools for Windows" in the Visual Studio Build Tools).
# Ninja (a developer prompt) must already be using clang-cl; the Visual Studio
# generator selects the ClangCL toolset below and checks it is installed.
if(NOT CMAKE_CXX_COMPILER_ID STREQUAL "Clang" AND NOT CMAKE_GENERATOR MATCHES "Visual Studio")
  message(FATAL_ERROR "whisper_engine on Windows needs clang-cl (Visual Studio generator or Ninja with clang-cl)")
endif()

# The target architecture: the Visual Studio generator's platform (-A), else
# the system processor (a Ninja build in a developer prompt).
if(CMAKE_GENERATOR_PLATFORM)
  set(BHC_TARGET_ARCH "${CMAKE_GENERATOR_PLATFORM}")
else()
  set(BHC_TARGET_ARCH "${CMAKE_SYSTEM_PROCESSOR}")
endif()

if(BHC_TARGET_ARCH MATCHES "^(ARM64|arm64|aarch64)$")
  set(BHC_CPU_ARCH_SOURCES
    ${WCPP}/ggml/src/ggml-cpu/arch/arm/quants.c
    ${WCPP}/ggml/src/ggml-cpu/arch/arm/repack.cpp
  )
  set(BHC_CPU_FLAGS /clang:-march=armv8.2-a+fp16+dotprod)
elseif(BHC_TARGET_ARCH MATCHES "^(x64|X64|AMD64|x86_64)$")
  set(BHC_CPU_ARCH_SOURCES
    ${WCPP}/ggml/src/ggml-cpu/arch/x86/quants.c
    ${WCPP}/ggml/src/ggml-cpu/arch/x86/repack.cpp
  )
  set(BHC_CPU_FLAGS /clang:-march=x86-64-v3)
else()
  message(FATAL_ERROR "whisper_engine: unsupported Windows CPU ${BHC_TARGET_ARCH}")
endif()

add_library(whisper_engine SHARED
  ${ENGINE_ROOT}/src/bhc_engine.cpp
  ${ENGINE_ROOT}/src/bhc_decode_windows.cpp
  ${ENGINE_ROOT}/src/bhc_resample.c
  ${BHC_WHISPER_SOURCES}
  ${BHC_CPU_ARCH_SOURCES}
)

if(CMAKE_GENERATOR MATCHES "Visual Studio")
  # The ClangCL toolset is chosen per target below, so a Visual Studio without
  # "C++ Clang tools for Windows" configures fine (project() uses MSVC) and
  # only fails in the build with a MSBuild error about the platform toolset.
  # Check for it now: the component installs a ClangCL folder for each platform
  # under the instance's MSBuild\Microsoft\VC\<version>\Platforms.
  if(CMAKE_GENERATOR_INSTANCE AND CMAKE_VS_PLATFORM_NAME)
    file(GLOB BHC_CLANGCL_TOOLSET
      "${CMAKE_GENERATOR_INSTANCE}/MSBuild/Microsoft/VC/*/Platforms/${CMAKE_VS_PLATFORM_NAME}/PlatformToolsets/ClangCL/Toolset.props")
    if(NOT BHC_CLANGCL_TOOLSET)
      message(FATAL_ERROR
        "whisper_engine needs the ClangCL toolset, which this Visual Studio "
        "(${CMAKE_GENERATOR_INSTANCE}) does not have for ${CMAKE_VS_PLATFORM_NAME}. "
        "Install \"C++ Clang tools for Windows\" (Visual Studio Installer > "
        "Modify > Individual components, or the Build Tools workload option "
        "\"C++ Clang tools for Windows\"), then build again.")
    endif()
  endif()
  set_target_properties(whisper_engine PROPERTIES VS_PLATFORM_TOOLSET ClangCL)
endif()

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
  _CRT_SECURE_NO_WARNINGS
  _USE_MATH_DEFINES
  WIN32_LEAN_AND_MEAN
  NOMINMAX
  WHISPER_VERSION="1.9.6"
  NDEBUG
)

target_compile_options(whisper_engine PRIVATE
  /O2
  ${BHC_CPU_FLAGS}
  /w
)

# Media Foundation (decoder) and COM.
target_link_libraries(whisper_engine PRIVATE mfplat mfreadwrite mfuuid propsys ole32)

set(whisper_engine_bundled_libraries
  $<TARGET_FILE:whisper_engine>
  PARENT_SCOPE
)
