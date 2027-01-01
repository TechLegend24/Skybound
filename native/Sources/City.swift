// Streams 3D buildings around the camera. Outlines and heights are OpenStreetMap data served
// free by OpenFreeMap; roofs wear the satellite picture. Main thread except for parsing and meshing.
import Foundation
import Metal
import simd

/// One wall. Corners are metres east and north of the tile centre, heights are altitudes. Must match `Edge` in the shader.
struct WallEdge { var x0, y0, x1, y1, base, top, along: Float; var tag: UInt32 }
struct RoofVertex { var x, y, z: Float; var normal: UInt32 }
/// One corner of a runway surface. Must match `StripV` in the shader.
struct StripVertex { var x, y, z, across, along, length, half, kind: Float }
/// Must match `TreeU` in the shader. A square of up to 16 by 16 trees.
struct TreeU { var cell, look: F4, eye = F4.zero }
/// Must match `CityU` in the shader.
struct CityU { var offset, east, north, up, size: F4 }

final class CityTile {
    let key: TileKey, centre: D3, east, north, up: D3, width, depth: Double
    var walls: MTLBuffer?, roofs: MTLBuffer?, roofIndex: MTLBuffer?, joined: MTLBuffer? // joined: walls and roofs in one list, the same cuts apart
    var cuts: [(size: Float, walls: Int, roofs: Int)] = [] // buildings are sorted large to small, so far tiles draw only the start
    var middle: D3, radius: Double
    var feet: Footprints?
    var photo: MTLTexture?, photoLevel = -1, photoBusy = false, photoGen = -1, photoMax = 3, photoRetry = 0.0
    var loaded = false, busy = false, retry = 0.0, used = 0, shownAt = 0.0
    var waiters: [() -> Void] = []
    var count = 0
    var strips: MTLBuffer?, stripCount = 0 // runways and taxiways
    var wooded = false
    var land: HeightTile?, heights: MTLTexture?, mask: GroundMask?
    var stand: MTLBuffer?, grown: [(thin: Int, all: Int)] = [] // where trees grow in each of the 16 x 16 squares
    var ready: Bool { walls != nil && photo != nil }

    init(_ key: TileKey) {
        self.key = key
        let n = Double(1 << key.z), c = key.centre
        func at(_ x: Double, _ y: Double) -> D3 { let p = Earth.lonLat(u: (Double(key.x) + x) / n, v: (Double(key.y) + y) / n); return Earth.ecef(lon: p.lon, lat: p.lat, h: 0) }
        centre = Earth.ecef(lon: c.lon, lat: c.lat, h: 0); middle = centre
        up = Earth.up(lon: c.lon, lat: c.lat); east = D3(-sin(c.lon * rad), cos(c.lon * rad), 0); north = cross(up, east)
        width = length(at(1, 0.5) - at(0, 0.5)); depth = length(at(0.5, 0) - at(0.5, 1)); radius = width
    }
    func local(_ p: D3) -> P2 { let d = p - centre; return P2(Float(dot(d, east)), Float(dot(d, north))) }
    func amount(_ smallest: Float) -> (walls: Int, roofs: Int) {
        for c in cuts where c.size <= smallest { return (c.walls, c.roofs) }
        return cuts.last.map { ($0.walls, $0.roofs) } ?? (0, 0)
    }
}

final class City: @unchecked Sendable { // its work queue hands everything back to the main thread
    static let credit = "Buildings, water and trees: OpenStreetMap contributors, OpenMapTiles, OpenFreeMap", level = 14
    let globe: Globe, device: MTLDevice
    private let queue: MTLCommandQueue
    private let work = DispatchQueue(label: "skybound.city", qos: .userInitiated, attributes: .concurrent)
    private let slots = DispatchSemaphore(value: 4)
    private var tiles: [TileKey: CityTile] = [:]
    private var loading = 0, photos = 0, frame = 0
    private(set) var drawn: [(tile: CityTile, walls: Int, roofs: Int, grow: Float)] = []
    private(set) var due = 0, version = 0
    private(set) var groves: [(tile: CityTile, u: TreeU, detail: Int, count: Int)] = []
    private(set) var strips: [CityTile] = []
    var hidden = false // Google's tiles have their own buildings, trees and landmarks
    var onlyShadows = false // for checking
    var trees = true, treeRange = 3000.0
    var on = true, smallest = 2.0 /* pixels */, range = 9000.0, photoLimit = 3
    /// Megabytes held, for the checks: shapes, roof pictures, tile count.
    var memory: (shapes: Int, photos: Int, tiles: Int) {
        (tiles.values.reduce(0) { $0 + ($1.walls?.allocatedSize ?? 0) + ($1.roofs?.allocatedSize ?? 0) + ($1.roofIndex?.allocatedSize ?? 0) } >> 20, tiles.values.reduce(0) { $0 + ($1.photo?.allocatedSize ?? 0) } >> 20, tiles.count)
    }
    var showing: Int { drawn.reduce(0) { $0 + $1.tile.count } }

    var treeFinder: MTLComputePipelineState?
    init(globe: Globe) { self.globe = globe; device = globe.device; queue = globe.device.makeCommandQueue()! }

    // MARK: choosing

