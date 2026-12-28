// swift-tools-version: 5.9
// Flutter plugin package for macOS (Swift Package Manager integration).
//
// The same sources as the iOS package, shared through symlinks (nothing is
// copied): Sources/BlackholeCastDSP, Sources/BlackholeCastEngine and
// Sources/BlackholeCastObjC point to ../../dsp/Sources, and
// Sources/blackholecast_audio_engine (the Pigeon
// adapter and its generated file, which import Flutter or FlutterMacOS under
// #if os(...)) points to the iOS package's. `swift test` in ../../dsp covers
// the DSP and the engine on this platform.

import PackageDescription

let package = Package(
    name: "blackholecast_audio_engine",
    platforms: [
        .macOS("12.0")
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
