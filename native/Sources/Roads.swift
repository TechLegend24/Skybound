// Cars, vans and trucks on the main roads: solid shapes close by, small dots of colour far off, head and tail lights at night.
import Foundation
import Metal
import simd

final class Roads {
    /// One vehicle near enough to be drawn as a shape. kind: car, van or truck.
    struct Car { let pos, f, u: D3, kind: Int, paint: F4 }
    static let near = 1400.0 // closer than this a vehicle has a shape, beyond it a dot
    private static let paint = [F3(0.62, 0.63, 0.65), F3(0.75, 0.75, 0.74), F3(0.04, 0.04, 0.05), F3(0.18, 0.19, 0.21), F3(0.38, 0.04, 0.03), F3(0.04, 0.09, 0.30), F3(0.55, 0.36, 0.03), F3(0.05, 0.18, 0.10)]
    /// A stretch of road. at: points in metres from `origin`; far: distance along at each point.
    private struct Road { let origin: D3, at: [F3], far: [Float], up: F3, speed: Float, gap: Float, wide: Float, seed: Float }
    private struct Line { let points: [SIMD2<Double>], main: Bool }
    private let globe: Globe
    private var lines: [TileKey: [Line]] = [:], roads: [TileKey: (made: Double, list: [Road])] = [:], busy: Set<TileKey> = [], retry: [TileKey: Double] = [:], next = 0.0
    static let most = 2600
    init(_ globe: Globe) { self.globe = globe }

    /// Loads the map squares around a point, one road square at a time, and gives them heights again as better elevation arrives.
    private func update(_ lon: Double, _ lat: Double, _ height: (SIMD2<Double>) -> Double?) {
        guard abs(lat) < 84, globe.now > next else { return }
        next = globe.now + 0.12
        let n = 4096.0, m = Earth.mercator(lon: lon, lat: lat), c = TileKey(z: 12, x: Int(m.u * n), y: Int(m.v * n))
        var near: [TileKey] = []
        for dy in -1...1 { for dx in -1...1 { near.append(TileKey(z: 12, x: (c.x + dx + 4096) % 4096, y: clamp(c.y + dy, 0, 4095))) } }
        for k in lines.keys where !near.contains(k) { lines[k] = nil; roads[k] = nil }
        for k in near where lines[k] == nil && !busy.contains(k) && (retry[k] ?? 0) < globe.now {
            busy.insert(k)
            globe.vectors.fetch(k) { [weak self] data, ok in
                guard ok else { self?.busy.remove(k); self?.retry[k] = (self?.globe.now ?? 0) + 20; return }
                DispatchQueue.global(qos: .utility).async { let found = Self.read(k, data ?? Data()); DispatchQueue.main.async { self?.busy.remove(k); self?.lines[k] = found } }
            }
        }
        guard let k = near.filter({ lines[$0] != nil }).min(by: { (roads[$0]?.made ?? -1) < (roads[$1]?.made ?? -1) }), globe.now - (roads[k]?.made ?? -99) > 6 else { return }
        roads[k] = (globe.now, lines[k]!.enumerated().compactMap { i, l in build(l, Float((i * 7919 + k.x * 31 + k.y * 17) % 1000) / 1000, height) })
    }
    private func build(_ l: Line, _ seed: Float, _ height: (SIMD2<Double>) -> Double?) -> Road? {
        guard let first = l.points.first else { return nil }
        let origin = Earth.ecef(lon: first.x, lat: first.y, h: 0); var at: [F3] = [], far: [Float] = [], sum: Float = 0
        for p in l.points {
            guard let h = height(p) else { return nil }
            let q = F3(Earth.ecef(lon: p.x, lat: p.y, h: h + 1.2) - origin); if let b = at.last { sum += length(q - b) }
            at.append(q); far.append(sum)
        }
        return sum < 120 ? nil : Road(origin: origin, at: at, far: far, up: F3(Earth.up(lon: first.x, lat: first.y)), speed: l.main ? 27 : 14, gap: l.main ? 62 : 95, wide: l.main ? 8 : 3.2, seed: seed)
    }
    /// Main roads as short straight pieces, leaving out bridges and tunnels, whose height the ground does not give.
    private static func read(_ k: TileKey, _ data: Data) -> [Line] {
        var out: [Line] = []; let n = Double(1 << k.z)
        MapTile.read(data, ["transportation"]) { f in
            guard f.kind == 2, let c = f.tags["class"]?.text, ["motorway", "trunk", "primary"].contains(c), f.tags["brunnel"]?.text == nil, f.tags["ramp"]?.number != 1 else { return }
            for raw in f.paths { for path in MapTile.clipLine(raw) where path.count > 1 {
                var pts: [SIMD2<Double>] = []
                for (a, b) in zip(path, path.dropFirst()) { let parts = max(1, Int(simd_length(b - a) / 25)); for i in 0..<parts { pts.append(a + (b - a) * (Double(i) / Double(parts))) } } // about 60 m
                pts.append(path.last!)
                out.append(Line(points: pts.map { p in let g = Earth.lonLat(u: (Double(k.x) + p.x / 4096) / n, v: (Double(k.y) + p.y / 4096) / n); return SIMD2(g.lon, g.lat) }, main: c != "primary"))
            } }
        }
        return out
    }

