// Draws a small made-up scene through the game's own shaders and saves every step, with nothing but Metal calls. On a Mac that is Apple's Metal,
// elsewhere the port's, so the two sets of pictures show whether the port draws the same.
//     GraphicsTest <Resources folder> <Renderer.swift> <out folder>        GraphicsTest --compare <folder> <folder>
import Dispatch
import Foundation
import Metal
import simd

typealias F2 = SIMD2<Float>; typealias F3 = SIMD3<Float>; typealias F4 = SIMD4<Float>
func die(_ s: String) -> Never { print("FAIL", s); exit(1) }
let args = CommandLine.arguments; guard args.count > 3 else { die("needs three arguments") }

// ---- comparing two sets of pictures
func load(_ u: URL) -> (w: Int, h: Int, v: [Float])? {
    guard let d = try? Data(contentsOf: u) else { return nil }; let all = d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }; return (Int(all[0]), Int(all[1]), Array(all[2...]))
}
if args[1] == "--compare" {
    let a = URL(fileURLWithPath: args[2]), b = URL(fileURLWithPath: args[3]); var bad = 0
    for n in try FileManager.default.contentsOfDirectory(atPath: a.path).filter({ $0.hasSuffix(".f32") }).sorted() {
        guard let x = load(a.appendingPathComponent(n)), let y = load(b.appendingPathComponent(n)), x.v.count == y.v.count else { print("FAIL \(n): missing or another size"); bad += 1; continue }
        var sum = 0.0, size = 0.0, off = 0, broken = 0
        for i in 0..<x.v.count { let p = Double(x.v[i]), q = Double(y.v[i]); if !p.isFinite || !q.isFinite { if p.isFinite != q.isFinite { broken += 1 }; continue }; let d = abs(p - q); sum += d; size += abs(p); if d > 0.02 + 0.05 * abs(p) { off += 1 } }
        let mean = sum / max(size, 1e-9), share = Double(off) / Double(x.v.count), ok = mean < 0.02 && broken == 0; if !ok { bad += 1 }
        print("\(ok ? "ok  " : "FAIL") \(n.padding(toLength: 16, withPad: " ", startingAt: 0)) difference \(String(format: "%.3f", mean * 100)) %, values clearly off \(String(format: "%.2f", share * 100)) %, broken \(broken)")
    }
    exit(bad == 0 ? 0 : 1)
}

let resources = URL(fileURLWithPath: args[1]), out = URL(fileURLWithPath: args[3]); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { die("no graphics") }
print("drawing with", device.name)
let lib = try device.makeLibrary(source: String(contentsOf: resources.appendingPathComponent("Shaders.metal"), encoding: .utf8), options: nil)

