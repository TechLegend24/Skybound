// Famous bridges and landmarks that plain building outlines cannot show, built from beams.
// Tower positions and heights are from OpenStreetMap; the rest follows published dimensions.
import Foundation
import Metal
import simd

/// Collects beams and surfaces. x is east, y north, z altitude, all in metres from the landmark's anchor.
struct Kit {
    struct Beam { let a, b, side, top: F3; let w, h: Float } // side and top are unit directions across the beam
    var beams: [Beam] = [], meshes: [(color: F4, rough: Float, floors: Bool, v: [Float], i: [UInt32])] = []
    private var now = 0
    mutating func paint(_ r: Float, _ g: Float, _ b: Float, rough: Float = 0.7, floors: Bool = false) { meshes.append((F4(r, g, b, 1), rough, floors, [], [])); now = meshes.count - 1 }
    mutating func face(_ p: [F3]) {
        let n = normalize(cross(p[1] - p[0], p[2] - p[0])), k = UInt32(meshes[now].v.count / 6)
        for q in p { meshes[now].v += [q.x, q.y, q.z, n.x, n.y, n.z] }
        for j in 1..<UInt32(p.count - 1) { meshes[now].i += [k, k + j, k + j + 1] }
    }
    /// A box from a to b, w wide and h deep. Tapers when `end` is given. Solid ones stop aircraft.
    mutating func beam(_ a: F3, _ b: F3, _ w: Float, _ h: Float, end: Float = 1, solid: Bool = true) {
        let d = normalize(b - a), side = abs(d.z) > 0.99 ? turn : normalize(cross(d, F3(0, 0, 1))), top = cross(side, d)
        func ring(_ p: F3, _ s: Float) -> [F3] { [p - side * (w / 2 * s) - top * (h / 2 * s), p + side * (w / 2 * s) - top * (h / 2 * s), p + side * (w / 2 * s) + top * (h / 2 * s), p - side * (w / 2 * s) + top * (h / 2 * s)] }
        let p = ring(a, 1), q = ring(b, end)
        for i in 0..<4 { let j = (i + 1) % 4; face([p[i], p[j], q[j], q[i]]) }
        face(p.reversed()); face(q)
        if solid { beams.append(Beam(a: a, b: b, side: side, top: top, w: w, h: h)) }
    }
    var turn = F3(1, 0, 0) // which way upright beams face
}

final class Landmark {
    let anchor: D3, east, north, up: D3, lon, lat, reach: Double, kit: Kit
    var parts: [Model.Part] = []
    /// Replaces mapped buildings and bridges near this line. Only shapes at least this tall are dropped.
    let line: (P2, P2), clear: Float, tallest: Float
    var deck: Double?, floor: Float = 1e4 // deck: height where a bridge meets its approaches. floor: the ground here is no higher than this
    init(lon: Double, lat: Double, reach: Double, line: (P2, P2), clear: Float, tallest: Float, kit: Kit) {
        self.lon = lon; self.lat = lat; self.reach = reach; self.line = line; self.clear = clear; self.tallest = tallest; self.kit = kit
        anchor = Earth.ecef(lon: lon, lat: lat, h: 0); up = Earth.up(lon: lon, lat: lat); east = D3(-sin(lon * rad), cos(lon * rad), 0); north = cross(up, east)
    }
    func local(_ p: D3) -> F3 { let d = p - anchor; let x = dot(d, east), y = dot(d, north); return F3(Float(x), Float(y), Float(dot(d, up) + (x * x + y * y) / (2 * Earth.a))) }
    func replaces(_ lon: Double, _ lat: Double) -> Bool {
        guard abs(lat - self.lat) < 0.05, abs(lon - self.lon) < 0.08 else { return false }
        let q = local(Earth.ecef(lon: lon, lat: lat, h: 0)), p = P2(q.x, q.y), d = line.1 - line.0, t = clamp(dot(p - line.0, d) / max(dot(d, d), 1), 0, 1)
        return length(p - line.0 - d * t) < clear
    }
    /// Whether this bridge already carries a road at this point.
    func carries(_ lon: Double, _ lat: Double) -> Bool {
        guard deck != nil, abs(lat - self.lat) < 0.05, abs(lon - self.lon) < 0.08 else { return false }
        let q = local(Earth.ecef(lon: lon, lat: lat, h: 0)), p = P2(q.x, q.y) - line.0, d = line.1 - line.0, t = dot(p, d) / dot(d, d)
        return t > 0 && t < 1 && length(p - d * t) < clear
    }
    func hits(_ p: D3) -> Bool {
        guard length(p - anchor) < reach else { return false }
        let q = local(p)
        for b in kit.beams {
            let d = b.b - b.a, l = length(d), n = d / l, r = q - b.a, t = dot(r, n)
            if t > -1 && t < l + 1 && abs(dot(r, b.side)) < b.w / 2 + 0.5 && abs(dot(r, b.top)) < b.h / 2 + 0.5 { return true }
        }
        return false
    }
    func top(lon: Double, lat: Double) -> Double? {
        guard abs(lat - self.lat) < 0.05, abs(lon - self.lon) < 0.08 else { return nil }
        let q = local(Earth.ecef(lon: lon, lat: lat, h: 0)); var best: Float?
        for b in kit.beams {
            let d = P2(b.b.x - b.a.x, b.b.y - b.a.y), r = P2(q.x - b.a.x, q.y - b.a.y), t = clamp(dot(r, d) / max(dot(d, d), 0.01), 0, 1)
            if length(r - d * t) < max(b.w, b.h) / 2 + 4 { best = max(best ?? 0, b.a.z + (b.b.z - b.a.z) * t + b.h / 2) }
        }
        return best.map(Double.init)
    }
}

