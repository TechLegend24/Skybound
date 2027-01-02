// swift-tools-version:5.9
// Builds Skybound for Linux and Windows from the same files as the Mac version, which is still built by build.sh or Xcode.
// Modules in PC/ carry the names of Apple's own, with the small part of them the game uses, so the game's files stay shared.
import PackageDescription

// The game's files that already build here. The rest join as the modules they need are written.
let core = ["Aprons", "Autopilot", "Boats", "Challenge", "City", "Coach", "Cockpit", "Compress", "Fetch", "FlightGear", "Geo", "Jump", "Landmarks", "Lights",
    "Missions", "Monuments", "Orb", "Physics", "Places", "Quest", "Roads", "Saves", "Shapes", "Sights", "Traffic", "Tutorial", "Vapour", "Weather"].map { "Sources/\($0).swift" }

let package = Package(
    name: "Skybound",
    targets: [
        .target(name: "simd", path: "PC/simd"),
        // Vulkan, behind a few plain C calls. Its headers come from github.com/KhronosGroup/Vulkan-Headers, see pc.yml.
        // Microsoft's C++ library asks for a newer compiler than Swift brings, though the little used here is fine with it.
        .target(name: "skygpu", path: "PC/Vulkan", exclude: ["headers"], sources: ["skygpu.cpp"], publicHeadersPath: "include", cxxSettings: [.headerSearchPath("headers/include"),
            .define("_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", .when(platforms: [.windows]))]),
        .target(name: "Metal", dependencies: ["skygpu"], path: "PC/Metal"),
        // The same tests that test.sh runs on the Mac: flight physics, map maths, building shapes and picture packing.
        .executableTarget(name: "CoreTests", dependencies: ["simd", "Metal"], path: ".", exclude: ["PC/simd", "PC/Metal", "PC/Vulkan"], sources: core + ["PC/Shared", "Tests/main.swift"]),
        // Draws a made-up scene with most of the game's shaders. The same file runs on a Mac, to compare the pictures.
        .executableTarget(name: "GraphicsTest", dependencies: ["simd", "Metal"], path: "Tests/graphics"),
    ],
    swiftLanguageVersions: [.v5], cxxLanguageStandard: .cxx17
)