// ---- every pipeline that the game makes, found in its own source
let hdr = MTLPixelFormat.rgba16Float, names: [String: MTLPixelFormat] = ["Self.hdr": hdr, ".rg16Float": .rg16Float, ".r32Float": .r32Float, ".bgra8Unorm": .bgra8Unorm, ".rg11b10Float": .rg11b10Float]
var pipes: [String: MTLRenderPipelineState] = [:]
do {
    let text = try String(contentsOfFile: args[2], encoding: .utf8), all = NSRange(text.startIndex..., in: text), began = Date()
    let r = try NSRegularExpression(pattern: #"pipe\("(\w+)", (?:"(\w+)"|nil), \[([^\]]*)\]([^)]*)\)"#)
    for m in r.matches(in: text, range: all) {
        func part(_ i: Int) -> String { Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
        let v = part(1), f = part(2), more = part(4); if v.hasPrefix("terrainAll") { continue }
        let p = MTLRenderPipelineDescriptor(); p.vertexFunction = lib.makeFunction(name: v); if p.vertexFunction == nil { die("no shader \(v)") }
        var key = f.isEmpty ? v : f
        if more.contains("leafy:") { var leafy = more.contains("leafy: true"); let k = MTLFunctionConstantValues(); k.setConstantValue(&leafy, type: .bool, index: 0); p.fragmentFunction = try lib.makeFunction(name: f, constantValues: k); p.isAlphaToCoverageEnabled = leafy; p.isAlphaToOneEnabled = leafy; if leafy { key += "+leafy" } }
        else if !f.isEmpty { p.fragmentFunction = lib.makeFunction(name: f); if p.fragmentFunction == nil { die("no shader \(f)") } }
        p.rasterSampleCount = more.contains("samples: s") ? 4 : 1; if more.contains("depth: true") { p.depthAttachmentPixelFormat = more.contains("short: true") ? .depth16Unorm : .depth32Float }
        for (i, n) in part(3).split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }).enumerated() {
            guard let x = names[n] else { die("unknown format \(n)") }; let c = p.colorAttachments[i]!; c.pixelFormat = x
            if more.contains("over: true") { c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .destinationColor; c.sourceAlphaBlendFactor = .zero; c.destinationRGBBlendFactor = .one; c.destinationAlphaBlendFactor = .one }
            if more.contains("blend: true") { c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha; key += "+blend" }
        }
        pipes[key] = try device.makeRenderPipelineState(descriptor: p)
    }
    if pipes.count < 40 { die("found only \(pipes.count) pipelines in Renderer.swift") }
    print("\(pipes.count) pipelines made in \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
}
func compute(_ n: String) throws -> MTLComputePipelineState { try device.makeComputePipelineState(function: lib.makeFunction(name: n)!) }

// ---- pictures and buffers
func target(_ f: MTLPixelFormat, _ w: Int, _ h: Int, samples: Int = 1, mips: Bool = false, write: Bool = false) -> MTLTexture {
    let x = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: mips); x.storageMode = .private; x.usage = write ? [.shaderRead, .shaderWrite] : [.renderTarget, .shaderRead]
    if samples > 1 { x.textureType = .type2DMultisample; x.sampleCount = samples; x.usage = .renderTarget; x.storageMode = .memoryless }
    return device.makeTexture(descriptor: x)!
}
func picture(_ f: MTLPixelFormat, _ n: Int, mips: Bool = true, _ at: (Float, Float) -> F4) -> MTLTexture {
    let x = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: n, height: n, mipmapped: mips), t = device.makeTexture(descriptor: x)!, all = MTLRegionMake2D(0, 0, n, n)
    if f == .r32Float { let v = (0..<n * n).map { at((Float($0 % n) + 0.5) / Float(n), (Float($0 / n) + 0.5) / Float(n)).x }; t.replace(region: all, mipmapLevel: 0, withBytes: v, bytesPerRow: n * 4) }
    else { let v = (0..<n * n).flatMap { i -> [UInt8] in let c = at((Float(i % n) + 0.5) / Float(n), (Float(i / n) + 0.5) / Float(n)); return (0..<4).map { UInt8(max(0, min(255, c[$0] * 255 + 0.5))) } }; t.replace(region: all, mipmapLevel: 0, withBytes: v, bytesPerRow: n * 4) }
    if mips { let cb = queue.makeCommandBuffer()!, b = cb.makeBlitCommandEncoder()!; b.generateMipmaps(for: t); b.endEncoding(); cb.commit() }
    return t
}
func buffer<T>(_ v: [T]) -> MTLBuffer { device.makeBuffer(bytes: v, length: v.count * MemoryLayout<T>.stride, options: .storageModeShared)! }
func pass(_ colors: [MTLTexture], depth: MTLTexture? = nil, clear: Double = 1) -> MTLRenderPassDescriptor {
    let p = MTLRenderPassDescriptor(); for (i, c) in colors.enumerated() { p.colorAttachments[i].texture = c; p.colorAttachments[i].loadAction = .dontCare; p.colorAttachments[i].storeAction = .store }
    if let depth { p.depthAttachment.texture = depth; p.depthAttachment.loadAction = .clear; p.depthAttachment.clearDepth = clear; p.depthAttachment.storeAction = .store }; return p
}
func state(_ c: MTLCompareFunction, _ write: Bool) -> MTLDepthStencilState { let x = MTLDepthStencilDescriptor(); x.depthCompareFunction = c; x.isDepthWriteEnabled = write; return device.makeDepthStencilState(descriptor: x)! }
func save(_ t: MTLTexture, _ name: String, level: Int = 0) {
    let w = max(t.width >> level, 1), h = max(t.height >> level, 1), bytes = t.pixelFormat == hdr ? 8 : 4, row = (w * bytes + 255) / 256 * 256, b = device.makeBuffer(length: row * h, options: .storageModeShared)!, cb = queue.makeCommandBuffer()!, e = cb.makeBlitCommandEncoder()!
    e.copy(from: t, sourceSlice: 0, sourceLevel: level, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: w, height: h, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * h); e.endEncoding(); cb.commit(); cb.waitUntilCompleted()
    if let e = cb.error { die("\(name): \(e.localizedDescription)") }
    var v: [Float] = [Float(w), Float(h)], ppm = Data("P6\n\(w) \(h)\n255\n".utf8); v.reserveCapacity(w * h * 4 + 2)
    for y in 0..<h { for x in 0..<w { let p = b.contents() + y * row + x * bytes; var c = F4(0, 0, 0, 1)
        switch t.pixelFormat {
        case hdr: for i in 0..<4 { c[i] = Float(p.load(fromByteOffset: i * 2, as: Float16.self)) }
        case .rg16Float: for i in 0..<2 { c[i] = Float(p.load(fromByteOffset: i * 2, as: Float16.self)) }
        case .rgba8Unorm: let q = p.load(as: SIMD4<UInt8>.self); c = F4(Float(q.x), Float(q.y), Float(q.z), Float(q.w)) / 255
        case .bgra8Unorm: let q = p.load(as: SIMD4<UInt8>.self); c = F4(Float(q.z), Float(q.y), Float(q.x), Float(q.w)) / 255
        default: c.x = p.load(as: Float.self); c.y = c.x; c.z = c.x }
        v += [c.x, c.y, c.z, c.w]; let show = t.pixelFormat == hdr
        for i in 0..<3 { let s = show ? powf(max(c[i], 0) / (max(c[i], 0) + 3), 1 / 2.2) : abs(c[i]); ppm.append(UInt8(s.isFinite ? max(0, min(255, s * 255)) : 255)) } } }
    try! v.withUnsafeBytes { Data($0) }.write(to: out.appendingPathComponent(name + ".f32")); try! ppm.write(to: out.appendingPathComponent(name + ".ppm"))
}

