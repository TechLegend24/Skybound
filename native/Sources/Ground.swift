// What the ground is made of: water, trees, and hard surfaces, painted from the free vector map.
// The terrain shader uses this for water, and trees use it to know where to grow.
import CoreGraphics
import Foundation
import Metal
import simd

/// Downloads vector map tiles from OpenFreeMap. Main thread.
final class VectorTiles: @unchecked Sendable { // changed only on the main thread
    private let session: URLSession
    private var template: String?, busy = false, retry = 0.0, waiters: [() -> Void] = []
    private var asked: [TileKey: [(Data?, Bool) -> Void]] = [:]
    init(_ session: URLSession) { self.session = session }

    /// The tile address carries the date of the map data, so ask for the current one each launch.
    private func needTemplate(_ done: @escaping () -> Void) {
        if template != nil || retry > CACurrentMediaTimeShim() { return done() }
        waiters.append(done)
        guard !busy else { return }
        busy = true
        var r = URLRequest(url: URL(string: "https://tiles.openfreemap.org/planet")!); r.cachePolicy = .reloadIgnoringLocalCacheData; r.timeoutInterval = 8
        session.dataTask(with: r) { data, _, _ in
            struct Info: Decodable { let tiles: [String] }
            let t = data.flatMap { try? JSONDecoder().decode(Info.self, from: $0) }?.tiles.first
            DispatchQueue.main.async { [self] in
                busy = false; template = t; if t == nil { retry = CACurrentMediaTimeShim() + 5 }
                let w = waiters; waiters = []; w.forEach { $0() }
            }
        }.resume()
    }
    func address(_ k: TileKey) async -> URL? {
        await withCheckedContinuation { c in DispatchQueue.main.async { [self] in needTemplate { [self] in c.resume(returning: template.flatMap { URL(string: Self.fill($0, k)) }) } } }
    }
    private static func fill(_ s: String, _ k: TileKey) -> String { s.replacingOccurrences(of: "{z}", with: "\(k.z)").replacingOccurrences(of: "{x}", with: "\(k.x)").replacingOccurrences(of: "{y}", with: "\(k.y)") }
    /// Gives the tile, or nil with true when the map has nothing here, or nil with false when it failed.
    func fetch(_ k: TileKey, _ done: @escaping (Data?, Bool) -> Void) {
        if asked[k] != nil { asked[k]!.append(done); return }
        asked[k] = [done]
        func finish(_ d: Data?, _ ok: Bool) { asked.removeValue(forKey: k)?.forEach { $0(d, ok) } }
        func saved() { DispatchQueue.global(qos: .userInitiated).async { let d = Offline.shared.read(.map, k); DispatchQueue.main.async { finish(d?.isEmpty == false ? d : nil, d != nil) } } }
        if Offline.shared.away { return saved() }
        needTemplate { [self] in
            guard let s = template, let url = URL(string: Self.fill(s, k)) else { return saved() }
            session.fetch(url) { d, r in
                let code = (r as? HTTPURLResponse)?.statusCode ?? 0
                if code == 0 || code >= 500 { return saved() }
                DispatchQueue.main.async { finish(code == 200 && d?.isEmpty == false ? d : nil, code == 200 || code == 204 || code == 404) }
            }
        }
    }
}

/// red = water, green = how likely trees are, blue = hard surfaces where nothing grows.
final class GroundMask {
    let key: TileKey, texture: MTLTexture, lights: MTLTexture?, sea: [UInt8], town: [Float] // town: how built-up each part is, 16 by 16 from the north-west. lights: streets, for the night; sea: 256 across, 255 in the ocean, 128 in lakes and rivers
    var used = 0, hasRunway = false
    init(key: TileKey, texture: MTLTexture, lights: MTLTexture?, sea: [UInt8], town: [Float] = []) { self.town = town; self.key = key; self.texture = texture; self.lights = lights; self.sea = sea }
    /// The mask that covers a tile of heights.
    static func key(_ k: TileKey) -> TileKey { k.ancestor(min(14, k.z)) }
    /// The kinds of water, laid out like the heights of tile `k`, which this mask covers.
    func kinds(_ k: TileKey) -> [UInt8] {
        if k == key { return sea }
        let d = k.z - key.z, x0 = (k.x - key.x << d) * 256, y0 = (k.y - key.y << d) * 256
        return (0..<65536).map { sea[((y0 + $0 / 256) >> d) * 256 + ((x0 + $0 % 256) >> d)] }
    }
}

