// Draws one frame: sky, terrain, aircraft, clouds, then upscales and adds the instruments.
import Foundation
import Metal
import MetalFX
import QuartzCore
import simd

/// Must match `Frame` in Shaders.metal.
struct FrameU {
    var viewProj = matrix_identity_float4x4
    var camDir = F4.zero, camRight = F4.zero, camUp = F4.zero, sun = F4.zero
    var up = F4.zero, east = F4.zero, north = F4.zero, anchorEast = F4.zero, anchorNorth = F4.zero
    var shadow = matrix_identity_float4x4
    var size = F4.zero, cloud = F4.zero, grade = F4.zero, sunColor = F4.zero
    var city = matrix_identity_float4x4, cityInfo = F4.zero // building shadows: x = metres per texel, y = on
    var mood = F4(0, 1, 0, 0), beam = F4.zero, beamDir = F4.zero // x = night, y = haze; the landing light: position, on; direction
    var hills = matrix_identity_float4x4, hillInfo = F4.zero, fx = F4.zero, fx2 = F4.zero
    var rain = F4.zero, land = F4(0, 0, 1e5, 0), bolt = F4.zero, glassX = F4.zero, glassY = F4.zero, glassZ = F4.zero
    var was = matrix_identity_float4x4, wasPlane = matrix_identity_float4x4, body = matrix_identity_float4x4, bodyLow = F4.zero, bodyHigh = F4.zero, motion = F4.zero, extra = F4.zero, glowA = F4.zero, glowB = F4.zero, glowUp = F4.zero
}
struct ModelU { var model: float4x4, color: F4, pbr: F4 }
struct TileU { var offset: F4, parentUV: F4, maskUV: F4, size: F4 }
struct RainU { var box, shift, fall: F4 }
struct Puff { var posSize: F4, color: F4 }

struct Camera {
    var pos = D3(Earth.a + 5000, 0, 0), dir = D3(0, 0, 1), up = D3(1, 0, 0), fov = 60.0 // fov is across the wider side
}
/// Everything the renderer needs to know about one frame.
struct Scene {
    var camera = Camera()
    var pilot: Aircraft? // the aircraft even when it is not drawn, as from the cockpit
    var plane: Aircraft?, planeType = "prop", spin = 0.0, engine = true
    var rings: [Ring] = [], nextRing = 0
    var puffs: [(pos: D3, size: Float, color: F4)] = []
    var others: [Traffic.Craft] = [], boats: [Boats.Craft] = [], vehicles: [Roads.Car] = [], cockpit = false, readout = Readout() // readout: what the instruments show
    var clouds = true, cloudBase = 2500.0
    var falling = 0.0, flakes = 0.0, wet = 0.0, white = 0.0, snowLine = 1e5, dull = 0.0 // rain or snow at the camera; how much of it is snow; how wet and how snowy the ground is; how dark it is under the clouds
    var rainMoved = D3.zero, snowMoved = D3.zero, rainSpeed = D3.zero, snowSpeed = D3.zero, eyeSpeed = D3.zero // how far the drops and flakes have come, how fast they move, and how fast the camera does
    var glass = 0.0, glassRun = 0.0 // drops in front of the pilot, and how far they have run
    var bolt: [(a: D3, b: D3, wide: Float)] = [], boltAt = D3.zero, flash = 0.0, cloudTall = 1500.0, runwayLamps = 0 // lightning, and how bright it is now; how many of the lamps are on a runway
    var lamps: [Lamp] = [], haze = 1.0, fogFloor = 0.0, cloudAmount = 0.5
    var light = Light.midday, sun: D3? // which way the sun is, or at night the moon. Without it, where `light` puts it
    var lit = 0.0, after = 0.0 // how far the lamps of the towns are on; how much light the sky keeps while the sun is just below the horizon
    var moonlit = 1.0, day = 1.0, dusk = 1.0 // how far the moon has taken over; how high the sun is; how little is left of it after sunset
    var anchor = D3(Earth.a, 0, 0), time = 0.0
    var ground = 0.0, photoreal = false
    var hud: [HudBatch] = []
    var parked: [Aprons.Parked] = [], towers: [Aprons.Parked] = [], pools: [D3] = [], standing = 0 // what is on the ground at airports, the light on the aprons, and a number that changes when something new stands there
    var ribbons: [RibbonU] = [], cone = 0.0
    var pale: Float { 0.07 + Float((1.5 + day) * dusk * (1 - 0.6 * dull)) } // vapour, and how bright white things are
}
enum Light: String, CaseIterable { case morning, midday, sunset, night }

