// More landmarks: towers, monuments and the pieces they are built from.
// Positions, footprints and heights are from OpenStreetMap; ground heights are from the elevation data the game uses.
import Foundation
import simd

extension Kit {
    /// A round (or many-sided) solid around an upright line, from (radius, height) pairs. Tilt leans it, in metres per metre.
    mutating func lathe(_ x: Float, _ y: Float, _ profile: [(r: Float, z: Float)], sides: Int = 20, spin: Float = 0, tilt: P2 = .zero, solid: Bool = true) {
        func at(_ p: (r: Float, z: Float), _ i: Int) -> F3 { let a = spin + Float(i % sides) / Float(sides) * 2 * .pi, dz = p.z - profile[0].z; return F3(x + cos(a) * p.r + tilt.x * dz, y + sin(a) * p.r + tilt.y * dz, p.z) }
        for (p, q) in zip(profile, profile.dropFirst()) {
            for i in 0..<sides {
                if q.r < 0.01 { face([at(p, i), at(p, i + 1), at(q, i)]) } else if p.r < 0.01 { face([at(p, i), at(q, i + 1), at(q, i)]) } else { face([at(p, i), at(p, i + 1), at(q, i + 1), at(q, i)]) }
            }
            if solid && q.z - p.z > 0.5 {
                let a = F3(x + tilt.x * (p.z - profile[0].z), y + tilt.y * (p.z - profile[0].z), p.z), b = F3(x + tilt.x * (q.z - profile[0].z), y + tilt.y * (q.z - profile[0].z), q.z), w = max(p.r, q.r) * 1.8
                beams.append(Beam(a: a, b: b, side: F3(1, 0, 0), top: F3(0, 1, 0), w: w, h: w))
            }
        }
        if let q = profile.last, q.r > 0.01 { face((0..<sides).map { at(q, $0) }) }
    }
    /// Four corner posts with crossed braces, for lattice towers. `half` is from the centre to a post.
    mutating func lattice(_ profile: [(half: Float, z: Float)], post: Float, spin: Float = 0, bands: [((Float, Float, Float), Int)]) {
        func at(_ p: (half: Float, z: Float), _ i: Int) -> F3 { let a = spin + (Float(i) + 0.5) * .pi / 2, r = p.half * sqrt(2); return F3(cos(a) * r, sin(a) * r, p.z) }
        for (color, which) in bands {
            paint(color.0, color.1, color.2)
            for (k, (p, q)) in zip(profile, profile.dropFirst()).enumerated() where k % bands.count == which {
                for i in 0..<4 {
                    beam(at(p, i), at(q, i), post, post); beam(at(p, i), at(q, i + 1), post * 0.45, post * 0.45, solid: false); beam(at(p, i + 1), at(q, i), post * 0.45, post * 0.45, solid: false); beam(at(q, i), at(q, i + 1), post * 0.6, post * 0.6, solid: false)
                }
                beams.append(Beam(a: F3(0, 0, p.z), b: F3(0, 0, q.z), side: F3(1, 0, 0), top: F3(0, 1, 0), w: p.half * 1.8, h: p.half * 1.8))
            }
        }
    }
}

extension Landmarks {
    private static func spot(_ lon: Double, _ lat: Double, reach: Double, clear: Float, tallest: Float = 0, floor: Float = 1e4, _ k: Kit) -> Landmark {
        let l = Landmark(lon: lon, lat: lat, reach: reach, line: (P2(0, 0), P2(0.1, 0)), clear: clear, tallest: tallest, kit: k); l.floor = floor; return l
    }
    static let monuments: [Landmark] = [
        // Akashi Kaikyo, the Bosphorus Bridge and the 25 de Abril Bridge.
        suspension((135.01468, 34.60941), (135.02724, 34.62402), sides: 960, height: 298, deck: 88, width: 35, color: (0.36, 0.42, 0.40), ramp: 0),
        suspension((29.03821, 41.04180), (29.03027, 41.04945), sides: 240, height: 165, deck: 64, width: 33, color: (0.42, 0.44, 0.46), ramp: 0),
        suspension((-9.17608, 38.68501), (-9.17807, 38.69400), sides: 483, height: 190, deck: 72, width: 23, color: (0.42, 0.07, 0.04), ramp: 0),
        towerBridge(), burjKhalifa(), gatewayArch(), cnTower(), spaceNeedle(), tokyoTower(), skytree(),
        pyramid(31.13422, 29.97923, side: 230.3, height: 138.5, ground: 61, layers: 50, cap: false),
        pyramid(31.13077, 29.97608, side: 215.3, height: 136.4, ground: 71, layers: 48, cap: true),
        pyramid(31.12826, 29.97251, side: 103.5, height: 61, ground: 68, layers: 26, cap: false),
        tajMahal(), londonEye(), elizabethTower(), pisa(),
    ]