enum Landmarks {
    static let all: [Landmark] = [
        // Golden Gate: 227 m towers, 1280 m apart.
        suspension((-122.47790, 37.81401), (-122.47923, 37.82550), sides: 343, height: 227, deck: 75, width: 27, color: (0.36, 0.055, 0.025), ramp: 0),
        suspension((-73.99435, 40.70410), (-73.99833, 40.70727), sides: 284, height: 83, deck: 41, width: 26, color: (0.33, 0.25, 0.18), stone: true, ramp: 420),
        suspension((-73.98944, 40.70512), (-73.99149, 40.70881), sides: 221, height: 102, deck: 41, width: 36, color: (0.10, 0.17, 0.27), ramp: 420),
        suspension((-73.96946, 40.71276), (-73.97482, 40.71439), sides: 180, height: 94, deck: 41, width: 36, color: (0.20, 0.21, 0.22), ramp: 420),
        suspension((-74.03838, 40.60862), (-74.05251, 40.60406), sides: 370, height: 211, deck: 69, width: 32, color: (0.28, 0.32, 0.35), ramp: 420),
        suspension((-122.38582, 37.79075), (-122.38065, 37.79559), sides: 352, height: 160, deck: 62, width: 20, color: (0.36, 0.38, 0.39), ramp: 0),
        suspension((-122.37508, 37.80079), (-122.36990, 37.80562), sides: 352, height: 160, deck: 62, width: 20, color: (0.36, 0.38, 0.39), ramp: 0),
        harbourBridge(), eiffel(), operaHouse(), christ(), liberty(),
    ] + monuments
    static func load(_ d: MTLDevice) {
        for l in all where l.parts.isEmpty {
            l.parts = l.kit.meshes.compactMap { m in
                guard !m.i.isEmpty, let v = d.makeBuffer(bytes: m.v, length: m.v.count * 4, options: .storageModeShared), let i = d.makeBuffer(bytes: m.i, length: m.i.count * 4, options: .storageModeShared) else { return nil }
                return Model.Part(vertices: v, indices: i, count: m.i.count, type: .uint32, color: m.color, metal: 0, rough: m.rough, node: m.floors ? "floors" : "")
            }
        }
    }
    static func replaces(_ lon: Double, _ lat: Double, height: Double) -> Bool { all.contains { Double($0.tallest) <= height && $0.replaces(lon, lat) } }

    static func carries(_ lon: Double, _ lat: Double) -> Bool { all.contains { $0.carries(lon, lat) } }
    /// How high an approach road should be here to meet a landmark bridge, falling away from it.
    static func approach(_ lon: Double, _ lat: Double) -> Double? {
        var best: Double?
        for l in all { if let deck = l.deck, abs(lat - l.lat) < 0.05, abs(lon - l.lon) < 0.08 {
            let q = l.local(Earth.ecef(lon: lon, lat: lat, h: 0)), p = P2(q.x, q.y), h = deck - Double(min(length(p - l.line.0), length(p - l.line.1))) * 0.045
            if h > 0 { best = max(best ?? 0, h) }
        } }
        return best
    }
    /// Metres east and north of an anchor.
    private static func flat(_ p: (Double, Double), _ o: (Double, Double)) -> P2 { P2(Float((p.0 - o.0) * 111320 * cos(o.1 * rad)), Float((p.1 - o.1) * 111130)) }
    private static func mid(_ a: (Double, Double), _ b: (Double, Double)) -> (Double, Double) { ((a.0 + b.0) / 2, (a.1 + b.1) / 2) }

