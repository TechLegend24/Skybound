// swift-tools-version:5.9
// Builds Skybound for Linux and Windows from the same files as the Mac version, which is still built by build.sh or Xcode.
// Modules in PC/ carry the names of Apple's own, with the small part of them the game uses, so the game's files stay shared.
import PackageDescription
import Foundation

// The window needs SDL 3 built first; pc.yml says how, and names the folder here.
let sdl = ProcessInfo.processInfo.environment["SKYBOUND_SDL"]

// Everything but the menus and what only Apple's systems run. The rest is shared with the Mac, iPhone and iPad.
let apple = ["main", "UI", "Bench", "Internet", "Photoreal"].map { "Sources/\($0).swift" }
let stand = ["simd", "CoreGraphics", "Combine", "AppKit", "CoreText", "ImageIO", "QuartzCore", "Metal", "MetalKit", "MetalFX", "Network", "AVFoundation", "GameController", "CoreHaptics"]
// Foundation keeps web requests apart here; the game's files expect them with the rest of it.
let web: [SwiftSetting] = [.unsafeFlags(["-enable-testing", "-Xfrontend", "-import-module", "-Xfrontend", "FoundationNetworking", "-Xfrontend", "-import-module", "-Xfrontend", "FoundationXML"])]

let package = Package(
    name: "Skybound",
    targets: [
        .target(name: "simd", path: "PC/simd"),
        .target(name: "CoreGraphics", path: "PC/CoreGraphics"),
        .target(name: "Combine", path: "PC/Combine"),
        .target(name: "ImageIO", dependencies: ["CoreGraphics", "skypicture"], path: "PC/ImageIO"),
        .target(name: "QuartzCore", dependencies: ["CoreGraphics", "Metal"], path: "PC/QuartzCore"),
        .target(name: "CoreText", dependencies: ["CoreGraphics"], path: "PC/CoreText"),
        .target(name: "AppKit", dependencies: ["CoreGraphics", "CoreText", "Combine", "ImageIO"], path: "PC/AppKit"),
        .target(name: "MetalKit", dependencies: ["Metal", "skypicture"], path: "PC/MetalKit"),
        .target(name: "MetalFX", dependencies: ["Metal"], path: "PC/MetalFX"),
        .target(name: "Network", path: "PC/Network"),
        .target(name: "AVFoundation", dependencies: ["simd"], path: "PC/AVFoundation"),
        .target(name: "CoreHaptics", path: "PC/CoreHaptics"),
        .target(name: "GameController", dependencies: ["CoreHaptics"], path: "PC/GameController"),
        // PNG and JPEG reading: libpng-dev and libturbojpeg0-dev on Linux, part of Windows there.
        .target(name: "skypicture", path: "PC/Pictures", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("png16", .when(platforms: [.linux])),
            .linkedLibrary("turbojpeg", .when(platforms: [.linux])), .linkedLibrary("windowscodecs", .when(platforms: [.windows])), .linkedLibrary("ole32", .when(platforms: [.windows]))]),
        // Vulkan, behind a few plain C calls. Its headers come from github.com/KhronosGroup/Vulkan-Headers, see pc.yml.
        // Microsoft's C++ library asks for a newer compiler than Swift brings, though the little used here is fine with it.
        .target(name: "skygpu", path: "PC/Vulkan", exclude: ["headers"], sources: ["skygpu.cpp"], publicHeadersPath: "include", cxxSettings: [.headerSearchPath("headers/include"),
            .define("_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", .when(platforms: [.windows]))]),
        .target(name: "Metal", dependencies: ["skygpu"], path: "PC/Metal"),
        .target(name: "Skybound", dependencies: stand.map { .byName(name: $0) }, path: ".",
            exclude: apple + stand.filter { $0 != "Vulkan" }.map { "PC/\($0)" } + ["PC/Vulkan", "PC/Pictures"],
            sources: ["Sources", "PC/Stubs", "PC/Shared"], swiftSettings: web),
        // The same tests that test.sh runs on the Mac: physics, map maths, shapes and picture packing; then the game's own.
        .executableTarget(name: "CoreTests", dependencies: ["Skybound"] + stand.map { .byName(name: $0) }, path: "Tests", exclude: ["game", "graphics", "frame", "sample"], sources: ["main.swift"], swiftSettings: web),
        .executableTarget(name: "GameTests", dependencies: ["Skybound"] + stand.map { .byName(name: $0) }, path: "Tests/game", // Swift 6.3 on Windows stops on its own check of the code it made for this long file, so that check is off here.
            swiftSettings: web + [.unsafeFlags(["-Xfrontend", "-sil-verify-none"], .when(platforms: [.windows]))]),
        .executableTarget(name: "FrameTest", dependencies: ["Skybound"] + stand.map { .byName(name: $0) }, path: "Tests/frame", swiftSettings: web),
        // Draws a made-up scene with most of the game's shaders. The same file runs on a Mac, to compare the pictures.
        .executableTarget(name: "GraphicsTest", dependencies: ["simd", "Metal"], path: "Tests/graphics"),
    ],
    swiftLanguageVersions: [.v5], cxxLanguageStandard: .cxx17
)

if let sdl {
    package.targets += [
        .systemLibrary(name: "CSDL3", path: "PC/CSDL3"),
        .executableTarget(name: "SkyboundApp", dependencies: ["Skybound", "CSDL3", "skygpu"] + stand.map { .byName(name: $0) }, path: "PC/App",
            swiftSettings: web + [.unsafeFlags(["-Xcc", "-I\(sdl)/include"])],
            linkerSettings: [.unsafeFlags(["-L\(sdl)/lib"]), .linkedLibrary("SDL3"),
                             .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "$ORIGIN"], .when(platforms: [.linux]))]),
    ]
}