final class GroundMasks {
    private let device: MTLDevice, queue: MTLCommandQueue, vectors: VectorTiles
    private var masks: [TileKey: GroundMask] = [:], waiters: [TileKey: [(GroundMask?) -> Void]] = [:], retry: [TileKey: Double] = [:]
    private let work = DispatchQueue(label: "skybound.masks", qos: .userInitiated, attributes: .concurrent), slots = DispatchSemaphore(value: 4)
    var frame = 0; let glow = CityGlow()
    init(_ device: MTLDevice, _ vectors: VectorTiles) { self.device = device; self.vectors = vectors; queue = device.makeCommandQueue()! }

    func need(_ k: TileKey, _ done: @escaping (GroundMask?) -> Void) {
        if let m = masks[k] { m.used = frame; return done(m) }
        if waiters[k] != nil { waiters[k]!.append(done); return }
        if let t = retry[k], t > CACurrentMediaTimeShim() { return done(nil) }
        waiters[k] = [done]
        func finish(_ m: GroundMask?) {
            if let m { m.used = frame; masks[k] = m; glow.add(k, m.town) } else { retry[k] = CACurrentMediaTimeShim() + 8 }
            waiters.removeValue(forKey: k)?.forEach { $0(m) }
        }
        vectors.fetch(k) { [self] data, ok in
            guard ok else { return finish(nil) }
            work.async { [self] in
                slots.wait(); let m = paint(k, data ?? Data()); slots.signal()
                DispatchQueue.main.async { finish(m) }
            }
        }
    }
    /// What lies at a point: 255 for the ocean, 128 for lakes and rivers, 0 for land, or nil where no detailed map is loaded yet.
    func water(lon: Double, lat: Double) -> UInt8? {
        let m = Earth.mercator(lon: lon, lat: lat)
        for z in stride(from: 14, through: 11, by: -1) {
            let n = Double(1 << z), x = m.u * n, y = m.v * n
            if let k = masks[TileKey(z: z, x: Int(x), y: Int(y))] { return k.sea[min(255, Int((y - floor(y)) * 256)) * 256 + min(255, Int((x - floor(x)) * 256))] }
        }
        return nil
    }
    func trim(_ keep: Int = 70) {
        guard masks.count > keep else { return }
        for m in masks.values.sorted(by: { $0.used < $1.used }).prefix(masks.count - keep) { masks[m.key] = nil }
    }