    static func suspension(_ ta: (Double, Double), _ tb: (Double, Double), sides: Float, height H: Float, deck D: Float, width W: Float, color c: (Float, Float, Float), stone: Bool = false, ramp: Float) -> Landmark {
        let o = mid(ta, tb), a = flat(ta, o), b = flat(tb, o), span = length(b - a), d = (b - a) / span, s = P2(d.y, -d.x), half = span / 2, end = half + sides
        func at(_ x: Float, _ y: Float, _ z: Float) -> F3 { let p = d * x + s * y; return F3(p.x, p.y, z) }
        func road(_ x: Float) -> Float { let u = abs(x); return u <= half ? D + 5 * (1 - u * u / (half * half)) : u <= end ? D - (u - half) / sides * D * 0.12 : max(1, D * 0.88 * (1 - (u - end) / max(ramp, 1))) }
        var k = Kit(); k.turn = F3(s.x, s.y, 0)
        // Deck, with a road surface on top and a railing each side.
        let stop = end + ramp, n = Int(stop * 2 / 25)
        k.paint(c.0, c.1, c.2)
        for i in 0..<n {
            let x0 = -stop + Float(i) * stop * 2 / Float(n), x1 = x0 + stop * 2 / Float(n), p = at(x0, 0, road(x0) - 1.6), q = at(x1, 0, road(x1) - 1.6)
            k.beam(p, q, W, abs(x0) < end ? 3.2 : 2)
            for y in [-W / 2, W / 2] {
                k.beam(at(x0, y, road(x0) + 0.9), at(x1, y, road(x1) + 0.9), 0.3, 0.3, solid: false)
                if abs(x0) < end { k.beam(at(x0, y, road(x0) - 6), at(x1, y, road(x1) - 6), 0.8, 0.8, solid: false); k.beam(at(x0, y, road(x0) - 6), at(x1, y, road(x1) - 2), 0.5, 0.5, solid: false); k.beam(at(x0, y, road(x0) - 2), at(x0, y, road(x0) - 6), 0.5, 0.5, solid: false) }
            }
            if abs(x0) > end && i % 2 == 0 && road(x0) > 6 { for y in [-W * 0.32, W * 0.32] { k.beam(at(x0, y, -4), at(x0, y, road(x0) - 2), 2.2, 2.2) } }
        }
        // Main cables and hangers.
        let low = D + 8, plane = W / 2
        func cable(_ x: Float) -> Float { let u = abs(x); return u <= half ? low + (H - low) * (u * u) / (half * half) : H + (road(end) + 1 - H) * (u - half) / sides - 0.05 * sides * 4 * ((u - half) / sides) * (1 - (u - half) / sides) }
        for y in [-plane, plane] {
            let m = Int(end * 2 / 22)
            for i in 0..<m { let x0 = -end + Float(i) * end * 2 / Float(m), x1 = x0 + end * 2 / Float(m); k.beam(at(x0, y, cable(x0)), at(x1, y, cable(x1)), 1.1, 1.1, solid: i % 1 == 0); if cable(x0) > road(x0) + 3 { k.beam(at(x0, y, road(x0)), at(x0, y, cable(x0)), 0.32, 0.32, solid: false) } }
        }
        // Towers.
        for x in [-half, half] {
            if stone {
                k.paint(0.34, 0.29, 0.23, rough: 0.95)
                for y in [-W * 0.52, 0, W * 0.52] { k.beam(at(x, y, -5), at(x, y, H - 12), y == 0 ? 5 : 6.5, 14, end: 0.9) }
                k.beam(at(x, -W * 0.64, H - 8), at(x, W * 0.64, H - 8), 13, 16); k.beam(at(x, -W * 0.7, D - 9), at(x, W * 0.7, D - 9), 15, 10)
                for y in [-W * 0.26, W * 0.26] { for q in [-1, 1] as [Float] { k.beam(at(x, y + q * W * 0.2, H - 24), at(x, y, H - 14), 12, 4) } } // pointed arches
                k.paint(c.0, c.1, c.2)
            } else {
                let leg = max(4, H * 0.032)
                for y in [-plane - leg * 0.3, plane + leg * 0.3] { k.beam(at(x, y, -6), at(x, y, H + 2), leg, leg * 1.7, end: 0.72) }
                k.beam(at(x, -plane - leg, 1), at(x, plane + leg, 1), leg * 4, 14)
                for f in [0.36, 0.55, 0.74, 0.93] as [Float] { let z = D + (H - D) * f; k.beam(at(x, -plane, z), at(x, plane, z), leg * 0.9, (H - D) * 0.055) }
                for z in stride(from: 12 as Float, to: D - 12, by: (D - 16) / 2) { let t = z + (D - 16) / 2; k.beam(at(x, -plane, z), at(x, plane, t), 1.5, 1.5); k.beam(at(x, plane, z), at(x, -plane, t), 1.5, 1.5) }
            }
        }
        k.paint(0.085, 0.085, 0.09, rough: 0.95)
        for i in 0..<n { let x0 = -stop + Float(i) * stop * 2 / Float(n), x1 = x0 + stop * 2 / Float(n), y = W / 2 - 1; k.face([at(x0, -y, road(x0) + 0.05), at(x1, -y, road(x1) + 0.05), at(x1, y, road(x1) + 0.05), at(x0, y, road(x0) + 0.05)]) }
        k.paint(0.6, 0.6, 0.56, rough: 0.9)
        for i in 0..<n where i % 2 == 0 { let x0 = -stop + Float(i) * stop * 2 / Float(n), x1 = x0 + stop / Float(n); for y in [-W / 4, 0, W / 4] { k.face([at(x0, y - 0.15, road(x0) + 0.12), at(x1, y - 0.15, road(x1) + 0.12), at(x1, y + 0.15, road(x1) + 0.12), at(x0, y + 0.15, road(x0) + 0.12)]) } }
        let l = Landmark(lon: o.0, lat: o.1, reach: Double(stop + H), line: (d * -stop, d * stop), clear: W / 2 + 22, tallest: H * 0.8, kit: k); l.deck = Double(road(stop)); return l
    }