    /// Where every car near the camera is now. dir: the way it is heading.
    private func cars(_ eye: D3, _ look: D3, reach: Double, time: Double, _ each: (D3, F3, Float) -> Bool) {
        for t in roads.values { for r in t.list {
            let mid = r.origin + D3(r.at[r.at.count / 2]), total = r.far.last!, to = mid - eye, d = length(to)
            if d > reach + Double(total) || d > Double(total) && dot(to, look) < -Double(total) { continue }
            let n = Int(total / r.gap) + 1
            for side in [Float(-1), 1] { // each direction keeps to its own side
                var i = 0; let shift = Float((time * Double(r.speed)).truncatingRemainder(dividingBy: Double(r.gap * Float(n))))
                var spots = (0..<n).map { c -> (Float, Int) in
                    let jig = (Float(c) * 0.618 + r.seed * 3).truncatingRemainder(dividingBy: 1); return ((Float(c) * r.gap + jig * r.gap * 0.8 + shift).truncatingRemainder(dividingBy: r.gap * Float(n)), c) }
                spots.sort { $0.0 < $1.0 }
                for (s, c) in spots where s < total {
                    let along = side > 0 ? s : total - s
                    if side > 0 { while i < r.far.count - 2 && r.far[i + 1] < along { i += 1 } } else { i = 0; var lo = 0, hi = r.far.count - 2; while lo < hi { let m = (lo + hi + 1) / 2; if r.far[m] <= along { lo = m } else { hi = m - 1 } }; i = lo }
                    let a = r.at[i], b = r.at[i + 1], step = b - a, len = max(r.far[i + 1] - r.far[i], 0.01), way = step / len * side, p = a + step * ((along - r.far[i]) / len) + simd_normalize(cross(way, r.up)) * (r.wide * 0.55)
                    let at = r.origin + D3(p); if length_squared(at - eye) > reach * reach { continue }
                    // A number that stays with this vehicle as it drives along.
                    if !each(at, way, abs(r.seed * 131 + Float(c) * 0.7548 + side * 0.31).truncatingRemainder(dividingBy: 1)) { return }
                }
            }
        } }
    }
    func lamps(eye: D3, look: D3, lon: Double, lat: Double, time: Double, height: (SIMD2<Double>) -> Double?) -> [Lamp] {
        update(lon, lat, height); var out: [Lamp] = []; out.reserveCapacity(Self.most)
        cars(eye, look, reach: 9000, time: time) { p, way, _ in
            let to = F3(simd_normalize(p - eye)), towards = -dot(to, way) // headlights when it comes at you, tail lights when it leaves
            let far = Float(length(p - eye)), fade = simd_smoothstep(9000, 5000, far)
            out.append(towards > 0 ? Lamp(pos: p, size: 0.5, color: F4(F3(1, 0.90, 0.72) * (1.2 + 5 * towards * towards) * fade, 1.1)) : Lamp(pos: p, size: 0.4, color: F4(F3(1, 0.05, 0.02) * (1.2 - 1.6 * towards) * fade, 0.95)))
            return out.count < Self.most
        }
        return out
    }
    func bodies(eye: D3, look: D3, time: Double) -> [Car] {
        var out: [Car] = []
        cars(eye, look, reach: Self.near, time: time) { p, way, k in
            if length_squared(p - eye) > 900 && dot(normalize(p - eye), look) < 0.2 { return true } // out of view
            let up = normalize(p), kind = k < 0.72 ? 0 : k < 0.88 ? 1 : 2, c = Self.paint[Int(k * 977) % Self.paint.count]
            out.append(Car(pos: p - up * 1.15, f: normalize(D3(way)), u: up, kind: kind, paint: F4(c, 1))); return out.count < 600
        }
        return out
    }
    func dots(eye: D3, look: D3, lon: Double, lat: Double, time: Double, glow: Float, height: (SIMD2<Double>) -> Double?) -> [(pos: D3, size: Float, color: F4)] {
        update(lon, lat, height); var out: [(pos: D3, size: Float, color: F4)] = []
        cars(eye, look, reach: 2600, time: time) { p, _, k in
            let far = Float(length(p - eye)); if far < Float(Self.near) { return true }
            out.append((p, 1.4, F4(Self.paint[Int(k * 977) % Self.paint.count] * glow, 0.9 * simd_smoothstep(2600, 1700, far)))); return out.count < 1500
        }
        return out
    }

