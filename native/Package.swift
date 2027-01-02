// swift-tools-version:5.9
// Builds Skybound for Linux and Windows from the same files as the Mac version, which is still built by build.sh or Xcode.
// Modules in PC/ carry the names of Apple's own, with the small part of them the game uses, so the game's files stay shared.
import PackageDescription

let core = ["Geo", "Physics", "Shapes", "Compress"].map { "Sources/\($0).swift" }

let package = Package(
    name: "Skybound",
    targets: [
        .target(name: "simd", path: "PC/simd"),
        .target(name: "Metal", path: "PC/Metal"),
        // The same tests that test.sh runs on the Mac: flight physics, map maths, building shapes and picture packing.
        .executableTarget(name: "CoreTests", dependencies: ["simd", "Metal"], path: ".", exclude: ["PC/simd", "PC/Metal"], sources: core + ["PC/Shared", "Tests/main.swift"]),
    ],
    swiftLanguageVersions: [.v5]
)