    /// Sydney Harbour Bridge: a 503 m steel arch, 134 m high, between granite pylons.
    private static func harbourBridge() -> Landmark {
        let sa = (151.20926, -33.85454), sb = (151.21209, -33.85003), o = mid(sa, sb), a = flat(sa, o), b = flat(sb, o), L = length(b - a), d = (b - a) / L, s = P2(d.y, -d.x), h = L / 2 - 14, W: Float = 49, stop = L / 2 + 330
        func at(_ x: Float, _ y: Float, _ z: Float) -> F3 { let p = d * x + s * y; return F3(p.x, p.y, z) }
        func road(_ x: Float) -> Float { let u = abs(x); return u < L / 2 ? 55 + 4 * (1 - 4 * u * u / (L * L)) : 55 - (u - L / 2) * 0.07 }
        func lower(_ x: Float) -> Float { 8 + 108 * (1 - x * x / (h * h)) }
        func upper(_ x: Float) -> Float { let t = x * x / (h * h); return 134 - 66 * t }
        var k = Kit(); k.turn = F3(s.x, s.y, 0)
        k.paint(0.15, 0.17, 0.18)
        for i in 0..<48 {
            let x0 = -stop + Float(i) * stop / 24, x1 = x0 + stop / 24
            k.beam(at(x0, 0, road(x0) - 2), at(x1, 0, road(x1) - 2), W, 4)
            if abs(x0) > L / 2 + 20 && i % 2 == 0 { for y in [-W * 0.3, W * 0.3] { k.beam(at(x0, y, 0), at(x0, y, road(x0) - 3), 5, 4) } }
        }
        let m = 28
        for y in [-15, 15] as [Float] {
            for i in 0..<m {
                let x0 = -h + Float(i) * h * 2 / Float(m), x1 = x0 + h * 2 / Float(m), l0 = lower(x0), l1 = lower(x1), u0 = upper(x0), u1 = upper(x1)
                k.beam(at(x0, y, l0), at(x1, y, l1), 2.2, 2.6); k.beam(at(x0, y, u0), at(x1, y, u1), 2, 2.2); k.beam(at(x0, y, l0), at(x0, y, u0), 1.3, 1.3)
                k.beam(at(x0, y, i < m / 2 ? u0 : l0), at(x1, y, i < m / 2 ? l1 : u1), 1.2, 1.2)
                if l0 > road(x0) + 2 { k.beam(at(x0, y, road(x0)), at(x0, y, l0), 0.8, 0.8, solid: false) }
            }
            k.beam(at(h, y, lower(h)), at(h, y, upper(h)), 1.5, 1.5)
        }
        for i in 0...m { let x = -h + Float(i) * h * 2 / Float(m); k.beam(at(x, -15, upper(x)), at(x, 15, upper(x)), 1, 1); if i < m { let x1 = x + h * 2 / Float(m); k.beam(at(x, -15, upper(x)), at(x1, 15, upper(x1)), 0.7, 0.7, solid: false); k.beam(at(x, 15, upper(x)), at(x1, -15, upper(x1)), 0.7, 0.7, solid: false) } }
        k.paint(0.46, 0.41, 0.33, rough: 0.95)
        for x in [-L / 2, L / 2] { for y in [-W / 2 - 4, W / 2 + 4] { k.beam(at(x, y, -4), at(x, y, 80), 13, 20, end: 0.82); k.beam(at(x, y, 80), at(x, y, 89), 10, 15, end: 0.85) }; k.beam(at(x, -W / 2, 40), at(x, W / 2, 40), 22, 22) }
        k.paint(0.09, 0.09, 0.095, rough: 0.95)
        for i in 0..<48 { let x0 = -stop + Float(i) * stop / 24, x1 = x0 + stop / 24; k.face([at(x0, -23, road(x0) + 0.05), at(x1, -23, road(x1) + 0.05), at(x1, 23, road(x1) + 0.05), at(x0, 23, road(x0) + 0.05)]) }
        let l = Landmark(lon: o.0, lat: o.1, reach: Double(stop + 140), line: (d * -stop, d * stop), clear: W / 2 + 18, tallest: 60, kit: k); l.deck = Double(road(stop)); return l
    }

