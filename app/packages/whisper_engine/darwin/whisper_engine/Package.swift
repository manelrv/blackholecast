// swift-tools-version: 5.9
// Swift Package Manager integration of the whisper_engine FFI plugin (iOS and
// macOS share this package, `sharedDarwinSource`).
//
// One C-family target (C, C++, Objective-C, assembly), no Swift code: Dart
// reaches the C API in bhc_whisper.h through dart:ffi (DynamicLibrary.process()).
// The sources are symlinks:
//   whisper_cpp  -> ../../../../third_party/whisper.cpp   (vendored, see VENDORED.md)
//   bhc_*        -> ../../../../src/                       (shared with Android)
// metal_embed/ holds the generated embedded Metal library (tool/embed_metal.py):
// SwiftPM cannot run upstream's CMake step, and the Metal Toolchain (offline
// shader compiler) is not required this way; ggml-metal compiles the embedded
// source when the first model loads.

import PackageDescription

let cDefines: [CSetting] = [
    .define("GGML_USE_CPU"),
    .define("GGML_USE_METAL"),
    .define("GGML_METAL_EMBED_LIBRARY", to: "1"),
    .define("GGML_USE_LLAMAFILE"),
    .define("GGML_SCHED_MAX_COPIES", to: "4"),
    .define("_DARWIN_C_SOURCE"),
    .define("WHISPER_VERSION", to: "\"1.9.6\""),
    .define("NDEBUG", .when(configuration: .release)),
    .define("GGML_METAL_NDEBUG", .when(configuration: .release)),
]

let cxxDefines: [CXXSetting] = [
    .define("GGML_USE_CPU"),
    .define("GGML_USE_METAL"),
    .define("GGML_METAL_EMBED_LIBRARY", to: "1"),
    .define("GGML_USE_LLAMAFILE"),
    .define("GGML_SCHED_MAX_COPIES", to: "4"),
    .define("_DARWIN_C_SOURCE"),
    .define("WHISPER_VERSION", to: "\"1.9.6\""),
    .define("NDEBUG", .when(configuration: .release)),
    .define("GGML_METAL_NDEBUG", .when(configuration: .release)),
]

let includeDirs: [String] = [
    ".",
    "whisper_cpp/include",
    "whisper_cpp/src",
    "whisper_cpp/ggml/include",
    "whisper_cpp/ggml/src",
    "whisper_cpp/ggml/src/ggml-cpu",
    "whisper_cpp/ggml/src/ggml-metal",
]
let cSearchPaths: [CSetting] = includeDirs.map { CSetting.headerSearchPath($0) }
let cxxSearchPaths: [CXXSetting] = includeDirs.map { CXXSetting.headerSearchPath($0) }

let cFlags: [CSetting] = [
    .unsafeFlags(["-fno-objc-arc", "-Wno-everything"]),
    .unsafeFlags(["-O3"], .when(configuration: .release)),
]
let cxxFlags: [CXXSetting] = [
    .unsafeFlags(["-fno-objc-arc", "-Wno-everything"]),
    .unsafeFlags(["-O3"], .when(configuration: .release)),
]

let engineSources: [String] = [
                "bhc_engine.cpp",
                "bhc_decode_apple.m",
                "bhc_resample.c",
                "whisper_cpp/src/whisper.cpp",
    "whisper_cpp/src/aneforge/whisper-aneforge.cpp",
                "whisper_cpp/ggml/src/ggml.c",
                "whisper_cpp/ggml/src/ggml.cpp",
                "whisper_cpp/ggml/src/ggml-alloc.c",
                "whisper_cpp/ggml/src/ggml-backend.cpp",
                "whisper_cpp/ggml/src/ggml-backend-meta.cpp",
                "whisper_cpp/ggml/src/ggml-backend-reg.cpp",
                "whisper_cpp/ggml/src/ggml-backend-dl.cpp",
                "whisper_cpp/ggml/src/ggml-opt.cpp",
                "whisper_cpp/ggml/src/ggml-quants.c",
                "whisper_cpp/ggml/src/ggml-threading.cpp",
                "whisper_cpp/ggml/src/gguf.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/ggml-cpu.c",
                "whisper_cpp/ggml/src/ggml-cpu/ggml-cpu.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/repack.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/hbm.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/quants.c",
                "whisper_cpp/ggml/src/ggml-cpu/traits.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/amx/amx.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/amx/mmq.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/tiled/tiled.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/tiled/tiled-kernel.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/binary-ops.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/unary-ops.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/vec.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/ops.cpp",
                "whisper_cpp/ggml/src/ggml-cpu/llamafile/sgemm.cpp",
                "bhc_arch_arm_quants.c",
                "bhc_arch_arm_repack.cpp",
                "bhc_arch_x86_quants.c",
                "bhc_arch_x86_repack.cpp",
                "whisper_cpp/ggml/src/ggml-metal/ggml-metal.cpp",
                "whisper_cpp/ggml/src/ggml-metal/ggml-metal-device.m",
                "whisper_cpp/ggml/src/ggml-metal/ggml-metal-device.cpp",
                "whisper_cpp/ggml/src/ggml-metal/ggml-metal-common.cpp",
                "whisper_cpp/ggml/src/ggml-metal/ggml-metal-context.m",
                "whisper_cpp/ggml/src/ggml-metal/ggml-metal-fusion.cpp",
                "whisper_cpp/ggml/src/ggml-metal/ggml-metal-ops.cpp",
                "whisper_cpp/ggml/src/ggml-metal/ggml-metal-tuning.cpp",
                "metal_embed",
            ]

let package = Package(
    name: "whisper_engine",
    platforms: [
        .iOS("16.0"),
        .macOS("12.0"),
    ],
    products: [
        .library(name: "whisper-engine", targets: ["whisper_engine"])
    ],
    targets: [
        .target(
            name: "whisper_engine",
            exclude: [
                "whisper_cpp/ggml/src/ggml-cpu/arch",
                // Not built directly: the arch folders (bhc_arch_* wrappers pick the
                // right one per architecture) and the Metal kernel sources that
                // metal_embed/ replaces.
                "whisper_cpp/ggml/src/ggml-metal/kernels",
                "whisper_cpp/AUTHORS",
                "whisper_cpp/LICENSE",
                "whisper_cpp/VENDORED.md",
            ],
            sources: engineSources,
            publicHeadersPath: "include",
            cSettings: cDefines + cSearchPaths + cFlags,
            cxxSettings: cxxDefines + cxxSearchPaths + cxxFlags,
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
            ]
        )
    ],
    cLanguageStandard: .c11,
    cxxLanguageStandard: .cxx17
)