    private func paint(_ k: TileKey, _ data: Data) -> GroundMask? {
        let n = 1024, scale = Double(n) / 4096, metres = 40_075_017 / Double(1 << k.z) * cos(k.centre.lat * rad) / Double(n)
        func canvas(_ n: Int) -> CGContext { let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!; c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: n, height: n)); return c }
        let water = canvas(n), trees = canvas(n), hard = canvas(n), sea = canvas(256), lit = canvas(n), town = canvas(64)
        func path(_ c: CGContext, _ f: MapTile.Feature, _ s: Double, _ size: Double) {
            c.beginPath()
            for p in f.paths { c.addLines(between: p.map { CGPoint(x: $0.x * s, y: size - $0.y * s) }); if f.kind == 3 { c.closePath() } }
        }
        func fill(_ c: CGContext, _ f: MapTile.Feature, _ v: CGFloat) { guard f.kind == 3 else { return }; path(c, f, scale, Double(n)); c.setFillColor(gray: v, alpha: 1); c.fillPath() }
        func stroke(_ c: CGContext, _ f: MapTile.Feature, _ width: Double) { guard f.kind == 2 else { return }; path(c, f, scale, Double(n)); c.setStrokeColor(gray: 1, alpha: 1); c.setLineWidth(max(width / metres, 0.5)); c.strokePath() }
        var hasRunway = false
        MapTile.read(data, k.z == 14 ? ["water", "landcover", "landuse", "transportation", "aeroway", "building"] : k.z >= 8 ? ["water", "transportation", "landuse", "aeroway"] : ["water"]) { f in
            let kind = f.tags["class"]?.text ?? ""
            if f.layer == "landuse", let v = ["residential": 0.16, "commercial": 0.3, "retail": 0.34, "industrial": 0.24, "stadium": 0.5][kind] {
                lit.setBlendMode(.lighten); fill(lit, f, v); if f.kind == 3 { path(town, f, 1.0 / 64, 64); town.setFillColor(gray: kind == "residential" ? 0.7 : 1, alpha: 1); town.fillPath() }
            }
            if f.layer == "transportation", f.kind == 2, f.tags["brunnel"]?.text != "tunnel", let v = ["motorway": 1, "trunk": 0.95, "primary": 0.85, "secondary": 0.75, "tertiary": 0.65, "minor": 0.55, "service": 0.3][kind] {
                let wide = kind == "motorway" || kind == "trunk" ? 26.0 : kind == "primary" || kind == "secondary" ? 20 : 14
                lit.setBlendMode(.lighten); path(lit, f, scale, Double(n)); lit.setStrokeColor(gray: v * min(1, max(0.35, wide / metres)), alpha: 1); lit.setLineWidth(max(wide / metres, 1)); lit.strokePath()
                town.setBlendMode(.lighten); path(town, f, 1.0 / 64, 64); town.setStrokeColor(gray: kind == "service" ? 0.2 : 0.45, alpha: 1); town.setLineWidth(max(160 / (metres * 16), 0.3)); town.strokePath()
            }
            if f.layer == "aeroway" && ["runway", "aerodrome"].contains(kind) { hasRunway = true }
            if k.z < 14 && f.layer != "water" { return }
            switch f.layer {
            case "water":
                if f.tags["intermittent"]?.number == 1 { // a dry lake: solid ground, as level as a lake
                    if kind == "lake", f.kind == 3 { path(sea, f, 1.0 / 16, 256); sea.setFillColor(gray: CGFloat(dryLake) / 255, alpha: 1); sea.fillPath() }; return
                }
                if kind == "swimming_pool" { return }
                fill(water, f, 1)
                guard f.kind == 3 else { return }
                path(sea, f, 1.0 / 16, 256); sea.setFillColor(gray: kind == "ocean" ? 1 : 0.5, alpha: 1); sea.fillPath()
            case "landcover":
                switch kind { case "wood": fill(trees, f, 1); case "sand", "rock", "ice", "farmland": fill(hard, f, 0.8); default: fill(trees, f, f.tags["subclass"]?.text == "scrub" ? 0.25 : 0.45) }
            case "landuse": if ["pitch", "track", "stadium"].contains(kind) { fill(hard, f, 1) }
            case "transportation": if kind != "path" && kind != "ferry" && f.tags["brunnel"]?.text != "tunnel" { stroke(hard, f, kind == "motorway" || kind == "trunk" ? 16 : kind == "primary" || kind == "secondary" ? 13 : 8) }
            case "aeroway":
                if kind == "runway" { fill(hard, f, 1); stroke(hard, f, 110) } else if kind == "taxiway" || kind == "apron" { fill(hard, f, 1); stroke(hard, f, 45) }
            default: fill(hard, f, 1)
            }
        }
        // Nothing grows on a landmark.
        for l in Landmarks.all where k.z == 14 {
            func at(_ p: P2) -> CGPoint { let g = Earth.mercator(lon: l.lon + Double(p.x) / (111320 * cos(l.lat * rad)), lat: l.lat + Double(p.y) / 111130), m = Double(1 << k.z); return CGPoint(x: (g.u * m - Double(k.x)) * Double(n), y: Double(n) - (g.v * m - Double(k.y)) * Double(n)) }
            hard.setStrokeColor(gray: 1, alpha: 1); hard.setLineCap(.round); hard.setLineWidth(Double(l.clear) * 1.7 / metres); hard.strokeLineSegments(between: [at(l.line.0), at(l.line.1)])
        }
        var px = [UInt8](repeating: 255, count: n * n * 4)
        let r = water.data!.assumingMemoryBound(to: UInt8.self), g = trees.data!.assumingMemoryBound(to: UInt8.self), b = hard.data!.assumingMemoryBound(to: UInt8.self)
        for i in 0..<n * n { px[i * 4] = r[i]; px[i * 4 + 1] = g[i]; px[i * 4 + 2] = b[i] }
        let seas = Array(UnsafeBufferPointer(start: sea.data!.assumingMemoryBound(to: UInt8.self), count: 65536))
        let built = town.data!.assumingMemoryBound(to: UInt8.self), towns: [Float] = (0..<256).map { i in var t: Float = 0; for y in 0..<4 { for x in 0..<4 { t += Float(built[(i / 16 * 4 + y) * 64 + i % 16 * 4 + x]) } }; return t / 4080 }
        let street = k.z >= 8 ? Compress.single(device, Array(UnsafeBufferPointer(start: lit.data!.assumingMemoryBound(to: UInt8.self), count: n * n)), n) : nil
        if k.z == 14, let t = Compress.texture(device, px, n, n, srgb: false) { let out = GroundMask(key: k, texture: t, lights: street, sea: seas, town: towns); out.hasRunway = hasRunway; return out }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: k.z == 14 ? .rgba8Unorm : .r8Unorm, width: n, height: n, mipmapped: true); d.usage = .shaderRead; d.storageMode = .open
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: k.z == 14 ? px : Array(UnsafeBufferPointer(start: r, count: n * n)), bytesPerRow: k.z == 14 ? n * 4 : n)
        if let cb = queue.makeCommandBuffer(), let e = cb.makeBlitCommandEncoder() { e.generateMipmaps(for: t); e.endEncoding(); cb.commit(); cb.waitUntilCompleted() }
        let out = GroundMask(key: k, texture: t, lights: street, sea: seas, town: towns); out.hasRunway = hasRunway; return out
    }
}