    private static func eiffel() -> Landmark {
        var k = Kit(); let g: Float = 33 // ground here is about 33 m above the sea
        let c = cos(Float.pi / 4), profile: [(z: Float, half: Float, leg: Float)] = [(0, 62.5, 26), (14, 55, 23.5), (28, 48.5, 21), (43, 42, 18.5), (57, 36.5, 16.5), (72, 31, 14.5), (87, 26.5, 13), (101, 23, 11.5), (115, 20, 10.5), (135, 16.8, 9.8), (155, 14, 9.2), (175, 11.8, 9), (195, 10, 10), (215, 8.5, 8.5), (235, 7.2, 7.2), (255, 6.1, 6.1), (276, 5.2, 5.2)]
        func at(_ x: Float, _ y: Float, _ z: Float) -> F3 { F3((x - y) * c, (x + y) * c, g + z) }
        k.turn = F3(c, c, 0); k.paint(0.20, 0.125, 0.075)
        for (p, q) in zip(profile, profile.dropFirst()) {
            for (sx, sy) in [(1, 1), (1, -1), (-1, 1), (-1, -1)] as [(Float, Float)] {
                // Each leg is a square lattice column with four corner posts.
                func post(_ r: (z: Float, half: Float, leg: Float), _ i: Int) -> F3 { let a = r.half, b = r.half - r.leg; return at(sx * (i == 0 || i == 1 ? a : b), sy * (i == 0 || i == 3 ? a : b), r.z) }
                let w = max(0.9, 2.6 - p.z * 0.008)
                for i in 0..<4 {
                    let j = (i + 1) % 4; k.beam(post(p, i), post(q, i), w, w)
                    k.beam(post(p, i), post(q, j), w * 0.42, w * 0.42, solid: false); k.beam(post(p, j), post(q, i), w * 0.42, w * 0.42, solid: false); k.beam(post(q, i), post(q, j), w * 0.5, w * 0.5, solid: false)
                    let m0 = (post(p, i) + post(q, i)) / 2, m1 = (post(p, j) + post(q, j)) / 2; k.beam(m0, m1, w * 0.35, w * 0.35, solid: false)
                }
                let mid = at(sx * (p.half - p.leg / 2), sy * (p.half - p.leg / 2), p.z), next = at(sx * (q.half - q.leg / 2), sy * (q.half - q.leg / 2), q.z)
                k.beams.append(Kit.Beam(a: mid, b: next, side: F3(c, c, 0), top: F3(-c, c, 0), w: p.leg, h: p.leg)) // solid for aircraft
            }
        }
        for (z, half, thick) in [(57, 37.5, 5), (115, 21, 4.5), (276, 7.5, 5)] as [(Float, Float, Float)] {
            for s in [-1, 1] as [Float] { let i = half - 5; k.beam(at(-half, s * i, z), at(half, s * i, z), z > 200 ? half : 11, thick); k.beam(at(s * i, -half, z), at(s * i, half, z), z > 200 ? half : 11, thick) }
        }
        for side in 0..<4 { // the great arches between the feet
            func p(_ u: Float, _ z: Float, _ out: Float) -> F3 { side == 0 ? at(u, out, z) : side == 1 ? at(u, -out, z) : side == 2 ? at(out, u, z) : at(-out, u, z) }
            for i in 0..<18 { let a = Float(i) / 18 * .pi, b = Float(i + 1) / 18 * .pi; func arc(_ t: Float, _ r: Float) -> F3 { let z = 12 + sin(t) * r; return p(cos(t) * r, z, 61 - z * 0.44) }
                k.beam(arc(a, 37), arc(b, 37), 1.6, 1.6, solid: false); k.beam(arc(a, 41), arc(b, 41), 1.6, 1.6, solid: false); k.beam(arc(a, 37), arc(b, 41), 0.7, 0.7, solid: false) }
        }
        k.beam(at(0, 0, 279), at(0, 0, 297), 7, 7, end: 0.6); k.beam(at(0, 0, 297), at(0, 0, 330), 2.6, 2.6, end: 0.3)
        let l = Landmark(lon: 2.29450, lat: 48.85826, reach: 380, line: (P2(0, 0), P2(0.1, 0)), clear: 82, tallest: 20, kit: k); l.floor = 34; return l
    }