    /// The shapes of a car, a van and a truck. x is left, y up from the road, z forward. The first part takes the paint.
    static func shapes(_ device: MTLDevice) -> [[Model.Part]] {
        (0..<3).map { kind in
            var k = Kit()
            func box(_ z0: Float, _ z1: Float, _ y0: Float, _ y1: Float, _ w: Float, end: Float = 1) { let y = (y0 + y1) / 2; k.beam(F3(0, y, z0), F3(0, y, z1), w, y1 - y0, end: end, solid: false) }
            func wheels(_ zs: [Float], _ w: Float) { k.paint(0.012, 0.012, 0.014, rough: 0.9); for z in zs { for x in [-w / 2, w / 2] { k.beam(F3(x, 0.36, z - 0.34), F3(x, 0.36, z + 0.34), 0.26, 0.68, solid: false) } } }
            k.paint(0.5, 0.5, 0.5, rough: 0.25)
            switch kind {
            case 0: // car
                box(-2.25, 2.25, 0.35, 0.95, 1.82); box(-1.25, 0.55, 1.45, 1.55, 1.55)
                k.paint(0.02, 0.03, 0.04, rough: 0.08); box(-1.55, 0.95, 0.95, 1.46, 1.68, end: 0.86)
                wheels([-1.45, 1.45], 1.7)
            case 1: // van
                box(-2.6, 1.7, 0.45, 2.35, 2.0); box(1.7, 2.65, 0.45, 1.25, 1.96, end: 0.85)
                k.paint(0.02, 0.03, 0.04, rough: 0.08); box(1.69, 2.2, 1.25, 2.1, 1.9, end: 0.8)
                wheels([-1.7, 1.8], 1.85)
            default: // truck: a painted cab and a pale trailer
                box(3.4, 5.6, 0.9, 3.2, 2.45)
                k.paint(0.55, 0.55, 0.53, rough: 0.6); box(-7.4, 3.0, 1.25, 3.9, 2.5)
                k.paint(0.02, 0.03, 0.04, rough: 0.08); box(5.6, 5.66, 2.1, 3.0, 2.3)
                wheels([-6.6, -5.3, 2.2, 4.7], 2.3)
            }
            return k.meshes.enumerated().compactMap { j, m in
                guard !m.i.isEmpty, let v = device.makeBuffer(bytes: m.v, length: m.v.count * 4, options: .storageModeShared), let x = device.makeBuffer(bytes: m.i, length: m.i.count * 4, options: .storageModeShared) else { return nil }
                return Model.Part(vertices: v, indices: x, count: m.i.count, type: .uint32, color: m.color, metal: 0, rough: m.rough, node: j == 0 ? "hull" : "")
            }
        }
    }
}