    private static func towerBridge() -> Landmark {
        let a = (-0.07513, 51.50586), b = (-0.07560, 51.50517), o = ((a.0 + b.0) / 2, (a.1 + b.1) / 2)
        func flat(_ p: (Double, Double)) -> P2 { P2(Float((p.0 - o.0) * 111320 * cos(o.1 * rad)), Float((p.1 - o.1) * 111130)) }
        let A = flat(a), B = flat(b), L = length(B - A), d = (B - A) / L, s = P2(d.y, -d.x), h = L / 2, end = h + 82
        func at(_ x: Float, _ y: Float, _ z: Float) -> F3 { let p = d * x + s * y; return F3(p.x, p.y, z) }
        var k = Kit(); k.turn = F3(s.x, s.y, 0)
        for t in [-h, h] {
            k.paint(0.44, 0.39, 0.30, rough: 0.9)
            k.beam(at(t, 0, -4), at(t, 0, 6), 40, 22) // pier
            for y in [-7.5, 7.5] as [Float] { k.beam(at(t, y, 6), at(t, y, 20), 7, 17) } // the road runs between these
            k.beam(at(t, 0, 20), at(t, 0, 44), 22, 17)
            for x in [-8, 8] as [Float] { for y in [-10.5, 10.5] as [Float] { let p = at(t + x, y, 0); k.lathe(p.x, p.y, [(2.3, 6), (2.3, 50)], sides: 8); k.paint(0.13, 0.15, 0.17); k.lathe(p.x, p.y, [(2.6, 50), (0, 59)], sides: 8); k.paint(0.44, 0.39, 0.30, rough: 0.9) } }
            k.paint(0.13, 0.15, 0.17); k.beam(at(t, 0, 44), at(t, 0, 60), 20, 15, end: 0.12); k.beam(at(t, 0, 60), at(t, 0, 65), 1, 1, end: 0.2)
            k.paint(0.06, 0.08, 0.10, rough: 0.3) // windows
            for z in [24, 31, 38] as [Float] { for x in [-8.6, 8.6] as [Float] { for y in [-5, 0, 5] as [Float] { k.beam(at(t + x, y, z), at(t + x, y, z + 4.5), 2.2, 0.3, solid: false) } }; for y in [-11.05, 11.05] as [Float] { for x in [-3.6, 0, 3.6] as [Float] { k.beam(at(t + x, y, z), at(t + x, y, z + 4.5), 0.3, 1.8, solid: false) } } }
        }
        k.paint(0.10, 0.27, 0.42)
        for y in [-6, 6] as [Float] { // high walkways
            k.beam(at(-h + 8, y, 41), at(h - 8, y, 41), 3.6, 0.8); k.beam(at(-h + 8, y, 44.5), at(h - 8, y, 44.5), 3.6, 0.8)
            let n = 12, w = (2 * h - 16) / Float(n); for i in 0..<n { let x = -h + 8 + Float(i) * w; for q in [-1.7, 1.7] as [Float] { k.beam(at(x, y + q, i % 2 == 0 ? 41 : 44.5), at(x + w, y + q, i % 2 == 0 ? 44.5 : 41), 0.35, 0.35, solid: false) } }
        }
        for t in [-1, 1] as [Float] { for y in [-8.6, 8.6] as [Float] { // curved chains down to the banks
            var last: (F3, F3)?
            for i in 0...10 { let u = Float(i) / 10, x = t * (h + 8 + 70 * u), z = 40 - 29 * sin(u * .pi / 2) - 3 * sin(u * .pi), top = at(x, y, z), low = at(x, y, max(z - 5 * sin(u * .pi) - 0.6, 10))
                if let l = last { k.beam(l.0, top, 0.9, 0.9); k.beam(l.1, low, 0.9, 0.9); k.beam(l.0, low, 0.4, 0.4, solid: false) }
                k.beam(at(x, y, 9.4), low, 0.3, 0.3, solid: false); last = (top, low) }
        } }
        for x in stride(from: -end, to: end, by: 6) { k.beam(at(x, 0, 8), at(x + 6, 0, 8), 18, 1.6); for y in [-8.8, 8.8] as [Float] { k.beam(at(x, y, 9.7), at(x + 6, y, 9.7), 0.3, 1.6, solid: false) } }
        k.paint(0.44, 0.39, 0.30, rough: 0.9)
        for t in [-end, end] { for y in [-8, 8] as [Float] { k.beam(at(t, y, -3), at(t, y, 22), 6, 8, end: 0.9) }; k.beam(at(t, 0, 17), at(t, 0, 23), 20, 6) }
        k.paint(0.09, 0.09, 0.095, rough: 0.95); k.face([at(-end, -7, 8.9), at(end, -7, 8.9), at(end, 7, 8.9), at(-end, 7, 8.9)])
        let l = Landmark(lon: o.0, lat: o.1, reach: 260, line: (d * -end, d * end), clear: 24, tallest: 15, kit: k); l.deck = 9; return l
    }

