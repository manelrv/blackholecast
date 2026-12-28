// swift-tools-version: 5.9
// Flutter plugin package (Swift Package Manager integration).
//
// BlackholeCastDSP is the pure-Swift DSP and BlackholeCastEngine the
// AVAudioEngine controller on top of it; their sources live in ../../dsp,
// which has its own Package.swift to run `swift test` on macOS, and are
// reached here through the symlinks Sources/BlackholeCastDSP and
// Sources/BlackholeCastEngine (and BlackholeCastObjC, the @try/@catch helper
// for the NSExceptions AVAudioEngine raises), so the plugin compiles the same files the
// tests cover. The plugin target itself is only the Pigeon adapter.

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
        .target(name: "BlackholeCastObjC"),
        .target(name: "BlackholeCastEngine", dependencies: ["BlackholeCastDSP", "BlackholeCastObjC"]),
        .target(
            name: "blackholecast_audio_engine",
            dependencies: [
                "BlackholeCastDSP",
                "BlackholeCastEngine",
                .product(name: "FlutterFramework", package: "FlutterFramework"),
            ],
            // Async calls into the adapter stay on the caller's actor (no
            // executor hop), which keeps commands in arrival order; see
            // NativeAudioEngine.
            swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]
        ),
    ]
)