// ---- the scene: a camera 900 m up that looks north over hills, a lake, a wood and a small town
/// As `Frame` in Shaders.metal.
struct Frame {
    var viewProj = matrix_identity_float4x4, camDir = F4(), camRight = F4(), camUp = F4(), sun = F4(), up = F4(), east = F4(), north = F4(), anchorEast = F4(), anchorNorth = F4(), shadow = matrix_identity_float4x4
    var size = F4(), cloud = F4(), grade = F4(), sunColor = F4(), city = matrix_identity_float4x4, cityInfo = F4(), mood = F4(), beam = F4(), beamDir = F4(), hills = matrix_identity_float4x4, hillInfo = F4(), fx = F4(), fx2 = F4(), rain = F4(), land = F4(), bolt = F4()
    var glassX = F4(), glassY = F4(), glassZ = F4(), was = matrix_identity_float4x4, wasPlane = matrix_identity_float4x4, body = matrix_identity_float4x4, bodyLow = F4(), bodyHigh = F4(), motion = F4(), extra = F4(), glowA = F4(), glowB = F4(), glowUp = F4()
}
struct Tile { var offset, parentUV, maskUV, size: F4 }
struct City { var offset, east, north, up, size: F4 }
struct Edge { var x0, y0, x1, y1, base, top, along: Float; var tag: UInt32 }
struct Roof { var x, y, z: Float; var normal: UInt32 }
struct Trees { var cell, look, eye: F4 }
struct Model { var model: float4x4, color, pbr: F4 }
struct Puff { var at, color: F4 }
struct Photos { var a = F4(), b = F4(), meanA = F4(), meanB = F4() }