    func select(eye: D3, planes: [D3], pixelsPerRadian: Double, lon: Double, lat: Double, height: Double) {
        frame += 1; drawn.removeAll(keepingCapacity: true); groves.removeAll(keepingCapacity: true); strips.removeAll(keepingCapacity: true); due = 0
        guard !hidden, on || trees, height < range, abs(lat) < 80 else { return }
        let n = Double(1 << Self.level), m = Earth.mercator(lon: lon, lat: lat), size = 40_075_017 / n * cos(lat * rad), reach = Int(range / size) + 1
        let cx = Int(m.u * n), cy = Int(m.v * n), t = globe.now
        var want: [(CityTile, Double)] = [], pics: [(CityTile, Int, Double)] = []
        for y in max(0, cy - reach)...min(Int(n) - 1, cy + reach) { for x in cx - reach...cx + reach {
            let fx = (Double(x) + 0.5 - m.u * n) * size, fy = (Double(y) + 0.5 - m.v * n) * size, flat = hypot(fx, fy)
            guard flat < range + size * 0.5 else { continue }
            let key = TileKey(z: Self.level, x: (x + Int(n)) % Int(n), y: y), tile = tiles[key] ?? { let c = CityTile(key); tiles[key] = c; return c }()
            tile.used = frame
            let d = tile.middle - eye, near = max(flat - size * 0.72, 0), seen = !planes.contains { dot(d, $0) < -tile.radius }
            let order = near + (seen ? 0 : 6000)
            if !tile.loaded { want.append((tile, order)); if near < 3500 && seen { due += 1 }; continue }
            let wooded = trees && near < treeRange + 600 && tile.heights != nil && tile.mask != nil
            guard tile.walls != nil || wooded else { continue }
            if seen && tile.stripCount > 0 { strips.append(tile) }
            let best = min(near < 1500 ? 3 : near < 4500 ? 2 : 1, photoLimit, tile.photoMax)
            if tile.photo == nil || tile.photoLevel < best || tile.photoGen != globe.generation { pics.append((tile, tile.photo == nil ? min(1, best) : best, order + (tile.photo == nil ? 0 : 3000))) }
            if tile.photo == nil { if near < 3500 && seen { due += 1 }; continue }
            guard seen else { continue }
            if wooded && !tile.wooded { tile.wooded = true; version += 1 }
            if wooded && height < treeRange { grow(tile, eye, planes) }
            guard on, tile.walls != nil else { continue }
            if tile.shownAt == 0 { tile.shownAt = t; version += 1 }
            let k = clamp((t - tile.shownAt) / 0.7, 0, 1), a = tile.amount(Float(max(length(d) - tile.radius, 0) / pixelsPerRadian * smallest))
            drawn.append((tile, a.walls, a.roofs, Float(1 - (1 - k) * (1 - k))))
        } }
        drawn.sort { length_squared($0.tile.middle - eye) < length_squared($1.tile.middle - eye) }
        for (tile, _) in want.sorted(by: { $0.1 < $1.1 }) { if loading >= 8 { break }; if !tile.busy && tile.retry < t { load(tile) } }
        for (tile, level, _) in pics.sorted(by: { $0.2 < $1.2 }) { if photos >= 3 { break }; if !tile.photoBusy && tile.photoRetry < t { picture(tile, level) } }
        if frame % 10 == 0 { let old = Array(tiles.values.filter({ $0.used < frame - 600 && !$0.busy && !$0.photoBusy }).prefix(3)); if !old.isEmpty { for t in old { tiles[t.key] = nil }; work.async { _ = old } } } // behind us for 10 seconds; a few at a time, as freeing takes a moment
    }

    /// Lists the squares of trees to draw in one tile, with fewer, simpler trees far away.
    private func grow(_ t: CityTile, _ eye: D3, _ planes: [D3]) {
        guard let land = t.land, t.grown.count == 256 else { return }
        let size = t.width / 16, reach = size * 0.75 + 40
        for cy in 0..<16 { for cx in 0..<16 {
            let some = t.grown[cy * 16 + cx]; if some.all == 0 { continue }
            let fx = (Double(cx) + 0.5) / 16, fy = (Double(cy) + 0.5) / 16, x = (fx - 0.5) * t.width, y = (0.5 - fy) * t.depth
            let p = t.centre + t.east * x + t.north * y + t.up * Double(max(0, land.h[min(255, Int(fy * 256)) * 256 + min(255, Int(fx * 256))])), d = p - eye, dist = length(d)
            guard dist < treeRange, !planes.contains(where: { dot(d, $0) < -reach }) else { continue }
            let detail = dist < 450 ? 0 : dist < 1300 ? 1 : 2, step = detail == 2 ? 2 : 1, n = step == 2 ? some.thin : some.all; if n == 0 { continue }
            groves.append((t, TreeU(cell: F4(Float(cx * 16), Float(cy * 16), Float(step), Float(detail)), look: F4(Float(treeRange), Float(abs(t.key.centre.lat)), Float(t.photo?.width ?? 256), Float(t.width / 256))), detail, n))
        } }
    }