    /// Burj Khalifa, 828 m: three wings round a core, stepping back in a spiral.
    private static func burjKhalifa() -> Landmark {
        var k = Kit(); let g: Float = 3
        k.paint(0.30, 0.36, 0.42, rough: 0.22, floors: true)
        k.lathe(0, 0, [(17, g), (17, g + 512), (13, g + 512), (13, g + 585)], sides: 18)
        let tiers = 9
        for w in 0..<3 {
            let a = Float(w) * 2 * .pi / 3 + 0.52, d = P2(cos(a), sin(a))
            for t in 0..<tiers { // each tier is a rounded bay further in and taller
                let out = 58 - Float(t) * 5.6, top = g + 95 + (Float(t) + Float(w) / 3) * 51, wide: Float = 11.5 - Float(t) * 0.35
                k.lathe(d.x * out, d.y * out, [(wide, g), (wide, top)], sides: 12, spin: a)
                k.turn = F3(-d.y, d.x, 0); k.beam(F3(d.x * out, d.y * out, g), F3(d.x * out, d.y * out, top), wide * 1.7, 12, solid: false)
            }
        }
        k.paint(0.42, 0.46, 0.50, rough: 0.2)
        k.lathe(0, 0, [(9, g + 585), (8, g + 640), (5.5, g + 640), (5, g + 690), (3, g + 690), (2.4, g + 760), (1.2, g + 760), (0.5, g + 825)], sides: 12)
        k.paint(0.5, 0.48, 0.44, rough: 0.8); k.lathe(0, 0, [(74, g - 4), (74, g + 4)], sides: 24)
        return spot(55.27421, 25.19704, reach: 860, clear: 78, floor: 5, k)
    }

