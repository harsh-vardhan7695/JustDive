// swift-tools-version:6.0
// JustDive — voice-driven computer control for macOS.
// Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
import PackageDescription

let package = Package(
    name: "JustDive",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "JustDive", targets: ["JustDive"]),
    ],
    targets: [
        // Pure logic: action language, intent matching, safety, prompts, model clients.
        .target(name: "DiveCore", path: "Sources/DiveCore"),
        // The macOS app: capture, accessibility, input, speech, HUD, settings.
        .executableTarget(
            name: "JustDive",
            dependencies: ["DiveCore"],
            path: "Sources/JustDive",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Speech"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
            ]
        ),
        .testTarget(name: "DiveCoreTests", dependencies: ["DiveCore"], path: "Tests/DiveCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
