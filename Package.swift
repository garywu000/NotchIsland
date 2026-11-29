// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NotchIsland",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "IslandCore", targets: ["IslandCore"]),
        .executable(name: "NotchIslandApp", targets: ["NotchIslandApp"]),
        .executable(name: "SpikeLab", targets: ["SpikeLab"]),
        // Loaded into /usr/bin/perl to read Now Playing (see Sources/MediaRemoteHelper/helper.m).
        .library(name: "MediaRemoteHelper", type: .dynamic, targets: ["MediaRemoteHelper"]),
    ],
    targets: [
        // Pure logic: geometry, state machine, intent, settings. No AppKit/SwiftUI.
        .target(name: "IslandCore"),
        // macOS integrations behind protocols.
        .target(name: "AudioTapIO", linkerSettings: [.linkedFramework("CoreAudio")]),
        .target(name: "IslandPlatform", dependencies: ["IslandCore", "AudioTapIO"]),
        // The agent app (LSUIElement), bundled by scripts/bundle.sh.
        .executableTarget(name: "NotchIslandApp", dependencies: ["IslandCore", "IslandPlatform"]),
        .target(name: "MediaRemoteHelper",
                cSettings: [.unsafeFlags(["-fobjc-arc"])],   // explicit ARC (Codex review M2 #3)
                linkerSettings: [.linkedFramework("AppKit")]),
        // Milestone 0 spikes: throwaway probes, each writes a verdict.
        .executableTarget(name: "SpikeLab", dependencies: ["IslandCore", "IslandPlatform", "AudioTapIO"]),
        .testTarget(name: "NotchIslandViewTests", dependencies: ["NotchIslandApp", "IslandCore"]),
        .testTarget(name: "IslandCoreTests", dependencies: ["IslandCore"]),
        .testTarget(name: "IslandPlatformTests", dependencies: ["IslandPlatform", "IslandCore", "AudioTapIO"]),
    ],
    swiftLanguageModes: [.v6],
    cLanguageStandard: .c11
)