    /// The Gateway Arch, 192 m high and wide, following its published curve.
    private static func gatewayArch() -> Landmark {
        var k = Kit(); let g: Float = 135, d = normalize(P2(51, 172)), n = 48
        k.paint(0.60, 0.62, 0.64, rough: 0.24)
        func centre(_ x: Float) -> F3 { F3(d.x * x, d.y * x, g + 190.5 - 20.96 * (cosh(3.0022 * x / 91.2) - 1)) }
        func ring(_ i: Int) -> [F3] { // a triangle with one edge towards the inside of the arch
            let t = Float(i) / Float(n) * 2 - 1, x = 91.2 * sin(t * .pi / 2) * (0.35 + 0.65 * abs(t)) / 1, c = centre(x), e: Float = 0.2, along = normalize(centre(min(x + e, 91.2)) - centre(max(x - e, -91.2))), side = F3(-d.y, d.x, 0), out = normalize(cross(side, along)) * (dot(cross(side, along), F3(d.x * x, d.y * x, 60)) >= 0 ? 1 : -1), size = 5.2 + 11.3 * pow(abs(x) / 91.2, 1.6)
            return [c - out * size * 0.577, c + out * size * 0.289 + side * size / 2, c + out * size * 0.289 - side * size / 2]
        }
        for i in 0..<n {
            let p = ring(i), q = ring(i + 1), a = (p[0] + p[1] + p[2]) / 3, b = (q[0] + q[1] + q[2]) / 3
            for j in 0..<3 { let m = (j + 1) % 3; k.face([p[j], p[m], q[m], q[j]]) }
            let v = normalize(b - a), side = F3(-d.y, d.x, 0); k.beams.append(Kit.Beam(a: a, b: b, side: side, top: cross(side, v), w: length(p[1] - p[2]), h: length(p[1] - p[2]) * 0.8))
        }
        return spot(-90.18497, 38.62461, reach: 260, clear: 105, tallest: 60, k)
    }

    private static func cnTower() -> Landmark {
        var k = Kit(); let g: Float = 82
        k.paint(0.46, 0.45, 0.43, rough: 0.9)
        k.lathe(0, 0, [(9, g - 4), (7, g + 200), (5.5, g + 447)], sides: 6)
        for w in 0..<3 { let a = Float(w) * 2 * .pi / 3 + 0.3, d = P2(cos(a), sin(a)); k.turn = F3(-d.y, d.x, 0) // three legs that taper into the shaft
            for i in 0..<12 { let z0 = Float(i) * 27, z1 = z0 + 27, r0 = 27 * pow(1 - z0 / 335, 1.6) + 4, r1 = 27 * pow(1 - z1 / 335, 1.6) + 4; k.beam(F3(d.x * r0 / 2, d.y * r0 / 2, g + z0 - 2), F3(d.x * r1 / 2, d.y * r1 / 2, g + z1), 6.5 - Float(i) * 0.2, r0, end: r1 / r0) } }
        k.lathe(0, 0, [(6, g + 330), (17, g + 338), (18, g + 341), (12, g + 366), (6, g + 372)], sides: 28)
        k.paint(0.07, 0.10, 0.13, rough: 0.2); k.lathe(0, 0, [(18.2, g + 341), (17.6, g + 346)], sides: 28, solid: false); k.lathe(0, 0, [(16.2, g + 349), (15.2, g + 354)], sides: 28, solid: false)
        k.paint(0.72, 0.72, 0.70); k.lathe(0, 0, [(5, g + 440), (8.5, g + 444), (8.5, g + 450), (4.5, g + 456)], sides: 20)
        k.lathe(0, 0, [(3.4, g + 456), (2.6, g + 490), (1.8, g + 490), (1.5, g + 525), (0.8, g + 525), (0.4, g + 553)], sides: 8)
        return spot(-79.38712, 43.64257, reach: 580, clear: 32, tallest: 20, floor: 84, k)
    }

