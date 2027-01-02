// Skybound for Linux and Windows: one window drawn by the game's own renderer. The counterpart of Sources/main.swift.
// There are no menus yet: Return starts a flight from the opening screen.
#if canImport(Skybound)
@testable import Skybound
#endif
import CSDL3
import Foundation
import Metal
import QuartzCore
import skygpu

func fail(_ what: String) -> Never {
    print("Skybound could not start: \(what)")
    _ = SDL_ShowSimpleMessageBox(0x10, "Skybound could not start", what, nil) // 0x10: an error
    exit(1)
}
func value(after flag: String) -> String? { CommandLine.arguments.firstIndex(of: flag).flatMap { CommandLine.arguments.dropFirst($0 + 1).first } }

guard SDL_Init(0x20) else { fail(String(cString: SDL_GetError())) } // 0x20: pictures
// 16:10, resizable, drawn with Vulkan at the screen's own sharpness.
guard let window = SDL_CreateWindow("Skybound", 1280, 800, 0x1000_0000 | 0x20 | 0x2000) else { fail(String(cString: SDL_GetError())) }

var extensionCount: UInt32 = 0
guard let extensions = SDL_Vulkan_GetInstanceExtensions(&extensionCount) else { fail(String(cString: SDL_GetError())) }
sky_window(extensions, Int32(extensionCount), { instance, user in
    var surface: VkSurfaceKHR? = nil
    guard SDL_Vulkan_CreateSurface(OpaquePointer(user), OpaquePointer(instance), nil, &surface), let s = surface else { return 0 }
    return UInt64(UInt(bitPattern: s))
}, UnsafeMutableRawPointer(window))

// Everything the game reads lies beside the program, wherever it was started from.
let home = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
let resources = ProcessInfo.processInfo.environment["SKYBOUND_RESOURCES"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent("Resources")
let game: Game
do { game = Game(renderer: try Renderer(resources: resources)) } catch { fail(error.localizedDescription) }

/// The picture the game draws into, copied to the window afterwards.
final class Frame: CAMetalDrawable {
    let texture: MTLTexture, pixels: (width: Int, height: Int)
    init(_ device: MTLDevice, _ w: Int, _ h: Int) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); d.usage = [.renderTarget, .shaderRead]
        guard let t = device.makeTexture(descriptor: d) else { fail("There is no graphics memory left.") }
        texture = t; pixels = (w, h)
    }
}

// The game knows keys by the Mac's numbers; SDL by where they are on a USB keyboard.
let mac: [UInt32: UInt16] = {
    var m: [UInt32: UInt16] = [:]
    let letters: [UInt16] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6] // a to z
    for (i, k) in letters.enumerated() { m[UInt32(4 + i)] = k }
    for (i, k) in ([18, 19, 20, 21, 23, 22, 26, 28, 25, 29] as [UInt16]).enumerated() { m[UInt32(30 + i)] = k } // 1 to 0
    for (s, k) in [(40, 36), (41, 53), (42, 51), (43, 48), (44, 49), (45, 27), (46, 24), (47, 33), (48, 30), (49, 42), (51, 41), (52, 39), (53, 50), (54, 43), (55, 47), (56, 44), (79, 124), (80, 123), (81, 125), (82, 126)] { m[UInt32(s)] = UInt16(k) }
    return m
}()

var frame: Frame?, last = CACurrentMediaTime(), running = true, drawn = 0, dragged: Float = 0, held = false
let quitAfter = value(after: "--frames").flatMap { Int($0) }, startAtOnce = CommandLine.arguments.contains("--start")
if startAtOnce { game.startFlight() }

while running {
    var wide: Int32 = 0, tall: Int32 = 0, w: Int32 = 0, h: Int32 = 0
    _ = SDL_GetWindowSize(window, &wide, &tall); _ = SDL_GetWindowSizeInPixels(window, &w, &h)
    // Where the pointer is, measured up from the bottom as the game counts.
    func point(_ x: Float, _ y: Float) -> SIMD2<Double> { SIMD2(Double(x), Double(Float(tall) - y)) }
    var event = SDL_Event()
    while SDL_PollEvent(&event) {
        switch event.type {
        case UInt32(SDL_EVENT_QUIT.rawValue): running = false
        case UInt32(SDL_EVENT_KEY_DOWN.rawValue):
            guard let k = mac[UInt32(event.key.scancode.rawValue)] else { break }
            if k == 36 && game.mode == .menu { game.startFlight() } else { _ = game.keyDown(k, repeated: event.key.repeat) }
        case UInt32(SDL_EVENT_KEY_UP.rawValue): if let k = mac[UInt32(event.key.scancode.rawValue)] { game.keyUp(k) }
        case UInt32(SDL_EVENT_WINDOW_FOCUS_LOST.rawValue): game.keys = []
        case UInt32(SDL_EVENT_MOUSE_BUTTON_DOWN.rawValue): if event.button.button == 1 { held = true; dragged = 0 }
        case UInt32(SDL_EVENT_MOUSE_MOTION.rawValue): if held { dragged += abs(event.motion.xrel) + abs(event.motion.yrel); game.drag(Double(event.motion.xrel), Double(event.motion.yrel)) }
        case UInt32(SDL_EVENT_MOUSE_BUTTON_UP.rawValue):
            if event.button.button == 1 { held = false; game.dragEnd(); if dragged < 4 { game.click(point(event.button.x, event.button.y)) } }
        case UInt32(SDL_EVENT_MOUSE_WHEEL.rawValue):
            let up = Double(event.wheel.y)
            if !game.bigMap && game.overMap(point(event.wheel.mouse_x, event.wheel.mouse_y)) { game.peek(up > 0) } else if game.mode == .fly && game.bigMap { game.zoomMap(up * 0.3) }
        default: break
        }
    }
    RunLoop.main.run(until: Date()) // what the game's other threads have finished is taken in here
    if w < 2 || h < 2 || SDL_GetWindowFlags(window) & 0x40 != 0 { SDL_Delay(50); continue } // 0x40: minimised
    if frame == nil || frame!.pixels != (Int(w), Int(h)) { frame = Frame(game.renderer.device, Int(w), Int(h)) }
    game.viewSize = SIMD2(Double(max(1, wide)), Double(max(1, tall))); game.scale = Double(w) / Double(max(1, wide))
    let now = CACurrentMediaTime(), dt = now - last; last = now
    let scene = game.frame(min(0.1, dt)), logic = (CACurrentMediaTime() - now) * 1000
    let size = game.renderSize(frame!.pixels.width, frame!.pixels.height)
    let cpu = game.renderer.render(scene, width: size.0, height: size.1, to: frame!.texture, drawable: frame!)
    game.measured(interval: dt, cpu: cpu + logic, budget: 1000.0 / 60)
    drawn += 1
    if let n = quitAfter, drawn >= n { print("== drew \(drawn) frames at \(w) x \(h), mode \(game.mode), last \(Int(dt * 1000)) ms"); running = false }
}
game.saveOnQuit()
exit(0)