let W = 640, H = 400, high: Float = 900, near: Float = 0.1
func height(_ x: Float, _ y: Float) -> Float { let far = min(max((y - 4200) / 3000, 0), 1); return 40 + 30 * sin(x / 900) * cos(y / 700) + far * (700 + 420 * sin(x / 800 + 1) + 130 * sin(x / 170 + y / 260)) }
func view(_ dir: F3) -> (float4x4, F3, F3) {
    let right = normalize(cross(dir, F3(0, 0, 1))), up = cross(right, dir), tx: Float = 0.62, ty = tx * Float(H) / Float(W), x = 1 / tx, y = 1 / ty
    return (float4x4(F4(right.x * x, up.x * y, 0, dir.x), F4(right.y * x, up.y * y, 0, dir.y), F4(right.z * x, up.z * y, 0, dir.z), F4(0, 0, near, 0)), right * tx, up * ty)
}
/// Looks along the sunlight at a round area, for shadows.
func sunView(_ sun: F3, _ middle: F3, _ size: Float, _ deep: Float) -> float4x4 {
    let z = -sun, x = normalize(cross(z, F3(0, 0, 1))), y = cross(x, z), X = x / size, Y = y / size, Z = z / (2 * deep)
    return float4x4(F4(X.x, Y.x, Z.x, 0), F4(X.y, Y.y, Z.y, 0), F4(X.z, Y.z, Z.z, 0), F4(-dot(X, middle), -dot(Y, middle), 0.5 - dot(Z, middle), 1))
}
let sun = normalize(F3(0.62, 0.25, 0.52)), dir = normalize(F3(0.02, 1, -0.16))
var f = Frame(); let (vp, right, up) = view(dir)
f.viewProj = vp; f.camDir = F4(dir, 0); f.camRight = F4(right, 0); f.camUp = F4(up, 0); f.sun = F4(sun, 41); f.up = F4(0, 0, 1, high); f.east = F4(1, 0, 0, 0); f.north = F4(0, 1, 0, 0); f.anchorEast = f.east; f.anchorNorth = f.north
f.size = F4(Float(W), Float(H), near, 1); f.cloud = F4(1900, 3100, 0.5, 1); f.grade = F4(0.10, 0.11, 0.12, 1.05); f.sunColor = F4(19, 17.5, 15, sun.z); f.mood = F4(0, 1, 1, 30)
f.fx = F4(0.9, 0.1, 0.6, 10); f.fx2 = F4(0.32, 1, 0, 0); f.land = F4(0.2, 0.5, 750, 0); f.extra = F4(high, 1, 1, 0.8); f.was = view(normalize(dir + F3(0.012, 0, 0))).0; f.motion = F4(0.5, 0.03, 30, 0)
let box = F3(-22, 60, -9); f.shadow = sunView(sun, box, 30, 30)
let town = F3(-200, 2300, 40 - high); f.city = sunView(sun, town, 1500, 1500); f.cityInfo = F4(3000 / 1024, 1, 1 / 3000, 1 / 1024); f.hills = sunView(sun, F3(0, 5000, -400), 8000, 8000); f.hillInfo = F4(16000 / 1024, 1, 0.002, 1 / 1024)

let photo = picture(.rgba8Unorm_srgb, 512) { u, v in
    let s = 0.5 + 0.25 * sin(u * 61) * sin(v * 47) + 0.25 * sin(u * 211 + v * 130); return v < 0.45 && u > 0.55 ? F4(0.13, 0.24, 0.12, 1) * (0.8 + 0.4 * s) : F4(0.36 + 0.16 * s, 0.37 + 0.10 * s, 0.24 + 0.08 * s, 1) }
let mask = picture(.rgba8Unorm, 256) { u, v in F4(u < 0.32 && v > 0.55 && v < 0.8 ? 1 : 0, v < 0.45 && u > 0.55 ? 1 : 0, abs(u - 0.5) < 0.006 ? 1 : 0, 1) }
let street = picture(.rgba8Unorm, 256) { u, v in F4(repeating: abs(u - 0.5) < 0.1 && abs(v - 0.5) < 0.1 ? 0.5 : 0) }
let heights = picture(.r32Float, 256, mips: false) { u, v in F4(height(town.x + (u - 0.5) * 2400, town.y + (0.5 - v) * 2400), 0, 0, 0) }
let paint = picture(.rgba8Unorm_srgb, 64) { u, v in F4(Int(u * 8) + Int(v * 8) & 1 == 0 ? F3(0.8, 0.1, 0.1) : F3(0.9, 0.9, 0.9), 1) }
let atlas = picture(.rgba8Unorm, 64, mips: false) { u, v in F4(repeating: length(F2(u, v) - 0.5) < 0.4 ? 1 : 0) }

let side = 129, across: Float = 12000; var land: [Float] = [], index: [UInt32] = []
for j in 0..<side { for i in 0..<side {
    let u = Float(i) / Float(side - 1), v = Float(j) / Float(side - 1), x = (u - 0.5) * across, y = 400 + (1 - v) * across - 1000, e: Float = 40, n = normalize(F3(height(x - e, y) - height(x + e, y), height(x, y - e) - height(x, y + e), 2 * e))
    land += [x, y, height(x, y), 0, n.x, n.y, n.z, Float(bitPattern: UInt32(u * 65535) | UInt32(v * 65535) << 16)]
    if i + 1 < side, j + 1 < side { let a = UInt32(j * side + i), s = UInt32(side); index += [a, a + s, a + 1, a + 1, a + s, a + s + 1] } } }
let ground = buffer(land), groundIndex = buffer(index)
var tile = Tile(offset: F4(0, 0, -high, 1), parentUV: F4(0, 0, 1, 1), maskUV: F4(0, 0, 1, 1), size: F4(across, 23, 1, 0))