    private static func spaceNeedle() -> Landmark {
        var k = Kit(); let g: Float = 40
        k.paint(0.66, 0.65, 0.60)
        let curve: [(z: Float, r: Float)] = [(-3, 17), (20, 13), (45, 9.2), (75, 6), (105, 4.6), (125, 5.6), (142, 9), (150, 13)]
        for w in 0..<3 { let a = Float(w) * 2 * .pi / 3 + 0.5, d = P2(cos(a), sin(a)), s = P2(-d.y, d.x); k.turn = F3(s.x, s.y, 0)
            for (p, q) in zip(curve, curve.dropFirst()) { for e in [-1.6, 1.6] as [Float] { k.beam(F3(d.x * p.r + s.x * e, d.y * p.r + s.y * e, g + p.z), F3(d.x * q.r + s.x * e, d.y * q.r + s.y * e, g + q.z), 1.1, 2.2) } } }
        k.lathe(0, 0, [(3, g), (3, g + 150)], sides: 6); k.lathe(0, 0, [(11, g + 28), (11, g + 33)], sides: 20)
        k.lathe(0, 0, [(8, g + 148), (20, g + 152), (21, g + 154), (17, g + 156)], sides: 32)
        k.paint(0.06, 0.09, 0.12, rough: 0.2); k.lathe(0, 0, [(17, g + 156), (17.6, g + 160)], sides: 32, solid: false)
        k.paint(0.66, 0.65, 0.60); k.lathe(0, 0, [(19, g + 160), (15, g + 162), (6, g + 167), (4, g + 172), (0.8, g + 174), (0.3, g + 184)], sides: 32)
        return spot(-122.34930, 47.62051, reach: 200, clear: 24, tallest: 15, floor: 42, k)
    }

    private static func tokyoTower() -> Landmark {
        var k = Kit(); let g: Float = 25, orange: (Float, Float, Float) = (0.55, 0.10, 0.02), white: (Float, Float, Float) = (0.72, 0.72, 0.70)
        let p: [(half: Float, z: Float)] = [(42, 0), (35, 16), (29, 32), (24, 49), (19.5, 66), (16, 84), (13.2, 102), (11, 120), (9.4, 138), (8, 155), (6.8, 172), (5.7, 190), (4.8, 208), (4, 226), (3.4, 244), (2.4, 262)].map { ($0.0 * 0.94, g + $0.1) }
        k.lattice(p, post: 1.6, spin: 0.1, bands: [(orange, 0), (white, 1)])
        k.paint(0.72, 0.72, 0.70); k.turn = F3(cos(0.1), sin(0.1), 0); k.beam(F3(0, 0, g + 143), F3(0, 0, g + 152), 26, 26); k.lathe(0, 0, [(6, g + 247), (6.5, g + 254)], sides: 16)
        k.paint(0.08, 0.11, 0.14, rough: 0.25); k.beam(F3(0, 0, g + 145), F3(0, 0, g + 147), 26.4, 26.4, solid: false)
        k.paint(0.55, 0.10, 0.02); k.lathe(0, 0, [(1.8, g + 262), (1.2, g + 295), (0.3, g + 333)], sides: 6)
        k.paint(0.5, 0.48, 0.45); k.beam(F3(0, 0, g - 8), F3(0, 0, g + 21), 62, 62)
        return spot(139.74545, 35.65859, reach: 360, clear: 40, tallest: 0, floor: 26, k)
    }

    private static func skytree() -> Landmark {
        var k = Kit(); let g: Float = 5
        k.paint(0.50, 0.55, 0.60, rough: 0.5)
        k.lathe(0, 0, [(6, g), (5, g + 480)], sides: 12)
        // The outside is a net of tubes that turns from a triangle at the foot to a circle higher up.
        let rows = 26, n = 18
        func at(_ j: Int, _ i: Int) -> F3 {
            let z = Float(j) / Float(rows) * 490, u = min(z / 320, 1), a = Float(i) / Float(n) * 2 * .pi + Float(j % 2) * .pi / Float(n), r = 34 * pow(1 - z / 640, 1.15) * (1 - 0.16 * (1 - u) * (1 - cos(3 * a)))
            return F3(cos(a) * r, sin(a) * r, g + z)
        }
        for j in 0..<rows { for i in 0..<n { let w: Float = 1.5 - Float(j) * 0.025; k.beam(at(j, i), at(j + 1, i), w, w, solid: false); k.beam(at(j, i), at(j + 1, (i + (j % 2 == 0 ? n - 1 : 1)) % n), w, w, solid: false); if j % 2 == 0 { k.beam(at(j, i), at(j, (i + 1) % n), w * 0.6, w * 0.6, solid: false) } } }
        for j in 0..<13 { let a = at(j * 2, 0), b = at(min(j * 2 + 2, rows), 0), r = length(P2(a.x, a.y)) * 1.7; k.beams.append(Kit.Beam(a: F3(0, 0, a.z), b: F3(0, 0, b.z), side: F3(1, 0, 0), top: F3(0, 1, 0), w: r, h: r)) }
        k.paint(0.62, 0.66, 0.70, rough: 0.35); k.lathe(0, 0, [(15, g + 336), (26, g + 352), (26, g + 362), (17, g + 372)], sides: 32); k.lathe(0, 0, [(10, g + 438), (16, g + 446), (16, g + 455), (9, g + 462)], sides: 28)
        k.paint(0.07, 0.10, 0.14, rough: 0.2); k.lathe(0, 0, [(26.3, g + 354), (26.3, g + 358)], sides: 32, solid: false)
        k.paint(0.62, 0.66, 0.70); k.lathe(0, 0, [(5, g + 490), (4, g + 530), (3, g + 530), (2.4, g + 600), (1, g + 634)], sides: 10)
        return spot(139.81071, 35.71005, reach: 670, clear: 36, tallest: 30, floor: 7, k)
    }