final class Renderer {
    static let near: Float = 0.1, hdr = MTLPixelFormat.rgba16Float
    let device: MTLDevice, queue: MTLCommandQueue, globe: Globe, city: City, photo: Photoreal
    private let lib: MTLLibrary
    private var terrainAll, block: MTLRenderPipelineState!, tileBuffers: [MTLBuffer] = [] // terrainAll: only where a shader can reach many pictures at once
    private var domeP, airP, airSoftP, lastP, motionP, cabinP, mirrorP, sky, clouds, terrain, backdrop, opaque, blended, skinP, skinClear, skinShadowP, puffP, lampP, gleamP, rainP, boltP, wakeP, wallP, roofP, treeP, leafP, treeShadowP, photoP, stripP, poolP, ribbonP, coneP, wallShadowP, roofShadowP, markShadowP, hillP, aoP, brightP, downP, upP, post, copy, hudP: MTLRenderPipelineState!
    private var draws, tests, none: MTLDepthStencilState!
    /// How many samples smooth the edges in each pixel. Fixed once the game has started, as every pipeline is built for it.
    static let samples: Int = {
        if CommandLine.arguments.contains("--shot") || CommandLine.arguments.contains("--bench") { return ProcessInfo.processInfo.environment["SKYBOUND_SMOOTH"] == "2" ? 2 : 4 }
        let saved = UserDefaults.standard.data(forKey: "options").flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }, g = saved?["gfx"] as? [String: Any]
        return g?["smooth"] as? Int == 2 ? 2 : 4
    }()
    private var look = Graphics()
    /// Takes on new graphics settings.
    func tune(_ g: Graphics) {
        let n = [2048, 2048, 4096, 6144][clamp(g.shadows, 0, 3)]; look = g
        if n != cityTexels {
            cityTexels = n; let x = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth16Unorm, width: n, height: n, mipmapped: false); x.usage = [.renderTarget, .shaderRead]; x.storageMode = .private
            cityMap = device.makeTexture(descriptor: x)!; cityNext = device.makeTexture(descriptor: x)!; shade = Shade(); job = nil
        }
    }
    private let skies: Skies, plainSky: MTLTexture, noise: MTLTexture, skyLUT: MTLTexture, shadowMap: MTLTexture, blank: MTLTexture
    private var cityMap: MTLTexture, cityNext: MTLTexture, hillMap: MTLTexture, sea: MTLTexture, waves: MTLComputePipelineState
    private var models: [String: Model] = [:]
    private lazy var cockpit = Cockpit(device, queue)
    private lazy var boats = Boats.shapes(device)
    private lazy var vehicles = Roads.shapes(device)
    private lazy var stands = Aprons.shapes(device)
    private lazy var tower = Aprons.tower(device)
    private let inFlight = DispatchSemaphore(value: 3)
    private var slot = 0, hudBuffers: [MTLBuffer], puffBuffers: [MTLBuffer], lampBuffers: [MTLBuffer]
    private var cloudsScale = 0.5

    private struct Targets { var w = 0, h = 0, outW = 0, outH = 0; var msColor, msDepth, color, depth, cloud, cloudZ, ao, mirror, air, airSoft, last, sharp, ldr, big: MTLTexture!; var glow: [MTLTexture] = []; var scaler: MTLFXSpatialScaler? }
    private var t = Targets()
    static let maxLamps = 8000
    private(set) var renderSize = (0, 0)
    private(set) var gpuMs = 0.0
    private(set) var frames = 0

    init(resources: URL) throws {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { throw NSError(domain: "Skybound", code: 1, userInfo: [NSLocalizedDescriptionKey: "This Mac has no Metal graphics support."]) }
        home = resources; device = d; queue = q; globe = Globe(device: d); city = City(globe: globe); photo = Photoreal(globe: globe, resources: resources)
        // Compiled here because the offline Metal compiler is a separate Xcode download. macOS caches the result.
        lib = try d.makeLibrary(source: String(contentsOf: resources.appendingPathComponent("Shaders.metal"), encoding: .utf8), options: nil)

        func tex(_ f: MTLPixelFormat, _ w: Int, _ h: Int, _ usage: MTLTextureUsage) -> MTLTexture {
            let x = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false); x.usage = usage; x.storageMode = .private
            return d.makeTexture(descriptor: x)!
        }
        plainSky = tex(Self.hdr, 192, 192, [.renderTarget, .shaderRead]); skyLUT = tex(Self.hdr, 1024, 512, [.renderTarget, .shaderRead]); skies = Skies(resources, d, q)
        shadowMap = tex(.depth32Float, 1024, 1024, [.renderTarget, .shaderRead])
        blank = d.makeTexture(descriptor: MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false))!
        cityMap = tex(.depth16Unorm, 4096, 4096, [.renderTarget, .shaderRead])
        cityNext = tex(.depth16Unorm, 4096, 4096, [.renderTarget, .shaderRead])
        let w = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: 256, height: 256, mipmapped: true); w.usage = [.shaderRead, .shaderWrite]; w.storageMode = .private
        sea = d.makeTexture(descriptor: w)!; waves = try d.makeComputePipelineState(function: lib.makeFunction(name: "seaCS")!)
        hillMap = tex(.depth16Unorm, 2048, 2048, [.renderTarget, .shaderRead])
        let n = MTLTextureDescriptor(); n.textureType = .type3D; n.pixelFormat = .rgba8Unorm; n.width = 96; n.height = 96; n.depth = 96
        n.mipmapLevelCount = 6; n.usage = [.shaderRead, .shaderWrite]; n.storageMode = .private
        noise = d.makeTexture(descriptor: n)!
        hudBuffers = (0..<3).map { _ in d.makeBuffer(length: 1 << 21, options: .storageModeShared)! }
        lampBuffers = (0..<3).map { _ in d.makeBuffer(length: Self.maxLamps * 32, options: .storageModeShared)! }
        puffBuffers = (0..<3).map { _ in d.makeBuffer(length: 1 << 17, options: .storageModeShared)! }

        func pipe(_ v: String, _ f: String?, _ formats: [MTLPixelFormat], depth: Bool = false, samples: Int = 1, blend: Bool = false, leafy: Bool? = nil, short: Bool = false, over: Bool = false) throws -> MTLRenderPipelineState {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = lib.makeFunction(name: v)
            if var leafy, let f { // leaves thin out through the samples of each pixel, so their edges stay smooth
                let k = MTLFunctionConstantValues(); k.setConstantValue(&leafy, type: .bool, index: 0); p.fragmentFunction = try lib.makeFunction(name: f, constantValues: k); p.isAlphaToCoverageEnabled = leafy; p.isAlphaToOneEnabled = leafy
            } else { p.fragmentFunction = f.flatMap(lib.makeFunction(name:)) }
            p.rasterSampleCount = samples
            for (i, x) in formats.enumerated() {
                let c = p.colorAttachments[i]!; c.pixelFormat = x
                if over { c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .destinationColor; c.sourceAlphaBlendFactor = .zero; c.destinationRGBBlendFactor = .one; c.destinationAlphaBlendFactor = .one } // light falling on what is already there
                if blend { c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha }
            }
            if depth { p.depthAttachmentPixelFormat = short ? .depth16Unorm : .depth32Float }
            return try d.makeRenderPipelineState(descriptor: p)
        }
        let s = Self.samples
        sky = try pipe("fullVS", "skyFS", [Self.hdr]); domeP = try pipe("domeVS", "domeFS", [Self.hdr])
        clouds = try pipe("fullVS", "cloudFS", [Self.hdr, .r32Float])
        if d.supportsFamily(.metal3), d.argumentBuffersSupport == .tier2 { terrainAll = try? pipe("terrainAllVS", "terrainAllFS", [Self.hdr], depth: true, samples: s) }
        block = try pipe("blockVS", "blockFS", [Self.hdr], depth: true, samples: s)
        terrain = try pipe("terrainVS", "terrainFS", [Self.hdr], depth: true, samples: s)
        backdrop = try pipe("domeVS", "backdropFS", [Self.hdr], depth: true, samples: s)
        opaque = try pipe("modelVS", "modelFS", [Self.hdr], depth: true, samples: s)
        blended = try pipe("modelVS", "modelFS", [Self.hdr], depth: true, samples: s, blend: true)
        puffP = try pipe("puffVS", "puffFS", [Self.hdr], depth: true, samples: s, blend: true)
        lampP = try pipe("lampVS", "lampFS", [Self.hdr], depth: true, samples: s, blend: true)
        gleamP = try pipe("gleamVS", "gleamFS", [Self.hdr], depth: true, samples: s, blend: true); rainP = try pipe("rainVS", "rainFS", [Self.hdr], depth: true, samples: s, blend: true); boltP = try pipe("boltVS", "boltFS", [Self.hdr], blend: true)
        poolP = try pipe("poolVS", "poolFS", [Self.hdr], depth: true, samples: s, over: true); ribbonP = try pipe("ribbonVS", "ribbonFS", [Self.hdr], depth: true, samples: s, blend: true); coneP = try pipe("coneVS", "coneFS", [Self.hdr], depth: true, samples: s, blend: true)
        wakeP = try pipe("wakeVS", "wakeFS", [Self.hdr], depth: true, samples: s, blend: true)
        wallP = try pipe("wallVS", "wallFS", [Self.hdr], depth: true, samples: s)
        roofP = try pipe("roofVS", "roofFS", [Self.hdr], depth: true, samples: s)
        treeP = try pipe("treeVS", "treeFS", [Self.hdr], depth: true, samples: s, leafy: false)
        leafP = try pipe("treeVS", "treeFS", [Self.hdr], depth: true, samples: s, leafy: true)
        treeShadowP = try pipe("treeShadowVS", nil, [], depth: true, short: true)
        photoP = try pipe("photoVS", "photoFS", [Self.hdr], depth: true, samples: s)
        stripP = try pipe("stripVS", "stripFS", [Self.hdr], depth: true, samples: s)
        wallShadowP = try pipe("wallShadowVS", nil, [], depth: true, short: true)
        markShadowP = try pipe("shadowVS", nil, [], depth: true, short: true)
        roofShadowP = try pipe("roofShadowVS", nil, [], depth: true, short: true)
        skinShadowP = try pipe("skinShadowVS", nil, [], depth: true)
        skinP = try pipe("skinVS", "skinFS", [Self.hdr], depth: true, samples: s)
        cabinP = try pipe("cabinVS", "cabinFS", [Self.hdr], depth: true, samples: s)
        skinClear = try pipe("skinVS", "skinFS", [Self.hdr], depth: true, samples: s, blend: true)
        hillP = try pipe("hillShadowVS", nil, [], depth: true, short: true)
        aoP = try pipe("fullVS", "aoFS", [.rg16Float]); mirrorP = try pipe("fullVS", "mirrorFS", [Self.hdr]); airP = try pipe("fullVS", "airFS", [Self.hdr]); airSoftP = try pipe("fullVS", "airSoftFS", [Self.hdr]); lastP = try pipe("fullVS", "lastFS", [Self.hdr]); motionP = try pipe("fullVS", "motionFS", [.bgra8Unorm]); brightP = try pipe("fullVS", "brightFS", [.rg11b10Float]); downP = try pipe("fullVS", "downFS", [.rg11b10Float]); upP = try pipe("fullVS", "upFS", [.rg11b10Float], blend: true)
        post = try pipe("fullVS", "postFS", [.bgra8Unorm])
        copy = try pipe("fullVS", "copyFS", [.bgra8Unorm])
        hudP = try pipe("hudVS", "hudFS", [.bgra8Unorm], blend: true)
        func state(_ c: MTLCompareFunction, _ write: Bool) -> MTLDepthStencilState { let x = MTLDepthStencilDescriptor(); x.depthCompareFunction = c; x.isDepthWriteEnabled = write; return d.makeDepthStencilState(descriptor: x)! }
        draws = state(.greater, true); tests = state(.greaterEqual, false); none = state(.less, true)
        for name in ["prop", "jet", "airliner", "hyper", "endless", "ring"] { models[name] = try Model(resources.appendingPathComponent("\(name).glb"), d) }

        Landmarks.load(d)
        city.treeFinder = try d.makeComputePipelineState(function: lib.makeFunction(name: "treeCS")!)
        let cb = q.makeCommandBuffer()!, c = cb.makeComputeCommandEncoder()!
        c.setComputePipelineState(try d.makeComputePipelineState(function: lib.makeFunction(name: "noiseCS")!))
        c.setTexture(noise, index: 0)
        c.dispatchThreads(MTLSize(width: 96, height: 96, depth: 96), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 4)); c.endEncoding()
        let b = cb.makeBlitCommandEncoder()!; b.generateMipmaps(for: noise); b.endEncoding(); cb.commit()
    }

    /// The shape to draw. Real aircraft are read when first needed, and until then the one they are like stands in.
    private func model(_ id: String) -> Model? {
        if let m = models[id] { return m }
        let like = Spec.kind(id); guard Spec.real.contains(where: { $0.type == id }) else { return nil }
        if asked.insert(id).inserted { let url = home.appendingPathComponent("\(id).glb"), d = device
            DispatchQueue.global(qos: .userInitiated).async { let m = try? Model(url, d); DispatchQueue.main.async { if let m { self.models[id] = m } } } }
        return models[like]
    }
    private var asked: Set<String> = []
    private let home: URL
    func ready(_ id: String) { if models[id] == nil, Spec.real.contains(where: { $0.type == id }), let m = try? Model(home.appendingPathComponent("\(id).glb"), device) { models[id] = m; asked.insert(id) } }
    /// Where to draw the player's aircraft. One with a tail wheel leans back on it until it is rolling fast enough to lift the tail.
    static func resting(_ p: Aircraft) -> (pos: D3, f: D3, u: D3) {
        let slow = clamp(1 - length(p.vel) / 18, 0, 1); guard p.onGround, p.spec.shape == nil, p.spec.tail > 0, slow > 0 else { return (p.pos, p.f, p.u) }
        let a = p.spec.tail * rad * slow * slow * (3 - 2 * slow), f = p.f * cos(a) + p.u * sin(a), u = p.u * cos(a) - p.f * sin(a), touch = p.pos + p.f * p.spec.wheel - p.u * p.spec.gearHeight
        return (touch - f * p.spec.wheel + u * p.spec.gearHeight, f, u)
    }
    func wings(_ id: String) -> F3? { model(id)?.tip }
    func wheel(_ id: String) -> F3? { model(id)?.wheel }
    /// Everything standing at airports, as parts to draw many at once. `plain` leaves out those shown as full models.
    private func standing(_ s: Scene, _ eye: D3, look dir: D3?, plain: Set<Int> = []) -> [(Model.Part, ModelU)] {
        var out: [(Model.Part, ModelU)] = []; let flood: Float = s.lit > 0.5 ? -0.3 : 0
        for (i, c) in s.parked.enumerated() where !plain.contains(i) {
            let to = c.pos - eye; if let dir { let d = length(to); if d > 120, dot(to, dir) < d * 0.35 { continue } }
            let m = Self.placement(c.pos, c.f, c.u, 1, eye), tint = Aprons.paint(c)
            for p in stands[c.kind.rawValue] { out.append((p, ModelU(model: m, color: p.node == "hull" ? tint ?? p.color : p.color, pbr: F4(0, p.rough, 0, flood)))) }
        }
        for c in s.towers { let m = Self.placement(c.pos, c.f, c.u, 1, eye); for p in tower { out.append((p, ModelU(model: m, color: p.color, pbr: F4(0, p.rough, 0, 0)))) } }
        return out
    }
    /// Reads a FlightGear aircraft, off the main thread.
    func guest(_ url: URL) throws -> (FlightGear.Craft, Model) { let (c, m) = try FlightGear.aircraft(url); return (c, Model(m, stand: FlightGear.stand(m, c), queue)) }
    func keep(_ m: Model?, as id: String) { models = models.filter { !$0.key.hasPrefix("/") }; if let m { models[id] = m } }
    func has(_ id: String) -> Bool { models[id] != nil }

    private func resize(_ w: Int, _ h: Int, _ outW: Int, _ outH: Int) {
        if t.w == w && t.h == h && t.outW == outW && t.outH == outH { return }
        func tex(_ f: MTLPixelFormat, _ w: Int, _ h: Int, ms: Bool = false, _ usage: MTLTextureUsage = [.renderTarget, .shaderRead]) -> MTLTexture {
            let x = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(w, 1), height: max(h, 1), mipmapped: false)
            if ms { x.textureType = .type2DMultisample; x.sampleCount = Self.samples; x.usage = .renderTarget; x.storageMode = .passing } else { x.usage = usage; x.storageMode = .private }
            return device.makeTexture(descriptor: x)!
        }
        t = Targets(w: w, h: h, outW: outW, outH: outH)
        t.msColor = tex(Self.hdr, w, h, ms: true); t.msDepth = tex(.depth32Float, w, h, ms: true)
        t.color = tex(Self.hdr, w, h); t.depth = tex(.depth32Float, w, h)
        t.cloud = tex(Self.hdr, w / 2, h / 2); t.cloudZ = tex(.r32Float, w / 2, h / 2); t.ao = tex(.rg16Float, w / 2, h / 2); t.mirror = tex(Self.hdr, w / 2, h / 2)
        t.air = tex(Self.hdr, w / 4, h / 4); t.airSoft = tex(Self.hdr, w / 4, h / 4); t.sharp = tex(.bgra8Unorm, w, h)
        let small = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.hdr, width: max(w / 4, 1), height: max(h / 4, 1), mipmapped: true); small.usage = [.renderTarget, .shaderRead]; small.storageMode = .private
        t.last = device.makeTexture(descriptor: small)!; before = nil
        t.glow = (2...6).map { tex(.rg11b10Float, w >> $0, h >> $0) }
        t.ldr = tex(.bgra8Unorm, w, h)
        if w < outW || h < outH {
            let x = MTLFXSpatialScalerDescriptor()
            x.inputWidth = w; x.inputHeight = h; x.outputWidth = outW; x.outputHeight = outH
            x.colorTextureFormat = .bgra8Unorm; x.outputTextureFormat = .bgra8Unorm; x.colorProcessingMode = .perceptual
            if let s = x.makeSpatialScaler(device: device) {
                t.big = tex(.bgra8Unorm, outW, outH, s.outputTextureUsage.union([.shaderRead, .renderTarget])); t.scaler = s
                t.ldr = tex(.bgra8Unorm, w, h, s.colorTextureUsage.union([.renderTarget, .shaderRead]))
                s.colorTexture = t.ldr; s.outputTexture = t.big
            }
        }
        renderSize = (w, h)
    }

    /// Where the sun is. Sunrise and sunset use a fixed height so every place gets good light.
    static func sun(_ light: Light, _ l: Local) -> D3 {
        let dec = (l.lat >= 0 ? 23.4 : -23.4) * rad, la = l.lat * rad
        func at(_ hour: Double) -> D3 {
            let sl = sin(la), cl = cos(la), sd = sin(dec), cd = cos(dec), ch = cos(hour)
            let el: Double = asin(clamp(sl * sd + cl * cd * ch, -1, 1))
            let az: Double = atan2(-cd * sin(hour), sd * cl - cd * sl * ch)
            let flat: D3 = l.north * cos(az) + l.east * sin(az)
            return l.up * sin(el) + flat * cos(el)
        }
        func hour(_ el: Double) -> Double { acos(clamp((sin(el * rad) - sin(la) * sin(dec)) / max(cos(la) * cos(dec), 0.05), -1, 1)) }
        switch light { case .morning: return at(-hour(24)); case .midday: return at(18 * rad); case .sunset: return at(hour(7)); case .night: return at(-hour(38)) } // at night, the moon
    }
    /// The sun as the earth turns under it for some seconds, seen from the ground.
    static func turned(_ sun: D3, _ seconds: Double) -> D3 { rotate(sun, D3(0, 0, 1), -2 * .pi * (seconds / 86_400).truncatingRemainder(dividingBy: 1)) }
    static func sunColor(_ height: Double) -> F3 {
        let el = max(asin(clamp(height, -1, 1)) / rad, 0), m = 1 / (sin(el * rad) + 0.50572 * pow(el + 6.07995, -1.6364))
        let depth = D3(0.0464, 0.108, 0.2648) + D3(repeating: 0.0066) + D3(0.0098, 0.0282, 0.0013)
        let k = 7 * clamp((el + 0.5) * 2, 0, 1)
        return F3(D3(exp(-depth.x * m), exp(-depth.y * m), exp(-depth.z * m)) * k)
    }

    // MARK: building shadows

    /// The sun and the buildings stand still, so this map is redrawn only after moving a way or when buildings load.
    private var cityTexels = 4096
    private static let cityDeep = 9000.0
    private struct Shade { var centre = D3.zero, half = 0.0, x = D3.zero, y = D3.zero, z = D3.zero, version = -1, at = -9.0 }
    /// A new map takes shape over several frames while the old one stays in use, so no single frame is slow.
    private struct ShadeJob { var shade: Shade, eye: D3, tiles: [CityTile], marks: [Landmark], props: [(Model.Part, ModelU)], woods: [(tile: CityTile, u: TreeU, count: Int)], begun = false }
    private var shade = Shade(), job: ShadeJob?
    private func cityShadows(_ cb: MTLCommandBuffer, _ s: Scene, _ f: inout FrameU, force: Bool) {
        let near = landmarks(s.camera.pos)
        guard look.shadows > 0, !city.drawn.isEmpty || !near.isEmpty || !city.groves.isEmpty || !s.parked.isEmpty else { return }
        let c = s.camera, l = Local(c.pos), agl = max(l.alt - s.ground, 0), ahead = reject(c.dir, l.up), sun = s.sun ?? Self.sun(s.light, Local(s.anchor))
        let half = agl < 900 ? 2200.0 : agl < 2000 ? 3600 : 6000
        let z = -sun, x = normalize(cross(z, abs(z.z) < 0.9 ? D3(0, 0, 1) : D3(1, 0, 0))), y = cross(x, z)
        var centre = c.pos - l.up * agl + ahead * (half * 0.62)
        let texel = 2 * half / Double(cityTexels)
        // Line the map up with whole texels so shadow edges do not shift when it moves.
        let o = centre - s.anchor; centre = s.anchor + x * ((dot(o, x) / texel).rounded() * texel) + y * ((dot(o, y) / texel).rounded() * texel) + z * dot(o, z)
        let known = job?.shade ?? shade, version = city.version &+ s.standing &* 1_000_003 // changes with the buildings and with what is parked
        let moved = half != known.half || dot(z, known.z) < 0.99999 || length(centre - known.centre) > half * 0.2, all = shade.version < 0 || (force && known.version != version) || length(centre - shade.centre) > half || dot(z, shade.z) < 0.999
        if moved || all || (known.version != version && globe.now - known.at > 0.4 && job == nil) {
            let new = Shade(centre: centre, half: half, x: x, y: y, z: z, version: version, at: globe.now)
            job = ShadeJob(shade: new, eye: c.pos, tiles: city.casters { t in let d = t.middle - centre; return abs(dot(d, x)) < half + t.radius && abs(dot(d, y)) < half + t.radius }, marks: near, props: agl < 2500 ? standing(s, centre, look: nil) : [], woods: city.shadyGroves(c.pos, reach: min(1500, city.treeRange)))
        }
        while job != nil { shadePart(cb, f, sun, all: all); if !all { break } }
        f.city = cityMatrix(c.pos); f.cityInfo = F4(Float(2 * shade.half / Double(cityTexels)), 1, Float(1 / Self.cityDeep), Float(1 / Double(cityTexels)))
    }
    /// Draws the next part of the shadow map in the making, and puts it to use once complete.
    private func shadePart(_ cb: MTLCommandBuffer, _ f: FrameU, _ sun: D3, all: Bool) {
        guard var j = job else { return }
        let n = j.shade, p = MTLRenderPassDescriptor(); p.depthAttachment.texture = cityNext; p.depthAttachment.loadAction = j.begun ? .load : .clear; p.depthAttachment.clearDepth = 1; p.depthAttachment.storeAction = .store
        let e = cb.makeRenderCommandEncoder(descriptor: p)!; var m = cityMatrix(n.centre, n), work = all ? Int.max : 80_000 // triangles, or thereabouts
        e.setDepthStencilState(none); e.setDepthClipMode(.clamp); j.begun = true
        let texel = 2 * n.half / Double(cityTexels); e.setVertexBytes(&m, length: 64, index: 2)
        if !j.marks.isEmpty {
            var g = f; g.shadow = m; e.setRenderPipelineState(markShadowP); e.setVertexBytes(&g, length: MemoryLayout<FrameU>.stride, index: 2)
            for l in j.marks { let m = Self.frame(l, n.centre); for p in l.parts { draw(e, p, ModelU(model: m, color: p.color, pbr: .zero), fragment: false) } }
            e.setVertexBytes(&m, length: 64, index: 2); j.marks = []
        }
        if !j.props.isEmpty { var g = f; g.shadow = m; e.setRenderPipelineState(markShadowP); e.setVertexBytes(&g, length: MemoryLayout<FrameU>.stride, index: 2); drawMany(e, j.props, fragment: false); e.setVertexBytes(&m, length: 64, index: 2); j.props = [] }
        while work > 0, let t = j.tiles.popLast() {
            var u = cityU(t, n.centre, 1); let a = t.amount(Float(texel * 3)); work -= a.walls * 2 + a.roofs / 3 + 4000
            e.setVertexBytes(&u, length: MemoryLayout<CityU>.stride, index: 1)
            if a.walls > 0 { e.setRenderPipelineState(wallShadowP); e.setVertexBuffer(t.walls, offset: 0, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: a.walls * 6) } // a tile may have none, and a draw of nothing stops Xcode's graphics checker
            if a.roofs > 0 { e.setRenderPipelineState(roofShadowP); e.setVertexBuffer(t.roofs, offset: 0, index: 0); e.drawIndexedPrimitives(type: .triangle, indexCount: a.roofs, indexType: .uint32, indexBuffer: t.roofIndex!, indexBufferOffset: 0) }
        }
        if work > 0, !j.woods.isEmpty {
            e.setRenderPipelineState(treeShadowP)
            var toSun = F4(F3(sun), 0), last: CityTile?; e.setVertexBytes(&toSun, length: 16, index: 4)
            while work > 0, let g = j.woods.popLast() {
                guard let stand = g.tile.stand else { continue }; work -= g.count * 24
                if last !== g.tile { last = g.tile; var u = cityU(g.tile, n.centre, 1); e.setVertexBytes(&u, length: MemoryLayout<CityU>.stride, index: 1); e.setVertexTexture(g.tile.photo, index: 0); e.setVertexTexture(g.tile.mask!.texture, index: 1); e.setVertexTexture(g.tile.heights, index: 2); e.setVertexBuffer(stand, offset: 0, index: 5) }
                e.setVertexBufferOffset((Int(g.u.cell.y) + Int(g.u.cell.x) / 16) * 256, index: 5)
                var u = g.u; u.eye = F4(F3(j.eye - n.centre), 0); e.setVertexBytes(&u, length: MemoryLayout<TreeU>.stride, index: 3)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 24, instanceCount: g.count)
            }
        }
        e.endEncoding()
        if j.tiles.isEmpty && j.woods.isEmpty { shade = n; swap(&cityMap, &cityNext); job = nil } else { job = j }
    }
    // MARK: shadows of the land

    private var land = Shade(), landKeys = 0, landLook = -9.0, landDeep = 1.0
    /// Mountains between here and the sun. Redrawn after flying a way, or when finer land has loaded.
    private func hillShadows(_ cb: MTLCommandBuffer, _ s: Scene, _ f: inout FrameU, force: Bool) {
        let c = s.camera, l = Local(c.pos), agl = max(l.alt - s.ground, 0), sun = s.sun ?? Self.sun(s.light, Local(s.anchor)), height = dot(sun, l.up)
        guard look.light > 1, look.shadows > 0, !s.photoreal, agl < 25_000, height > 0.01, height < 0.97 else { land.version = -1; return }
        let half = agl < 5000 ? 24_000.0 : 60_000.0, z = -sun, x = normalize(cross(z, abs(z.z) < 0.9 ? D3(0, 0, 1) : D3(1, 0, 0))), y = cross(x, z), texel = 2 * half / 2048
        var centre = c.pos - l.up * agl; let o = centre - s.anchor; centre = s.anchor + x * ((dot(o, x) / texel).rounded() * texel) + y * ((dot(o, y) / texel).rounded() * texel) + z * dot(o, z)
        let moved = land.version < 0 || land.half != half || dot(z, land.z) < 0.99999 || length(centre - land.centre) > half * 0.12
        if moved || force || globe.now - landLook > 0.7 {
            landLook = globe.now; let nodes = globe.hills(around: centre, reach: half * 1.2)
            var h = Hasher(); for n in nodes { h.combine(n.key) }; let keys = h.finalize()
            if moved || keys != landKeys {
                landKeys = keys; land = Shade(centre: centre, half: half, x: x, y: y, z: z, version: 1, at: globe.now); landDeep = half * 2.8
                let p = MTLRenderPassDescriptor(); p.depthAttachment.texture = hillMap; p.depthAttachment.loadAction = .clear; p.depthAttachment.clearDepth = 1; p.depthAttachment.storeAction = .store
                let e = cb.makeRenderCommandEncoder(descriptor: p)!; var m = shadowMatrix(centre, land, landDeep)
                e.setRenderPipelineState(hillP); e.setDepthStencilState(none); e.setDepthClipMode(.clamp); e.setVertexBytes(&m, length: 64, index: 2)
                for n in nodes { var o = F4(F3(n.centre - centre), 0); e.setVertexBuffer(n.mesh, offset: 0, index: 0); e.setVertexBytes(&o, length: 16, index: 1); e.drawIndexedPrimitives(type: .triangle, indexCount: globe.indexCount, indexType: .uint16, indexBuffer: globe.indices, indexBufferOffset: 0) }
                e.endEncoding()
            }
        }
        f.hills = shadowMatrix(c.pos, land, landDeep); f.hillInfo = F4(Float(2 * land.half / 2048), 1, Float(land.half / 24_000 * 38 / landDeep), 1 / 2048)
    }
    private func landmarks(_ eye: D3) -> [Landmark] { city.on && !city.hidden ? Landmarks.all.filter { length($0.anchor - eye) < 32_000 } : [] }
    private static func frame(_ l: Landmark, _ eye: D3) -> float4x4 { float4x4(F4(F3(l.east), 0), F4(F3(l.north), 0), F4(F3(l.up), 0), F4(F3(l.anchor - eye), 1)) }
    /// From positions relative to `origin` into the shadow map.
    private func cityMatrix(_ origin: D3, _ given: Shade? = nil) -> float4x4 {
        shadowMatrix(origin, given ?? shade, Self.cityDeep)
    }
    private func shadowMatrix(_ origin: D3, _ shade: Shade, _ deep: Double) -> float4x4 {
        let k = 1 / shade.half, X = F3(shade.x * k), Y = F3(shade.y * k), Z = F3(shade.z / deep), o = origin - shade.centre
        return float4x4(F4(X.x, Y.x, Z.x, 0), F4(X.y, Y.y, Z.y, 0), F4(X.z, Y.z, Z.z, 0), F4(Float(dot(o, shade.x) * k), Float(dot(o, shade.y) * k), Float(0.5 + dot(o, shade.z) / deep), 1))
    }
    private func cityU(_ t: CityTile, _ eye: D3, _ grow: Float) -> CityU { CityU(offset: F4(F3(t.centre - eye), grow), east: F4(F3(t.east), 0), north: F4(F3(t.north), 0), up: F4(F3(t.up), 0), size: F4(Float(t.width), Float(t.depth), 0, 0)) }

    /// Chooses and requests tiles for this view, and fills in the shared numbers.
    private func prepare(_ s: Scene, _ w: Int, _ h: Int) -> FrameU {
        let c = s.camera, l = Local(c.pos), right = normalize(cross(c.dir, c.up)), up = cross(right, c.dir)
        let aspect = Double(w) / Double(max(h, 1)), half = tan(c.fov / 2 * rad), tx = aspect >= 1 ? half : half * aspect, ty = tx / aspect, sees = Double(w) / 2 / max(tx, tan(21 * rad)) // a long zoom must not ask for the finest map everywhere
        // Sides of the view, as directions pointing inwards.
        let planes = [normalize(c.dir * tx + right), normalize(c.dir * tx - right), normalize(c.dir * ty + up), normalize(c.dir * ty - up), c.dir]
        city.hidden = s.photoreal
        if s.photoreal { Perf.time("photo") { photo.select(eye: c.pos, planes: planes, pixelsPerRadian: sees, eyeAlt: l.alt, height: l.alt - s.ground) }; globe.rest() }
        else { Perf.time("globe") { globe.select(eye: c.pos, planes: planes, pixelsPerRadian: sees, eyeAlt: l.alt, groundGuess: s.ground) } }
        Perf.time("city") { city.select(eye: c.pos, planes: planes, pixelsPerRadian: sees, lon: l.lon, lat: l.lat, height: l.alt - s.ground) }

        var f = FrameU()
        let r = F3(right), u = F3(up), d = F3(c.dir), x = Float(1 / tx), y = Float(1 / ty)
        f.viewProj = float4x4(F4(r.x * x, u.x * y, 0, d.x), F4(r.y * x, u.y * y, 0, d.y), F4(r.z * x, u.z * y, 0, d.z), F4(0, 0, Self.near, 0)) // far away is 0
        f.camDir = F4(d, 0); f.camRight = F4(r * Float(tx), 0); f.camUp = F4(u * Float(ty), 0)
        let sun = s.sun ?? Self.sun(s.light, Local(s.anchor)), height = dot(sun, l.up)
        f.sun = F4(F3(sun), Float(s.time.truncatingRemainder(dividingBy: 3600)))
        f.up = F4(F3(l.up), Float(l.alt)); f.east = F4(F3(l.east), 0); f.north = F4(F3(l.north), 0)
        let a = Local(s.anchor), off = c.pos - s.anchor
        f.anchorEast = F4(F3(a.east), Float(dot(off, a.east))); f.anchorNorth = F4(F3(a.north), Float(dot(off, a.north)))
        f.size = F4(Float(w), Float(h), Self.near, Float(frames))
        f.cloud = F4(Float(s.cloudBase), Float(s.cloudBase + s.cloudTall), Float(s.cloudAmount), s.clouds ? 1 : 0)
        let night = s.light == .night, sc = night ? F3(0.17, 0.21, 0.30) * Float(s.moonlit) : Self.sunColor(height) * Float(clamp(1 + height / 0.02, 0, 1))
        f.mood = F4(night ? 0.51 + 0.49 * Float(s.moonlit) : 0, Float(s.haze), look.cliffs ? 1 : 0, Float([30, 56, 90][clamp(look.clouds, 0, 2)]))
        if night, let p = s.plane ?? s.pilot, p.crashed == nil, l.alt - s.ground < 900, p.gearPos > 0.5 || p.spec.gearFixed { f.beam = F4(F3(p.pos + p.f * p.spec.length * 0.5 - c.pos), 1); f.beamDir = F4(normalize(F3(p.f - p.u * 0.07)), 0) }
        f.sunColor = F4(sc * Float(1 - 0.7 * s.dull), Float(height))
        let exposure = Float(0.24) * pow(6 / max(dot(sc, F3(0.3, 0.55, 0.15)), 0.6), 0.55)
        f.rain = F4(Float(s.falling), Float(s.flakes), Float(s.time.truncatingRemainder(dividingBy: 3600)), Float(s.fogFloor)); f.land = F4(Float(s.wet), Float(s.white), Float(s.snowLine), Float(s.dull))
        if s.flash > 0.003 { f.bolt = F4(F3(s.boltAt - c.pos), Float(s.flash) * 0.30 / exposure) }
        if s.cockpit, s.glass > 0.01, let p = s.pilot { f.glassX = F4(F3(p.right), Float(s.glass)); f.glassY = F4(F3(p.u), Float(s.glassRun.truncatingRemainder(dividingBy: 4096))); f.glassZ = F4(F3(p.f), 0) }
        // The eye takes midday light for white, so the picture is balanced for it, and morning and evening then look warm.
        f.grade = F4((night ? F3(1, 1, 1) : F3(0.93, 1.0, 1.13)) * exposure * Float(pow(2, look.bright) * (1 + 0.55 * s.dull)), Float(1.05 * look.colour))
        let ahead = dot(sun, c.dir), sx = dot(sun, right) / max(ahead, 0.01) / tx, sy = dot(sun, up) / max(ahead, 0.01) / ty
        let rays = look.light > 0 && !night && height > -0.02 ? clamp((ahead - 0.15) / 0.3, 0, 1) * clamp((height + 0.02) / 0.05, 0, 1) : 0
        f.fx = F4(Float(sx * 0.5 + 0.5), Float(0.5 - sy * 0.5), Float(rays), [0, 0, 10, 16][clamp(look.light, 0, 3)]); f.fx2 = F4(look.light > 0 ? 0.32 : 0, look.light > 0 ? 1 : 0, Float(s.lit), Float(s.after))
        if s.lit > 0.01, !s.photoreal { let g = globe.masks.glow.seen(lon: l.lon, lat: l.lat, time: globe.now).map { $0 * Float(s.lit) }; f.glowA = F4(g[0], g[1], g[2], g[3]); f.glowB = F4(g[4], g[5], g[6], g[7]); f.glowUp = F4(g[8], 0, 0, 0) }

        let inside = s.cockpit ? s.pilot : nil
        if let p = s.plane ?? inside { // from inside, the shadows of the cockpit itself
            let e = p.spec.eye, size = inside != nil ? (p.spec.id == "airliner" ? 1.9 : 1.45) : Float(p.spec.length) * 1.15, rel = inside != nil ? F3(p.pos + p.u * e.y + p.f * (e.z + 0.25) - p.right * (e.x - (p.spec.id == "airliner" ? 0.45 : 0)) - c.pos) : F3(p.pos - c.pos), z = F3(-sun), sx = normalize(cross(z, abs(z.z) < 0.9 ? F3(0, 0, 1) : F3(1, 0, 0))), sy = cross(sx, z), k = 1 / size
            let X = sx * k, Y = sy * k, Z = z * (k / 2)
            f.shadow = float4x4(F4(X.x, Y.x, Z.x, 0), F4(X.y, Y.y, Z.y, 0), F4(X.z, Y.z, Z.z, 0), F4(-dot(X, rel), -dot(Y, rel), 0.5 - dot(Z, rel), 1))
        } else { f.shadow = float4x4(diagonal: F4(0, 0, 0, 1)); f.shadow.columns.3 = F4(9, 9, 0, 1) }
        return f
    }

    static func placement(_ pos: D3, _ fwd: D3, _ up: D3, _ scale: Double, _ eye: D3) -> float4x4 {
        let f = F3(fwd * scale), l = F3(cross(up, fwd) * scale), u = F3(up * scale)
        return float4x4(F4(l, 0), F4(u, 0), F4(f, 0), F4(F3(pos - eye), 1))
    }

    /// Draws the scene. `target` is the window's surface or a test picture. Returns the CPU time spent, in ms.
    @discardableResult
    func render(_ s: Scene, width: Int, height: Int, to target: MTLTexture, drawable: CAMetalDrawable? = nil, wait: Bool = false) -> Double {
        inFlight.wait()
        let began = CACurrentMediaTime()
        resize(min(width, target.width), min(height, target.height), target.width, target.height)
        Perf.time("inbox") { Inbox.frame() }
        var f = prepare(s, t.w, t.h); remember(s, &f); calls = 0
        slot = (slot + 1) % 3; frames += 1
        let cb = queue.makeCommandBuffer()!; paintWorld(cb)
        func pass(_ color: [MTLTexture?], depth: MTLTexture? = nil, load: MTLLoadAction = .dontCare) -> MTLRenderPassDescriptor {
            let p = MTLRenderPassDescriptor()
            for (i, x) in color.enumerated() { p.colorAttachments[i].texture = x; p.colorAttachments[i].loadAction = load; p.colorAttachments[i].storeAction = .store }
            if let depth { p.depthAttachment.texture = depth; p.depthAttachment.loadAction = .clear; p.depthAttachment.storeAction = .store }
            return p
        }
        let fl = MemoryLayout<FrameU>.stride

        let photos = skies.now(on: look.skies, up: asin(clamp(Double(f.sunColor.w), -1, 1)) / rad, night: s.light == .night, cover: s.clouds ? s.cloudAmount : 0, dull: s.dull, haze: s.haze, alt: Double(f.up.w), step: 0.02, wait: wait)
        var photoU = photos?.0 ?? PhotoU(); let photoA = photos?.1 ?? blank, photoB = photos?.2 ?? blank
        if frames % 6 == 2 || wait { // the sky changes slowly. Not in a frame that moves the sea
            let e = cb.makeRenderCommandEncoder(descriptor: pass([plainSky]))!
            e.setRenderPipelineState(sky); e.setFragmentBytes(&f, length: fl, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
            let g = cb.makeRenderCommandEncoder(descriptor: pass([skyLUT]))!
            g.setRenderPipelineState(domeP); g.setVertexBytes(&f, length: fl, index: 0); g.setVertexTexture(plainSky, index: 0); g.setFragmentBytes(&f, length: fl, index: 0); g.setFragmentBytes(&photoU, length: MemoryLayout<PhotoU>.stride, index: 1)
            for (i, x) in [plainSky, photoA, photoB].enumerated() { g.setFragmentTexture(x, index: i) }; g.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); g.endEncoding()
        }

        if !s.photoreal, frames % 2 == 1 || wait { // the sea moves
            let c = cb.makeComputeCommandEncoder()!; var now = f.sun.w
            c.setComputePipelineState(waves); c.setTexture(sea, index: 0); c.setBytes(&now, length: 4, index: 0)
            c.dispatchThreads(MTLSize(width: 256, height: 256, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)); c.endEncoding()
            let b = cb.makeBlitCommandEncoder()!; b.generateMipmaps(for: sea); b.endEncoding()
        }

        // The aircraft, as a list of parts with their positions.
        var parts: [(Model.Part, ModelU)] = []
        func add(_ type: String, _ pos: D3, _ f: D3, _ u: D3, _ drives: [Float], gear: Double, inside: Bool = false, still: Bool = false, _ parts: inout [(Model.Part, ModelU)]) {
            guard let m = model(type) else { return }
            let like = Spec.named(type)
            let base = Self.placement(pos, f, u, 1, s.camera.pos)
            for part in m.parts {
                if part.node.hasPrefix("gear") && gear <= 0.05 || inside && (part.node == "canopy" || part.node == "pilot") { continue }
                if part.node == "flame" && drives[Drive.power.rawValue] < 0.82 { continue }
                guard var local = part.place(drives) else { continue }
                if part.node == "flame" { let k = (drives[Drive.power.rawValue] - 0.82) / 0.18 * (0.93 + 0.07 * sin(Float(s.time) * 90)), z = Float(like.pipes.first?.z ?? -7.3) + (like.long ? 0.4 : 0.2); local = float4x4(F4(1, 0, 0, 0), F4(0, 1, 0, 0), F4(0, 0, 0.3 + 0.7 * k, 0), F4(0, 0, z - z * (0.3 + 0.7 * k), 1)) }
                if part.node == "blades" && s.engine && !still { // too fast to see one by one
                    var c = part.color; c.w = 0.035; for k in 0..<18 { let a = Float(k) * 0.1164; parts.append((part, ModelU(model: base * local * float4x4(simd_quatf(angle: a, axis: F3(0, 0, 1))), color: c, pbr: F4(0, 0.8, inside ? 1 : 0, 0)))) }; continue
                }
                parts.append((part, ModelU(model: base * local, color: part.color, pbr: F4(part.metal, part.rough, inside ? (["sr22", "c172"].contains(like.key) ? 1.24 : 1) : 0, part.painted ? 2 : part.texture != nil ? 1 : 0))))
            }
        }
        if let p = s.plane { let r = Self.resting(p); add(s.planeType, r.pos, r.f, r.u, Drive.values(p, Local(p.pos), spin: s.spin, night: s.light == .night, time: s.time, inside: false), gear: p.gearPos, &parts) }
        var room: [Cockpit.Piece] = []
        if s.cockpit, let p = s.pilot {
            if p.spec.id != "airliner", !s.planeType.hasPrefix("/") { add(s.planeType, p.pos, p.f, p.u, Drive.values(p, Local(p.pos), spin: s.spin, night: s.light == .night, time: s.time, inside: true), gear: p.gearPos, inside: true, &parts) }
            let night = s.light == .night; room = cockpit.parts(p, Self.placement(p.pos, p.f, p.u, 1, s.camera.pos), s.readout, glow: night ? 0.19 : Float(0.75 + 0.75 * s.day) * Float(s.dusk) + 0.13 * Float(1 - s.dusk), night: Float(max(night ? 1 : 0, 1 - s.dusk)) * 0.10, wait: wait)
        }
        if !s.cockpit, let p = s.pilot { cockpit.warm(p.spec) }
        var others: [(Model.Part, ModelU)] = []
        for c in s.others { let to = c.pos - s.camera.pos, d = length(to); if d < 25_000, d < 200 || dot(to, s.camera.dir) > d * 0.3 { add(c.type, c.pos, c.f, c.u, Drive.passing(gear: c.gear, spin: s.spin, night: s.light == .night, time: s.time, reverse: c.kind == .landing && c.onGround ? clamp((c.speed - 28) / 6, 0, 1) * clamp((70 - c.speed) / 6, 0, 1) : 0), gear: c.gear, &others) } }
        var full: Set<Int> = [] // the closest few parked airliners are shown in every detail, by day
        if s.lit < 0.5, !s.parked.isEmpty { for (i, c) in (s.parked.enumerated().filter { $0.element.kind.plane && $0.element.kind != .light && length($0.element.pos - s.camera.pos) < 240 }.sorted { length($0.element.pos - s.camera.pos) < length($1.element.pos - s.camera.pos) }.prefix(3)) where model(c.kind.type) != nil && models[c.kind.type] != nil { full.insert(i); add(c.kind.type, c.pos + c.u * Spec.named(c.kind.type).gearHeight, c.f, c.u, Drive.passing(gear: 1, spin: c.seed * 90, night: false, time: 0), gear: 1, still: true, &others) } }
        do {
            let d = pass([], depth: shadowMap); d.depthAttachment.clearDepth = 1
            let e = cb.makeRenderCommandEncoder(descriptor: d)!
            e.setRenderPipelineState(skinShadowP); e.setDepthStencilState(none); e.setVertexBytes(&f, length: fl, index: 2)
            if room.isEmpty { for (p, u) in parts where p.color.w > 0.9 && u.color.w > 0.9 { draw(e, p, u, fragment: false) } } else { for q in room where q.part.kind != Stuff.Kind.screen.rawValue && q.part.kind != Stuff.Kind.lamp.rawValue { draw(e, q.part, q.u, fragment: false) } }
            e.endEncoding()
        }

        Perf.time("shadow map") { cityShadows(cb, s, &f, force: wait && !Perf.on) }

        hillShadows(cb, s, &f, force: wait)

        do {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = t.msColor; d.colorAttachments[0].resolveTexture = t.color; d.colorAttachments[0].loadAction = .dontCare; d.colorAttachments[0].storeAction = .multisampleResolve
            d.depthAttachment.texture = t.msDepth; d.depthAttachment.resolveTexture = t.depth; d.depthAttachment.loadAction = .clear; d.depthAttachment.clearDepth = 0; d.depthAttachment.storeAction = .multisampleResolve
            d.depthAttachment.depthResolveFilter = .sample0
            let e = cb.makeRenderCommandEncoder(descriptor: d)!
            e.setVertexBytes(&f, length: fl, index: 2); e.setFragmentBytes(&f, length: fl, index: 2)
            e.setFragmentTexture(skyLUT, index: 2); e.setFragmentTexture(noise, index: 3); e.setFragmentTexture(shadowMap, index: 4); e.setFragmentTexture(cityMap, index: 5); e.setFragmentTexture(hillMap, index: 8); e.setFragmentTexture(sea, index: 9); e.setFragmentTexture(t.last, index: 10)
            e.setFragmentTexture(blank, index: 7)
            e.setDepthStencilState(draws)
            e.setRenderPipelineState(skinP)
            drawMany(e, (parts + others).filter { $0.1.color.w > 0.9 })
            if !room.isEmpty { e.setRenderPipelineState(cabinP); for q in room { draw(e, q.part, q.u) } }
            e.setRenderPipelineState(opaque)
            var fleet: [(Model.Part, ModelU)] = []
            for b in s.boats {
                let m = Self.placement(b.pos, b.f, b.u, 1, s.camera.pos), hull = Boats.paint(b)
                for p in boats[b.kind.rawValue] { fleet.append((p, ModelU(model: m, color: p.node == "hull" ? hull : p.color, pbr: F4(0, p.rough, 0, 0)))) }
            }
            for c in s.vehicles {
                let m = Self.placement(c.pos, c.f, c.u, 1, s.camera.pos)
                for p in vehicles[c.kind] { fleet.append((p, ModelU(model: m, color: p.node == "hull" ? c.paint : p.color, pbr: F4(0, p.rough, 0, 0)))) }
            }
            if !s.parked.isEmpty || !s.towers.isEmpty { fleet += standing(s, s.camera.pos, look: s.camera.dir, plain: full) }
            drawMany(e, fleet)
            for l in landmarks(s.camera.pos) { let m = Self.frame(l, s.camera.pos); for p in l.parts { draw(e, p, ModelU(model: m, color: p.color, pbr: F4(0, p.rough, 0, p.node == "floors" ? 1 : 0))) } }
            e.setCullMode(.back); e.setFrontFacing(.counterClockwise)
            for (t, walls, roofs, grow) in city.drawn {
                var u = cityU(t, s.camera.pos, grow)
                e.setVertexBytes(&u, length: MemoryLayout<CityU>.stride, index: 1); e.setFragmentTexture(t.photo, index: 0)
                if Self.joins, walls + roofs > 0, let j = t.joined { e.setRenderPipelineState(block); e.setVertexBuffer(t.walls, offset: 0, index: 0); e.setVertexBuffer(t.roofs, offset: 0, index: 3); e.drawIndexedPrimitives(type: .triangle, indexCount: walls * 6 + roofs, indexType: .uint32, indexBuffer: j, indexBufferOffset: 0); calls += 1; continue }
                if walls > 0 { e.setRenderPipelineState(wallP); e.setVertexBuffer(t.walls, offset: 0, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: walls * 6) }
                if roofs > 0 { e.setRenderPipelineState(roofP); e.setVertexBuffer(t.roofs, offset: 0, index: 0); e.drawIndexedPrimitives(type: .triangle, indexCount: roofs, indexType: .uint32, indexBuffer: t.roofIndex!, indexBufferOffset: 0) }
            }
            if !city.groves.isEmpty && !city.onlyShadows {
                var last: CityTile?, kind = -1
                for g in city.groves {
                    guard let photo = g.tile.photo, let mask = g.tile.mask, let heights = g.tile.heights, let stand = g.tile.stand else { continue }
                    if last !== g.tile { last = g.tile; var u = cityU(g.tile, s.camera.pos, 1); e.setVertexBytes(&u, length: MemoryLayout<CityU>.stride, index: 1); e.setVertexTexture(photo, index: 0); e.setVertexTexture(mask.texture, index: 1); e.setVertexTexture(heights, index: 2); e.setVertexBuffer(stand, offset: 0, index: 4) }
                    e.setVertexBufferOffset((Int(g.u.cell.y) + Int(g.u.cell.x) / 16) * 256, index: 4) // cell.y is sixteen times the row
                    if (g.detail < 2 ? 1 : 0) != kind { kind = g.detail < 2 ? 1 : 0; e.setRenderPipelineState(kind == 1 ? leafP : treeP) }
                    var u = g.u; e.setVertexBytes(&u, length: MemoryLayout<TreeU>.stride, index: 3)
                    e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: [(12 * 7 + 5) * 6, 8 * 4 * 6, 5 * 3 * 6][g.detail], instanceCount: g.count)
                }
            }
            e.setCullMode(.none)
            e.setRenderPipelineState(stripP)
            for t in city.strips { var u = cityU(t, s.camera.pos, 1); e.setVertexBytes(&u, length: MemoryLayout<CityU>.stride, index: 1); e.setVertexBuffer(t.strips, offset: 0, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: t.stripCount) }
            if s.photoreal {
                e.setRenderPipelineState(photoP); let eye = photo.lift(s.camera.pos)
                for t in photo.drawn { guard let x = t.shape else { continue }
                    var o = F4(F3(x.centre - eye), 0); e.setVertexBytes(&o, length: 16, index: 1)
                    for p in x.parts { e.setVertexBuffer(p.vertices, offset: 0, index: 0); e.setFragmentTexture(p.texture ?? blank, index: 0); e.drawIndexedPrimitives(type: .triangle, indexCount: p.count, indexType: .uint32, indexBuffer: p.indices, indexBufferOffset: 0) }
                }
            }
            let now = globe.now, atOnce = Perf.time("terrain") { landAtOnce(e, s, now) }
            if !atOnce { e.setRenderPipelineState(terrain) }
            for n in atOnce ? [] : globe.drawn {
                guard let mesh = n.mesh, let tex = n.texture else { continue }
                let fade = n.parentTexture == nil ? 1 : Float(clamp((now - n.shownAt) / 0.4, 0, 1))
                var u = TileU(offset: F4(F3(n.centre - s.camera.pos), fade), parentUV: n.parentUV, maskUV: n.maskUV, size: F4(Float(n.key.metres), n.grain, globe.refine ? 1 : 0, 0))
                e.setVertexBuffer(mesh, offset: 0, index: 0)
                e.setVertexBytes(&u, length: MemoryLayout<TileU>.stride, index: 1); e.setFragmentBytes(&u, length: MemoryLayout<TileU>.stride, index: 1)
                e.setFragmentTexture(tex, index: 0); e.setFragmentTexture(n.parentTexture ?? tex, index: 1); e.setFragmentTexture(n.mask?.texture ?? blank, index: 6); if s.lit > 0.01 { e.setFragmentTexture(n.mask?.lights ?? blank, index: 7) }
                e.drawIndexedPrimitives(type: .triangle, indexCount: globe.indexCount, indexType: .uint16, indexBuffer: globe.indices, indexBufferOffset: 0); calls += 1
            }
            e.setFragmentTexture(blank, index: 7)
            e.setDepthStencilState(tests)
            e.setRenderPipelineState(backdrop); e.setVertexBytes(&f, length: fl, index: 0); e.setVertexTexture(plainSky, index: 0); e.setFragmentBytes(&f, length: fl, index: 0); e.setFragmentBytes(&photoU, length: MemoryLayout<PhotoU>.stride, index: 1); e.setFragmentTexture(plainSky, index: 0); e.setFragmentTexture(photoA, index: 12); e.setFragmentTexture(photoB, index: 13)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if !s.pools.isEmpty, s.lit > 0.3 { // floodlights on the aprons
                let l = s.pools.sorted { length_squared($0 - s.camera.pos) < length_squared($1 - s.camera.pos) }.prefix(250).map { Puff(posSize: F4(F3($0 - s.camera.pos), 52), color: F4(Aprons.amber, Float(s.lit))) }
                e.setRenderPipelineState(poolP); for i in stride(from: 0, to: l.count, by: 125) { let q = Array(l[i..<min(i + 125, l.count)]); e.setVertexBytes(q, length: q.count * MemoryLayout<Puff>.stride, index: 0); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: q.count); calls += 1 }
            }
            if !s.boats.isEmpty {
                var w = s.boats.map { Boats.wake($0, s.camera.pos) }
                e.setRenderPipelineState(wakeP)
                w.withUnsafeMutableBytes { b in if b.count <= 4096 { e.setVertexBytes(b.baseAddress!, length: b.count, index: 0) } else { e.setVertexBuffer(device.makeBuffer(bytes: b.baseAddress!, length: b.count, options: .storageModeShared), offset: 0, index: 0) } }
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 50, instanceCount: s.boats.count)
            }
            e.setRenderPipelineState(blended)
            if let ring = models["ring"] {
                for i in stride(from: min(s.nextRing + 4, s.rings.count) - 1, through: s.nextRing, by: -1) {
                    let r = s.rings[i], m = Self.placement(r.pos, r.dir, r.up, r.radius, s.camera.pos), hot = i == s.nextRing
                    for p in ring.parts { draw(e, p, ModelU(model: m, color: hot ? F4(9, 1.5, 0.12, 1) : F4(5, 5, 5, 0.6), pbr: F4(0, 1, 1, 0))) }
                }
            }
            e.setRenderPipelineState(skinClear)
            drawMany(e, others.filter { $0.1.color.w <= 0.9 }); drawMany(e, parts.filter { $0.1.color.w <= 0.9 })
            if !s.lamps.isEmpty {
                let list = lampBuffers[slot].contents().bindMemory(to: Puff.self, capacity: Self.maxLamps), n = min(s.lamps.count, Self.maxLamps)
                for i in 0..<n { let l = s.lamps[i]; list[i] = Puff(posSize: F4(F3(l.pos - s.camera.pos), l.size), color: l.color) }
                e.setRenderPipelineState(lampP); e.setVertexBuffer(lampBuffers[slot], offset: 0, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n)
                if s.wet > 0.05, s.runwayLamps > 0 { e.setRenderPipelineState(gleamP); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: min(s.runwayLamps, n)) }
            }
            if !s.puffs.isEmpty {
                let list = s.puffs.prefix(4000).map { Puff(posSize: F4(F3($0.pos - s.camera.pos), $0.size), color: $0.color) }
                puffBuffers[slot].contents().copyMemory(from: list, byteCount: list.count * MemoryLayout<Puff>.stride)
                e.setRenderPipelineState(puffP); e.setVertexBuffer(puffBuffers[slot], offset: 0, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: list.count)
            }
            if !s.ribbons.isEmpty { e.setRenderPipelineState(ribbonP); let most = 4096 / MemoryLayout<RibbonU>.stride
                for i in stride(from: 0, to: s.ribbons.count, by: most) { let q = Array(s.ribbons[i..<min(i + most, s.ribbons.count)]); e.setVertexBytes(q, length: q.count * MemoryLayout<RibbonU>.stride, index: 0); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: q.count); calls += 1 } }
            if s.cone > 0.005, let p = s.plane {
                var u = ConeU(model: Self.placement(p.pos, p.f, p.u, p.spec.length, s.camera.pos), look: F4(Float(s.cone), s.pale, Float(s.time), 0))
                e.setRenderPipelineState(coneP); e.setVertexBytes(&u, length: MemoryLayout<ConeU>.stride, index: 0); e.setFragmentBytes(&u, length: MemoryLayout<ConeU>.stride, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 48 * 10 * 6); calls += 1
            }
            if s.falling > 0.02 { // a dense box close by and a sparser one around it
                e.setRenderPipelineState(rainP); e.setVertexTexture(skyLUT, index: 0)
                for snow in [false, true] {
                    let share = s.falling * (snow ? s.flakes : 1 - s.flakes); if share < 0.02 { continue }
                    let moved = (snow ? s.snowMoved : s.rainMoved) - s.camera.pos, v = (snow ? s.snowSpeed : s.rainSpeed) - s.eyeSpeed
                    for (size, most) in [(16.0, snow ? 5000.0 : 4500.0), (snow ? 60 : 72, snow ? 11_000 : 9000)] {
                        let q = moved / size, shift = D3(q.x - floor(q.x), q.y - floor(q.y), q.z - floor(q.z)), n = Int(most * share * (look.light == 0 ? 0.5 : 1)); if n < 1 { continue }
                        var u = RainU(box: F4(Float(size), snow ? 0.011 : 0.0045, s.cockpit ? 2.2 : 0.6, snow ? 1 : 0), shift: F4(F3(shift), 0), fall: F4(F3(v), snow ? 0.010 : 0.022))
                        e.setVertexBytes(&u, length: MemoryLayout<RainU>.stride, index: 1); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n)
                    }
                }
            }
            e.endEncoding()
        }

        if s.clouds {
            let e = cb.makeRenderCommandEncoder(descriptor: pass([t.cloud, t.cloudZ]))!
            e.setRenderPipelineState(clouds); e.setFragmentBytes(&f, length: fl, index: 0)
            e.setFragmentTexture(t.depth, index: 0); e.setFragmentTexture(noise, index: 1); e.setFragmentTexture(skyLUT, index: 2)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
            if s.flash > 0.003, !s.bolt.isEmpty, f.up.w < Float(s.cloudBase) {
                let list = s.bolt.flatMap { [F4(F3($0.a - s.camera.pos), $0.wide), F4(F3($0.b - s.camera.pos), $0.wide)] }
                if let b = device.makeBuffer(bytes: list, length: list.count * 16, options: .storageModeShared) {
                    let e = cb.makeRenderCommandEncoder(descriptor: pass([t.cloud], load: .load))!; e.setRenderPipelineState(boltP); e.setVertexBuffer(b, offset: 0, index: 0); e.setVertexBytes(&f, length: fl, index: 2); e.setFragmentBytes(&f, length: fl, index: 2); e.setFragmentTexture(t.depth, index: 0)
                    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: s.bolt.count); e.endEncoding()
                }
            }
        }
        finish(cb, &f, sea)
        t.scaler?.encode(commandBuffer: cb)
        do {
            let e = cb.makeRenderCommandEncoder(descriptor: pass([target]))!
            e.setRenderPipelineState(copy); e.setFragmentTexture(t.scaler == nil ? t.ldr : t.big, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            drawHud(e, s.hud, target)
            e.endEncoding()
        }
        let done = inFlight
        cb.addCompletedHandler { [weak self] c in
            let ms = (c.gpuEndTime - c.gpuStartTime) * 1000
            done.signal()
            DispatchQueue.main.async { if let self { self.gpuMs += (ms - self.gpuMs) * 0.1; self.lastGpuMs = ms } }
        }
        if let drawable { cb.present(drawable) }
        cb.commit()
        let cpu = (CACurrentMediaTime() - began) * 1000
        if wait { cb.waitUntilCompleted(); if let e = cb.error { print("GPU error", e) } }
        return cpu
    }
    private(set) var lastGpuMs = 0.0

    @inline(never) private func screen(_ cb: MTLCommandBuffer, _ p: MTLRenderPipelineState, _ to: MTLTexture, _ from: [MTLTexture], _ f: inout FrameU, add: Bool = false) {
        let d = MTLRenderPassDescriptor(); d.colorAttachments[0].texture = to; d.colorAttachments[0].loadAction = add ? .load : .dontCare; d.colorAttachments[0].storeAction = .store
        let e = cb.makeRenderCommandEncoder(descriptor: d)!
        e.setRenderPipelineState(p); e.setFragmentBytes(&f, length: MemoryLayout<FrameU>.stride, index: 0); for (i, x) in from.enumerated() { e.setFragmentTexture(x, index: i) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
    }
    /// Reflections, contact shading and glow, then everything put together. Apart from the rest, as the compiler takes minutes over one long function.
    @inline(never) private func finish(_ cb: MTLCommandBuffer, _ f: inout FrameU, _ sea: MTLTexture) {
        let color: MTLTexture = t.color, depth: MTLTexture = t.depth, cloud: MTLTexture = t.cloud, ao: MTLTexture = t.ao, mirror: MTLTexture = t.mirror
        if f.fx2.y > 0 { screen(cb, mirrorP, mirror, [color, depth, sea], &f) }
        if f.fx.w > 0 { screen(cb, aoP, ao, [depth], &f) }
        if f.fx2.x > 0 {
            screen(cb, brightP, t.glow[0], [color, cloud, depth], &f)
            for i in 1..<t.glow.count { screen(cb, downP, t.glow[i], [t.glow[i - 1]], &f) }
            for i in (1..<t.glow.count).reversed() { screen(cb, upP, t.glow[i - 1], [t.glow[i]], &f, add: true) }
        }
        let cloudZ: MTLTexture = t.cloudZ, ldr: MTLTexture = t.ldr, air: MTLTexture = t.airSoft, last: MTLTexture = t.last
        if f.extra.z > 0.5 { screen(cb, airP, t.air, [depth, noise, cityMap, hillMap], &f); screen(cb, airSoftP, air, [t.air], &f) }
        let blurs = f.motion.x > 0, out: MTLTexture = blurs ? t.sharp : ldr
        screen(cb, post, out, [color, cloud, cloudZ, depth, ao, t.glow[0], mirror, air], &f)
        if blurs { screen(cb, motionP, ldr, [out, depth], &f) }
        if look.mirrors > 1 { screen(cb, lastP, last, [color], &f); if let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: last); b.endEncoding() } } // for the next picture's reflections
    }

    /// Where `TileA` in the shader keeps what.
    private struct TileA { var u: TileU, mesh: UInt64, tex, parent, mask, street: MTLResourceID }
    static let joins = ProcessInfo.processInfo.environment["SKYBOUND_APART"] == nil, atOnce = ProcessInfo.processInfo.environment["SKYBOUND_TILES"] == nil // for comparing
    /// Draws every square of land with one call. Each finds its own shape and pictures through a list in memory.
    @inline(never) private func landAtOnce(_ e: MTLRenderCommandEncoder, _ s: Scene, _ now: Double) -> Bool {
        guard Self.atOnce, let terrainAll, !globe.drawn.isEmpty else { return false }
        let size = MemoryLayout<TileA>.stride, most = 2048
        if tileBuffers.isEmpty { tileBuffers = (0..<3).compactMap { _ in device.makeBuffer(length: size * most, options: .storageModeShared) } }
        guard tileBuffers.count == 3 else { return false }
        let list = tileBuffers[slot].contents().bindMemory(to: TileA.self, capacity: most); var n = 0, uses: [MTLResource] = []; uses.reserveCapacity(globe.drawn.count * 4)
        for t in globe.drawn where n < most {
            guard let mesh = t.mesh, let tex = t.texture else { continue }
            let old = t.parentTexture, mask = t.mask?.texture ?? blank, street = s.lit > 0.01 ? t.mask?.lights ?? blank : blank
            list[n] = TileA(u: TileU(offset: F4(F3(t.centre - s.camera.pos), old == nil ? 1 : Float(clamp((now - t.shownAt) / 0.4, 0, 1))), parentUV: t.parentUV, maskUV: t.maskUV, size: F4(Float(t.key.metres), t.grain, globe.refine ? 1 : 0, 0)),
                            mesh: mesh.gpuAddress, tex: tex.gpuResourceID, parent: (old ?? tex).gpuResourceID, mask: mask.gpuResourceID, street: street.gpuResourceID)
            uses.append(mesh); uses.append(tex); uses.append(mask); if let old { uses.append(old) }; if street !== blank { uses.append(street) }; n += 1
        }
        guard n > 0 else { return true }
        e.setRenderPipelineState(terrainAll); e.useResources(uses, usage: .read, stages: [.vertex, .fragment])
        e.setVertexBuffer(tileBuffers[slot], offset: 0, index: 0); e.setFragmentBuffer(tileBuffers[slot], offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: globe.indexCount, indexType: .uint16, indexBuffer: globe.indices, indexBufferOffset: 0, instanceCount: n); calls += 1
        return true
    }
    /// What the next picture needs to know of this one, to see how everything has moved.
    private struct Before { var view: float4x4, pos: D3, dir: D3, time, fov: Double, body: float4x4?, inside: Bool }
    private var before: Before?
    @inline(never) private func remember(_ s: Scene, _ f: inout FrameU) {
        let c = s.camera, p = s.plane ?? s.pilot; var body: float4x4?
        if let p, p.crashed == nil { let r = Self.resting(p); body = Self.placement(r.pos, r.f, r.u, 1, c.pos) }
        f.was = f.viewProj; f.extra = F4(Float(max(f.up.w - Float(s.ground), 0.5)), 0, Float(look.shafts), look.mirrors > 1 ? 1 : 0); if look.mirrors == 0 { f.fx2.y = 0 }
        if let b = before {
            let dt = s.time - b.time, step = length(c.pos - b.pos), speed = p.map { length($0.vel) } ?? 0
            let same = dt >= 0 && dt < 0.25 && dot(c.dir, b.dir) > 0.9 && step < speed * dt * 1.6 + 30 && b.inside == s.cockpit // not after a jump to another view or place
            if same {
                var shift = matrix_identity_float4x4; shift.columns.3 = F4(F3(c.pos - b.pos), 1); f.was = b.view * shift; f.extra.y = look.mirrors > 1 ? 1 : 0
                if look.motion > 0, dt > 0.0005 { // the same time with the shutter open at any frame rate
                    f.motion = F4(Float(min((look.motion > 1 ? 1.0 / 45 : 1.0 / 100) / dt, 1.5)), look.motion > 1 ? 0.030 : 0.014, s.cockpit ? 1.6 : 0, 0); f.wasPlane = f.was
                    if let now = body, let old = b.body { f.body = now.inverse; f.wasPlane = b.view * old * f.body
                        let sp = p!.spec, L = Float(sp.length), W = Float(wings(s.planeType).map { Double($0.x.magnitude) } ?? sp.length / 2) + 0.6
                        f.bodyLow = F4(-W, Float(-sp.gearHeight) + 0.04, -L * 0.62, 1); f.bodyHigh = F4(W, L * 0.40, L * 0.62, 0) }
                }
            }
        }
        f.motion.w = s.cockpit ? 1 : 0
        before = Before(view: f.viewProj, pos: c.pos, dir: c.dir, time: s.time, fov: c.fov, body: body, inside: s.cockpit)
    }
    private(set) var calls = 0 // things drawn one by one or many at once, in the last picture
    /// Draws every copy of the same part in one go, in the order the parts first appear.
    private func drawMany(_ e: MTLRenderCommandEncoder, _ list: [(Model.Part, ModelU)], fragment: Bool = true) {
        var order: [Model.Part] = [], copies: [ObjectIdentifier: (at: Int, all: [ModelU])] = [:]
        for (p, u) in list { let k = ObjectIdentifier(p.indices); if copies[k] == nil { copies[k] = (order.count, []); order.append(p) }; copies[k]!.all.append(u) }
        for p in order { let all = copies[ObjectIdentifier(p.indices)]!.all, stride = MemoryLayout<ModelU>.stride, most = 4096 / stride
            e.setVertexBuffer(p.vertices, offset: 0, index: 0); if p.skin { e.setFragmentTexture(p.texture ?? blank, index: 0) }
            for i in Swift.stride(from: 0, to: all.count, by: most) { let n = min(most, all.count - i)
                all.withUnsafeBytes { b in let from = b.baseAddress! + i * stride; e.setVertexBytes(from, length: n * stride, index: 1); if fragment { e.setFragmentBytes(from, length: n * stride, index: 1) } }
                e.drawIndexedPrimitives(type: .triangle, indexCount: p.count, indexType: p.type, indexBuffer: p.indices, indexBufferOffset: 0, instanceCount: n); calls += 1 }
        }
    }
    private func draw(_ e: MTLRenderCommandEncoder, _ p: Model.Part, _ u: ModelU, fragment: Bool = true) {
        var u = u
        e.setVertexBuffer(p.vertices, offset: 0, index: 0)
        e.setVertexBytes(&u, length: MemoryLayout<ModelU>.stride, index: 1)
        if fragment { e.setFragmentBytes(&u, length: MemoryLayout<ModelU>.stride, index: 1); if p.skin { e.setFragmentTexture(p.texture ?? blank, index: 0) } }
        e.drawIndexedPrimitives(type: .triangle, indexCount: p.count, indexType: p.type, indexBuffer: p.indices, indexBufferOffset: 0); calls += 1
    }

    /// Adds newly arrived pictures to the globe on the map.
    private func paintWorld(_ cb: MTLCommandBuffer) {
        guard !globe.worldFresh.isEmpty, let world = globe.world else { return }
        let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = world; r.colorAttachments[0].loadAction = globe.worldBlank ? .clear : .load; r.colorAttachments[0].storeAction = .store
        r.colorAttachments[0].clearColor = MTLClearColor(red: 0.05, green: 0.12, blue: 0.22, alpha: 1); globe.worldBlank = false
        guard let e = cb.makeRenderCommandEncoder(descriptor: r) else { return }
        let n = Float(1 << Globe.worldLevel); var size = F4(n, n, 1, 0), clip = F4.zero
        e.setRenderPipelineState(hudP); e.setVertexBytes(&size, length: 16, index: 1); e.setFragmentBytes(&size, length: 16, index: 1); e.setFragmentBytes(&clip, length: 16, index: 2)
        for (k, t) in globe.worldFresh {
            let o = SIMD2(Float(k.x), Float(k.y)), c: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0, 1), SIMD2(1, 1)]
            let v: [HudVertex] = [0, 1, 2, 1, 3, 2].map { HudVertex(pos: o + c[$0], uv: c[$0], color: F4(1, 1, 1, 1), param: F4(5, 0, 0, 0)) }
            e.setVertexBytes(v, length: v.count * MemoryLayout<HudVertex>.stride, index: 0); e.setFragmentTexture(t, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        e.endEncoding(); globe.worldFresh = []
        if let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: world); b.endEncoding() }
    }
    private func drawHud(_ e: MTLRenderCommandEncoder, _ batches: [HudBatch], _ target: MTLTexture) {
        guard let first = batches.first else { return }
        e.setRenderPipelineState(hudP)
        var size = F4(Float(target.width) / first.scale, Float(target.height) / first.scale, first.scale, 0), offset = 0
        e.setVertexBytes(&size, length: 16, index: 1); e.setFragmentBytes(&size, length: 16, index: 1)
        for b in batches where !b.vertices.isEmpty {
            let bytes = b.vertices.count * MemoryLayout<HudVertex>.stride
            guard offset + bytes <= hudBuffers[slot].length, let texture = b.texture else { continue }
            hudBuffers[slot].contents().advanced(by: offset).copyMemory(from: b.vertices, byteCount: bytes)
            var clip = b.clip
            e.setVertexBuffer(hudBuffers[slot], offset: offset, index: 0); e.setFragmentBytes(&clip, length: 16, index: 2); e.setFragmentTexture(texture, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: b.vertices.count)
            offset += bytes
        }
    }
}
