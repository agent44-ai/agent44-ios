// swift-tools-version:5.9
import PackageDescription

// Strict concurrency checking now, so the package moves to the Swift 6 language mode unchanged.
let strict: [SwiftSetting] = [.enableExperimentalFeature("StrictConcurrency")]

let package = Package(
    name: "Agent44",
    defaultLocalization: "en",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        // The SDK: screens, presentation and push handling, with the core re-exported.
        .library(name: "Agent44", targets: ["Agent44"]),
        // Every API and no UI, for apps that build all their own screens.
        .library(name: "Agent44Core", targets: ["Agent44Core"]),
    ],
    targets: [
        // Foundation only: builds and tests on Linux too (networking, identity, models, outbox).
        .target(name: "Agent44Core", swiftSettings: strict),
        // SwiftUI and UIKit. Every file is behind `#if canImport(UIKit)`, so on Linux and
        // macOS this target only re-exports the core.
        .target(
            name: "Agent44",
            dependencies: ["Agent44Core"],
            // Images/wave.svg is the source of the waving hand's PNGs (scripts/wave_png.py).
            exclude: ["Images/wave.svg"],
            resources: [.copy("PrivacyInfo.xcprivacy"), .process("Images/wave.png"), .process("Images/wave@2x.png"), .process("Images/wave@3x.png")],
            swiftSettings: strict
        ),
        .testTarget(
            name: "Agent44CoreTests",
            dependencies: ["Agent44Core"],
            resources: [.copy("Fixtures")],
            swiftSettings: strict
        ),
    ]
)