var edges: [Edge] = [], roofs: [Roof] = []
for k in 0..<60 { // houses and towers
    let x = Float(k % 10) * 90 - 450, y = Float(k / 10) * 110 - 300, tall = Float(8 + (k * 37) % 120), a: Float = 18 + Float(k % 4) * 5, base = height(town.x + x, town.y + y) - 15, top = base + 15 + tall, seed = UInt32(k * 53 % 256), c: [F2] = [F2(-a, -a), F2(a, -a), F2(a, a), F2(-a, a)]
    for i in 0..<4 { let p = c[i], q = c[(i + 1) % 4]; edges.append(Edge(x0: x + p.x, y0: y + p.y, x1: x + q.x, y1: y + q.y, base: base, top: top, along: Float(i) * 2 * a, tag: 0x7bef | seed << 16)) }
    for i in [0, 1, 2, 0, 2, 3] { roofs.append(Roof(x: x + c[i].x, y: y + c[i].y, z: top, normal: UInt32(min(tall / 2, 255)) << 16 | seed << 24)) }
}
let walls = buffer(edges), tops = buffer(roofs); var city = City(offset: F4(town.x, town.y, -high, 1), east: f.east, north: f.north, up: F4(0, 0, 1, 0), size: F4(2400, 2400, 0, 0))
var plain: [Float] = [], skin: [Float] = [] // a cube, without and with a picture on it
for n in [F3(1, 0, 0), F3(-1, 0, 0), F3(0, 1, 0), F3(0, -1, 0), F3(0, 0, 1), F3(0, 0, -1)] { let a = abs(n.z) > 0.5 ? F3(1, 0, 0) : F3(0, 0, 1), b = cross(n, a)
    for c in [F2(-1, -1), F2(1, -1), F2(1, 1), F2(-1, -1), F2(1, 1), F2(-1, 1)] { let p = n + a * c.x + b * c.y; plain += [p.x, p.y, p.z, n.x, n.y, n.z]; skin += [p.x, p.y, p.z, n.x, n.y, n.z, c.x * 0.5 + 0.5, c.y * 0.5 + 0.5] } }
let cube = buffer(plain), painted = buffer(skin)
func place(_ at: F3, _ s: Float) -> float4x4 { float4x4(F4(s * 0.8, s * 0.6, 0, 0), F4(-s * 0.6, s * 0.8, 0, 0), F4(0, 0, s, 0), F4(at, 1)) }
var models = [Model(model: place(box, 5), color: F4(0.5, 0.5, 0.55, 1), pbr: F4(0.9, 0.25, 0, 0)), Model(model: place(box + F3(14, 4, 0), 4), color: F4(0.2, 0.4, 0.7, 1), pbr: F4(0, 0.6, 0, 0))]
var coat = Model(model: place(box + F3(28, 6, 2), 5), color: F4(1, 1, 1, 1), pbr: F4(0, 0.3, 0, 2)), seat = Model(model: place(box + F3(42, 10, 0), 4), color: F4(0.3, 0.2, 0.1, 1), pbr: F4(0, 0.5, 1, 3))
var puffs = [Puff(at: F4(6, 90, 2, 6), color: F4(1.5, 1.5, 1.6, 0.7)), Puff(at: F4(14, 95, 6, 5), color: F4(0.3, 0.3, 0.3, 0.8))], lamps = [Puff(at: F4(-60, 300, -30, 1.5), color: F4(60, 20, 5, 4)), Puff(at: F4(40, 500, -40, 1.5), color: F4(10, 60, 20, 4))]
struct Hud { var pos, uv: F2, color, param: F4 }
var hud: [Hud] = []; for (k, p) in [F4(3, 2, 30, 0), F4(6, 40, 20, 8), F4(1, 0, 0, 0), F4(4, 5, 0.3, 0.954)].enumerated() { for c in [F2(-1, -1), F2(1, -1), F2(1, 1), F2(-1, -1), F2(1, 1), F2(-1, 1)] { hud.append(Hud(pos: F2(80 + Float(k) * 130, 330) + c * 50, uv: k == 2 ? c * 0.5 + 0.5 : c * 50, color: F4(0.9, 0.95, 1, 0.9), param: p)) } }

