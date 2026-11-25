// swift-tools-version: 5.9
// Pure-Swift DSP for the BlackholeCast audio engine (no UIKit, no Flutter).
// `swift test` runs on macOS; the iOS plugin package compiles these same
// sources (ios/blackholecast_audio_engine/Sources/BlackholeCastDSP is a
// symlink to Sources/BlackholeCastDSP here).

import PackageDescription

let package = Package(
    name: "BlackholeCastDSP",
    platforms: [
        .iOS("15.0"),
        .macOS("12.0"),
    ],
    products: [
        .library(name: "BlackholeCastDSP", targets: ["BlackholeCastDSP"])
    ],
    targets: [
        .target(name: "BlackholeCastDSP"),
        .testTarget(name: "BlackholeCastDSPTests", dependencies: ["BlackholeCastDSP"]),
    ]
)
