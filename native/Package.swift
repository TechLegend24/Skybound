// swift-tools-version:5.9
// Builds Skybound for Linux and Windows from the same files as the Mac version, which is still built by build.sh or Xcode.
// Modules in PC/ carry the names of Apple's own, with the small part of them the game uses, so the game's files stay shared.
import PackageDescription

let core = ["Geo", "Physics", "Shapes", "Compress"].map { "Sources/\($0).swift" }

let package = Package(
    name: "Skybound",
    targets: [
        .target(name: "simd", path: "PC/simd"),
        .target(name: "CoreGraphics", path: "PC/CoreGraphics"),
        // Vulkan, behind a few plain C calls. Its headers come from github.com/KhronosGroup/Vulkan-Headers, see pc.yml.
        // Microsoft's C++ library asks for a newer compiler than Swift brings, though the little used here is fine with it.
        .target(name: "skygpu", path: "PC/Vulkan", exclude: ["headers"], sources: ["skygpu.cpp"], publicHeadersPath: "include", cxxSettings: [.headerSearchPath("headers/include"),
            .define("_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", .when(platforms: [.windows]))]),
        .target(name: "Metal", dependencies: ["skygpu"], path: "PC/Metal"),
        // The same tests that test.sh runs on the Mac: flight physics, map maths, building shapes and picture packing.
        .executableTarget(name: "CoreTests", dependencies: ["simd", "Metal"], path: ".", exclude: ["PC/simd", "PC/Metal", "PC/Vulkan", "PC/CoreGraphics"], sources: core + ["PC/Shared", "Tests/main.swift"]),
        // Draws a made-up scene with most of the game's shaders. The same file runs on a Mac, to compare the pictures.
        .executableTarget(name: "GraphicsTest", dependencies: ["simd", "Metal"], path: "Tests/graphics"),
    ],
    swiftLanguageVersions: [.v5], cxxLanguageStandard: .cxx17
)