    private static func operaHouse() -> Landmark {
        var k = Kit()
        let turn = 12 * Float.pi / 180
        func at(_ x: Float, _ y: Float, _ z: Float) -> F3 { F3(x * cos(turn) + y * sin(turn), -x * sin(turn) + y * cos(turn), z) } // y points out to the harbour
        k.turn = at(1, 0, 0); k.paint(0.36, 0.25, 0.18, rough: 0.95)
        k.beam(at(0, -88, 5), at(0, 70, 5), 112, 14); k.beam(at(0, 70, 4), at(0, 92, 4), 84, 11); k.beam(at(0, -66, 13), at(0, 62, 13), 92, 4)
        // Each sail is two curved sides meeting at a ridge that rises towards its open mouth.
        func sail(_ x: Float, _ y: Float, _ h: Float, _ long: Float, _ wide: Float, _ aim: Float, _ skew: Float) {
            let f = P2(sin(skew), cos(skew)) * aim, r = P2(f.y, -f.x), base: Float = 14
            func p(_ along: Float, _ out: Float, _ z: Float) -> F3 { let q = P2(x, y) + f * along + r * out; return at(q.x, q.y, base + z) }
            func point(_ u: Float, _ v: Float, _ side: Float) -> F3 { // u: tail to mouth, v: ridge to rim
                let e = u * .pi / 2, ridge = p(-long / 2 + long * (1 - cos(e)) * 0.55 + long * 0.45 * u, 0, h * sin(e)), rim = p(-long / 2 + long * 0.62 * u, side * wide / 2 * sin(e * 0.9 + 0.1), 0)
                let q = ridge + (rim - ridge) * v, bulge = sin(v * .pi) * sin(e) * wide * 0.17; let o = at(r.x * side, r.y * side, 0)
                return q + F3(o.x, o.y, 0.55) * bulge
            }
            for side in [-1, 1] as [Float] { for i in 0..<10 { for j in 0..<8 { let a = Float(i) / 10, b = Float(i + 1) / 10, c = Float(j) / 8, d = Float(j + 1) / 8
                k.face([point(a, c, side), point(b, c, side), point(b, d, side)]); k.face([point(a, c, side), point(b, d, side), point(a, d, side)]) } } }
            let foot = p(-long * 0.1, 0, 0), top = p(long * 0.3, 0, h * 0.85), s = at(r.x, r.y, 0), d = normalize(top - foot)
            k.beams.append(Kit.Beam(a: foot, b: top, side: s, top: cross(s, d), w: wide * 0.6, h: long * 0.45))
        }
        k.paint(0.74, 0.72, 0.66, rough: 0.35)
        for (x, scale, skew) in [(-23, 1.0, -0.10), (24, 0.84, 0.10)] as [(Float, Float, Float)] {
            sail(x, 46 * scale, 38 * scale, 42 * scale, 36 * scale, 1, skew); sail(x, 18 * scale, 53 * scale, 50 * scale, 44 * scale, 1, skew); sail(x, -8, 44 * scale, 44 * scale, 40 * scale, 1, skew); sail(x, -42 * scale, 31 * scale, 40 * scale, 36 * scale, -1, skew)
        }
        sail(-44, -72, 14, 20, 16, -1, 0); sail(-44, -58, 10, 16, 13, 1, 0)
        let l = Landmark(lon: 151.21515, lat: -33.85710, reach: 220, line: (at2(-60, turn), at2(60, turn)), clear: 62, tallest: 0, kit: k); l.floor = 4; return l
    }
    private static func at2(_ y: Float, _ t: Float) -> P2 { P2(y * sin(t), y * cos(t)) }

