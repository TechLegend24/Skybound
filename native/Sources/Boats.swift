// Boats on the sea and on lakes: motorboats, yachts, ferries and cargo ships, each with a wake.
import Foundation
import Metal
import simd

/// One wake, as the shader reads it. Positions are relative to the camera.
struct WakeU { var at, dir, inward, look: F4 } // at.w = length, dir.w = width at the far end, inward.w = radius of the turn, look = strength, width at the boat, metres travelled, seed

final class Boats {
    enum Kind: Int, CaseIterable { case motor, sail, ferry, cargo }
    struct Craft { var kind: Kind, pos: D3, f: D3, u: D3, inward: D3, radius: Double, speed: Double, seed: Float, gone: Double }
    private struct Track { let kind: Kind, at: SIMD2<Double>, origin: D3, east: D3, north: D3, up: D3, radius: Double, phase: Double, way: Double, seed: Float }
    static let length = [9.0, 12, 58, 205], width = [3.0, 3.6, 13, 31], height = [3.0, 17, 14, 36]
    private static let speed = [9.0, 3.2, 8, 7], turn = [(170.0, 420.0), (150, 380), (450, 900), (1400, 2200)], seen = [4200.0, 4600, 11_000, 16_000]

    private let globe: Globe
    private var cells: [TileKey: [Track]] = [:], waiting: [TileKey: Double] = [:], centre: TileKey?, near: [TileKey] = []
    private(set) var craft: [Craft] = []
    init(_ globe: Globe) { self.globe = globe }
    func clear() { craft = [] }