    private static func pyramid(_ lon: Double, _ lat: Double, side: Float, height: Float, ground g: Float, layers: Int, cap: Bool) -> Landmark {
        var k = Kit(); k.turn = F3(1, 0, 0)
        for shade in 0..<3 { // courses of slightly different stone
            k.paint(0.50 - Float(shade) * 0.03, 0.40 - Float(shade) * 0.03, 0.26 - Float(shade) * 0.025, rough: 0.95)
            for i in 0..<layers where (i * 7 / 3) % 3 == shade {
                let z0 = Float(i) / Float(layers), z1 = Float(i + 1) / Float(layers); if cap && z0 > 0.76 { continue }
                k.beam(F3(0, 0, g + height * z0 - (i == 0 ? 15 : 0)), F3(0, 0, g + height * z1), side * (1 - z0), side * (1 - z0))
            }
        }
        if cap { k.paint(0.62, 0.54, 0.40, rough: 0.8); k.beam(F3(0, 0, g + height * 0.75), F3(0, 0, g + height), side * 0.262, side * 0.262, end: 0.01) }
        return spot(lon, lat, reach: Double(side + height), clear: side * 0.56, floor: g + 1, k)
    }

    private static func tajMahal() -> Landmark {
        var k = Kit(); let g: Float = 162, z = g + 7
        k.paint(0.40, 0.20, 0.13, rough: 0.95); k.beam(F3(0, 0, g - 14), F3(0, 0, g + 1), 300, 112) // red sandstone terrace
        k.paint(0.74, 0.71, 0.66, rough: 0.45); k.turn = F3(1, 0, 0)
        k.beam(F3(0, 0, g), F3(0, 0, z), 95, 95)
        k.lathe(0, 0, [(31, z), (31, z + 21)], sides: 8, spin: .pi / 8); k.beam(F3(0, 0, z), F3(0, 0, z + 21), 40, 57); k.beam(F3(0, 0, z), F3(0, 0, z + 21), 57, 40)
        for i in 0..<4 { let a = Float(i) * .pi / 2, d = P2(cos(a), sin(a)); k.turn = F3(-d.y, d.x, 0); k.beam(F3(d.x * 27, d.y * 27, z), F3(d.x * 27, d.y * 27, z + 27), 20, 4) }
        k.lathe(0, 0, [(12.5, z + 21), (12.5, z + 33), (14.2, z + 36), (14.8, z + 41), (13.6, z + 47), (10, z + 53), (4.5, z + 58), (1.2, z + 61), (0.4, z + 61.5), (0.25, z + 67)], sides: 32)
        for (x, y) in [(-1, -1), (-1, 1), (1, -1), (1, 1)] as [(Float, Float)] {
            k.lathe(x * 16, y * 16, [(4.2, z + 21), (4.2, z + 28), (5, z + 28.6), (4.4, z + 32), (1.6, z + 35), (0.2, z + 38)], sides: 16)
            k.lathe(x * 47, y * 47, [(3, g), (2.8, z + 12), (3.7, z + 12.4), (2.6, z + 13), (2.4, z + 25), (3.3, z + 25.4), (2.2, z + 26), (2, z + 36), (2.9, z + 36.4), (1.8, z + 37), (1.9, z + 39), (1, z + 41.6), (0, z + 43)], sides: 16)
        }
        k.paint(0.20, 0.17, 0.15, rough: 0.8) // shaded arches
        for i in 0..<4 { let a = Float(i) * .pi / 2, d = P2(cos(a), sin(a)), s = P2(-d.y, d.x)
            func arch(_ x: Float, _ low: Float, _ w: Float, _ h: Float, _ out: Float) { func p(_ q: Float, _ v: Float) -> F3 { F3(d.x * out + s.x * (x + q), d.y * out + s.y * (x + q), z + low + v) }; k.face([p(-w, 0), p(w, 0), p(w, h * 0.68), p(w * 0.6, h * 0.88), p(0, h), p(-w * 0.6, h * 0.88), p(-w, h * 0.68)]) }
            arch(0, 1, 6.4, 20, 29.15); for x in [-15, 15] as [Float] { arch(x, 1, 2.9, 8, 28.65); arch(x, 11, 2.9, 8, 28.65) } }
        return spot(78.04209, 27.17501, reach: 230, clear: 64, floor: 163, k)
    }

