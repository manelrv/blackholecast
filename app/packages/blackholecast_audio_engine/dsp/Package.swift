// swift-tools-version: 5.9
// Pure-Swift DSP for the BlackholeCast audio engine (no UIKit, no Flutter),
// and the AVAudioEngine controller on top of it. `swift test` runs on macOS;
// the iOS and macOS plugin packages compile these same sources
// (ios|macos/blackholecast_audio_engine/Sources/BlackholeCastDSP and
// .../BlackholeCastEngine are symlinks to the Sources here).

import PackageDescription

let package = Package(
    name: "BlackholeCastDSP",
    platforms: [
        .iOS("15.0"),
        .macOS("12.0"),
    ],
    products: [
        .library(name: "BlackholeCastDSP", targets: ["BlackholeCastDSP"]),
        .library(name: "BlackholeCastEngine", targets: ["BlackholeCastEngine"]),
    ],
    targets: [
        .target(name: "BlackholeCastDSP"),
        .testTarget(name: "BlackholeCastDSPTests", dependencies: ["BlackholeCastDSP"]),
        // The AVAudioEngine glue: AVFoundation only (no UIKit, no Flutter), so
        // it is tested here too, rendering offline.
        .target(name: "BlackholeCastEngine", dependencies: ["BlackholeCastDSP"]),
        .testTarget(name: "BlackholeCastEngineTests", dependencies: ["BlackholeCastEngine", "BlackholeCastDSP"]),
    ]
)
