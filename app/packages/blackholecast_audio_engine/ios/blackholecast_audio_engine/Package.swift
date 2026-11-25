// swift-tools-version: 5.9
// Flutter plugin package (Swift Package Manager integration).
//
// BlackholeCastDSP is the pure-Swift DSP; its sources live in ../../dsp, which
// has its own Package.swift to run `swift test` on macOS, and are reached here
// through the symlink Sources/BlackholeCastDSP, so the plugin compiles the
// same files the tests cover.

import PackageDescription

let package = Package(
    name: "blackholecast_audio_engine",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "blackholecast-audio-engine", targets: ["blackholecast_audio_engine"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(name: "BlackholeCastDSP"),
        .target(
            name: "blackholecast_audio_engine",
            dependencies: [
                "BlackholeCastDSP",
                .product(name: "FlutterFramework", package: "FlutterFramework"),
            ]
        ),
    ]
)