    private static func londonEye() -> Landmark {
        var k = Kit(); let g: Float = 4, hub = F3(0, 0, g + 69), t: Float = 0.10, along = F3(sin(t), cos(t), 0), axle = F3(cos(t), -sin(t), 0), n = 64
        func rim(_ i: Int, _ r: Float, _ off: Float) -> F3 { let a = Float(i) / Float(n) * 2 * .pi; return hub + (along * cos(a) + F3(0, 0, 1) * sin(a)) * r + axle * off }
        k.paint(0.74, 0.76, 0.78, rough: 0.4)
        for i in 0..<n {
            k.beam(rim(i, 60, -3.5), rim(i + 1, 60, -3.5), 0.8, 0.8); k.beam(rim(i, 60, 3.5), rim(i + 1, 60, 3.5), 0.8, 0.8); k.beam(rim(i, 55, 0), rim(i + 1, 55, 0), 0.9, 0.9)
            k.beam(rim(i, 60, -3.5), rim(i, 55, 0), 0.4, 0.4, solid: false); k.beam(rim(i, 60, 3.5), rim(i, 55, 0), 0.4, 0.4, solid: false); k.beam(rim(i, 60, -3.5), rim(i + 1, 60, 3.5), 0.35, 0.35, solid: false)
            k.beam(hub + axle * (i % 2 == 0 ? -5 : 5), rim(i, 55, 0), 0.16, 0.16, solid: false)
        }
        k.beam(hub - axle * 6, hub + axle * 14, 3.4, 3.4)
        for s in [-1, 1] as [Float] { k.beam(hub + axle * 13, F3(0, 0, g - 3) + axle * 27 + along * 24 * s, 2.8, 2.8) } // legs on the land side
        k.beam(hub + axle * 14, F3(0, 0, g) + axle * 62, 0.7, 0.7)
        k.paint(0.18, 0.24, 0.30, rough: 0.15) // 32 cabins
        for i in 0..<32 { let c = rim(i * 2, 63, 0); k.beam(c - axle * 4, c + axle * 4, 3.8, 3.8) }
        return Landmark(lon: -0.11968, lat: 51.50334, reach: 170, line: (P2(along.x, along.y) * -64, P2(along.x, along.y) * 64), clear: 17, tallest: 0, kit: k)
    }