    /// Always the same for the same place, so boats are where you left them.
    private static func random(_ k: TileKey, _ i: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: k.x &* 73_856_093 ^ k.y &* 19_349_663 ^ i &* 83_492_791) &* 0x9E37_79B9_7F4A_7C15
        x ^= x >> 31; x = x &* 0xBF58_476D_1CE4_E5B9; x ^= x >> 29; return Double(x >> 11) / Double(UInt64(1) << 53)
    }

    /// Finds the boats of one map square, or nil while the map of the water there is still loading.
    private func fill(_ k: TileKey) -> [Track]? {
        let n = Double(1 << k.z); var out: [Track] = []
        for i in 0..<4 {
            func r(_ j: Int) -> Double { Self.random(k, i * 16 + j) }
            guard r(0) < (i == 3 ? 0.10 : 0.26) else { continue }
            let kind: Kind = i == 3 ? .cargo : r(1) < 0.50 ? .motor : r(1) < 0.90 ? .sail : .ferry, span = Self.turn[kind.rawValue], radius = span.0 + (span.1 - span.0) * r(2)
            let g = Earth.lonLat(u: (Double(k.x) + r(3)) / n, v: (Double(k.y) + r(4)) / n)
            guard abs(g.lat) < 72 else { return [] }
            func water(_ far: Double, _ angle: Double) -> UInt8? { let p = Earth.move(g.lon, g.lat, heading: angle, by: far); return globe.masks.water(lon: p.0, lat: p.1) }
            var open = true; let room = Self.width[kind.rawValue] * 1.5 + 14
            check: for a in stride(from: 0.0, to: 360, by: kind == .cargo ? 10 : 15) { for far in [radius - room, radius, radius + room] {
                guard let w = water(far, a) else { return nil }
                if w < (kind == .cargo ? 200 : 90) { open = false; break check }
            } }
            guard open else { continue }
            if kind != .cargo { // small boats keep near a coast
                var coast = false
                for a in stride(from: 0.0, to: 360, by: 45) where !coast { for far in [1500.0, 3500] { guard let w = water(radius + far, a) else { return nil }; if w < 90 { coast = true } } }
                if !coast { continue }
            }
            let up = Earth.up(lon: g.lon, lat: g.lat), east = D3(-sin(g.lon * rad), cos(g.lon * rad), 0)
            out.append(Track(kind: kind, at: SIMD2(g.lon, g.lat), origin: Earth.ecef(lon: g.lon, lat: g.lat, h: 0), east: east, north: cross(up, east), up: up, radius: radius, phase: r(5) * 2 * .pi, way: r(6) < 0.5 ? -1 : 1, seed: Float(r(7))))
        }
        return out
    }

    func update(eye: Camera, lon: Double, lat: Double, time: Double, height: (SIMD2<Double>) -> Double?) {
        craft.removeAll(keepingCapacity: true)
        guard abs(lat) < 72 else { return }
        let n = 32768.0, m = Earth.mercator(lon: lon, lat: lat), c = TileKey(z: 15, x: Int(m.u * n), y: Int(m.v * n))
        if c != centre {
            centre = c; let reach = Int((9000 / (1223 * cos(lat * rad))).rounded(.up)); near = []
            for dy in -reach...reach { for dx in -reach...reach where dx * dx + dy * dy <= reach * reach { near.append(TileKey(z: 15, x: (c.x + dx + 32768) % 32768, y: clamp(c.y + dy, 0, 32767))) } }
            near.sort { hypot(Double($0.x - c.x), Double($0.y - c.y)) < hypot(Double($1.x - c.x), Double($1.y - c.y)) }
            if cells.count > near.count * 3 { let keep = Set(near); cells = cells.filter { keep.contains($0.key) }; waiting = waiting.filter { keep.contains($0.key) } }
        }
        var work = 5 // squares looked at in one frame
        for k in near where work > 0 && cells[k] == nil && (waiting[k] ?? 0) < globe.now { work -= 1; if let t = fill(k) { cells[k] = t; waiting[k] = nil } else { waiting[k] = globe.now + 1.5 } }

        for k in near { for t in cells[k] ?? [] {
            let i = t.kind.rawValue, v = Self.speed[i], a = t.phase + t.way * v / t.radius * time, out = t.east * cos(a) + t.north * sin(a), flat = t.origin + out * t.radius, to = flat - eye.pos, far = simd_length(to)
            if far > Self.seen[i] || far > 600 && dot(to, eye.dir) < far * 0.2 { continue }
            let g = Earth.geodetic(flat); guard let h = height(SIMD2(g.lon, g.lat)) else { continue }
            let up = Earth.up(lon: g.lon, lat: g.lat), along = (t.north * cos(a) - t.east * sin(a)) * t.way, small = t.kind == .motor || t.kind == .sail, wave = time * (small ? 1.7 : 0.4) + Double(t.seed) * 40
            // The bow of a motorboat rides high, and a yacht leans away from the wind.
            let f = normalize(along + up * ((t.kind == .motor ? 0.07 : 0) + (small ? 0.022 : 0.003) * sin(wave))), lean = (t.kind == .sail ? 0.20 : t.kind == .motor ? -0.09 : 0) + (small ? 0.03 : 0.006) * sin(wave * 0.8 + 1)
            craft.append(Craft(kind: t.kind, pos: Earth.ecef(lon: g.lon, lat: g.lat, h: h), f: f, u: normalize(reject(up + out * lean, f)), inward: -out, radius: t.radius, speed: v, seed: t.seed, gone: (v * time).truncatingRemainder(dividingBy: 4096)))
            if craft.count >= 90 { return }
        } }
    }

    /// Whether a point is inside a boat.
    func hits(_ p: D3) -> Bool {
        craft.contains { c in
            let d = p - c.pos, i = c.kind.rawValue; if simd_length_squared(d) > Self.length[i] * Self.length[i] { return false }
            let up = dot(d, c.u), along = abs(dot(d, c.f)), across = abs(dot(d, cross(c.f, c.u))); if up < -2 { return false }
            if c.kind == .sail { return along < 5.5 && across < (up < 2 ? 1.8 : 0.6) && up < Self.height[i] }
            return along < Self.length[i] / 2 && across < Self.width[i] / 2 && up < (c.kind == .cargo ? along > 60 && dot(d, c.f) < 0 ? 36 : 24 : Self.height[i])
        }
    }

    func lamps(_ eye: D3) -> [Lamp] {
        craft.flatMap { c -> [Lamp] in
            let i = c.kind.rawValue, L = Self.length[i], W = Self.width[i], side = cross(c.f, c.u), big = c.kind == .ferry || c.kind == .cargo
            func at(_ x: Double, _ y: Double, _ z: Double) -> D3 { c.pos + side * x + c.u * y + c.f * z }
            let fade = Float(1 / (1 + simd_length(c.pos - eye) / 5000)), top = c.kind == .sail ? 16.5 : c.kind == .cargo ? 37 : c.kind == .ferry ? 15 : 3.2
            var out = [Lamp(pos: at(0, top, c.kind == .cargo ? -L * 0.36 : 0), size: big ? 0.5 : 0.2, color: F4(RunwayLights.cold * 5 * fade, 1.3)),
                       Lamp(pos: at(-W * 0.45, big ? 9 : 1.4, L * 0.3), size: 0.2, color: F4(RunwayLights.red * 3.5 * fade, 1)), Lamp(pos: at(W * 0.45, big ? 9 : 1.4, L * 0.3), size: 0.2, color: F4(RunwayLights.green * 3.5 * fade, 1))]
            if c.kind == .ferry { for k in 0..<9 { for s in [-1.0, 1] { for y in [5.6, 8.6] { out.append(Lamp(pos: at(s * W * 0.43, y, Double(k) * 4.4 - 20), size: 0.55, color: F4(F3(1, 0.72, 0.40) * 2.2 * fade, 0.8))) } } } }
            if c.kind == .cargo { for k in 0..<5 { for s in [-1.0, 1] { out.append(Lamp(pos: at(s * W * 0.46, 14, Double(k) * 32 - 50), size: 0.5, color: F4(F3(1, 0.80, 0.55) * 2.6 * fade, 0.9))) } } }
            return out
        }
    }

    // MARK: shapes. x is left, y up from the water, z forward.

    static func shapes(_ device: MTLDevice) -> [[Model.Part]] {
        Kind.allCases.map { kind in
            var k = Kit()
            let i = kind.rawValue, L = Float(length[i]), W = Float(width[i])
            /// A pointed hull between the water and the deck, from the stern to the bow.
            func hull(_ deck: Float, rise: Float, fullness: Float, deckColor: (Float, Float, Float)) {
                let steps = 10
                func half(_ t: Float) -> Float { t < fullness ? 0.86 + 0.14 * min(1, t * 4) : sqrt(max(0, 1 - pow((t - fullness) / (1 - fullness), 2))) }
                func top(_ j: Int, _ s: Float) -> F3 { let t = Float(j) / Float(steps); return F3(s * W / 2 * half(t), deck + rise * t * t, (t - 0.5) * L) }
                func low(_ j: Int, _ s: Float) -> F3 { let t = Float(j) / Float(steps); return F3(s * W / 2 * half(t) * 0.80, -1.5, (t * 0.95 - 0.5) * L) }
                for j in 0..<steps { for s in [Float(-1), 1] { k.face([low(j, s), low(j + 1, s), top(j + 1, s), top(j, s)]) } }
                k.face([low(0, -1), low(0, 1), top(0, 1), top(0, -1)])
                k.paint(deckColor.0, deckColor.1, deckColor.2, rough: 0.8)
                for j in 0..<steps { let d = F3(0, -0.02 * W, 0); k.face(j == steps - 1 ? [top(j, -1) + d, top(j, 1) + d, top(j + 1, 1) + d] : [top(j, -1) + d, top(j, 1) + d, top(j + 1, 1) + d, top(j + 1, -1) + d]) }
            }
            func box(_ z0: Float, _ z1: Float, _ y0: Float, _ y1: Float, _ w: Float, end: Float = 1) { let y = (y0 + y1) / 2; k.beam(F3(0, y, z0), F3(0, y, z1), w, y1 - y0, end: end, solid: false) }
            k.paint(0.72, 0.73, 0.74, rough: 0.35)
            switch kind {
            case .motor:
                hull(0.85, rise: 0.5, fullness: 0.45, deckColor: (0.50, 0.42, 0.30))
                k.paint(0.74, 0.75, 0.76, rough: 0.3); box(-1.2, 2.0, 0.8, 1.6, 2.1, end: 0.7); box(-1.5, 1.0, 2.25, 2.4, 2.0)
                k.paint(0.03, 0.04, 0.05, rough: 0.1); box(-1.0, 1.2, 1.6, 2.25, 1.9, end: 0.75)
                k.paint(0.05, 0.05, 0.06); box(-4.9, -4.3, 0.2, 1.4, 0.6)
            case .sail:
                hull(1.0, rise: 0.35, fullness: 0.40, deckColor: (0.42, 0.32, 0.20))
                k.paint(0.72, 0.72, 0.72, rough: 0.4); box(-2.2, 2.0, 0.95, 1.55, 1.8, end: 0.7)
                k.paint(0.55, 0.56, 0.58, rough: 0.3); k.beam(F3(0, 1, 0.8), F3(0, 17, 0.6), 0.16, 0.16, solid: false); k.beam(F3(0, 2.2, 0.7), F3(-0.9, 2.2, -4.4), 0.14, 0.14, solid: false)
                k.paint(1.10, 1.10, 1.06, rough: 0.9)
                for (foot, head, back) in [(F3(0, 2.4, 0.6), F3(0, 16.6, 0.5), F3(-0.9, 2.4, -4.3)), (F3(0, 1.6, 5.6), F3(0, 14.2, 0.8), F3(-1.1, 2.0, 0.4))] { // sails, bellied by the wind
                    let n = 6; func at(_ j: Int, _ e: Int) -> F3 { let t = Float(j) / Float(n), u = Float(e) / 3, a = foot + (head - foot) * t, b = back + (head - back) * t; var p = a + (b - a) * u; p.x -= 0.9 * u * (1 - u) * 4 * (1 - t) * 0.6; return p }
                    for j in 0..<n { for e in 0..<3 { k.face([at(j, e), at(j, e + 1), at(j + 1, e + 1), at(j + 1, e)]) } }
                }
            case .ferry:
                hull(4.0, rise: 1.2, fullness: 0.62, deckColor: (0.22, 0.34, 0.28))
                k.paint(0.75, 0.76, 0.77, rough: 0.5); box(-26, 16, 4.0, 7.0, 11.6); box(-22, 12, 7.0, 10.0, 10.4); box(4, 13, 10, 12.6, 9.0); box(-24, 14, 10.0, 10.15, 11.4)
                k.paint(0.03, 0.05, 0.07, rough: 0.12); for (z0, z1, y, w) in [(Float(-25), Float(15), Float(5.2), Float(11.7)), (-21, 11.4, 8.2, 10.5), (4.6, 13.1, 11.2, 9.1)] { box(z0, z1, y, y + 0.95, w) }
                k.paint(0.08, 0.16, 0.36, rough: 0.5); box(-14, -9, 10, 14, 3.6, end: 0.9)
            case .cargo:
                hull(11.5, rise: 3, fullness: 0.80, deckColor: (0.20, 0.09, 0.07))
                let paints: [(Float, Float, Float)] = [(0.38, 0.09, 0.05), (0.07, 0.17, 0.36), (0.10, 0.27, 0.16), (0.42, 0.40, 0.36), (0.46, 0.24, 0.05)]
                for (c, p) in paints.enumerated() { // stacks of containers, one colour at a time
                    k.paint(p.0, p.1, p.2, rough: 0.75)
                    for bay in 0..<9 { for row in 0..<4 { for tier in 0..<4 {
                        if (bay * 7 + row * 3 + tier * 5 + bay * row) % 5 != c || tier > 2 + (bay * 5 + row) % 3 - 1 { continue }
                        let z = -50 + Float(bay) * 14.6, x = (Float(row) - 1.5) * 7.1, y = 12.2 + Float(tier) * 2.7; k.beam(F3(x, y + 1.3, z), F3(x, y + 1.3, z + 13), 6.9, 2.6, solid: false)
                    } } }
                }
                k.paint(0.74, 0.74, 0.72, rough: 0.6); box(-84, -68, 11.5, 30, 24); box(-83, -67, 30, 34, 31); k.beam(F3(0, 34, -74), F3(0, 41, -74), 1.2, 1.2, solid: false)
                k.paint(0.03, 0.05, 0.07, rough: 0.12); box(-82, -66.9, 31.4, 33, 30.6)
                k.paint(0.07, 0.10, 0.22, rough: 0.5); box(-95, -87, 11.5, 33, 9)
            }
            return k.meshes.enumerated().compactMap { j, m in
                guard !m.i.isEmpty, let v = device.makeBuffer(bytes: m.v, length: m.v.count * 4, options: .storageModeShared), let x = device.makeBuffer(bytes: m.i, length: m.i.count * 4, options: .storageModeShared) else { return nil }
                return Model.Part(vertices: v, indices: x, count: m.i.count, type: .uint32, color: m.color, metal: 0, rough: m.rough, node: j == 0 ? "hull" : "")
            }
        }
    }
    /// The colour of a hull, different from one boat to the next.
    static func paint(_ c: Craft) -> F4 {
        let list: [F3] = c.kind == .cargo ? [F3(0.03, 0.05, 0.11), F3(0.22, 0.04, 0.03), F3(0.02, 0.02, 0.025), F3(0.05, 0.16, 0.12), F3(0.10, 0.20, 0.36)] : [F3(0.72, 0.73, 0.74), F3(0.72, 0.73, 0.74), F3(0.03, 0.07, 0.18), F3(0.70, 0.70, 0.66), F3(0.30, 0.03, 0.03)]
        return F4(list[min(4, Int(c.seed * 5))], 1)
    }
    static func wake(_ c: Craft, _ eye: D3) -> WakeU {
        let up = normalize(c.pos), ahead = normalize(reject(reject(c.f, up), c.inward)) // level, however the boat itself tips
        let i = c.kind.rawValue, L = length[i], W = width[i], far = [170.0, 60, 420, 900][i], wide = [34.0, 10, 80, 150][i], strength = [0.95, 0.35, 0.75, 0.6][i]
        return WakeU(at: F4(F3(c.pos + ahead * (L * 0.36) - eye), Float(far)), dir: F4(F3(ahead), Float(wide / 2)), inward: F4(F3(c.inward), Float(c.radius)), look: F4(Float(strength), Float(W * 0.55), Float(c.gone), c.seed))
    }
}