    /// Christ the Redeemer, 30 m on an 8 m base, arms 28 m across, facing east.
    private static func christ() -> Landmark {
        var k = Kit(); let g: Float = 648 // the summit in the elevation data, which is lower and about 135 m west of the real one
        k.turn = F3(0, 1, 0); k.paint(0.55, 0.53, 0.47, rough: 0.9)
        k.beam(F3(0, 0, g - 20), F3(0, 0, g + 8), 9, 9); k.beam(F3(0, 0, g + 8), F3(0, 0, g + 31), 7.5, 6, end: 0.72); k.beam(F3(0, 0, g + 31), F3(0, 0, g + 34), 2.4, 2.4); k.beam(F3(0.4, 0, g + 34), F3(0.6, 0, g + 38), 3, 3, end: 0.8)
        for s in [-1, 1] as [Float] { k.beam(F3(0, s * 1, g + 29.5), F3(0, s * 11, g + 29), 3, 4.4, end: 0.62); k.beam(F3(0, s * 11, g + 29), F3(0, s * 14, g + 28.8), 1.6, 1.2, end: 0.6) }
        return Landmark(lon: -43.21179, lat: -22.95162, reach: 760, line: (P2(0, 0), P2(0.1, 0)), clear: 18, tallest: 0, kit: k)
    }
    /// The Statue of Liberty, 46 m on a 47 m pedestal, facing south-east.
    private static func liberty() -> Landmark {
        var k = Kit()
        k.turn = normalize(F3(0.7, 0.7, 0)); k.paint(0.42, 0.37, 0.29, rough: 0.95)
        k.beam(F3(0, 0, 0), F3(0, 0, 20), 34, 34, end: 0.8); k.beam(F3(0, 0, 20), F3(0, 0, 48), 19, 19, end: 0.72)
        k.paint(0.16, 0.36, 0.30, rough: 0.8)
        k.beam(F3(0, 0, 48), F3(0, 0, 70), 11, 10, end: 0.74); k.beam(F3(0, 0, 70), F3(0, 0, 80), 8, 7, end: 0.7); k.beam(F3(0, 0, 80), F3(0, 0, 87), 4, 4.4, end: 0.9)
        k.beam(F3(-1.5, -1.5, 78), F3(-3.5, -3.5, 90), 2.6, 2.6, end: 0.8); k.beam(F3(2, 2, 77), F3(4.5, 0.5, 71), 2.4, 2.4)
        for i in 0..<7 { let a = Float(i) / 6 * .pi; let r = F3(0.7 * cos(a), 0.7 * cos(a), sin(a)); k.beam(F3(0, 0, 86) + r * 2, F3(0, 0, 86) + r * 5, 0.5, 0.5, end: 0.2, solid: false) }
        k.paint(0.8, 0.5, 0.1, rough: 0.3); k.beam(F3(-3.5, -3.5, 90), F3(-3.6, -3.6, 93.5), 2.4, 2.4, end: 0.4)
        return Landmark(lon: -74.04451, lat: 40.68925, reach: 200, line: (P2(0, 0), P2(0.1, 0)), clear: 14, tallest: 20, kit: k)
    }
}