    private static func elizabethTower() -> Landmark {
        var k = Kit(); let g: Float = 5, turn: Float = 0.33 // lined up with the Palace of Westminster
        k.turn = F3(cos(turn), -sin(turn), 0); let s = F3(sin(turn), cos(turn), 0)
        k.paint(0.46, 0.37, 0.22, rough: 0.9)
        k.beam(F3(0, 0, g - 5), F3(0, 0, g + 48), 12.2, 12.2); k.beam(F3(0, 0, g + 48), F3(0, 0, g + 62), 14, 14)
        for x in [-6, 6] as [Float] { for y in [-6, 6] as [Float] { let p = k.turn * x + s * y; k.beam(F3(p.x, p.y, g - 5), F3(p.x, p.y, g + 48), 1.8, 1.8, solid: false); k.lathe(p.x * 1.1, p.y * 1.1, [(0.8, g + 62), (0.1, g + 68)], sides: 6, solid: false) } }
        for i in 0..<8 { for f in [-3.6, -1.2, 1.2, 3.6] as [Float] { for (d, e) in [(k.turn, s), (s, k.turn)] { for m in [-6.2, 6.2] as [Float] { let p = d * m + e * f; if i == 0 { k.beam(F3(p.x, p.y, g + 4), F3(p.x, p.y, g + 47), 0.5, 0.5, solid: false) } } } } }
        k.beam(F3(0, 0, g + 66), F3(0, 0, g + 73), 9, 9)
        k.paint(0.11, 0.12, 0.13, rough: 0.6); k.beam(F3(0, 0, g + 62), F3(0, 0, g + 66), 13.4, 13.4, end: 0.68); k.beam(F3(0, 0, g + 73), F3(0, 0, g + 92), 9.6, 9.6, end: 0.06); k.beam(F3(0, 0, g + 92), F3(0, 0, g + 96), 0.4, 0.4)
        func dial(_ r: Float, _ out: Float) { for d in [k.turn, -k.turn, s, -s] { let e = cross(F3(0, 0, 1), d); k.face((0..<28).map { let a = Float($0) / 28 * 2 * .pi; return F3(0, 0, g + 55) + d * out + (e * cos(a) + F3(0, 0, 1) * sin(a)) * r }) } }
        k.paint(0.55, 0.42, 0.12, rough: 0.4); dial(4.1, 7.05); k.paint(0.82, 0.80, 0.70); dial(3.5, 7.10)
        k.paint(0.03, 0.04, 0.08); for d in [k.turn, -k.turn, s, -s] { let e = cross(F3(0, 0, 1), d), c = F3(0, 0, g + 55) + d * 7.2; k.beam(c, c + F3(0, 0, 3.1), 0.3, 0.3, solid: false); k.beam(c, c + (e * 0.85 + F3(0, 0, 0.5)) * 2.1, 0.4, 0.4, solid: false) }
        return spot(-0.12457, 51.50070, reach: 130, clear: 11, tallest: 30, k)
    }

    /// The Leaning Tower of Pisa, about 4 degrees out of true, towards the south.
    private static func pisa() -> Landmark {
        var k = Kit(); let g: Float = 5, lean = P2(0.012, -0.068)
        k.paint(0.70, 0.67, 0.60, rough: 0.85)
        func c(_ z: Float) -> P2 { lean * z }
        k.lathe(0, 0, [(7.7, g - 2), (7.7, g + 11)], sides: 30, tilt: lean)
        for f in 0..<7 {
            let z = 11 + Float(f) * 6, top = f == 6, r: Float = top ? 5.6 : 6, m = c(z + 2)
            k.lathe(m.x, m.y, [(top ? 0.1 : 7.9, g + z), (top ? 6 : 7.9, g + z + 0.7), (r, g + z + 0.7), (r, g + z + 6)], sides: 30, tilt: lean)
            if !top { for i in 0..<30 { let a = Float(i) / 30 * 2 * .pi, b = c(z + 2), e = c(z + 8); k.beam(F3(b.x + cos(a) * 7.4, b.y + sin(a) * 7.4, g + z + 0.6), F3(e.x + cos(a) * 7.4, e.y + sin(a) * 7.4, g + z + 5.6), 0.42, 0.42, solid: false) }; let e = c(z + 7); k.lathe(e.x, e.y, [(6, g + z + 5.2), (7.9, g + z + 5.4), (7.9, g + z + 6)], sides: 30, solid: false) }
        }
        return spot(10.39663, 43.72301, reach: 90, clear: 11, tallest: 15, k)
    }
}