    /// Squares of trees near a point, whichever way the camera looks, for the shadow map.
    func shadyGroves(_ eye: D3, reach: Double) -> [(tile: CityTile, u: TreeU, count: Int)] {
        guard trees else { return [] }
        var out: [(CityTile, TreeU, Int)] = []
        for t in tiles.values where t.wooded && t.photo != nil && t.mask != nil && t.heights != nil && t.grown.count == 256 {
            guard length(t.middle - eye) < reach + t.width, let land = t.land else { continue }
            for cy in 0..<16 { for cx in 0..<16 {
                let some = t.grown[cy * 16 + cx]; if some.all == 0 { continue }
                let fx = (Double(cx) + 0.5) / 16, fy = (Double(cy) + 0.5) / 16
                let p = t.centre + t.east * ((fx - 0.5) * t.width) + t.north * ((0.5 - fy) * t.depth) + t.up * Double(max(0, land.h[Int(fy * 256) * 256 + Int(fx * 256)])), dist = length(p - eye)
                guard dist < reach + 60 else { continue }
                let step = dist > treeRange || dist > 1300 ? 2 : 1, n = step == 2 ? some.thin : some.all; if n == 0 { continue }
                out.append((t, TreeU(cell: F4(Float(cx * 16), Float(cy * 16), Float(step), 0), look: F4(Float(reach), Float(abs(t.key.centre.lat)), Float(t.photo!.width), Float(t.width / 256))), n))
            } }
        }
        return out
    }

    /// Everything loaded that could throw a shadow into a circle.
    func casters(_ inside: (CityTile) -> Bool) -> [CityTile] { on ? tiles.values.filter { $0.ready && inside($0) } : [] }

    // MARK: collisions

    /// Bottom and top altitude of each building part at a point.
    func parts(_ lon: Double, _ lat: Double, _ found: (Double, Double) -> Void) {
        guard on else { return }
        let n = Double(1 << Self.level), m = Earth.mercator(lon: lon, lat: lat)
        guard let t = tiles[TileKey(z: Self.level, x: Int(m.u * n), y: Int(m.v * n))], let f = t.feet else { return }
        f.at(t.local(Earth.ecef(lon: lon, lat: lat, h: 0))) { found(Double($0), Double($1)) }
    }
    func hits(_ p: D3) -> Bool {
        guard on, !hidden else { return false }
        if Landmarks.all.contains(where: { $0.hits(p) }) { return true }
        let g = Earth.geodetic(p); var hit = false
        parts(g.lon, g.lat) { if g.h > $0 && g.h < $1 { hit = true } }
        return hit
    }
    func roof(lon: Double, lat: Double) -> Double? { if hidden { return nil }; var h: Double?; parts(lon, lat) { _, t in h = max(h ?? t, t) }; if on { for l in Landmarks.all { if let t = l.top(lon: lon, lat: lat) { h = max(h ?? t, t) } } }; return h }