/// The glow that towns and cities throw into the night air, by direction. It remembers what it has seen of the map, in or out of view.
final class CityGlow {
    private var cells: [TileKey: (built: Float, level: Int)] = [:] // squares of level 12, each from the finest map of it so far
    private var target = [Float](repeating: 0, count: 9), now = [Float](repeating: 0, count: 9), next = 0.0, last = 0.0
    var count: Int { cells.count }
    /// town: 16 by 16 values for the square k.
    func add(_ k: TileKey, _ town: [Float]) {
        guard town.count == 256, k.z >= 8, k.z <= 12 else { return }
        let n = 1 << (12 - k.z), w = 16 / n
        for y in 0..<n { for x in 0..<n {
            let c = TileKey(z: 12, x: k.x * n + x, y: k.y * n + y); if let old = cells[c], old.level > k.z { continue }
            var t: Float = 0; for j in 0..<w { for i in 0..<w { t += town[(y * w + j) * 16 + x * w + i] } }
            cells[c] = (t / Float(w * w), k.z)
        } }
        if cells.count > 6000 { cells = cells.filter { abs($0.key.x - k.x * n) < 40 && abs($0.key.y - k.y * n) < 40 } }
    }
    /// Eight directions clockwise from north, then what hangs overhead: about 1 above the middle of a great city.
    func seen(lon: Double, lat: Double, time: Double) -> [Float] {
        if time > next || time < last - 1 {
            next = time + 0.5; var sum = [Float](repeating: 0, count: 9); let m = Earth.mercator(lon: lon, lat: lat), size = 40_075_017 / 4096 * cos(lat * rad) / 1000
            for (k, c) in cells where c.built > 0.01 {
                let e = (Double(k.x) + 0.5 - m.u * 4096) * size, s = (Double(k.y) + 0.5 - m.v * 4096) * size, d = hypot(e, s); if d > 90 { continue }
                let much = Float(Double(c.built) * size * size * exp(-d / 38)), a = (atan2(e, -s) / (.pi / 4) + 8).truncatingRemainder(dividingBy: 8), i = Int(a) % 8, f = Float(a - floor(a)), aside = Float(d / (d + 7))
                let far = much / Float(d + 12) / 8; sum[i] += far * (1 - f) * aside; sum[(i + 1) % 8] += far * f * aside
                for j in 0..<8 { sum[j] += far * (1 - aside) * 0.6 }
                sum[8] += much / Float(d * d + 90) / 2.2
            }
            target = sum.map { $0 / (1 + $0 * 0.45) }
        }
        let k = last == 0 ? 1 : Float(1 - exp(-max(0, min(time - last, 1)) / 0.8)); last = time
        for i in 0..<9 { now[i] += (target[i] - now[i]) * k }
        return now
    }
}