// ---- drawing, in the order the game does it
let fl = MemoryLayout<Frame>.stride, less = state(.less, true), draws = state(.greater, true), tests = state(.greaterEqual, false)
let d3 = MTLTextureDescriptor(); d3.textureType = .type3D; d3.pixelFormat = .rgba8Unorm; d3.width = 96; d3.height = 96; d3.depth = 96; d3.mipmapLevelCount = 6; d3.usage = [.shaderRead, .shaderWrite]; d3.storageMode = .private
let noise = device.makeTexture(descriptor: d3)!, sea = target(.rg16Float, 256, 256, mips: true, write: true), sky0 = target(hdr, 192, 192), sky = target(hdr, 1024, 512), planeMap = target(.depth32Float, 1024, 1024), cityMap = target(.depth16Unorm, 1024, 1024), hillMap = target(.depth16Unorm, 1024, 1024)
let msColor = target(hdr, W, H, samples: 4), msDepth = target(.depth32Float, W, H, samples: 4), color = target(hdr, W, H), depth = target(.depth32Float, W, H), cloud = target(hdr, W / 2, H / 2), cloudZ = target(.r32Float, W / 2, H / 2)
let ao = target(.rg16Float, W / 2, H / 2), mirror = target(hdr, W / 2, H / 2), air = target(hdr, W / 4, H / 4), airSoft = target(hdr, W / 4, H / 4), last = target(hdr, W / 4, H / 4, mips: true), sharp = target(.bgra8Unorm, W, H), ldr = target(.bgra8Unorm, W, H), final = target(.bgra8Unorm, W, H)
let glow = (1...4).map { target(.rg11b10Float, W >> $0, H >> $0) }, list = device.makeBuffer(length: 65536, options: .storageModeShared)!, counts = device.makeBuffer(length: 2048, options: .storageModeShared)!
var trees = Trees(cell: F4(0, 0, 1, 1), look: F4(6000, 45, 512, 9), eye: F4())
do {
    let cb = queue.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!; var now = f.sun.w
    e.setComputePipelineState(try compute("noiseCS")); e.setTexture(noise, index: 0); e.dispatchThreads(MTLSize(width: 96, height: 96, depth: 96), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 4))
    e.setComputePipelineState(try compute("seaCS")); e.setTexture(sea, index: 0); e.setBytes(&now, length: 4, index: 0); e.dispatchThreads(MTLSize(width: 256, height: 256, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    e.setComputePipelineState(try compute("treeCS")); e.setBuffer(list, offset: 0, index: 0); e.setBuffer(counts, offset: 0, index: 1); e.setBytes(&city, length: 80, index: 2); e.setBytes(&trees, length: 48, index: 3); for (i, t) in [photo, mask, heights].enumerated() { e.setTexture(t, index: i) }
    e.dispatchThreads(MTLSize(width: 256, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1)); e.endEncoding()
    let b = cb.makeBlitCommandEncoder()!; b.generateMipmaps(for: noise); b.generateMipmaps(for: sea); b.endEncoding(); cb.commit(); cb.waitUntilCompleted(); if let x = cb.error { die("compute: \(x)") }
}
let grown = (0..<256).map { Int(counts.contents().load(fromByteOffset: $0 * 8 + 4, as: UInt32.self)) }; print("trees:", grown.reduce(0, +)); if grown.reduce(0, +) < 100 { die("hardly any trees") }

var none = Photos(), m4 = f.hills, m5 = f.city, sunAt = F4(sun, 0)
func frame(_ cb: MTLCommandBuffer) {
    func screen(_ p: String, _ to: [MTLTexture], _ from: [MTLTexture], add: Bool = false) {
        let d = pass(to); if add { d.colorAttachments[0].loadAction = .load }; let e = cb.makeRenderCommandEncoder(descriptor: d)!
        e.setRenderPipelineState(pipes[p]!); e.setVertexBytes(&f, length: fl, index: 0); e.setVertexTexture(from.first, index: 0); e.setFragmentBytes(&f, length: fl, index: 0); e.setFragmentBytes(&none, length: 64, index: 1); for (i, t) in from.enumerated() { e.setFragmentTexture(t, index: i) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
    }
    screen("skyFS", [sky0], []); screen("domeFS", [sky], [sky0, paint, paint])
    do { let e = cb.makeRenderCommandEncoder(descriptor: pass([], depth: planeMap))!; e.setRenderPipelineState(pipes["skinShadowVS"]!); e.setDepthStencilState(less); e.setVertexBytes(&f, length: fl, index: 2); e.setVertexBuffer(painted, offset: 0, index: 0)
        for m in [models[0], models[1], coat, seat] { var m = m; e.setVertexBytes(&m, length: 96, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36) }; e.endEncoding() }
    do { let e = cb.makeRenderCommandEncoder(descriptor: pass([], depth: cityMap))!; e.setDepthStencilState(less); e.setDepthClipMode(.clamp); e.setVertexBytes(&city, length: 80, index: 1); e.setVertexBytes(&m5, length: 64, index: 2)
        e.setRenderPipelineState(pipes["wallShadowVS"]!); e.setVertexBuffer(walls, offset: 0, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: edges.count * 6)
        e.setRenderPipelineState(pipes["roofShadowVS"]!); e.setVertexBuffer(tops, offset: 0, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: roofs.count)
        e.setRenderPipelineState(pipes["treeShadowVS"]!); e.setVertexBytes(&sunAt, length: 16, index: 4); e.setVertexBuffer(list, offset: 0, index: 5); for (i, t) in [photo, mask, heights].enumerated() { e.setVertexTexture(t, index: i) }; wood(e, 5, 24); e.endEncoding() }
    do { let e = cb.makeRenderCommandEncoder(descriptor: pass([], depth: hillMap))!; e.setRenderPipelineState(pipes["hillShadowVS"]!); e.setDepthStencilState(less); e.setDepthClipMode(.clamp); e.setVertexBuffer(ground, offset: 0, index: 0); e.setVertexBytes(&tile.offset, length: 16, index: 1); e.setVertexBytes(&m4, length: 64, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: index.count, indexType: .uint32, indexBuffer: groundIndex, indexBufferOffset: 0); e.endEncoding() }
    do {
        let d = MTLRenderPassDescriptor(); d.colorAttachments[0].texture = msColor; d.colorAttachments[0].resolveTexture = color; d.colorAttachments[0].loadAction = .dontCare; d.colorAttachments[0].storeAction = .multisampleResolve
        d.depthAttachment.texture = msDepth; d.depthAttachment.resolveTexture = depth; d.depthAttachment.loadAction = .clear; d.depthAttachment.clearDepth = 0; d.depthAttachment.storeAction = .multisampleResolve; d.depthAttachment.depthResolveFilter = .sample0
        let e = cb.makeRenderCommandEncoder(descriptor: d)!; e.setVertexBytes(&f, length: fl, index: 2); e.setFragmentBytes(&f, length: fl, index: 2)
        for (t, i) in [(sky, 2), (noise, 3), (planeMap, 4), (cityMap, 5), (hillMap, 8), (sea, 9), (last, 10), (street, 7), (mask, 6)] { e.setFragmentTexture(t, index: i) }
        e.setDepthStencilState(draws)
        e.setRenderPipelineState(pipes["modelFS"]!); e.setVertexBuffer(cube, offset: 0, index: 0); e.setVertexBytes(&models, length: 192, index: 1); e.setFragmentBytes(&models, length: 192, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: 2)
        e.setVertexBuffer(painted, offset: 0, index: 0); e.setFragmentTexture(paint, index: 0)
        e.setRenderPipelineState(pipes["skinFS"]!); e.setVertexBytes(&coat, length: 96, index: 1); e.setFragmentBytes(&coat, length: 96, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36)
        e.setRenderPipelineState(pipes["cabinFS"]!); e.setVertexBytes(&seat, length: 96, index: 1); e.setFragmentBytes(&seat, length: 96, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36)
        e.setCullMode(.back); e.setFrontFacing(.counterClockwise); e.setVertexBytes(&city, length: 80, index: 1); e.setFragmentTexture(photo, index: 0)
        e.setRenderPipelineState(pipes["wallFS"]!); e.setVertexBuffer(walls, offset: 0, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: edges.count * 6)
        e.setRenderPipelineState(pipes["roofFS"]!); e.setVertexBuffer(tops, offset: 0, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: roofs.count); e.setCullMode(.none)
        e.setRenderPipelineState(pipes["treeFS+leafy"]!); e.setVertexBuffer(list, offset: 0, index: 4); for (i, t) in [photo, mask, heights].enumerated() { e.setVertexTexture(t, index: i) }; wood(e, 4, (8 * 4) * 6)
        e.setCullMode(.back); e.setRenderPipelineState(pipes["terrainFS"]!); e.setVertexBuffer(ground, offset: 0, index: 0); e.setVertexBytes(&tile, length: 64, index: 1); e.setFragmentBytes(&tile, length: 64, index: 1); e.setFragmentTexture(photo, index: 1)
        e.drawIndexedPrimitives(type: .triangle, indexCount: index.count, indexType: .uint32, indexBuffer: groundIndex, indexBufferOffset: 0); e.setCullMode(.none)
        e.setDepthStencilState(tests); e.setRenderPipelineState(pipes["backdropFS"]!); e.setVertexBytes(&f, length: fl, index: 0); e.setVertexTexture(sky0, index: 0); e.setFragmentBytes(&f, length: fl, index: 0); e.setFragmentBytes(&none, length: 64, index: 1); e.setFragmentTexture(sky, index: 0); e.setFragmentTexture(paint, index: 12); e.setFragmentTexture(paint, index: 13); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.setRenderPipelineState(pipes["puffFS+blend"]!); e.setVertexBytes(&puffs, length: 64, index: 0); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 2)
        e.setRenderPipelineState(pipes["lampFS+blend"]!); e.setVertexBytes(&lamps, length: 64, index: 0); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 2)
        e.setRenderPipelineState(pipes["poolFS"]!); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 2); e.endEncoding()
    }
    screen("cloudFS", [cloud, cloudZ], [depth, noise, sky]); screen("mirrorFS", [mirror], [color, depth, sea]); screen("aoFS", [ao], [depth]); screen("brightFS", [glow[0]], [color, cloud, depth])
    for i in 1..<4 { screen("downFS", [glow[i]], [glow[i - 1]]) }; for i in (1..<4).reversed() { screen("upFS+blend", [glow[i - 1]], [glow[i]], add: true) }
    screen("airFS", [air], [depth, noise, cityMap, hillMap]); screen("airSoftFS", [airSoft], [air]); screen("postFS", [sharp], [color, cloud, cloudZ, depth, ao, glow[0], mirror, airSoft]); screen("motionFS", [ldr], [sharp, depth]); screen("lastFS", [last], [color])
    let b = cb.makeBlitCommandEncoder()!; b.generateMipmaps(for: last); b.endEncoding()
    screen("copyFS", [final], [ldr])
    let d = pass([final]); d.colorAttachments[0].loadAction = .load; let e = cb.makeRenderCommandEncoder(descriptor: d)!; var size = F4(Float(W), Float(H), 1, 0), clip = F4(); e.setRenderPipelineState(pipes["hudFS+blend"]!)
    e.setVertexBytes(&hud, length: hud.count * 48, index: 0); e.setVertexBytes(&size, length: 16, index: 1); e.setFragmentBytes(&size, length: 16, index: 1); e.setFragmentBytes(&clip, length: 16, index: 2); e.setFragmentTexture(atlas, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: hud.count); e.endEncoding()
}
func wood(_ e: MTLRenderCommandEncoder, _ slot: Int, _ vertices: Int) { for c in 0..<256 where grown[c] > 0 { var t = trees; t.cell.x = Float(c % 16 * 16); t.cell.y = Float(c / 16 * 16); e.setVertexBytes(&t, length: 48, index: 3); e.setVertexBufferOffset(c * 256, index: slot); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices, instanceCount: grown[c]) } }