    /// Roof altitude at each point, loading the buildings first. Gives up on tiles that will not load.
    func roofs(_ points: [(Double, Double)]) async -> [Double?] {
        let n = Double(1 << Self.level)
        let keys = Set(points.map { p -> TileKey in let m = Earth.mercator(lon: p.0, lat: p.1); return TileKey(z: Self.level, x: Int(m.u * n), y: Int(m.v * n)) })
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { [self] in
                var left = keys.count
                guard on, left > 0 else { return c.resume() }
                for k in keys {
                    let t = tiles[k] ?? { let x = CityTile(k); tiles[k] = x; return x }()
                    t.used = frame + 600
                    func done() { left -= 1; if left == 0 { c.resume() } }
                    if t.loaded { done() } else { t.waiters.append(done); if !t.busy { load(t) } }
                }
            }
        }
        return await MainActor.run { points.map { roof(lon: $0.0, lat: $0.1) } }
    }

    // MARK: loading

    private func load(_ t: CityTile) {
        t.busy = true; loading += 1
        func finish(_ ok: Bool) { loading -= 1; t.busy = false; t.loaded = ok; if !ok { t.retry = globe.now + 5 }; let w = t.waiters; t.waiters = []; w.forEach { $0() } }
        var data: Data?, ground: HeightTile?, bad = false, left = 3
        func both() {
            left -= 1
            guard left == 0 else { return }
            guard !bad, let ground else { return finish(false) }
            t.land = ground
            work.async { [self] in
                slots.wait()
                let heights = Self.heightTexture(ground, device), m = data.flatMap { Self.build(t, $0, ground, device) }
                slots.signal()
                DispatchQueue.main.async { Inbox.add {
                    t.heights = heights
                    if let m { t.walls = m.walls; t.roofs = m.roofs; t.roofIndex = m.index; t.joined = m.joined; t.cuts = m.cuts; t.feet = m.feet; t.middle = m.middle; t.radius = m.radius; t.count = m.count; t.strips = m.strips; t.stripCount = m.stripCount } // else open sea
                    else { t.middle = t.centre + t.up * Double(ground.h[32896]) }
                    finish(true)
                } }
            }
        }
        globe.vectors.fetch(t.key) { d, ok in data = d; bad = !ok; both() }
        globe.needHeight(t.key) { ground = $0; both() }
        globe.masks.need(t.key) { t.mask = $0; both() }
    }
    private static func heightTexture(_ h: HeightTile, _ device: MTLDevice) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 256, height: 256, mipmapped: false); d.usage = .shaderRead; d.storageMode = .open
        let t = device.makeTexture(descriptor: d); t?.replace(region: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0, withBytes: h.h, bytesPerRow: 1024); return t
    }

    /// Finds the trees of one tile on the graphics chip.
    private func findTrees(_ t: CityTile, _ photo: MTLTexture, _ mask: GroundMask, _ heights: MTLTexture) -> (list: MTLBuffer, counts: [(thin: Int, all: Int)])? {
        guard let treeFinder, let list = device.makeBuffer(length: 65536, options: .storageModeShared), let counts = device.makeBuffer(length: 2048, options: .storageModeShared), let cb = queue.makeCommandBuffer(), let e = cb.makeComputeCommandEncoder() else { return nil }
        var c = CityU(offset: F4(0, 0, 0, 1), east: .zero, north: .zero, up: .zero, size: .zero), u = TreeU(cell: .zero, look: F4(1e9, 0, Float(photo.width), 1))
        e.setComputePipelineState(treeFinder); e.setBuffer(list, offset: 0, index: 0); e.setBuffer(counts, offset: 0, index: 1); e.setBytes(&c, length: MemoryLayout<CityU>.stride, index: 2); e.setBytes(&u, length: MemoryLayout<TreeU>.stride, index: 3)
        e.setTexture(photo, index: 0); e.setTexture(mask.texture, index: 1); e.setTexture(heights, index: 2)
        e.dispatchThreads(MTLSize(width: 256, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1)); e.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        guard cb.status == .completed else { return nil }
        let p = counts.contents().bindMemory(to: SIMD2<UInt32>.self, capacity: 256)
        return (list, (0..<256).map { (Int(p[$0].x), Int(p[$0].y)) })
    }

    /// Joins the satellite pictures over this tile into one. Level 3 is 2048 pixels across, about a metre each.
    private func picture(_ t: CityTile, _ level: Int) {
        t.photoBusy = true; photos += 1
        let side = 1 << level, gen = globe.generation, mask = t.mask, heights = t.heights
        var got = [MTLTexture?](repeating: nil, count: side * side), left = side * side, gone = false
        func fail() { photos -= 1; t.photoBusy = false; if gone && level > 0 { t.photoMax = level - 1 } else { t.photoRetry = globe.now + 4 } }
        func done() {
            left -= 1
            guard left == 0 else { return }
            guard gen == globe.generation, got.allSatisfy({ $0?.width == 256 && $0?.height == 256 }) else { return fail() }
            work.async { [self] in
                let format = got[0]!.pixelFormat, packed = format == .bc7_rgbaUnorm_srgb, same = got.allSatisfy { $0!.pixelFormat == format }
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: 256 * side, height: 256 * side, mipmapped: true); d.usage = .shaderRead; d.storageMode = .private
                let sizes = got.map { $0!.mipmapLevelCount }.min()!; if packed { d.mipmapLevelCount = sizes } // packed pictures bring their smaller sizes along
                let out = device.makeTexture(descriptor: d)
                if same, let out, let cb = queue.makeCommandBuffer(), let b = cb.makeBlitCommandEncoder() {
                    for (i, g) in got.enumerated() { for m in 0..<(packed ? sizes : 1) { let w = 256 >> m; b.copy(from: g!, sourceSlice: 0, sourceLevel: m, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: w, depth: 1), to: out, destinationSlice: 0, destinationLevel: m, destinationOrigin: MTLOrigin(x: i % side * w, y: i / side * w, z: 0)) } }
                    if !packed { b.generateMipmaps(for: out) }; b.endEncoding(); cb.commit(); cb.waitUntilCompleted()
                }
                let found = same && out != nil && mask != nil && heights != nil ? findTrees(t, out!, mask!, heights!) : nil
                DispatchQueue.main.async { Inbox.add { [self] in
                    guard same, let out else { return fail() }
                    photos -= 1; t.photoBusy = false; t.stand = found?.list; t.grown = found?.counts ?? []; t.photo = out; t.photoLevel = level; t.photoGen = gen
                } }
            }
        }
        for i in 0..<side * side {
            let k = TileKey(z: t.key.z + level, x: t.key.x * side + i % side, y: t.key.y * side + i / side)
            if let x = globe.loadedPicture(k) { got[i] = x; done() } else { globe.picture(k) { x, none in got[i] = x; gone = gone || none; done() } }
        }
    }

    // MARK: building the shapes

    private struct Mesh { var walls, roofs, index, joined: MTLBuffer, cuts: [(size: Float, walls: Int, roofs: Int)], feet: Footprints, middle: D3, radius: Double, count: Int, strips: MTLBuffer?, stripCount: Int }

    private static func build(_ t: CityTile, _ data: Data, _ ground: HeightTile, _ device: MTLDevice) -> Mesh? {
        let w = t.width, h = t.depth, n = Double(1 << t.key.z), unit = w / 4096
        struct Shape { var rings: [[P2]], cut: [[Bool]], size, base, top: Float, tag: UInt32, whole: Bool; var deck: Deck? }
        func lonLat(_ p: SIMD2<Double>) -> (lon: Double, lat: Double) { Earth.lonLat(u: (Double(t.key.x) + p.x / 4096) / n, v: (Double(t.key.y) + p.y / 4096) / n) }
        func floor(_ p: SIMD2<Double>) -> Double { max(0, ground.sample((Double(t.key.x) + p.x / 4096) / n, (Double(t.key.y) + p.y / 4096) / n)) }
        func place(_ p: SIMD2<Double>) -> P2 { P2(Float((p.x / 4096 - 0.5) * w), Float((0.5 - p.y / 4096) * h)) }
        var shapes: [Shape] = [], feet = Footprints(half: Float(max(w, h) / 2))
        var lowest = Float.infinity, highest = -Float.infinity
        for o in MapTile.buildings(data) {
            var rings: [[P2]] = [], cut: [[Bool]] = [], whole = o.rings.count == 1, lo = Double.infinity, sum = 0.0, count = 0.0, mix = 0.0
            for (i, raw) in o.rings.enumerated() {
                let c = MapTile.clip(raw); if c != raw { whole = false }
                let r = Array(MapTile.tidy(c, 0.35 / unit).reversed()) // now anticlockwise with y up
                if r.isEmpty || abs(MapTile.area(r)) * unit * unit < 4 { if i == 0 { break }; continue }
                rings.append(r.map(place))
                cut.append(r.indices.map { k in let a = r[k], b = r[(k + 1) % r.count]; return (a.x == b.x && (a.x == 0 || a.x == 4096)) || (a.y == b.y && (a.y == 0 || a.y == 4096)) })
                if i == 0 { for p in r { let g = max(0, ground.sample((Double(t.key.x) + p.x / 4096) / n, (Double(t.key.y) + p.y / 4096) / n)); lo = min(lo, g); sum += g; count += 1; mix += p.x * 0.37 + p.y * 0.73 } }
            }
            guard !rings.isEmpty else { continue }
            let spot = lonLat(o.rings[0].reduce(.zero, +) / Double(o.rings[0].count)); if Landmarks.replaces(spot.lon, spot.lat, height: o.height) { continue }
            var a: Float = 0, p = rings[0].last!; for q in rings[0] { a += p.x * q.y - q.x * p.y; p = q }
            let mean = sum / count, seed = UInt32(abs(mix / count * 7.31).truncatingRemainder(dividingBy: 256))
            let top = Float(mean + o.height), base = Float(o.low > 0 ? mean + o.low : lo - 4) // reach underground so slopes show no gap
            let tag = UInt32(o.color ?? 0) | seed << 16 | (o.color != nil ? 1 << 24 : 0) | (o.low > 0 ? 1 << 25 : 0) | (abs(a) / 2 < 90 && o.height - o.low > 12 ? 1 << 26 : 0) // slim and tall: a mast, so no windows
            shapes.append(Shape(rings: rings, cut: cut, size: max(Float(o.height - o.low), sqrt(abs(a) / 2) * 0.6), base: base, top: top, tag: tag, whole: whole))
            feet.add(rings, base: base, top: top); lowest = min(lowest, base); highest = max(highest, top)
        }
        for d in bridges(data, unit, place, floor, lonLat) {
            let xs = d.walls.map(\.top), top = xs.max() ?? 0
            shapes.append(Shape(rings: [], cut: [], size: 14, base: top - 2, top: top, tag: 0, whole: false, deck: d))
            for q in d.solid { feet.add([q.ring], base: q.base, top: q.top); lowest = min(lowest, q.base); highest = max(highest, q.top) }
        }
        let paved = runways(data, unit, place, floor)
        if shapes.isEmpty && paved.isEmpty { return nil }
        if shapes.isEmpty { lowest = paved[0].z; highest = lowest }
        shapes.sort { $0.size > $1.size }
        var walls: [WallEdge] = [], verts: [RoofVertex] = [], index: [UInt32] = [], cuts: [(size: Float, walls: Int, roofs: Int)] = []
        var steps: [Float] = [200, 120, 80, 55, 40, 30, 22, 16, 12, 9, 7, 5]
        func pack(_ n: F3) -> UInt32 { func b(_ v: Float) -> UInt32 { UInt32(UInt8(bitPattern: Int8(clamp(v, -1, 1) * 127))) }; return b(n.x) | b(n.y) << 8 }
        for s in shapes {
            while let f = steps.first, s.size < f { cuts.append((f, walls.count, index.count)); steps.removeFirst() }
            if let d = s.deck {
                walls += d.walls
                for f in d.faces { let v0 = UInt32(verts.count); for p in f { verts.append(RoofVertex(x: p.x, y: p.y, z: p.z, normal: 0)) }; index += [v0, v0 + 1, v0 + 2, v0, v0 + 2, v0 + 3] }
                continue
            }
            var top = s.top
            let hip = s.whole ? hipped(s.rings[0], s.base, s.top) : nil
            if let hip { top = hip.eave }
            let tall = s.top - s.base - 4, solid = s.tag >> 26 & 1 == 0, rim: Float = hip == nil && solid && tall > 22 ? 1.3 : 0 // big flat roofs lie behind a low wall
            let info = UInt32(clamp(tall / 2, 0, 255)) << 16 | (s.tag >> 16 & 255) << 24, plain = s.tag & 0x00FF0000 | 0x9CD3 | 5 << 24
            for (r, c) in zip(s.rings, s.cut) {
                var along: Float = 0
                for i in r.indices { let a = r[i], b = r[(i + 1) % r.count]; if !c[i] { walls.append(WallEdge(x0: a.x, y0: a.y, x1: b.x, y1: b.y, base: s.base, top: top, along: along, tag: s.tag)); if rim > 0 { walls.append(WallEdge(x0: b.x, y0: b.y, x1: a.x, y1: a.y, base: top - rim, top: top, along: along, tag: plain)) } }; along += length(b - a) }
            }
            if let hip {
                for f in hip.faces {
                    let v0 = UInt32(verts.count), nrm = normalize(cross(f[1] - f[0], f[2] - f[0]))
                    for p in f { verts.append(RoofVertex(x: p.x, y: p.y, z: p.z, normal: pack(nrm))) }
                    for k in 1..<UInt32(f.count - 1) { index += [v0, v0 + k, v0 + k + 1] }
                }
            } else {
                let v0 = UInt32(verts.count)
                for r in s.rings { for p in r { verts.append(RoofVertex(x: p.x, y: p.y, z: top - rim, normal: info)) } }
                index += triangulate(s.rings).map { v0 + UInt32($0) }
                if rim > 0, s.whole { for b in plantRooms(s.rings[0], s.tag >> 16 & 255) { // lift housings and air conditioning
                    let z = top - rim, v = UInt32(verts.count)
                    for i in 0..<4 { let a = b.ring[i], c = b.ring[(i + 1) % 4]; walls.append(WallEdge(x0: a.x, y0: a.y, x1: c.x, y1: c.y, base: z, top: z + b.high, along: 0, tag: plain)); verts.append(RoofVertex(x: a.x, y: a.y, z: z + b.high, normal: info)) }
                    index += [v, v + 1, v + 2, v, v + 2, v + 3]
                } }
            }
        }
        cuts.append((0, walls.count, index.count))
        if walls.isEmpty { walls = [WallEdge(x0: 0, y0: 0, x1: 0, y1: 0, base: lowest, top: lowest, along: 0, tag: 0)] } // an airfield with no buildings
        if index.isEmpty { index = [0, 0, 0]; verts = [RoofVertex(x: 0, y: 0, z: lowest, normal: 0)] }
        guard let a = device.makeBuffer(bytes: walls, length: walls.count * MemoryLayout<WallEdge>.stride, options: .storageModeShared),
              let b = device.makeBuffer(bytes: verts, length: verts.count * MemoryLayout<RoofVertex>.stride, options: .storageModeShared),
              let c = device.makeBuffer(bytes: index, length: index.count * 4, options: .storageModeShared) else { return nil }
        // One list for both, so that a whole square is one draw at any cut. The top bit marks a corner of a wall.
        var both: [UInt32] = [], w0 = 0, r0 = 0; both.reserveCapacity(walls.count * 6 + index.count)
        for c in cuts { for k in w0 * 6..<max(c.walls, w0) * 6 { both.append(1 << 31 | UInt32(k)) }; both += index[r0..<max(c.roofs, r0)]; w0 = max(c.walls, w0); r0 = max(c.roofs, r0) }
        if both.isEmpty { both = [0, 0, 0] }
        guard let j = device.makeBuffer(bytes: both, length: both.count * 4, options: .storageModeShared) else { return nil }
        let mid = Double(lowest + highest) / 2, tall = Double(highest - lowest) / 2
        return Mesh(walls: a, roofs: b, index: c, joined: j, cuts: cuts, feet: feet, middle: t.centre + t.up * mid, radius: sqrt(w * w / 4 + h * h / 4 + tall * tall) + 5, count: shapes.count, strips: paved.isEmpty ? nil : device.makeBuffer(bytes: paved, length: paved.count * MemoryLayout<StripVertex>.stride, options: .storageModeShared), stripCount: paved.count)
    }

    struct Deck { var walls: [WallEdge] = [], faces: [[F3]] = [], solid: [(ring: [P2], base: Float, top: Float)] = [] }

    /// Ordinary bridges: a deck that leaves the ground at its ends, with side walls and piers.
    private static func bridges(_ data: Data, _ unit: Double, _ place: (SIMD2<Double>) -> P2, _ floor: (SIMD2<Double>) -> Double, _ lonLat: (SIMD2<Double>) -> (lon: Double, lat: Double)) -> [Deck] {
        let widths: [String: Double] = ["motorway": 14, "trunk": 14, "primary": 13, "secondary": 11, "tertiary": 9, "minor": 8, "service": 6, "rail": 7, "transit": 7, "path": 3.5]
        var lines: [(p: [SIMD2<Double>], w: Double, layer: Int)] = [], ends: [SIMD2<Double>: (Int, Int)] = [:]
        let here = lonLat(SIMD2(2048, 2048)), near = Landmarks.all.contains { $0.deck != nil && abs($0.lat - here.lat) < 0.06 && abs($0.lon - here.lon) < 0.09 }
        MapTile.read(data, ["transportation"]) { f in
            guard f.kind == 2, f.tags["brunnel"]?.text == "bridge", var w = widths[f.tags["class"]?.text ?? ""] else { return }
            if f.tags["ramp"]?.number == 1 { w = min(w, 8) }
            for raw in f.paths { for p in MapTile.clipLine(raw) {
                let layer = clamp(Int(f.tags["layer"]?.number ?? 1), 1, 4)
                var runs = [p]
                if near { // keep only the stretches that a landmark bridge does not already carry
                    runs = [[]]
                    for (a, b) in zip(p, p.dropFirst()) { let n = max(1, Int(length(b - a) * unit / 12)); for i in 0..<n { let q = a + (b - a) * (Double(i) / Double(n)), g = lonLat(q); if Landmarks.carries(g.lon, g.lat) { if !runs[runs.count - 1].isEmpty { runs.append([]) } } else { runs[runs.count - 1].append(q) } } }
                    let g = lonLat(p[p.count - 1]); if !Landmarks.carries(g.lon, g.lat) { runs[runs.count - 1].append(p[p.count - 1]) }
                    runs.removeAll { $0.count < 2 }
                }
                for r in runs {
                    lines.append((r, w, layer))
                    for e in [r[0], r[r.count - 1]] { let o = ends[e] ?? (0, 9); ends[e] = (o.0 + (e == p[0] || e == p[p.count - 1] ? 1 : 2), min(o.1, layer)) }
                }
            } }
        }
        return lines.compactMap { l in
            var s = [0.0]; for (a, b) in zip(l.p, l.p.dropFirst()) { s.append(s.last! + length(b - a) * unit) }
            let total = s.last!; guard total > 8 else { return nil }
            func lift(_ e: SIMD2<Double>) -> (Double, Bool) { // where this bridge carries on into another piece it stays up
                let o = ends[e]!, edge = e.x <= 0 || e.y <= 0 || e.x >= 4096 || e.y >= 4096
                guard o.0 > 1 || edge else { return (floor(e) + 0.3, true) }
                var z = floor(e) + 2 + 4.5 * Double(o.1)
                if near { let g = lonLat(e); if let a = Landmarks.approach(g.lon, g.lat) { z = max(z, a) } }
                return (z, false)
            }
            let a = lift(l.p[0]), b = lift(l.p[l.p.count - 1]), rise = a.1 && b.1 ? min(22, total * 0.05, 3 + 3 * Double(l.layer) + total * 0.02) : min(3, total * 0.02)
            var pts: [(p: P2, z: Float, g: Float)] = []
            let n = max(2, Int(total / 8)); var k = 0
            for i in 0...n {
                let x = total * Double(i) / Double(n); while k < s.count - 2 && s[k + 1] < x { k += 1 }
                let q = l.p[k] + (l.p[k + 1] - l.p[k]) * clamp((x - s[k]) / max(s[k + 1] - s[k], 1e-6), 0, 1), u = x / total, g = floor(q)
                let z = a.0 + (b.0 - a.0) * u + rise * min(1, 4 * u * (1 - u) * 1.25)
                pts.append((place(q), Float(max(z, g + 0.3)), Float(g)))
            }
            var d = Deck(); let half = Float(l.w / 2), tag: UInt32 = 0x9CD3 | 128 << 16 | 7 << 24 // plain grey, raised, no windows
            func side(_ i: Int) -> P2 { let v = pts[min(i + 1, n)].p - pts[max(i - 1, 0)].p; let m = length(v); return m > 0 ? P2(v.y, -v.x) / m * half : P2(half, 0) }
            func wall(_ a: P2, _ b: P2, _ lo: Float, _ hi: Float) { d.walls.append(WallEdge(x0: a.x, y0: a.y, x1: b.x, y1: b.y, base: lo, top: hi, along: 0, tag: tag)) }
            for i in 0..<n {
                let p = pts[i], q = pts[i + 1], sp = side(i), sq = side(i + 1), r0 = p.p + sp, r1 = q.p + sq, l0 = p.p - sp, l1 = q.p - sq, hi = max(p.z, q.z), lo = min(p.z, q.z) - 1.6
                d.faces.append([F3(r0.x, r0.y, p.z), F3(r1.x, r1.y, q.z), F3(l1.x, l1.y, q.z), F3(l0.x, l0.y, p.z)])
                d.faces.append([F3(l0.x, l0.y, p.z - 1.6), F3(l1.x, l1.y, q.z - 1.6), F3(r1.x, r1.y, q.z - 1.6), F3(r0.x, r0.y, p.z - 1.6)])
                wall(r0, r1, lo, hi + 0.8); wall(r1, r0, lo, hi + 0.8); wall(l1, l0, lo, hi + 0.8); wall(l0, l1, lo, hi + 0.8) // parapets, seen from both sides
                d.solid.append(([r0, r1, l1, l0], lo, hi))
                if i > 0 && i % 3 == 0 && p.z - p.g > 5 {
                    let v = normalize(sp), f = P2(-v.y, v.x), w = min(half * 0.7, 3), c = [p.p + v * w - f, p.p + v * w + f, p.p - v * w + f, p.p - v * w - f]
                    for j in 0..<4 { wall(c[j], c[(j + 1) % 4], p.g - 3, p.z - 1.5) }
                    d.solid.append((c, p.g - 3, p.z))
                }
            }
            return d
        }
    }

    /// Boxes that stand on a big flat roof, in line with its longest side and well inside its edge.
    static func plantRooms(_ r: [P2], _ seed: UInt32) -> [(ring: [P2], high: Float)] {
        var a: Float = 0, mid = P2(0, 0), long: Float = 0, way = P2(1, 0), p = r[r.count - 1]; let o = r[0]
        for q in r { let u = p - o, v = q - o, k = u.x * v.y - v.x * u.y; a += k; mid += (u + v) * k / 3; let l = length(q - p); if l > long { long = l; way = (q - p) / l }; p = q }
        guard a > 500 else { return [] } // twice the area
        mid = o + mid / a
        let side = P2(-way.y, way.x), size = sqrt(a / 2)
        func inside(_ q: P2) -> Bool { var hit = false, p = r[r.count - 1]; for v in r { if (v.y > q.y) != (p.y > q.y), q.x < (p.x - v.x) * (q.y - v.y) / (p.y - v.y) + v.x { hit.toggle() }; p = v }; return hit }
        func box(_ c: P2, _ w: Float, _ d: Float, _ high: Float) -> (ring: [P2], high: Float)? {
            func ring(_ k: Float) -> [P2] { [c - way * w * k - side * d * k, c + way * w * k - side * d * k, c + way * w * k + side * d * k, c - way * w * k + side * d * k] }
            return ring(1.25).allSatisfy(inside) ? (ring(1), high) : nil
        }
        let s = Float(seed) / 255, big = min(size * 0.17, 9)
        return [box(mid, big * (1 + 0.5 * s), big, 3.2 + 2.5 * s), box(mid + way * big * 2.7 + side * big * (s - 0.5), big * 0.42, big * 0.5, 1.8), box(mid - way * big * 2.6 - side * big * (s - 0.4), big * 0.5, big * 0.35, 2.2)].compactMap { $0 }
    }

    /// Runways and taxiways as smooth surfaces laid on the ground, so they stay sharp from the cockpit.
    private static func runways(_ data: Data, _ unit: Double, _ place: (SIMD2<Double>) -> P2, _ floor: (SIMD2<Double>) -> Double) -> [StripVertex] {
        var out: [StripVertex] = [], lines: [(p: [SIMD2<Double>], runway: Bool, half: Double)] = [], ends: [SIMD2<Double>: Int] = [:]
        MapTile.read(data, ["aeroway"]) { f in
            let kind = f.tags["class"]?.text ?? ""
            guard f.kind == 2, kind == "runway" || kind == "taxiway" else { return }
            for raw in f.paths { for p in MapTile.clipLine(raw) {
                let big = f.tags["ref"]?.text.contains(where: { "LRC".contains($0) }) == true || length(p[p.count - 1] - p[0]) * unit > 1100
                lines.append((p, kind == "runway", kind == "runway" ? (floor(p[0]) > 2500 ? 10 : big ? 23 : 15) : 8)); if kind == "runway" { for e in [p[0], p[p.count - 1]] { ends[e, default: 0] += 1 } }
            } }
        }
        for l in lines.sorted(by: { !$0.runway && $1.runway }) {
            var s = [0.0]; for (a, b) in zip(l.p, l.p.dropFirst()) { s.append(s.last! + length(b - a) * unit) }
            func open(_ e: SIMD2<Double>) -> Bool { l.runway && ends[e] == 1 && e.x > 0 && e.y > 0 && e.x < 4096 && e.y < 4096 }
            let total = s.last!, from = open(l.p[0]), to = open(l.p[l.p.count - 1]) // real ends get threshold stripes
            for i in 0..<l.p.count - 1 {
                let a = l.p[i], b = l.p[i + 1], len = length(b - a), n = max(1, Int(len * unit / 18)); guard len > 0 else { continue }
                let side = SIMD2(b.y - a.y, a.x - b.x) / len * (l.half / unit)
                func corner(_ j: Int, _ q: Double) -> StripVertex {
                    let t = Double(j) / Double(n), c = a + (b - a) * t, p = c + side * q, v = place(p), x = s[i] + (s[i + 1] - s[i]) * t
                    return StripVertex(x: v.x, y: v.y, z: Float(floor(p)) + (l.runway ? 0.06 : 0.03), across: Float(q * l.half), along: Float(from ? x : x + 1e4), length: Float(to ? total + (from ? 0 : 1e4) : 1e6), half: Float(l.half), kind: l.runway ? 1 : 0)
                }
                for j in 0..<n { let p = corner(j, -1), q = corner(j, 1), r = corner(j + 1, -1), t = corner(j + 1, 1); out += [p, q, t, p, t, r] }
            }
        }
        return out
    }

    /// Small four-sided houses get a sloping roof with a ridge along the long side.
    private static func hipped(_ r: [P2], _ base: Float, _ top: Float) -> (eave: Float, faces: [[F3]])? {
        guard r.count == 4, top - base < 15 else { return nil }
        let l0 = length(r[1] - r[0]), l1 = length(r[2] - r[1]), k = l0 >= l1 ? 0 : 1, long = max(l0, l1), short = min(l0, l1)
        let a = r[k], b = r[(k + 1) % 4], c = r[(k + 2) % 4], d = r[(k + 3) % 4]
        guard short > 4, short < 15, long < 40, abs(dot(normalize(b - a), normalize(c - b))) < 0.25 else { return nil }
        let rise = short * 0.28, eave = max(top - rise * 0.6, base + 6), peak = eave + rise, m1 = (b + c) / 2, m2 = (d + a) / 2, inset = (m2 - m1) * min(0.5, short * 0.4 / long)
        func v(_ p: P2, _ z: Float) -> F3 { F3(p.x, p.y, z) }
        let e = v(m1 + inset, peak), f = v(m2 - inset, peak)
        return (eave, [[v(a, eave), v(b, eave), e, f], [v(c, eave), v(d, eave), f, e], [v(b, eave), v(c, eave), e], [v(d, eave), v(a, eave), f]])
    }
}
