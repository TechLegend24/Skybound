// Starts a real flight and draws it with the game's own renderer, then saves the picture. The same file runs on a Mac.
// Give it the folder to save into. Map pictures need not arrive: run it with the network shut off.
#if canImport(Skybound)
@testable import Skybound
#endif
import Foundation
import Metal
import ImageIO

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "pictures")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
// Every picture the game ships, decoded and added up: the Mac's line should match this one.
var read = 0, failed = 0, sum = 0
for f in (try! FileManager.default.contentsOfDirectory(atPath: "Resources")).sorted() where f.hasSuffix(".png") || f.hasSuffix(".jpg") {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "Resources/" + f) as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { failed += 1; continue }
    let (w, h) = (i.width, i.height); var px = [UInt8](repeating: 0, count: w * h * 4)
    let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    read += 1; for v in px { sum += Int(v) }
}
print("== pictures: \(read) read, \(failed) failed, sum \(sum)")
if failed > 0 || read == 0 { exit(1) }

let game = Game(renderer: try! Renderer(resources: URL(fileURLWithPath: "Resources")), testing: true), renderer = game.renderer
let (w, h) = (1280, 800)
let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); d.usage = [.renderTarget, .shaderRead]
let target = renderer.device.makeTexture(descriptor: d)!
func step() -> Scene { let s = game.frame(1.0 / 60); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)); return s }
game.pick.race = true // an ordinary start asks the network for a runway first
game.startFlight()
let started = Date()
while game.mode == .loading && Date().timeIntervalSince(started) < 60 { _ = renderer.render(step(), width: w, height: h, to: target, wait: true) }
// With no maps to be had, or no decoder for them yet, a flight cannot start. The menu's scene is drawn instead.
var expected = Game.Mode.fly
if game.mode == .error { print("== \(game.panel.text)"); game.mode = .menu; game.showPanel = false; expected = .menu }
for view in 1...2 {
    if expected == .fly { game.view = view }
    var scene = step()
    for _ in 0..<90 { scene = step(); _ = renderer.render(scene, width: w, height: h, to: target, wait: true) }
    let row = w * 4, b = renderer.device.makeBuffer(length: row * h, options: .storageModeShared)!
    let cb = renderer.queue.makeCommandBuffer()!, e = cb.makeBlitCommandEncoder()!
    e.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: w, height: h, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * h)
    e.endEncoding(); cb.commit(); cb.waitUntilCompleted()
    let p = b.contents().bindMemory(to: UInt8.self, capacity: row * h)
    var ppm = Data("P6\n\(w) \(h)\n255\n".utf8), colours = Set<Int>()
    for i in 0..<w * h { ppm.append(p[i * 4 + 2]); ppm.append(p[i * 4 + 1]); ppm.append(p[i * 4]); colours.insert(Int(p[i * 4]) << 16 | Int(p[i * 4 + 1]) << 8 | Int(p[i * 4 + 2])) }
    try! ppm.write(to: out.appendingPathComponent("frame\(view).ppm"))
    print("== view \(view): mode \(game.mode), \(colours.count) colours \(game.mode == .error ? game.panel.text : "")")
    if cb.error != nil || game.mode != expected || colours.count < 100 { print("FAIL: no real picture"); exit(1) }
}
exit(0)