var gpu: [Double] = [], cpu: [Double] = []
for _ in 0..<3 { let cb = queue.makeCommandBuffer()!, t = Date(); frame(cb); cpu.append(Date().timeIntervalSince(t) * 1000); cb.commit(); cb.waitUntilCompleted(); if let e = cb.error { die("\(e)") }; gpu.append((cb.gpuEndTime - cb.gpuStartTime) * 1000) }
print("a frame: \(String(format: "%.1f", gpu.min()!)) ms on the graphics chip, \(String(format: "%.2f", cpu.min()!)) ms to ask for it")
for (t, n) in [(sea, "sea"), (sky, "sky"), (color, "color"), (depth, "depth"), (cloud, "cloud"), (ao, "ao"), (mirror, "mirror"), (airSoft, "air"), (sharp, "post"), (last, "last"), (final, "final"), (planeMap, "shadow")] { save(t, n) }
save(noise, "noise"); save(noise, "noise3", level: 3); save(sea, "sea3", level: 3); save(last, "last2", level: 2)

// Pictures that come and go on other threads while frames are drawn, as when the land loads.
DispatchQueue.concurrentPerform(iterations: 400) { i in
    if i % 20 == 0 { let cb = queue.makeCommandBuffer()!, d = pass([target(hdr, 64, 64)]), e = cb.makeRenderCommandEncoder(descriptor: d)!; e.setRenderPipelineState(pipes["skyFS"]!); e.setFragmentBytes(&f, length: fl, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); cb.commit(); if i % 40 == 0 { cb.waitUntilCompleted() } }
    else { _ = picture(.rgba8Unorm, 32, mips: i % 3 == 0) { u, v in F4(u, v, 0, 1) } }
}
let end = queue.makeCommandBuffer()!; end.commit(); end.waitUntilCompleted(); if let e = end.error { die("\(e)") }
print("all drawn")
