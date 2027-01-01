// Makes the aircraft: our own five, and eight real ones, each modelled from its published size. A .glb and its paint, .png, for each. Run: swift Tools/planes.swift Resources, or add names to make only those real ones
// Axes: +Z nose, +Y up, +X left wing. Metres.
import AppKit
import simd
typealias V3 = SIMD3<Double>
typealias V2 = SIMD2<Double>
let rad = Double.pi / 180

struct Mat { let name: String, c: [Double], metal, rough: Double, paint: Bool }
func mat(_ n: String, _ hex: Int, _ m: Double, _ r: Double, a: Double = 1) -> Mat { Mat(name: n, c: [16, 8, 0].map { pow(Double(hex >> $0 & 255) / 255, 2.2) } + [a], metal: m, rough: r, paint: false) }
let paint = Mat(name: "paint", c: [1, 1, 1, 1], metal: 0.1, rough: 0.34, paint: true), matt = Mat(name: "matt", c: [1, 1, 1, 1], metal: 0.15, rough: 0.55, paint: true)
let white = mat("white", 0xe9ebe9, 0.1, 0.35), orange = mat("orange", 0xf2541b, 0.1, 0.35), navy = mat("navy", 0x16283f, 0.15, 0.3), steel = mat("steel", 0x8b9399, 0.85, 0.3), burnt = mat("burnt", 0x4a4440, 0.85, 0.42)
let flame = Mat(name: "flame", c: [7, 2.0, 0.55, 0.5], metal: -1, rough: 1, paint: false), core = Mat(name: "core", c: [16, 10, 7, 0.5], metal: -1, rough: 1, paint: false) // metal below zero: gives light
let dark = mat("dark", 0x1c2023, 0.2, 0.6), black = mat("black", 0x0c0d0e, 0, 0.85), glass = mat("glass", 0x0a161c, 0, 0.04, a: 0.28), disc = mat("disc", 0x20262b, 0, 0.8, a: 0.13), leather = mat("leather", 0x3a2f28, 0, 0.8), suit = mat("suit", 0x3f4a3a, 0, 0.9), grey = mat("grey", 0x7d868d, 0.2, 0.5)

struct Corner { var p: V3, uv = V2(0, 0) }
final class Mesh { var t: [Corner] = [] }
final class Node { var meshes: [(Mat, Mesh)] = [], moves: [[String: Any]] = []
    subscript(_ m: Mat) -> Mesh { if let x = meshes.first(where: { $0.0.name == m.name }) { return x.1 }; let x = Mesh(); meshes.append((m, x)); return x }
}

/// Part of the paint picture, 2048 points square: a rectangle standing for a range of metres.
struct Chart { let r: CGRect, a, b: V2
    func uv(_ q: V2) -> V2 { let f = (q - a) / (b - a); return V2((Double(r.minX) + f.x * Double(r.width)) / 2048, 1 - (Double(r.minY) + f.y * Double(r.height)) / 2048) }
}

final class Plane {
    let name: String; var nodes: [(String, Node)] = []
    let image = CGContext(data: nil, width: 2048, height: 2048, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let hull, top, under, tail, fin: Chart, around: Double // around: metres round the fuselage
    init(_ n: String, z: (Double, Double), around: Double, wing: (Double, Double, Double), tail t: (Double, Double, Double), fin f: (Double, Double, Double, Double)) {
        name = n; self.around = around
        hull = Chart(r: CGRect(x: 0, y: 0, width: 2048, height: 700), a: V2(z.0, 0), b: V2(z.1, 1))
        top = Chart(r: CGRect(x: 0, y: 704, width: 2048, height: 490), a: V2(-wing.0, wing.1), b: V2(wing.0, wing.2))
        under = Chart(r: CGRect(x: 0, y: 1200, width: 2048, height: 490), a: V2(-wing.0, wing.1), b: V2(wing.0, wing.2))
        tail = Chart(r: CGRect(x: 0, y: 1696, width: 1200, height: 350), a: V2(-t.0, t.1), b: V2(t.0, t.2))
        fin = Chart(r: CGRect(x: 1210, y: 1696, width: 836, height: 350), a: V2(f.0, f.2), b: V2(f.1, f.3))
    }
    subscript(_ n: String) -> Node { if let x = nodes.first(where: { $0.0 == n }) { return x.1 }; let x = Node(); nodes.append((n, x)); return x }

    // ---- painting ----
    func fill(_ c: Chart, _ hex: Int) { image.setFillColor(Self.color(hex)); image.fill(c.r.insetBy(dx: -2, dy: -2)) }
    static func color(_ hex: Int, _ a: Double = 1) -> CGColor { CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: a) }
    /// Draws in the chart's own metres.
    func on(_ c: Chart, _ body: (CGContext) -> Void) {
        image.saveGState(); image.clip(to: c.r); image.translateBy(x: c.r.minX, y: c.r.minY)
        image.scaleBy(x: c.r.width / (c.b.x - c.a.x), y: c.r.height / (c.b.y - c.a.y)); image.translateBy(x: -c.a.x, y: -c.a.y); body(image); image.restoreGState()
    }
    /// Both sides of the fuselage: x is z, y is metres up around the skin from its widest point.
    func sides(_ body: (CGContext) -> Void) { for left in [true, false] { side(left, body) } }
    func side(_ left: Bool, _ body: (CGContext) -> Void) { on(hull) { c in c.clip(to: CGRect(x: -99, y: left ? 0 : 0.5, width: 198, height: 0.5)); c.translateBy(x: 0, y: left ? 0.25 : 0.75); c.scaleBy(x: 1, y: (left ? 1 : -1) / self.around); body(c) } }
    func poly(_ c: CGContext, _ hex: Int, _ p: [(Double, Double)], curve: Bool = false) {
        c.setFillColor(Self.color(hex)); c.beginPath(); c.move(to: CGPoint(x: p[0].0, y: p[0].1))
        for q in p.dropFirst() { c.addLine(to: CGPoint(x: q.0, y: q.1)) }; c.closePath(); c.fillPath()
    }
    func line(_ c: CGContext, _ p: [(Double, Double)], _ w: Double, _ hex: Int = 0x101418, _ a: Double = 0.3) {
        c.setStrokeColor(Self.color(hex, a)); c.setLineWidth(w); c.setLineCap(.butt); c.beginPath(); c.move(to: CGPoint(x: p[0].0, y: p[0].1)); for q in p.dropFirst() { c.addLine(to: CGPoint(x: q.0, y: q.1)) }; c.strokePath()
    }
    /// Windows clear the paint's alpha, which the game draws as glass.
    func pane(_ c: CGContext, _ path: CGPath) { c.setFillColor(Self.color(0x0b1218, 0)); c.setBlendMode(.copy); c.addPath(path); c.fillPath(); c.setBlendMode(.normal) }
    func text(_ s: String, _ size: Double, _ hex: Int, left: Bool, z: Double, y: Double, weight: NSFont.Weight = .heavy, slant: Double = 0) {
        side(left) { c in
            c.translateBy(x: z, y: y); c.scaleBy(x: left ? -1 : 1, y: 1); c.scaleBy(x: size / 100, y: size / 100); c.concatenate(CGAffineTransform(a: 1, b: 0, c: slant, d: 1, tx: 0, ty: 0)); self.write(s, hex, weight, c)
        }
    }
    func write(_ s: String, _ hex: Int, _ w: NSFont.Weight, _ c: CGContext) {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 100, weight: w), .foregroundColor: NSColor(cgColor: Self.color(hex))!, .kern: 3])), b = CTLineGetBoundsWithOptions(l, .useGlyphPathBounds)
        c.textMatrix = .identity; c.textPosition = CGPoint(x: -b.midX, y: -b.midY); CTLineDraw(l, c)
    }

    // ---- shapes ----
    typealias Loop = [Corner]
    func quad(_ m: Mesh, _ a: Corner, _ b: Corner, _ c: Corner, _ d: Corner) { m.t += [a, b, c, a, c, d] }
    /// Skin through loops of points, turned to face outwards. Loops may be open (no wrap).
    func loft(_ m: Mesh, _ loops: [Loop], caps: (Bool, Bool) = (true, true), out: Bool = true, wrap: Bool = true) {
        let s = Mesh(), n = loops[0].count
        for i in 0..<loops.count - 1 { for j in 0..<(wrap ? n : n - 1) { let k = (j + 1) % n; quad(s, loops[i][j], loops[i][k], loops[i + 1][k], loops[i + 1][j]) } }
        for (l, on, back) in [(loops[0], caps.0, true), (loops.last!, caps.1, false)] where on {
            let mid = l.reduce(V3(0, 0, 0)) { $0 + $1.p } / Double(n), uv = l.reduce(V2(0, 0)) { $0 + $1.uv } / Double(n)
            for j in 0..<n { let k = (j + 1) % n, c = Corner(p: mid, uv: uv); s.t += back ? [c, l[k], l[j]] : [c, l[j], l[k]] }
        }
        var vol = 0.0; let o = loops[0][0].p
        for i in stride(from: 0, to: s.t.count, by: 3) { vol += dot(s.t[i].p - o, cross(s.t[i + 1].p - o, s.t[i + 2].p - o)) }
        if (vol < 0) == out { for i in stride(from: 0, to: s.t.count, by: 3) { s.t.swapAt(i + 1, i + 2) } }
        m.t += s.t
    }
    struct St { var z, w, h: Double, y = 0.0, x = 0.0, e = 2.0, low = 1.0 // half width, half height, middle, squareness, and how deep the lower half is
        init(_ z: Double, _ w: Double, _ h: Double, _ y: Double = 0, x: Double = 0, e: Double = 2, low: Double = 1) { self.z = z; self.w = w; self.h = h; self.y = y; self.x = x; self.e = e; self.low = low }
        var all: [Double] { [w, h, y, x, e, low] }
    }
    /// Smooth curve through the stations that never overshoots.
    static func smooth(_ s: [St], step: Double) -> [St] {
        let n = s.count, v = s.map(\.all); var slope = [[Double]](repeating: [Double](repeating: 0, count: 6), count: n)
        for k in 0..<6 {
            var d = [Double](); for i in 0..<n - 1 { let rise: Double = v[i + 1][k] - v[i][k], run: Double = s[i + 1].z - s[i].z; d.append(rise / run) }
            for i in 0..<n {
                if i == 0 { slope[i][k] = d[0] } else if i == n - 1 { slope[i][k] = d[n - 2] } else { let a: Double = d[i - 1], b: Double = d[i], both: Double = a * b, sum: Double = a + b; slope[i][k] = both <= 0 ? 0.0 : 2.0 * both / sum }
            }
        }
        var out: [St] = []
        for i in 0..<n - 1 {
            let h = s[i + 1].z - s[i].z, m = max(1, Int((abs(h) / step).rounded(.up)))
            for q in 0..<m { let t = Double(q) / Double(m), t2 = t * t, t3 = t2 * t
                let c0 = 2 * t3 - 3 * t2 + 1, c1 = (t3 - 2 * t2 + t) * h, c2 = 3 * t2 - 2 * t3, c3 = (t3 - t2) * h
                let r: [Double] = (0..<6).map { (k: Int) -> Double in let near: Double = c0 * v[i][k] + c1 * slope[i][k], far: Double = c2 * v[i + 1][k] + c3 * slope[i + 1][k]; return near + far }
                out.append(St(s[i].z + h * t, r[0], r[1], r[2], x: r[3], e: r[4], low: r[5])) }
        }
        return out + [s[n - 1]]
    }
    func ring(_ s: St, _ sides: Int) -> Loop { // starts underneath and goes up the left side
        (0...sides).map { (k: Int) -> Corner in
            let t = Double(k) / Double(sides), a = t * 2 * Double.pi - Double.pi / 2, c = cos(a), d = sin(a), e = 2 / s.e
            let px: Double = pow(abs(c), e) * s.w, py: Double = pow(abs(d), e) * s.h
            let x: Double = c < 0 ? -px : px, y: Double = d < 0 ? -py * s.low : py
            return Corner(p: V3(s.x + x, s.y + y, s.z), uv: hull.uv(V2(s.z, t)))
        }
    }
    func body(_ m: Mesh, _ s: [St], sides: Int = 48, step: Double = 0.2, caps: (Bool, Bool) = (true, true), out: Bool = true) { loft(m, Self.smooth(s, step: step).map { ring($0, sides) }, caps: caps, out: out, wrap: false) }
    /// A turned shape about a line through `c` along `axis`. profile: distance along, radius.
    func spun(_ m: Mesh, _ c: V3, axis: V3 = V3(0, 0, 1), _ profile: [(Double, Double)], sides: Int = 40, closed: Bool = false, out: Bool = true) {
        let w = normalize(axis), e = normalize(cross(abs(w.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0), w)), g = cross(w, e), s = Mesh()
        func at(_ q: (Double, Double), _ k: Int) -> Corner { let a = Double(k % sides) / Double(sides) * 2 * .pi; return Corner(p: c + w * q.0 + (e * cos(a) + g * sin(a)) * q.1) }
        for i in 0..<profile.count - (closed ? 0 : 1) { let p = profile[i], q = profile[(i + 1) % profile.count]; for k in 0..<sides { quad(s, at(p, k), at(p, k + 1), at(q, k + 1), at(q, k)) } }
        var vol = 0.0; for i in stride(from: 0, to: s.t.count, by: 3) { vol += dot(s.t[i].p - c, cross(s.t[i + 1].p - c, s.t[i + 2].p - c)) }
        if (vol < 0) == out { for i in stride(from: 0, to: s.t.count, by: 3) { s.t.swapAt(i + 1, i + 2) } }
        m.t += s.t
    }
    func tube(_ m: Mesh, _ a: V3, _ b: V3, _ r: Double, _ r2: Double? = nil, sides: Int = 12) { let l = length(b - a); spun(m, a, axis: b - a, [(0, 0), (0, r), (l, r2 ?? r), (l, 0)], sides: sides) }
    func wheel(_ n: Node, _ c: V3, _ r: Double, _ w: Double) {
        let h = w / 2; spun(n[black], c, axis: V3(1, 0, 0), [(-h * 0.7, r * 0.62), (-h, r * 0.75), (-h * 0.9, r * 0.92), (-h * 0.5, r), (h * 0.5, r), (h * 0.9, r * 0.92), (h, r * 0.75), (h * 0.7, r * 0.62)], sides: 28)
        spun(n[steel], c, axis: V3(1, 0, 0), [(-h * 0.72, 0), (-h * 0.72, r * 0.2), (-h * 0.5, r * 0.3), (-h * 0.6, r * 0.63), (h * 0.6, r * 0.63), (h * 0.5, r * 0.3), (h * 0.72, r * 0.2), (h * 0.72, 0)], sides: 28)
    }
    func ball(_ m: Mesh, _ c: V3, _ r: V3) { let s = Mesh(); spun(s, V3(0, 0, 0), axis: V3(0, 1, 0), (0...10).map { let a = Double($0) / 10 * .pi; return (-cos(a), max(0, sin(a))) }, sides: 18); m.t += s.t.map { Corner(p: c + $0.p * r) } }

    /// Wing-like surface. s: how far out; le: front edge; chord; up: rise; t: thickness over chord.
    struct Sec { var s, le, chord, up, t: Double; init(_ s: Double, _ le: Double, _ chord: Double, _ up: Double, _ t: Double) { self.s = s; self.le = le; self.chord = chord; self.up = up; self.t = t } }
    struct Flap { let node: String, from, to, at: Double, drive: String, factor: Double, chrome = false }
    static func foil(_ x: Double) -> Double { 5 * (0.2969 * sqrt(x) - 0.126 * x - 0.3516 * x * x + 0.2843 * x * x * x - 0.1015 * x * x * x * x) }
    enum Kind { case wing, tail, fin }
    func wing(_ node: String, _ mat: Mat, _ secs: [Sec], _ kind: Kind, base: V3 = .zero, out D: V3 = V3(1, 0, 0), up U: V3 = V3(0, 1, 0), camber: Double = 0.02, flaps: [Flap] = [], round: Double = 0.12, gap: Double = 0.006) {
        func sec(_ s: Double) -> Sec {
            let i = max(0, min(secs.count - 2, (secs.lastIndex { $0.s <= s + 1e-9 } ?? 0))), a = secs[i], b = secs[i + 1], f = (s - a.s) / (b.s - a.s)
            func m(_ x: Double, _ y: Double) -> Double { x + (y - x) * f }; return Sec(s, m(a.le, b.le), m(a.chord, b.chord), m(a.up, b.up), m(a.t, b.t))
        }
        let first = secs[0].s, last = secs.last!.s
        var stops = Set(secs.map(\.s)); for f in flaps { stops.insert(f.from); stops.insert(f.to) }
        let edge = last - round; stops.insert(edge); for k in 1...6 { stops.insert(edge + round * sin(Double(k) / 6 * .pi / 2)) }
        var line = stops.filter { $0 >= first && $0 <= last }.sorted(); line = line.enumerated().filter { $0.offset == 0 || $0.element - line[$0.offset - 1] > 1e-6 }.map(\.element)
        func tilt(_ s: Double) -> V3 { // which way the surface faces here
            let e = 0.02, a = sec(max(first, s - e)), b = sec(min(last, s + e)), d = D * (b.s - a.s) + U * (b.up - a.up); return normalize(U - d * (dot(U, d) / dot(d, d)))
        }
        func loop(_ s: Double, _ c0: Double, _ c1: Double) -> Loop {
            var q = sec(s); if s > edge + 1e-9 { let f = (s - edge) / round, k = max(0.03, sqrt(max(0, 1 - f * f))); let c = q.chord * (0.72 + 0.28 * k); q.le -= (q.chord - c) * 0.6; q.chord = c; q.t *= k }
            let T = tilt(s), n = 14, xs = (0...n).map { k -> Double in let a = 1 - cos(Double(k) / Double(n) * .pi / 2); return c0 + (c1 - c0) * (c0 == 0 ? a : Double(k) / Double(n)) }
            func at(_ x: Double, _ sign: Double) -> Corner {
                let c = camber * 4 * x * (1 - x) * q.chord, h = max(Self.foil(min(x, 1)), 0) * q.t * q.chord * sign + c + (x > 0.999 ? sign * 0.002 : 0), p = base + D * s + U * q.up + T * h + V3(0, 0, q.le - x * q.chord), z = q.le - x * q.chord + base.z
                let uv = kind == .wing ? (sign > 0 ? top : under).uv(V2(p.x, z)) : kind == .tail ? tail.uv(V2(p.x, z)) : fin.uv(V2(z, s)); return Corner(p: p, uv: uv)
            }
            return xs.reversed().map { at($0, 1) } + xs.map { at($0, -1) }
        }
        func which(_ a: Double, _ b: Double) -> Flap? { flaps.first { (a + b) / 2 > $0.from && (a + b) / 2 < $0.to } }
        var i = 0
        while i < line.count - 1 {
            let f = which(line[i], line[i + 1]); var j = i + 1; while j < line.count - 1, which(line[j], line[j + 1])?.node == f?.node { j += 1 }
            let run = Array(line[i...j]); loft(self[node][mat], run.map { loop($0, 0, f?.at ?? 1) })
            if let f {
                var r = run; r[0] += gap; r[r.count - 1] -= gap; loft(self[f.node][mat], r.map { loop($0, f.at + gap / sec($0).chord, 1) })
                func hinge(_ s: Double) -> V3 { let q = sec(s); return base + D * s + U * q.up + V3(0, 0, q.le - f.at * q.chord) }
                var a = hinge(r[0]), b = hinge(r.last!); if kind != .fin, a.x > b.x { swap(&a, &b) }
                self[f.node].moves = [["drive": f.drive, "factor": f.factor, "centre": [a.x, a.y, a.z], "axis": { let v = normalize(b - a); return [v.x, v.y, v.z] }()]]
            }
            i = j
        }
    }
    func pair(_ node: String, _ mat: Mat, _ secs: [Sec], _ kind: Kind, camber: Double = 0.02, flaps: [(String, Double, Double, Double, String, Double, Double)] = [], round: Double = 0.12) {
        for left in [true, false] { wing(node, mat, secs, kind, out: V3(left ? 1 : -1, 0, 0), camber: camber, flaps: flaps.map { Flap(node: $0.0 + (left ? "L" : "R"), from: $0.1, to: $0.2, at: $0.3, drive: $0.4, factor: left ? $0.5 : $0.6) }, round: round) }
    }
    /// A hoop over a canopy, following its shape.
    func hoop(_ m: Mesh, _ s: [St], z: Double, r: Double, above: Double, lean: Double = 0) {
        let all = Self.smooth(s, step: 0.05), q = all.min { abs($0.z - z) < abs($1.z - z) }!, p = ring(q, 60).map { $0.p + V3(0, 0, ($0.p.y - above) * lean) }.filter { $0.y > above }
        for i in 0..<p.count - 1 { tube(m, p[i], p[i + 1], r, sides: 8) }
    }
    func turn(_ node: String, _ drive: String, _ factor: Double, _ offset: Double, _ centre: V3, _ axis: V3) { self[node].moves.append(["drive": drive, "factor": factor, "offset": offset, "centre": [centre.x, centre.y, centre.z], "axis": [axis.x, axis.y, axis.z]]) }

    // ---- writing ----
    func save(_ dir: URL) throws {
        var bin = Data(), views: [[String: Any]] = [], acc: [[String: Any]] = [], meshes: [[String: Any]] = [], mats: [Mat] = [], out: [[String: Any]] = [], tris = 0
        func push(_ d: Data, _ n: Int, _ type: String, _ comp: Int) -> Int { views.append(["buffer": 0, "byteOffset": bin.count, "byteLength": d.count]); acc.append(["bufferView": views.count - 1, "componentType": comp, "count": n, "type": type]); bin.append(d); while bin.count % 4 != 0 { bin.append(0) }; return acc.count - 1 }
        for (n, node) in nodes {
            var prims: [[String: Any]] = []
            for (m, mesh) in node.meshes {
                let t = mesh.t, count = t.count / 3; var near: [SIMD3<Int32>: [Int]] = [:], face = [V3](repeating: .zero, count: count)
                func key(_ p: V3) -> SIMD3<Int32> { SIMD3(Int32((p.x * 5000).rounded()), Int32((p.y * 5000).rounded()), Int32((p.z * 5000).rounded())) }
                for f in 0..<count { face[f] = cross(t[f * 3 + 1].p - t[f * 3].p, t[f * 3 + 2].p - t[f * 3].p); for k in 0..<3 { near[key(t[f * 3 + k].p), default: []].append(f) } }
                var seen: [[Int32]: UInt32] = [:], pos = [Float](), nor = [Float](), uv = [Float](), idx = [UInt32]()
                for f in 0..<count where length(face[f]) > 1e-10 {
                    let own = normalize(face[f])
                    for k in 0..<3 {
                        let c = t[f * 3 + k]; var s = V3.zero; for g in near[key(c.p)]! where length(face[g]) > 1e-10 && dot(normalize(face[g]), own) > 0.76 { s += face[g] }
                        let v = normalize(s), id = [key(c.p).x, key(c.p).y, key(c.p).z, Int32(v.x * 200), Int32(v.y * 200), Int32(v.z * 200), Int32(c.uv.x * 20000), Int32(c.uv.y * 20000)]
                        if let i = seen[id] { idx.append(i) } else { let i = UInt32(pos.count / 3); seen[id] = i; idx.append(i); pos += [Float(c.p.x), Float(c.p.y), Float(c.p.z)]; nor += [Float(v.x), Float(v.y), Float(v.z)]; uv += [Float(c.uv.x), Float(c.uv.y)] }
                    }
                }
                tris += idx.count / 3; let mi = mats.firstIndex { $0.name == m.name } ?? { mats.append(m); return mats.count - 1 }()
                prims.append(["attributes": ["POSITION": push(pos.withUnsafeBytes { Data($0) }, pos.count / 3, "VEC3", 5126), "NORMAL": push(nor.withUnsafeBytes { Data($0) }, nor.count / 3, "VEC3", 5126), "TEXCOORD_0": push(uv.withUnsafeBytes { Data($0) }, uv.count / 2, "VEC2", 5126)],
                              "indices": push(idx.withUnsafeBytes { Data($0) }, idx.count, "SCALAR", 5125), "material": mi])
            }
            meshes.append(["name": n, "primitives": prims]); out.append(["name": n, "mesh": meshes.count - 1, "extras": ["moves": node.moves]])
        }
        let materials: [[String: Any]] = mats.map { ["name": $0.name, "alphaMode": $0.c[3] < 1 ? "BLEND" : "OPAQUE", "pbrMetallicRoughness": ["baseColorFactor": $0.c, "metallicFactor": $0.metal, "roughnessFactor": $0.rough], "extras": ["paint": $0.paint]] }
        var json = try JSONSerialization.data(withJSONObject: ["asset": ["version": "2.0", "generator": "skybound"], "scene": 0, "scenes": [["nodes": Array(0..<out.count)]], "nodes": out, "meshes": meshes, "materials": materials, "accessors": acc, "bufferViews": views, "buffers": [["byteLength": bin.count]]], options: [.sortedKeys])
        while json.count % 4 != 0 { json.append(32) }
        func u32(_ x: Int) -> Data { withUnsafeBytes(of: UInt32(x).littleEndian) { Data($0) } }
        try (Data("glTF".utf8) + u32(2) + u32(28 + json.count + bin.count) + u32(json.count) + Data("JSON".utf8) + json + u32(bin.count) + Data([66, 73, 78, 0]) + bin).write(to: dir.appendingPathComponent(name + ".glb"))
        try NSBitmapImageRep(cgImage: image.makeImage()!).representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name + ".png"))
        print(name, tris, "triangles,", (json.count + bin.count) / 1024, "KB")
    }
    func pilot(_ at: V3, helmet: Mat) { // eyes
        let n = self["pilot"], c = at + V3(0, -0.02, -0.06)
        ball(n[helmet], c, V3(0.125, 0.14, 0.14)); ball(n[black], c + V3(0, 0.0, 0.055), V3(0.095, 0.06, 0.095)); ball(n[suit], c + V3(0, -0.34, -0.03), V3(0.23, 0.24, 0.14)); tube(n[suit], c + V3(0, -0.2, 0), c + V3(0, -0.08, 0), 0.06)
        for x in [-1.0, 1] { tube(n[suit], c + V3(0.2 * x, -0.25, 0), c + V3(0.17 * x, -0.45, 0.28), 0.055); for d in [0.09] { tube(n[orange], c + V3(d * x, -0.15, 0.1), c + V3(d * x, -0.45, 0.13), 0.018) } }
        loft(n[leather], [-0.75, -0.35, 0.02, 0.1].map { y in let w = y > 0.05 ? 0.13 : 0.22, z = c.z - 0.2 - y * 0.1; return [V3(w, y, 0.05), V3(-w, y, 0.05), V3(-w, y, -0.05), V3(w, y, -0.05)].map { Corner(p: V3($0.x + c.x, c.y + $0.y, z + $0.z)) } })
    }
}

let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources")
let O = 0xf2541b, N = 0x16283f, W = 0xeef0ee
/// The label and paint of one of ours.
struct Look { var name: String, label: String, main = O, second = N, base = W }

// ---- Kestrel: low-wing aerobatic single -------------------------------------------------
for look in [Look(name: "prop", label: "SKY 26")] {
    let O = look.main, N = look.second, W = look.base, orange = mat("orange", O, 0.1, 0.35), white = mat("white", 0xe9ebe9, 0.1, 0.35), navy = mat("navy", N, 0.15, 0.3)
    let p = Plane(look.name, z: (-4.15, 3.1), around: 3.5, wing: (4.25, -0.75, 1.4), tail: (1.65, -4.2, -2.7), fin: (-4.25, -2.3, 0, 1.6))
    p.fill(p.hull, W); p.fill(p.top, W); p.fill(p.under, W); p.fill(p.tail, W); p.fill(p.fin, O)
    p.sides { c in
        p.poly(c, O, [(3.2, 1), (3.2, -1), (2.0, -1), (1.45, -0.30), (0.4, -0.12), (-4.2, 0.10), (-4.2, 0.28), (-1.2, 0.18), (0.6, 0.16), (1.7, 0.42), (2.05, 1)])
        p.poly(c, N, [(1.93, -1), (1.40, -0.36), (0.4, -0.18), (-4.2, 0.05), (-4.2, 0.02), (0.4, -0.24), (1.34, -0.42), (1.84, -1)])
        p.poly(c, O, [(-2.6, 1), (-3.0, 0.0), (-4.3, 0), (-4.3, 1)])
        c.setFillColor(Plane.color(0x23272b)); c.fillEllipse(in: CGRect(x: -1.35, y: 0.62, width: 2.45, height: 0.6)) // cockpit floor
        for z in [2.02, 0.62, -0.75, -1.9, -2.9] { p.line(c, [(z, -0.9), (z, 0.9)], 0.008) }
        p.line(c, [(3.0, 0.0), (2.02, 0.0)], 0.008); for z in stride(from: 2.1, to: 2.95, by: 0.14) { c.setFillColor(Plane.color(0x202428, 0.7)); c.fillEllipse(in: CGRect(x: z, y: -0.012, width: 0.022, height: 0.022)) }
        for k in 0..<4 { p.line(c, [(2.12, -0.42 - Double(k) * 0.05), (2.42, -0.42 - Double(k) * 0.05)], 0.02, 0x15181b, 0.85) } // louvres
        p.line(c, [(-0.75, 0.5), (0.62, 0.5)], 0.007)
    }
    for l in [true, false] { p.text(look.label, 0.26, N, left: l, z: -1.9, y: 0.36, slant: 0.18) }
    for (chart, low) in [(p.top, false), (p.under, true)] { p.on(chart) { c in
        for s in [-1.0, 1] {
            if low { for k in 0..<4 { let x = 0.9 + Double(k) * 0.8; p.poly(c, N, [(s * x, -1), (s * (x + 0.4), -1), (s * (x + 0.4), 1.5), (s * x, 1.5)]) } }
            else { p.poly(c, O, [(s * 3.1, 1.5), (s * 5, 1.5), (s * 5, -1), (s * 2.5, -1)]); p.poly(c, N, [(s * 2.98, 1.5), (s * 3.05, 1.5), (s * 2.45, -1), (s * 2.38, -1)]) }
            for x in [0.95, 1.8, 2.7, 3.5] { p.line(c, [(s * x, -1), (s * x, 1.4)], 0.006, 0x101418, 0.22) }
            p.line(c, [(s * 0.5, 0.78), (s * 4, 0.72)], 0.006, 0x101418, 0.22); c.setFillColor(Plane.color(0x202428, 0.8)); c.fillEllipse(in: CGRect(x: s * 1.2 - 0.04, y: 0.45, width: 0.08, height: 0.08))
            if !low { p.poly(c, 0x2b2f33, [(s * 0.5, 0.9), (s * 0.85, 0.9), (s * 0.85, -0.4), (s * 0.5, -0.4)]) } // walkway
        } } }
    p.on(p.tail) { c in for s in [-1.0, 1] { p.poly(c, O, [(s * 1.05, -2.5), (s * 2, -2.5), (s * 2, -4.3), (s * 0.85, -4.3)]); p.poly(c, N, [(s * 1.0, -2.5), (s * 1.04, -2.5), (s * 0.84, -4.3), (s * 0.8, -4.3)]) } }
    p.on(p.fin) { c in p.poly(c, N, [(-4.3, 0.55), (-2.2, 0.95), (-2.2, 1.03), (-4.3, 0.63)]); p.poly(c, W, [(-4.3, 0.70), (-2.2, 1.10), (-2.2, 1.16), (-4.3, 0.76)]) }

    p.body(p["airframe"][paint], [.init(3.05, 0.20, 0.20, e: 2.2), .init(3.03, 0.34, 0.34, e: 2.2), .init(2.94, 0.44, 0.45, e: 2.3), .init(2.6, 0.52, 0.54, e: 2.4), .init(2.0, 0.55, 0.59, e: 2.4), .init(1.2, 0.56, 0.62, 0.01, e: 2.4), .init(0.4, 0.55, 0.62, 0.03, e: 2.4), .init(-0.5, 0.50, 0.58, 0.05, e: 2.3), .init(-1.6, 0.37, 0.45, 0.1, e: 2.2), .init(-2.9, 0.20, 0.28, 0.17, e: 2.1), .init(-3.8, 0.08, 0.17, 0.22), .init(-4.08, 0.03, 0.08, 0.24)], step: 0.12)
    for s in [-1.0, 1] { p.spun(p["airframe"][black], V3(0.27 * s, 0.10, 2.93), [(0.10, 0), (0.10, 0.105)], sides: 24); p.spun(p["airframe"][orange], V3(0.27 * s, 0.10, 2.90), [(0, 0.15), (0.12, 0.13), (0.135, 0.118), (0.12, 0.105), (0.05, 0.10)], sides: 24) // cooling intakes
        p.tube(p["airframe"][burnt], V3(0.30 * s, -0.48, 2.1), V3(0.34 * s, -0.62, 1.55), 0.045, 0.04); p.spun(p["airframe"][black], V3(0.34 * s, -0.621, 1.547), axis: V3(0.07 * s, -0.24, -0.97), [(0.002, 0), (0.002, 0.034)], sides: 12) }
    p.spun(p["airframe"][black], V3(0, -0.36, 2.95), [(0.03, 0), (0.03, 0.10)], sides: 20)
    p.pair("airframe", paint, [.init(0.25, 1.24, 1.74, -0.40, 0.15), .init(3.0, 1.1, 1.36, -0.28, 0.145), .init(4.18, 1.02, 1.14, -0.23, 0.13)], .wing, camber: 0.0, flaps: [("aileron", 1.75, 3.98, 0.74, "aileron", -22, 22)], round: 0.16)
    p.pair("airframe", paint, [.init(0.05, -2.85, 1.12, 0.25, 0.1), .init(1.55, -3.05, 0.78, 0.27, 0.1)], .tail, camber: 0, flaps: [("elevator", 0.14, 1.45, 0.56, "elevator", 26, 26)], round: 0.12)
    p.wing("airframe", paint, [.init(0.12, -2.1, 1.85, 0, 0.06), .init(0.42, -2.75, 1.32, 0, 0.09), .init(1.5, -3.25, 0.85, 0, 0.1)], .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder", from: 0.3, to: 1.38, at: 0.55, drive: "rudder", factor: 25)], round: 0.14)
    let can: [Plane.St] = [.init(1.30, 0.05, 0.03, 0.58), .init(1.0, 0.28, 0.22, 0.57), .init(0.5, 0.40, 0.44, 0.59), .init(-0.05, 0.42, 0.51, 0.59), .init(-0.7, 0.36, 0.42, 0.55), .init(-1.3, 0.20, 0.20, 0.50), .init(-1.75, 0.05, 0.04, 0.47)]
    p.body(p["canopy"][glass], can, sides: 48, step: 0.08); p.hoop(p["canopy"][white], can, z: 0.72, r: 0.016, above: 0.52, lean: -0.1); p.hoop(p["canopy"][white], can, z: -0.62, r: 0.013, above: 0.52)
    p.pilot(V3(0, 0.88, -0.02), helmet: orange); p.body(p["pilot"][black], [.init(0.95, 0.30, 0.10, 0.60), .init(0.62, 0.38, 0.14, 0.60), .init(0.6, 0.02, 0.02, 0.60)], sides: 24)
    p.tube(p["airframe"][dark], V3(0, 0.45, -2.0), V3(0, 0.72, -2.12), 0.008); p.tube(p["airframe"][steel], V3(3.6, -0.26, 1.0), V3(3.6, -0.30, 1.42), 0.012)
    for s in [-1.0, 1] { let g = p["gear"], w = V3(1.17 * s, -1.24, 1.4)
        p.loft(g[white], [(0.32, -0.45, 1.32, 0.11), (0.7, -0.72, 1.36, 0.10), (1.08, -1.08, 1.38, 0.08)].map { (x, y, z, c) in (0..<14).map { k in let a = Double(k) / 14 * 2 * .pi; return Corner(p: V3(x * s + sin(a) * 0.02, y + sin(a) * 0.02, z + cos(a) * c)) } })
        p.wheel(g, w, 0.21, 0.13)
        p.body(g[orange], [.init(1.80, 0.02, 0.03, -1.15, x: w.x), .init(1.72, 0.085, 0.12, -1.14, x: w.x, low: 0.8), .init(1.45, 0.115, 0.20, -1.14, x: w.x, low: 0.75), .init(1.1, 0.095, 0.15, -1.13, x: w.x, low: 0.8), .init(0.62, 0.015, 0.03, -1.07, x: w.x)], sides: 24, step: 0.06) }
    p.tube(p["gear"][steel], V3(0, 0.02, -3.5), V3(0, -0.22, -3.9), 0.022); p.wheel(p["gear"], V3(0, -0.3, -3.92), 0.09, 0.05)
    p.turn("prop", "spin", 57.29578, 0, V3(0, 0, 3.12), V3(0, 0, 1)); p.turn("blades", "spin", 57.29578, 0, V3(0, 0, 3.12), V3(0, 0, 1))
    p.spun(p["prop"][white], V3(0, 0, 3.02), [(0, 0), (0, 0.27), (0.12, 0.265), (0.28, 0.22), (0.42, 0.14), (0.50, 0.06), (0.52, 0)], sides: 32)
    for b in 0..<3 { let a = Double(b) * 120 * rad, D = V3(sin(a), cos(a), 0), E = V3(cos(a), -sin(a), 0)
        func blade(_ r: Double, _ c: Double, _ t: Double) -> Plane.Loop { let tw = atan(0.42 / max(r, 0.2)), f = E * cos(tw) + V3(0, 0, sin(tw)), n = E * -sin(tw) + V3(0, 0, cos(tw)); return (0..<16).map { k in let q = Double(k) / 16 * 2 * .pi; return Corner(p: V3(0, 0, 3.12) + D * r + f * (cos(q) * c / 2) + n * (sin(q) * t / 2)) } }
        p.loft(p["blades"][dark], [blade(0.15, 0.08, 0.07), blade(0.32, 0.12, 0.05), blade(0.55, 0.15, 0.03), blade(0.8, 0.14, 0.02), blade(0.94, 0.11, 0.014)]); p.loft(p["blades"][orange], [blade(0.94, 0.11, 0.014), blade(1.0, 0.085, 0.011), blade(1.03, 0.04, 0.008)]) }
    p.spun(p["disc"][disc], V3(0, 0, 3.12), [(0, 0.2), (0, 1.03)], sides: 48)
    try p.save(dir)
}

// ---- Peregrine: twin-tailed fighter -------------------------------------------------------
for look in [Look(name: "jet", label: "07")] {
    let O = look.main, N = look.second, orange = mat("orange", O, 0.1, 0.35), navy = mat("navy", N, 0.15, 0.3)
    let L = 0x8d979e, D = 0x6c767e, K = 0x4b545b
    let p = Plane(look.name, z: (-6.4, 8.3), around: 5.6, wing: (5.2, -4.2, 5.2), tail: (3.3, -7.8, -4.3), fin: (-7.4, -3.0, 0, 2.8))
    p.fill(p.hull, L); p.fill(p.top, D); p.fill(p.under, 0xa3acb1); p.fill(p.tail, D); p.fill(p.fin, L)
    p.sides { c in
        var top: [(Double, Double)] = [(8.4, 1.5)]; for k in 0...60 { let z = 8.4 - Double(k) * 0.25; top.append((z, 0.32 + 0.10 * sin(z * 1.3) + 0.05 * sin(z * 3.1))) }; p.poly(c, D, top + [(-7, 1.5)])
        p.poly(c, K, [(8.4, 2), (8.4, -2), (7.0, -2), (7.0, 2)]); p.poly(c, 0x2b3034, [(6.9, 1.4), (6.9, 0.62), (5.9, 0.55), (5.6, 1.4)]) // radome, anti-glare
        p.poly(c, 0x23272b, [(5.7, 1.4), (5.6, 0.72), (4.6, 0.55), (3.3, 0.55), (2.7, 1.4)])
        for z in [7.0, 5.9, 4.9, 3.2, 1.9, 0.6, -0.9, -2.2, -3.6, -4.8, -5.6] { p.line(c, [(z, -1.4), (z, 1.4)], 0.014, 0x14181b, 0.35) }
        p.line(c, [(6.9, 0.1), (3.2, 0.12)], 0.012, 0x14181b, 0.3); p.line(c, [(5.9, -0.45), (4.9, -0.45), (4.9, -0.1), (5.9, -0.1), (5.9, -0.45)], 0.012, 0x14181b, 0.4)
        p.poly(c, O, [(3.12, 0.40), (2.95, 0.40), (2.72, -0.2), (2.89, -0.2)]); p.poly(c, 0x202428, [(6.55, 0.30), (6.2, 0.30), (6.2, 0.25), (6.55, 0.25)])
    }
    for l in [true, false] { p.text(look.label, 0.42, 0x2b3034, left: l, z: 6.45, y: -0.02) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in
        if !low { for s in [-1.0, 1] { var q: [(Double, Double)] = []; for k in 0...30 { let x = 0.4 + Double(k) * 0.17; q.append((s * x, -0.7 + 0.8 * sin(x * 1.9))) }; p.poly(c, L, q + [(s * 5.5, -4.3), (s * 0.4, -4.3)]) } }
        for s in [-1.0, 1] {
            for x in [1.75, 2.6, 3.45, 4.2] { p.line(c, [(s * x, -4), (s * x, 2.2)], 0.012, 0x14181b, 0.3) }; p.line(c, [(s * 1.75, 0.9), (s * 5, -1.45)], 0.012, 0x14181b, 0.35)
            p.poly(c, O, [(s * 4.55, 0), (s * 5.3, 0), (s * 5.3, -4.3), (s * 4.55, -4.3)])
            c.saveGState(); c.translateBy(x: s * 3.0, y: -0.75); c.setStrokeColor(Plane.color(low ? N : 0x2b3034, 0.8)); c.setLineWidth(0.05); c.strokeEllipse(in: CGRect(x: -0.4, y: -0.4, width: 0.8, height: 0.8)); p.poly(c, low ? N : 0x2b3034, [(0, 0.3), (0.1, 0), (0.3, -0.18), (0, -0.08), (-0.3, -0.18), (-0.1, 0)]); c.restoreGState()
        } } }
    p.on(p.tail) { c in for s in [-1.0, 1] { p.poly(c, O, [(s * 2.6, -4), (s * 3.4, -4), (s * 3.4, -8), (s * 2.6, -8)]); p.line(c, [(s * 1.0, -6.3), (s * 3, -6.8)], 0.012, 0x14181b, 0.3) } }
    p.on(p.fin) { c in p.poly(c, O, [(-7.5, 1.75), (-3, 1.75), (-3, 2.25), (-7.5, 2.25)]); p.poly(c, N, [(-7.5, 1.63), (-3, 1.63), (-3, 1.70), (-7.5, 1.70)]); p.poly(c, K, [(-7.5, 2.45), (-3, 2.45), (-3, 3), (-7.5, 3)]) }

    p.body(p["airframe"][matt], [.init(8.25, 0.03, 0.03, -0.12), .init(7.9, 0.13, 0.13, -0.11), .init(7.0, 0.33, 0.31, -0.07), .init(5.8, 0.50, 0.49, -0.01, e: 2.1), .init(4.6, 0.62, 0.62, 0.02, e: 2.3), .init(3.2, 0.74, 0.74, 0.03, e: 2.6), .init(1.4, 0.95, 0.77, 0.02, e: 3), .init(-1, 1.12, 0.74, 0, e: 3.2), .init(-3.6, 1.14, 0.70, 0, e: 3.2), .init(-5.2, 1.08, 0.60, 0, e: 3), .init(-6.3, 1.0, 0.50, 0, e: 2.8)], step: 0.2)
    p.tube(p["airframe"][steel], V3(0, -0.12, 8.2), V3(0, -0.12, 8.75), 0.018, 0.008)
    for s in [-1.0, 1] { let a = p["airframe"], x = 1.12 * s
        p.body(a[matt], [.init(3.0, 0.34, 0.42, -0.16, x: x, e: 4), .init(1.6, 0.42, 0.50, -0.14, x: x, e: 4), .init(-1, 0.46, 0.52, -0.12, x: x, e: 3.6), .init(-3.4, 0.40, 0.44, -0.06, x: x * 0.95, e: 3), .init(-5.2, 0.24, 0.30, 0, x: x * 0.85, e: 2.4)], sides: 40, caps: (false, true))
        p.body(a[matt], [.init(3.0, 0.34, 0.42, -0.16, x: x, e: 4), .init(2.96, 0.31, 0.39, -0.16, x: x, e: 4)], sides: 40, step: 0.1, caps: (false, false), out: false)
        p.body(a[black], [.init(2.96, 0.31, 0.39, -0.16, x: x, e: 4), .init(1.4, 0.28, 0.34, -0.14, x: x, e: 3)], sides: 40, caps: (false, true), out: false)
        p.spun(a[burnt], V3(0.5 * s, 0, 0), [(-5.9, 0.56), (-6.4, 0.545), (-6.9, 0.50), (-7.35, 0.43), (-7.35, 0.41), (-6.9, 0.44), (-6.2, 0.36)], sides: 40); p.spun(a[black], V3(0.5 * s, 0, 0), [(-6.2, 0.37), (-6.15, 0)], sides: 32)
        for (far, wide, m) in [(3.2, 0.36, flame), (1.9, 0.24, core)] { p.loft(p["flame"][m], (0...12).map { i in let f = Double(i) / 12, r = wide * (1 - f * f) * (1 + 0.25 * sin(f * 9)) + 0.01; return (0...24).map { k in let q = Double(k) / 24 * 2 * .pi; return Corner(p: V3(0.5 * s + cos(q) * r, sin(q) * r, -7.1 - f * far), uv: V2(f, 0)) } }, caps: (false, false), wrap: false) }
        for k in 0..<20 { let q = Double(k) / 20 * 2 * .pi; p.tube(a[dark], V3(0.5 * s + cos(q) * 0.552, sin(q) * 0.552, -6.35), V3(0.5 * s + cos(q) * 0.433, sin(q) * 0.433, -7.34), 0.010, sides: 5) } // nozzle petals
        p.wing("airframe", matt, [.init(0.3, -2.9, 3.3, 0, 0.05), .init(2.65, -5.15, 1.5, 0, 0.04)], .fin, base: V3(0.98 * s, 0.35, 0), out: normalize(V3(0.36 * s, 1, 0)), up: normalize(V3(1, -0.36 * s, 0)), camber: 0, flaps: [.init(node: "rudder" + (s > 0 ? "L" : "R"), from: 0.75, to: 2.0, at: 0.70, drive: "rudder", factor: 24)], round: 0.08)
        p.wing("stab" + (s > 0 ? "L" : "R"), matt, [.init(0.95, -4.75, 2.3, 0, 0.045), .init(3.15, -6.45, 1.15, -0.06, 0.04)], .tail, out: V3(s, 0, 0), camber: 0, round: 0.08); p.turn("stab" + (s > 0 ? "L" : "R"), "elevator", 15, 0, V3(0, 0, -6.0), V3(1, 0, 0)); p.turn("stab" + (s > 0 ? "L" : "R"), "aileron", -7 * s, 0, V3(0, 0, -6.0), V3(1, 0, 0))
        p.spun(a[white], V3(5.08 * s, 0.02, 0), [(1.15, 0), (1.05, 0.045), (0.85, 0.065), (-1.75, 0.065), (-1.75, 0)], sides: 16); p.spun(a[dark], V3(5.08 * s, 0.02, 0), [(1.18, 0), (1.12, 0.032), (1.02, 0.052)], sides: 16) // wingtip missiles
        for q in 0..<4 { let g = Double(q) * 90 * rad + 0.78, d = V3(cos(g), sin(g), 0); for (z, l) in [(0.75, 0.16), (-1.45, 0.24)] { let c = V3(5.08 * s, 0.02, z); a[dark].t += [Corner(p: c + d * 0.05), Corner(p: c + d * (0.05 + l) - V3(0, 0, 0.12)), Corner(p: c + d * 0.05 - V3(0, 0, 0.28)), Corner(p: c + d * 0.05 - V3(0, 0, 0.28)), Corner(p: c + d * (0.05 + l) - V3(0, 0, 0.12)), Corner(p: c + d * (0.05 + l) - V3(0, 0, 0.28))] } }
        p.wheel(p["gear" + (s > 0 ? "L" : "R")], V3(1.42 * s, -1.79, -1.3), 0.36, 0.26); let g = p["gear" + (s > 0 ? "L" : "R")]
        p.tube(g[white], V3(1.05 * s, -0.5, -1.0), V3(1.2 * s, -1.2, -1.2), 0.085); p.tube(g[steel], V3(1.2 * s, -1.2, -1.2), V3(1.25 * s, -1.75, -1.3), 0.055); p.tube(g[white], V3(1.2 * s, -1.79, -1.3), V3(1.5 * s, -1.79, -1.3), 0.05); p.tube(g[white], V3(0.75 * s, -0.55, -0.6), V3(1.18 * s, -1.15, -1.15), 0.04)
        p.turn("gear" + (s > 0 ? "L" : "R"), "gear", 88, -88, V3(1.05 * s, -0.5, -1.0), V3(1, 0, 0))
    }
    p.pair("airframe", matt, [.init(0.6, 5.0, 8.5, 0.20, 0.018), .init(1.0, 3.9, 7.4, 0.16, 0.02), .init(1.45, 2.45, 5.95, 0.12, 0.03), .init(1.75, 1.65, 5.15, 0.10, 0.04), .init(5.02, -0.95, 2.25, 0.02, 0.045)], .wing, camber: 0.008, flaps: [("flap", 1.8, 3.4, 0.76, "flaps", -32, -32), ("aileron", 3.45, 4.75, 0.74, "aileron", -20, 20)], round: 0.03)
    let can: [Plane.St] = [.init(6.0, 0.05, 0.04, 0.44), .init(5.4, 0.28, 0.27, 0.47), .init(4.6, 0.41, 0.47, 0.52), .init(3.9, 0.44, 0.55, 0.54), .init(3.1, 0.38, 0.46, 0.55), .init(2.2, 0.20, 0.22, 0.60), .init(1.6, 0.06, 0.08, 0.68)]
    p.body(p["canopy"][glass], can, sides: 48, step: 0.12); p.hoop(p["canopy"][dark], can, z: 4.95, r: 0.022, above: 0.5, lean: -0.25); p.hoop(p["canopy"][dark], can, z: 2.95, r: 0.02, above: 0.5)
    p.pilot(V3(0, 0.88, 3.95), helmet: white); p.body(p["pilot"][black], [.init(5.0, 0.22, 0.10, 0.58), .init(4.6, 0.33, 0.13, 0.58), .init(4.58, 0.02, 0.02, 0.58)], sides: 24)
    let g = p["gearN"]; for s in [-1.0, 1] { p.wheel(g, V3(0.16 * s, -1.87, 4.72), 0.27, 0.13) }; p.tube(g[white], V3(0, -0.5, 4.55), V3(0, -1.35, 4.66), 0.07); p.tube(g[steel], V3(0, -1.35, 4.66), V3(0, -1.87, 4.72), 0.045); p.tube(g[white], V3(-0.2, -1.87, 4.72), V3(0.2, -1.87, 4.72), 0.04); p.tube(g[white], V3(0, -0.5, 5.2), V3(0, -1.2, 4.64), 0.035)
    p.turn("gearN", "gear", -95, 95, V3(0, -0.5, 4.55), V3(1, 0, 0))
    try p.save(dir)
}

// ---- Albatross: twin-engine airliner --------------------------------------------------------
for look in [Look(name: "airliner", label: "SKYBOUND")] {
    let O = look.main, N = look.second, orange = mat("orange", O, 0.1, 0.35), navy = mat("navy", N, 0.15, 0.3)
    let p = Plane(look.name, z: (-19, 19.1), around: 12.25, wing: (16.8, -5.4, 7.6), tail: (6.4, -18.8, -12.8), fin: (-18.9, -7.0, 0, 7.9))
    p.fill(p.hull, 0xf1f3f3); p.fill(p.top, 0xa9b1b7); p.fill(p.under, 0xb6bdc2); p.fill(p.tail, 0xb4bbc0); p.fill(p.fin, O)
    p.sides { c in
        p.poly(c, 0xaab3ba, [(20, -4), (20, -1.75), (14, -1.35), (-9, -1.35), (-19, -0.6), (-19, -4)])
        p.poly(c, O, [(-8.2, 4), (-11.6, -0.7), (-13.2, -4), (-20, -4), (-20, 4)]); p.poly(c, N, [(-7.6, 4), (-11.0, -0.7), (-12.5, -4), (-13.0, -4), (-11.45, -0.7), (-8.05, 4)])
        p.poly(c, N, [(14, -1.24), (-10.65, -1.24), (-10.75, -1.36), (14, -1.36)])
        for z in stride(from: 15.0, through: -12.0, by: -2.7) { p.line(c, [(z, -3.2), (z, 3.2)], 0.02, 0x20262b, 0.16) }
        let doors = [14.0, -11.6], w: Set<Int> = [21, 22]
        for (i, z) in stride(from: 12.75, through: -10.6, by: -0.533).enumerated() { if !w.contains(i) { p.pane(c, CGPath(roundedRect: CGRect(x: z - 0.115, y: 0.33, width: 0.23, height: 0.34), cornerWidth: 0.1, cornerHeight: 0.1, transform: nil)) } }
        for d in doors { c.setStrokeColor(Plane.color(0x30383e, 0.75)); c.setLineWidth(0.035); c.addPath(CGPath(roundedRect: CGRect(x: d - 0.42, y: -0.62, width: 0.84, height: 1.85), cornerWidth: 0.14, cornerHeight: 0.14, transform: nil)); c.strokePath(); p.pane(c, CGPath(roundedRect: CGRect(x: d - 0.09, y: 0.52, width: 0.18, height: 0.24), cornerWidth: 0.07, cornerHeight: 0.07, transform: nil)) }
        for z in [1.45, 0.92] { c.setStrokeColor(Plane.color(0x30383e, 0.7)); c.setLineWidth(0.03); c.addPath(CGPath(roundedRect: CGRect(x: z - 0.25, y: 0.02, width: 0.44, height: 0.88), cornerWidth: 0.1, cornerHeight: 0.1, transform: nil)); c.strokePath() } // exits over the wing
        for z in [9.0, -5.5] { c.setStrokeColor(Plane.color(0x30383e, 0.5)); c.setLineWidth(0.03); c.stroke(CGRect(x: z - 0.9, y: -2.6, width: 1.8, height: 1.25)) }
        // cockpit windows
        for q in [[(17.70, 2.86), (17.36, 1.44), (16.80, 1.92), (16.95, 2.86)], [(17.24, 1.30), (16.58, 0.80), (16.32, 1.48), (16.70, 1.80)], [(16.46, 0.76), (15.88, 0.66), (15.80, 1.14), (16.22, 1.40)]] as [[(Double, Double)]] {
            let path = CGMutablePath(); path.addLines(between: q.map { CGPoint(x: $0.0, y: $0.1) }); path.closeSubpath(); c.setStrokeColor(Plane.color(0x2a3036)); c.setLineWidth(0.12); c.setLineJoin(.round); c.addPath(path); c.strokePath(); p.pane(c, path) }
    }
    for l in [true, false] { p.text(look.label, 1.15, N, left: l, z: 6.6, y: 1.72, slant: 0.15) }
    for ch in [p.top, p.under] { p.on(ch) { c in for s in [-1.0, 1] {
        p.poly(c, O, [(s * 15.75, 8), (s * 17, 8), (s * 17, -6), (s * 15.75, -6)])
        p.line(c, [(s * 2, 5.2), (s * 6, 2.45), (s * 15.6, -3.1)], 0.03, 0x20262b, 0.35); p.line(c, [(s * 2, 5.95), (s * 6, 3.0), (s * 15.7, -2.95)], 0.14, 0xdfe4e6, 0.9)
        for x in stride(from: 3.2, through: 15, by: 1.7) { p.line(c, [(s * x, -6), (s * x, 6)], 0.02, 0x20262b, 0.18) }
        if ch.r == p.top.r { for k in 0..<3 { let x = 6.9 + Double(k) * 1.5; p.line(c, [(s * x, 0.35 - (x - 6) * 0.42), (s * (x + 1.4), 0.35 - (x - 4.6) * 0.42)], 0.03, 0x20262b, 0.5) } } } } }
    p.on(p.fin) { c in p.poly(c, N, [(-19, 0), (-19, 2.9), (-9, 6.6), (-9, 5.6), (-16, 0)]); p.poly(c, W, [(-19, 3.15), (-9, 6.85), (-9, 7.1), (-19, 3.4)]) }

    let a = p["airframe"]
    p.body(a[paint], [.init(19.0, 0.05, 0.05, -0.62), .init(18.85, 0.36, 0.33, -0.60), .init(18.4, 0.72, 0.66, -0.52), .init(17.6, 1.12, 1.06, -0.36), .init(16.6, 1.50, 1.50, -0.18), .init(15.2, 1.80, 1.86, -0.03), .init(13.4, 1.95, 1.98, 0), .init(-6, 1.95, 1.98, 0), .init(-9.5, 1.78, 1.78, 0.18), .init(-13, 1.28, 1.36, 0.55), .init(-16.4, 0.66, 0.78, 0.94), .init(-18.6, 0.26, 0.32, 1.18), .init(-18.95, 0.16, 0.20, 1.2)], sides: 64, step: 0.35)
    p.spun(a[burnt], V3(0, 1.2, -18.9), [(0, 0.17), (-0.18, 0.14), (-0.18, 0.11), (0.05, 0.10), (0.05, 0)], sides: 20)
    p.body(a[grey], [.init(7.6, 0.3, 0.1, -1.75, e: 2.4), .init(6.4, 1.75, 0.55, -1.62, e: 2.8), .init(3, 2.05, 0.70, -1.55, e: 3), .init(-1.5, 2.05, 0.70, -1.55, e: 3), .init(-3.6, 1.5, 0.45, -1.6, e: 2.6), .init(-4.8, 0.2, 0.08, -1.8, e: 2.2)], sides: 40, step: 0.4) // belly fairing
    p.pair("airframe", paint, [.init(1.0, 6.7, 8.1, -1.10, 0.13), .init(1.9, 6.05, 7.3, -1.03, 0.13), .init(6.0, 3.05, 4.25, -0.62, 0.115), .init(15.3, -2.85, 1.85, 0.28, 0.10), .init(15.75, -3.1, 1.7, 0.38, 0.09), .init(16.05, -3.35, 1.55, 0.62, 0.085), .init(16.25, -3.65, 1.35, 1.05, 0.08), .init(16.55, -4.4, 0.75, 2.45, 0.07)], .wing, camber: 0.012, flaps: [("flapA", 2.3, 5.9, 0.78, "flaps", -34, -34), ("flapB", 6.0, 11.4, 0.74, "flaps", -32, -32), ("aileron", 11.6, 15.1, 0.73, "aileron", -18, 18)], round: 0.06)
    p.pair("airframe", paint, [.init(0.3, -13.5, 3.9, 0.98, 0.1), .init(6.2, -17.0, 1.55, 1.48, 0.09)], .tail, camber: 0, flaps: [("elevator", 0.95, 6.0, 0.70, "elevator", 20, 20)], round: 0.12)
    p.wing("airframe", paint, [.init(1.2, -8.2, 9.0, 0, 0.03), .init(1.95, -10.4, 7.0, 0, 0.08), .init(2.9, -11.9, 5.7, 0, 0.1), .init(7.7, -15.9, 2.5, 0, 0.095)], .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder", from: 2.2, to: 7.4, at: 0.70, drive: "rudder", factor: 22)], round: 0.12)
    for s in [-1.0, 1] { let c = V3(5.4 * s, -1.82, 0)
        p.spun(a[navy], c, [(6.52, 1.10), (5.9, 1.17), (4.8, 1.17), (3.6, 1.04), (2.9, 0.90), (2.9, 0.86), (3.8, 0.9)], sides: 48); p.spun(a[steel], c, [(6.52, 1.10), (6.66, 1.04), (6.70, 0.98), (6.64, 0.92), (6.45, 0.895)], sides: 48); p.spun(a[grey], c, [(6.45, 0.895), (6.0, 0.91), (5.55, 0.93)], sides: 48, out: false)
        p.spun(a[orange], c, [(3.72, 1.062), (3.4, 1.005)], sides: 48); p.spun(a[black], c, [(5.5, 0.93), (5.5, 0)], sides: 40); p.spun(a[dark], c, [(3.8, 0.9), (3.8, 0.55)], sides: 40)
        p.spun(a[burnt], c, [(3.9, 0.62), (2.9, 0.60), (2.0, 0.42), (2.0, 0.39), (2.3, 0.36)], sides: 36); p.spun(a[steel], c, [(2.3, 0.36), (2.1, 0.30), (1.45, 0.02)], sides: 28)
        let f = p["fan" + (s > 0 ? "L" : "R")]; p.turn("fan" + (s > 0 ? "L" : "R"), "spin", 40, 0, c, V3(0, 0, 1)); p.spun(f[grey], c, [(5.5, 0.27), (5.75, 0.24), (6.0, 0.13), (6.1, 0)], sides: 28)
        f[white].t += [Corner(p: c + V3(0.02, 0.19, 5.90)), Corner(p: c + V3(0.10, 0.08, 6.045)), Corner(p: c + V3(-0.03, 0.12, 6.02))]
        for k in 0..<22 { let q = Double(k) / 22 * 2 * .pi, d = V3(sin(q), cos(q), 0), e = V3(cos(q), -sin(q), 0); func b(_ r: Double, _ w: Double, _ tw: Double) -> (V3, V3) { let v = e * (cos(tw) * w) + V3(0, 0, sin(tw) * w), m = c + d * r + V3(0, 0, 5.66); return (m - v, m + v) }
            let r = [b(0.22, 0.05, 1.0), b(0.55, 0.085, 0.75), b(0.9, 0.11, 0.5)]; for i in 0..<2 { p.quad(f[steel], Corner(p: r[i].0), Corner(p: r[i].1), Corner(p: r[i + 1].1), Corner(p: r[i + 1].0)) } }
        p.loft(a[white], [(-0.72, 5.6, 1.7, 0.10), (-0.05, 4.7, -0.2, 0.17), (0.60, 3.4, 0.2, 0.17)].map { (y, z0, z1, w) in (0..<20).map { k in let t = Double(k) / 20 * 2 * .pi, zc = (z0 + z1) / 2, h = (z0 - z1) / 2; return Corner(p: V3(c.x + sin(t) * w, c.y + 0.55 + y, zc + cos(t) * h)) } }) // pylon
        for (x, z, y, l) in [(3.9, -0.6, -1.02, 2.4), (7.6, -1.1, -0.66, 2.1), (9.9, -2.3, -0.43, 1.8)] { p.body(a[grey], [.init(z + l * 0.55, 0.02, 0.02, y, x: x * s), .init(z + l * 0.2, 0.11, 0.17, y - 0.04, x: x * s), .init(z - l * 0.25, 0.09, 0.13, y - 0.05, x: x * s), .init(z - l * 0.6, 0.015, 0.02, y - 0.02, x: x * s)], sides: 16, step: 0.25) } // flap tracks
        let n = "gear" + (s > 0 ? "L" : "R"), g = p[n]; for q in [2.28, 3.12] { p.wheel(g, V3(q * s, -3.13, -0.6), 0.56, 0.36) }
        p.tube(g[white], V3(2.7 * s, -0.9, -0.6), V3(2.7 * s, -2.3, -0.6), 0.16); p.tube(g[steel], V3(2.7 * s, -2.3, -0.6), V3(2.7 * s, -3.13, -0.6), 0.10); p.tube(g[white], V3(2.2 * s, -3.13, -0.6), V3(3.2 * s, -3.13, -0.6), 0.09); p.tube(g[white], V3(1.5 * s, -1.2, -0.6), V3(2.65 * s, -2.1, -0.6), 0.07); p.tube(g[white], V3(2.7 * s, -1.1, 0.5), V3(2.7 * s, -2.1, -0.5), 0.06)
        p.turn(n, "gear", 86 * s, -86 * s, V3(2.7 * s, -0.95, -0.6), V3(0, 0, 1))
    }
    p.loft(a[white], [(1.95, 0.0), (2.28, -0.18)].map { y, z in (0..<12).map { k in let t = Double(k) / 12 * 2 * .pi; return Corner(p: V3(sin(t) * 0.02, y, 9 + z + cos(t) * 0.2)) } }); p.spun(a[orange], V3(0, 1.97, 3), axis: V3(0, 1, 0), [(0, 0.1), (0.1, 0.08), (0.14, 0)], sides: 16)
    let g = p["gearN"]; for s in [-1.0, 1] { p.wheel(g, V3(0.25 * s, -3.32, 13.7), 0.38, 0.22) }; p.tube(g[white], V3(0, -1.6, 13.55), V3(0, -2.6, 13.65), 0.11); p.tube(g[steel], V3(0, -2.6, 13.65), V3(0, -3.32, 13.7), 0.07); p.tube(g[white], V3(-0.3, -3.32, 13.7), V3(0.3, -3.32, 13.7), 0.06); p.tube(g[white], V3(0, -1.6, 14.5), V3(0, -2.5, 13.68), 0.05)
    p.turn("gearN", "gear", -95, 95, V3(0, -1.6, 13.55), V3(1, 0, 0))
    try p.save(dir)
}

// ---- Needletail: hypersonic dart, a little SR-71 and a little X-15 --------------------------
// The second one is the endless jet: the same shape in white and violet.
for (name, B, S, T, low, accent, number, pale) in [("hyper", 0x24282e, 0x2d3239, 0x3a4048, 0x1d2025, O, "71", 0xc9cdd0), ("endless", 0xe4e6ec, 0xc9cdd8, 0x8f96a8, 0xb9bdc9, 0x7a3cf0, "\u{221E}", 0x4a1fb0)] {
    let O = accent, p = Plane(name, z: (-12.6, 15.6), around: 6.4, wing: (8.4, -11.6, 9.0), tail: (1, 0, 1), fin: (-10.6, -4.4, 0, 3.0))
    p.fill(p.hull, B); p.fill(p.top, B); p.fill(p.under, low); p.fill(p.tail, B); p.fill(p.fin, B)
    p.sides { c in
        p.poly(c, 0x15181b, [(15.8, 2), (15.8, -2), (13.9, -2), (13.5, 2)]); p.poly(c, 0x121417, [(13.2, 1.6), (13.0, 0.75), (11.0, 0.62), (10.6, 1.6)]) // nose and anti-glare
        for z in [12.2, 10.9, 8.6, 6.4, 4.6, 2.6, 0.6, -1.4, -3.4, -5.4, -7.4, -9.4, -11] { p.line(c, [(z, -1.6), (z, 1.6)], 0.016, 0x0b0d0f, 0.55) }
        p.line(c, [(12.6, 0.16), (-11, 0.22)], 0.014, 0x0b0d0f, 0.5); p.line(c, [(8.4, -0.5), (6.6, -0.5), (6.6, -0.18), (8.4, -0.18), (8.4, -0.5)], 0.014, 0x0b0d0f, 0.6)
        p.poly(c, O, [(12.9, 0.10), (-3.0, 0.10), (-3.6, 0.20), (12.7, 0.20)]); p.poly(c, O, [(5.3, 1.6), (4.95, 1.6), (4.45, 0.2), (4.8, 0.2)]) // the orange line along the chine
        for k in 0..<7 { let z = 1.9 - Double(k) * 0.36; p.poly(c, T, [(z, 0.36), (z - 0.2, 0.36), (z - 0.3, 0.62), (z - 0.1, 0.62)]) }
    }
    for l in [true, false] { p.text(number, 0.46, pale, left: l, z: 3.35, y: 0.52); p.text("SKYBOUND", 0.34, name == "hyper" ? 0xa9aeb2 : pale, left: l, z: 6.4, y: 0.44) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for s in [-1.0, 1] {
        for k in 0..<13 { let z = 5.5 - Double(k) * 1.25; p.line(c, [(s * 0.9, z), (s * 8.4, z - 4.6)], 0.016, 0x0b0d0f, 0.5) }
        for x in [1.9, 2.9, 5.5, 6.6, 7.6] { p.line(c, [(s * x, -11.5), (s * x, 6)], 0.014, 0x0b0d0f, 0.45) }
        p.poly(c, S, [(s * 1.3, 5.0), (s * 1.9, 3.2), (s * 1.9, -9.8), (s * 1.3, -9.8)]); p.line(c, [(s * 1.7, 4.4), (s * 7.9, -6.5)], 0.05, O, 0.9)
        p.poly(c, O, [(s * 7.75, 0), (s * 8.5, 0), (s * 8.5, -12), (s * 7.75, -12)])
        if !low { c.saveGState(); c.translateBy(x: s * 6.05, y: -7.4); c.setStrokeColor(Plane.color(0xa9aeb2, 0.8)); c.setLineWidth(0.06); c.strokeEllipse(in: CGRect(x: -0.55, y: -0.55, width: 1.1, height: 1.1)); p.poly(c, 0xa9aeb2, [(0, 0.42), (0.14, 0), (0.42, -0.25), (0, -0.11), (-0.42, -0.25), (-0.14, 0)]); c.restoreGState() }
    } } }
    p.on(p.fin) { c in p.poly(c, O, [(-11, 1.95), (-4, 1.95), (-4, 2.4), (-11, 2.4)]); p.poly(c, 0xc9cdd0, [(-11, 1.80), (-4, 1.80), (-4, 1.87), (-11, 1.87)]); for z in [-6.2, -7.6] { p.line(c, [(z, 0), (z - 0.9, 3)], 0.014, 0x0b0d0f, 0.5) } }

    let a = p["airframe"] // flat and sharp-edged along the sides, deep in the middle
    p.body(a[matt], [.init(15.4, 0.03, 0.03, -0.05), .init(14.6, 0.24, 0.17, -0.04), .init(13.2, 0.55, 0.36, -0.02, e: 1.75), .init(11.4, 0.88, 0.55, 0, e: 1.6), .init(9.6, 1.14, 0.69, 0.02, e: 1.55), .init(7.4, 1.36, 0.80, 0.03, e: 1.55), .init(4.6, 1.56, 0.88, 0.02, e: 1.6), .init(1, 1.62, 0.88, 0, e: 1.7), .init(-4, 1.50, 0.80, 0, e: 1.7), .init(-8, 1.12, 0.60, 0, e: 1.7), .init(-11, 0.55, 0.32, 0.02, e: 1.8), .init(-12.5, 0.06, 0.06, 0.04)], sides: 64, step: 0.25)
    p.tube(a[steel], V3(0, -0.05, 15.3), V3(0, -0.05, 16.3), 0.022, 0.008)
    p.loft(a[matt], [(0.55, 0.0), (1.0, -0.7), (1.35, -1.3)].map { y, back in (0..<20).map { k in let t = Double(k) / 20 * 2 * .pi, l = 3.0 - (y - 0.55) * 1.6; return Corner(p: V3(sin(t) * 0.07, y, -9.0 + back + cos(t) * l * 0.5), uv: p.hull.uv(V2(-9, 0.5))) } }) // spine fin
    for s in [-1.0, 1] { let x = 4.2 * s, c = V3(x, 0.02, 0)
        p.spun(a[dark], c, [(1.9, 0.80), (1.2, 0.93), (-1.5, 1.02), (-5.0, 1.02), (-7.4, 0.94)], sides: 48); p.spun(a[steel], c, [(1.9, 0.80), (1.94, 0.765), (1.8, 0.73)], sides: 48); p.spun(a[black], c, [(1.8, 0.73), (0.4, 0.62), (0.4, 0)], sides: 40, out: false)
        p.spun(a[dark], c, [(3.35, 0), (3.2, 0.035), (1.9, 0.37), (0.9, 0.52), (0.4, 0.5)], sides: 40); p.spun(a[orange], c, [(-6.6, 0.972), (-6.95, 0.965), (-6.95, 0.94)], sides: 48) // spike, and a band
        p.spun(a[burnt], c, [(-7.4, 0.94), (-8.4, 0.90), (-9.5, 0.80), (-10.3, 0.70), (-10.3, 0.67), (-9.4, 0.74), (-8.6, 0.6)], sides: 48); p.spun(a[black], c, [(-8.6, 0.61), (-8.55, 0)], sides: 36)
        for k in 0..<26 { let q = Double(k) / 26 * 2 * .pi; p.tube(a[dark], V3(x + cos(q) * 0.905, 0.02 + sin(q) * 0.905, -8.4), V3(x + cos(q) * 0.705, 0.02 + sin(q) * 0.705, -10.28), 0.014, sides: 5) }
        for (far, wide, m) in [(6.4, 0.62, flame), (3.9, 0.42, core)] { p.loft(p["flame"][m], (0...16).map { i in let f = Double(i) / 16, r = wide * (1 - f * f) * (1 + 0.28 * sin(f * 15)) + 0.012; return (0...24).map { k in let q = Double(k) / 24 * 2 * .pi; return Corner(p: V3(x + cos(q) * r, 0.02 + sin(q) * r, -10.0 - f * far), uv: V2(f, 0)) } }, caps: (false, false), wrap: false) }
        p.wing("airframe", matt, [.init(0, -4.9, 4.4, 0, 0.055), .init(2.7, -7.8, 2.0, 0, 0.045)], .fin, base: V3(x, 0.75, 0), out: normalize(V3(-0.27 * s, 1, 0)), up: normalize(V3(1, 0.27 * s, 0)), camber: 0, flaps: [.init(node: "rudder" + (s > 0 ? "L" : "R"), from: 0.5, to: 2.3, at: 0.62, drive: "rudder", factor: 22)], round: 0.1)
        let n = "gear" + (s > 0 ? "L" : "R"), g = p[n]; for q in [0.92, 1.36] { p.wheel(g, V3(q * s, -1.98, -1.9), 0.42, 0.26) }
        p.tube(g[white], V3(1.12 * s, -0.12, -1.7), V3(1.14 * s, -1.35, -1.85), 0.10); p.tube(g[steel], V3(1.14 * s, -1.35, -1.85), V3(1.14 * s, -1.98, -1.9), 0.065); p.tube(g[white], V3(0.85 * s, -1.98, -1.9), V3(1.42 * s, -1.98, -1.9), 0.055); p.tube(g[white], V3(1.1 * s, -0.2, -0.7), V3(1.13 * s, -1.25, -1.78), 0.045)
        p.turn(n, "gear", 88, -88, V3(1.12 * s, -0.12, -1.7), V3(1, 0, 0))
    }
    p.pair("airframe", matt, [.init(0.7, 9.0, 17.5, 0.02, 0.012), .init(1.3, 5.2, 14.2, 0.02, 0.022), .init(1.9, 2.6, 11.9, 0.02, 0.032), .init(4.2, -1.9, 7.9, 0.02, 0.045), .init(8.0, -7.2, 3.4, 0, 0.045)], .wing, camber: 0, flaps: [("flap", 1.75, 3.1, 0.86, "flaps", -28, -28), ("elevon", 5.3, 7.7, 0.72, "elevator", 16, 16)], round: 0.12)
    for (n, s) in [("elevonL", 1.0), ("elevonR", -1)] { var m = p[n].moves[0]; m["drive"] = "aileron"; m["factor"] = -14 * s; p[n].moves.append(m) }
    let can: [Plane.St] = [.init(11.5, 0.05, 0.04, 0.46), .init(10.8, 0.28, 0.27, 0.48), .init(9.9, 0.41, 0.47, 0.52), .init(9.1, 0.44, 0.55, 0.54), .init(8.2, 0.38, 0.46, 0.56), .init(7.0, 0.20, 0.22, 0.68), .init(6.0, 0.06, 0.08, 0.80)]
    p.body(p["canopy"][glass], can, sides: 48, step: 0.12); p.hoop(p["canopy"][dark], can, z: 10.2, r: 0.03, above: 0.5, lean: -0.25); p.hoop(p["canopy"][dark], can, z: 8.1, r: 0.03, above: 0.5)
    p.pilot(V3(0, 0.88, 9.15), helmet: orange); p.body(p["pilot"][black], [.init(10.3, 0.22, 0.10, 0.60), .init(9.8, 0.33, 0.13, 0.60), .init(9.78, 0.02, 0.02, 0.60)], sides: 24)
    let g = p["gearN"]; for s in [-1.0, 1] { p.wheel(g, V3(0.18 * s, -2.10, 8.1), 0.30, 0.15) }; p.tube(g[white], V3(0, -0.35, 7.9), V3(0, -1.45, 8.03), 0.08); p.tube(g[steel], V3(0, -1.45, 8.03), V3(0, -2.10, 8.1), 0.05); p.tube(g[white], V3(-0.22, -2.10, 8.1), V3(0.22, -2.10, 8.1), 0.045); p.tube(g[white], V3(0, -0.4, 8.7), V3(0, -1.35, 8.0), 0.04)
    p.turn("gearN", "gear", -95, 95, V3(0, -0.35, 7.9), V3(1, 0, 0))
    try p.save(dir)
}

// ================= Real aircraft, each with a shape of its own from its published size =================
// Stations are written as distance behind the nose, the way drawings give them; `nose` turns that into z.
final class Real {
    let p: Plane, nose: Double; var skin: [Plane.St] = []
    init(_ p: Plane, nose: Double) { self.p = p; self.nose = nose }
    func z(_ x: Double) -> Double { nose - x }
    /// x, half width, half height, middle, squareness
    func st(_ s: [(Double, Double, Double, Double, Double)]) -> [Plane.St] { s.map { Plane.St(nose - $0.0, $0.1, $0.2, $0.3, e: $0.4) } }
    func hull(_ s: [(Double, Double, Double, Double, Double)]) -> [Plane.St] { let q = st(s); skin = Plane.smooth(q, step: 0.05); return q }
    /// Where a point seen from the side (x behind the nose, y up) falls on the fuselage paint.
    func at(_ x: Double, _ y: Double) -> (Double, Double) {
        let q = z(x); var s = skin[0]; for k in skin { if abs(k.z - q) < abs(s.z - q) { s = k } }
        let k = (y - s.y) / (y > s.y ? s.h : s.h * s.low), d = min(1, pow(min(abs(k), 1), s.e / 2)); return (q, asin(d) * (k < 0 ? -1 : 1) / (2 * .pi) * p.around)
    }
    func path(_ q: [(Double, Double)], closed: Bool = true) -> [(Double, Double)] {
        var out: [(Double, Double)] = []; let n = closed ? q.count : q.count - 1
        for i in 0..<n { let a = q[i], b = q[(i + 1) % q.count]; for k in 0..<10 { let f = Double(k) / 10; out.append(at(a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)) } }
        if !closed { out.append(at(q.last!.0, q.last!.1)) }; return out
    }
    func poly(_ c: CGContext, _ hex: Int, _ q: [(Double, Double)]) { p.poly(c, hex, path(q)) }
    func line(_ c: CGContext, _ q: [(Double, Double)], _ w: Double, _ hex: Int = 0x101418, _ a: Double = 0.3) { p.line(c, path(q, closed: false), w, hex, a) }
    /// A window: see-through, in a frame.
    func pane(_ c: CGContext, _ q: [(Double, Double)], frame: Double, _ hex: Int = 0x2a3036) {
        let g = CGMutablePath(); g.addLines(between: path(q).map { CGPoint(x: $0.0, y: $0.1) }); g.closeSubpath()
        if frame > 0 { c.setStrokeColor(Plane.color(hex)); c.setLineWidth(frame); c.setLineJoin(.round); c.addPath(g); c.strokePath() }; p.pane(c, g)
    }
    func box(_ c: CGContext, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ line: Double, _ r: Double, _ a: Double = 0.7) { let q = at(x, y); c.setStrokeColor(Plane.color(0x30383e, a)); c.setLineWidth(line); c.addPath(CGPath(roundedRect: CGRect(x: q.0 - w / 2, y: q.1 - h / 2, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)); c.strokePath() }
    func sec(_ s: Double, _ x: Double, _ chord: Double, _ up: Double, _ t: Double) -> Plane.Sec { Plane.Sec(s, nose - x, chord, up, t) }
    /// A leg with its wheels. The wheels hang from `axle`.
    func leg(_ n: Node, top: V3, axle: V3, r: Double, wheels: [V3], _ wr: Double, _ ww: Double, brace: V3? = nil) {
        let mid = top + (axle - top) * 0.58; p.tube(n[white], top, mid, r); p.tube(n[steel], mid, axle, r * 0.64)
        for w in wheels { p.wheel(n, w, wr, ww); if length(w - axle) > 0.01 { p.tube(n[white], axle, w, r * 0.55) } }; if let b = brace { p.tube(n[white], b, top + (axle - top) * 0.52, r * 0.45) }
    }
    /// Three-bladed propeller with its spinner and blur. `at` is the middle of the hub.
    func propeller(at z0: Double, r: Double, blades: Int = 3, spinner: (Double, Double), tip: Mat, cone: Mat, chord: Double) {
        let C = V3(0, 0, z0), (sr, sl) = spinner; for n in ["prop", "blades"] { p.turn(n, "spin", 57.29578, 0, C, V3(0, 0, 1)) }
        p.spun(p["prop"][cone], C, [(-0.09, 0), (-0.09, sr), (0, sr * 0.985), (sl * 0.35, sr * 0.86), (sl * 0.65, sr * 0.6), (sl * 0.88, sr * 0.3), (sl, 0)], sides: 32)
        for b in 0..<blades { let a = Double(b) * 360 / Double(blades) * rad, D = V3(sin(a), cos(a), 0), E = V3(cos(a), -sin(a), 0)
            func blade(_ f: Double, _ c: Double, _ t: Double) -> Plane.Loop { let q = f * r, tw = atan(0.42 / max(q, 0.2)), f = E * cos(tw) + V3(0, 0, sin(tw)), n = E * -sin(tw) + V3(0, 0, cos(tw)); return (0..<16).map { k in let g = Double(k) / 16 * 2 * .pi; return Corner(p: C + D * q + f * (cos(g) * c * chord / 2) + n * (sin(g) * t / 2)) } }
            p.loft(p["blades"][dark], [blade(0.14, 0.5, 0.07), blade(0.3, 0.8, 0.05), blade(0.52, 1, 0.03), blade(0.76, 0.93, 0.02), blade(0.9, 0.74, 0.014)]); p.loft(p["blades"][tip], [blade(0.9, 0.74, 0.014), blade(0.97, 0.55, 0.011), blade(1, 0.28, 0.008)]) }
        p.spun(p["disc"][disc], C, [(0, sr * 0.8), (0, r)], sides: 48)
    }
    func fire(_ c: V3, wide: Double, far: Double, flat: Double = 1) {
        for (l, w, m) in [(far, wide, flame), (far * 0.6, wide * 0.67, core)] { p.loft(p["flame"][m], (0...14).map { i in let f = Double(i) / 14, r = w * (1 - f * f) * (1 + 0.26 * sin(f * 12)) + 0.01; return (0...24).map { k in let q = Double(k) / 24 * 2 * .pi; return Corner(p: c + V3(cos(q) * r, sin(q) * r * flat, -f * l), uv: V2(f, 0)) } }, caps: (false, false), wrap: false) }
    }
}

// ---- Extra 300L: 6.95 m long, 8.0 m across. Two seats in line under one bubble, flown from the back one ----
func extra300() throws {
    let R = 0xc4161c, K = 0x16181c, Y = 0xf4d21f, red = mat("orange", R, 0.1, 0.32), yellow = mat("white", Y, 0.1, 0.32)
    let p = Plane("extra", z: (-4.5, 2.6), around: 2.9, wing: (4.05, -1.45, 0.65), tail: (1.65, -4.5, -3.1), fin: (-4.5, -2.7, 0, 1.45)), q = Real(p, nose: 2.5), a = p["airframe"]
    let s = q.hull([(0.42, 0.24, 0.24, 0, 2.1), (0.46, 0.36, 0.35, 0, 2.2), (0.6, 0.43, 0.42, -0.01, 2.4), (1.0, 0.465, 0.47, -0.02, 2.5), (1.6, 0.455, 0.50, -0.02, 2.5), (2.3, 0.42, 0.50, -0.01, 2.4), (3.1, 0.40, 0.50, 0, 2.4), (3.9, 0.36, 0.46, 0.03, 2.4), (4.8, 0.265, 0.36, 0.08, 2.3), (5.8, 0.145, 0.24, 0.12, 2.2), (6.5, 0.06, 0.16, 0.14, 2), (6.74, 0.025, 0.12, 0.15, 2)])
    p.fill(p.hull, Y); p.fill(p.top, Y); p.fill(p.under, Y); p.fill(p.tail, Y); p.fill(p.fin, R)
    p.sides { c in
        q.poly(c, R, [(0.3, 0.6), (0.3, -0.7), (1.5, -0.7), (2.2, -0.28), (3.6, -0.06), (6.9, 0.10), (6.9, 0.6), (5.2, 0.6), (4.4, 0.22), (3.2, 0.13), (2.2, 0.20), (1.7, 0.6)])
        q.poly(c, K, [(1.5, -0.7), (1.62, -0.7), (2.3, -0.34), (3.65, -0.12), (6.9, 0.05), (6.9, 0.10), (3.6, -0.06), (2.2, -0.28)])
        q.poly(c, K, [(1.45, 0.6), (1.95, 0.6), (2.2, 0.42), (1.75, 0.40)]) // anti-glare in front of the canopy
        c.setFillColor(Plane.color(0x1f2327)); p.poly(c, 0x1f2327, [(q.z(2.25), 0.8), (q.z(2.35), 0.60), (q.z(4.5), 0.60), (q.z(4.7), 0.8)])
        for x in [1.62, 2.2, 4.75, 5.6] { q.line(c, [(x, -0.6), (x, 0.6)], 0.007) }; q.line(c, [(0.5, 0.02), (1.62, 0.02)], 0.007)
        for k in 0..<5 { q.line(c, [(1.25, -0.10 - Double(k) * 0.045), (1.5, -0.10 - Double(k) * 0.045)], 0.018, 0x15181b, 0.85) }
        for k in 0..<7 { let g = q.at(0.62 + Double(k) * 0.15, 0.045); c.setFillColor(Plane.color(0x202428, 0.7)); c.fillEllipse(in: CGRect(x: g.0, y: g.1, width: 0.018, height: 0.018)) }
    }
    for l in [true, false] { p.text("EXTRA 300", 0.17, W, left: l, z: q.z(5.05), y: 0.02, slant: 0.2) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for m in [-1.0, 1] {
        if low { for k in 0..<4 { let x = 0.7 + Double(k) * 0.9; p.poly(c, k % 2 == 0 ? K : R, [(m * x, -2), (m * (x + 0.45), -2), (m * (x + 0.45), 1), (m * x, 1)]) } }
        else { for k in 0..<6 { let b = 1.5 + Double(k) * 0.42; p.poly(c, R, [(m * 0.45, 0.62 - (b - 1.5) * 0.05), (m * (b + 0.5), -2), (m * (b + 0.28), -2)]) }; p.poly(c, R, [(m * 3.55, 1), (m * 4.2, 1), (m * 4.2, -2), (m * 3.3, -2)]); p.poly(c, K, [(m * 3.47, 1), (m * 3.55, 1), (m * 3.3, -2), (m * 3.22, -2)]); p.poly(c, 0x2b2f33, [(m * 0.4, 0.3), (m * 0.72, 0.3), (m * 0.72, -1.2), (m * 0.4, -1.2)]) }
        for x in [0.9, 1.7, 2.6, 3.3] { p.line(c, [(m * x, -2), (m * x, 1)], 0.005, 0x101418, 0.2) }
    } } }
    p.on(p.tail) { c in for m in [-1.0, 1] { p.poly(c, R, [(m * 0.95, -3), (m * 1.8, -3), (m * 1.8, -4.6), (m * 0.75, -4.6)]); p.poly(c, K, [(m * 0.89, -3), (m * 0.95, -3), (m * 0.75, -4.6), (m * 0.69, -4.6)]) } }
    p.on(p.fin) { c in p.poly(c, Y, [(-4.6, 0.35), (-2.6, 0.75), (-2.6, 0.95), (-4.6, 0.55)]); p.poly(c, K, [(-4.6, 0.28), (-2.6, 0.68), (-2.6, 0.72), (-4.6, 0.32)]) }

    p.body(a[paint], s, step: 0.1)
    for m in [-1.0, 1] { p.spun(a[red], V3(0.285 * m, 0.03, q.z(0.50)), [(0, 0.135), (0.07, 0.125), (0.085, 0.112), (0.07, 0.10), (0.0, 0.095)], sides: 24); p.spun(a[black], V3(0.285 * m, 0.03, q.z(0.47)), [(0, 0), (0, 0.10)], sides: 24)
        p.tube(a[burnt], V3(0.17 * m, -0.44, q.z(1.35)), V3(0.19 * m, -0.60, q.z(1.95)), 0.042, 0.038); p.spun(a[black], V3(0.19 * m, -0.601, q.z(1.953)), axis: V3(0.02 * m, -0.26, -0.97), [(0.001, 0), (0.001, 0.032)], sides: 12) }
    p.body(a[black], [.init(q.z(0.62), 0.14, 0.07, -0.34, e: 2.6), .init(q.z(0.55), 0.14, 0.07, -0.34, e: 2.6)], sides: 20, step: 0.1)
    // Straight tapered wing with no sweep of its middle line, no rise and a symmetrical section
    p.pair("airframe", paint, [q.sec(0.2, 2.02, 1.78, -0.30, 0.15), q.sec(3.99, 2.36, 0.83, -0.30, 0.12)], .wing, camber: 0, flaps: [("aileron", 1.25, 3.88, 0.72, "aileron", -24, 24)], round: 0.10)
    p.pair("airframe", paint, [q.sec(0.04, 5.62, 1.16, 0.14, 0.09), q.sec(1.60, 5.92, 0.74, 0.14, 0.09)], .tail, camber: 0, flaps: [("elevator", 0.13, 1.52, 0.52, "elevator", 26, 26)], round: 0.10)
    p.wing("airframe", paint, [q.sec(0.12, 5.05, 1.80, 0, 0.05), q.sec(0.34, 5.42, 1.48, 0, 0.09), q.sec(1.36, 6.10, 0.76, 0, 0.09)], .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder", from: 0.2, to: 1.28, at: 0.52, drive: "rudder", factor: 28)], round: 0.10)
    for m in [-1.0, 1] { let x = 2.35 * m; for o in [-0.0] { p.tube(a[steel], V3(x + o, -0.36, q.z(3.15)), V3(x + o, -0.53, q.z(2.78)), 0.011); p.loft(a[red], [0.0, 0.008].map { h in [V3(-0.16, h, -0.12), V3(0.16, h, -0.12), V3(0.13, h, 0.14), V3(-0.13, h, 0.14)].map { Corner(p: $0 + V3(x, -0.54, q.z(2.72))) } }) } // aileron spades
        let W0 = V3(3.98 * m, -0.30, q.z(2.75)); for (u, v) in [(V3(0, 0.42, 0), V3(0, 0, -0.62)), (V3(0, 0, -0.62), V3(0, -0.42, 0)), (V3(0, -0.42, 0), V3(0, 0.42, 0))] { p.tube(p["stabs"][steel], W0 + V3(0.16 * m, 0, 0) + u, W0 + V3(0.16 * m, 0, 0) + v, 0.007, sides: 6) }; p.tube(p["stabs"][steel], W0, W0 + V3(0.16 * m, 0, -0.2), 0.009, sides: 6) } // sighting frames on the tips
    let can = q.st([(2.12, 0.04, 0.03, 0.44, 2), (2.45, 0.24, 0.19, 0.42, 2), (2.95, 0.34, 0.37, 0.41, 2.1), (3.45, 0.355, 0.44, 0.41, 2.1), (3.95, 0.30, 0.35, 0.41, 2), (4.45, 0.17, 0.17, 0.39, 2), (4.95, 0.03, 0.03, 0.37, 2)])
    p.body(p["canopy"][glass], can, sides: 48, step: 0.08); p.hoop(p["canopy"][yellow], can, z: q.z(2.62), r: 0.013, above: 0.42, lean: -0.3)
    p.pilot(V3(0, 0.74, q.z(3.62)), helmet: red); p.body(p["pilot"][black], [.init(q.z(3.0), 0.27, 0.10, 0.42), .init(q.z(3.12), 0.30, 0.11, 0.42), .init(q.z(3.14), 0.02, 0.02, 0.42)], sides: 24); p.ball(p["pilot"][leather], V3(0, 0.46, q.z(2.98)), V3(0.15, 0.13, 0.06))
    for m in [-1.0, 1] { let g = p["gear"], w = V3(0.90 * m, -1.17, q.z(1.62))
        p.loft(g[yellow], [(0.22, -0.46, 0.13), (0.46, -0.66, 0.115), (0.70, -0.92, 0.10), (0.86, -1.14, 0.08)].map { (x, y, c) in (0..<14).map { k in let t = Double(k) / 14 * 2 * .pi; return Corner(p: V3(x * m + sin(t) * 0.014, y + sin(t) * 0.016, q.z(1.66) + cos(t) * c)) } }); p.wheel(g, w, 0.18, 0.11)
        p.body(g[red], [.init(w.z + 0.38, 0.015, 0.02, -1.13, x: w.x), .init(w.z + 0.28, 0.075, 0.11, -1.12, x: w.x, low: 0.75), .init(w.z, 0.10, 0.18, -1.12, x: w.x, low: 0.72), .init(w.z - 0.35, 0.075, 0.12, -1.09, x: w.x, low: 0.8), .init(w.z - 0.78, 0.01, 0.02, -1.03, x: w.x)], sides: 24, step: 0.06) }
    p.tube(p["gear"][steel], V3(0, 0.02, q.z(6.1)), V3(0, -0.20, q.z(6.55)), 0.018); p.wheel(p["gear"], V3(0, -0.26, q.z(6.6)), 0.075, 0.045)
    q.propeller(at: q.z(0.34), r: 1.0, spinner: (0.215, 0.34), tip: yellow, cone: red, chord: 0.16)
    try p.save(dir)
}

// ---- Cirrus SR22: 7.92 m long, 11.68 m across. A closed cabin with doors, on fixed legs with a nose wheel ----
func cirrus() throws {
    let B = 0x1f4e8c, G = 0x3b444d, base = 0xf3f4f4, blue = mat("orange", B, 0.1, 0.3), body = mat("white", base, 0.1, 0.32)
    let p = Plane("sr22", z: (-5.2, 2.8), around: 4.3, wing: (5.9, -1.2, 0.75), tail: (2.0, -5.0, -3.6), fin: (-5.3, -2.6, 0, 1.6)), q = Real(p, nose: 2.75), a = p["airframe"]
    let s = q.hull([(0.40, 0.23, 0.22, 0, 2.1), (0.45, 0.38, 0.32, -0.02, 2.3), (0.62, 0.47, 0.39, -0.03, 2.5), (1.1, 0.545, 0.46, -0.04, 2.6), (1.7, 0.58, 0.51, -0.03, 2.6), (2.05, 0.60, 0.545, -0.01, 2.6), (2.35, 0.615, 0.63, 0.06, 2.5), (2.75, 0.635, 0.72, 0.13, 2.4), (3.2, 0.645, 0.755, 0.155, 2.4), (3.8, 0.625, 0.735, 0.155, 2.4), (4.5, 0.53, 0.62, 0.16, 2.3), (5.3, 0.36, 0.44, 0.17, 2.2), (6.3, 0.19, 0.26, 0.19, 2.1), (7.2, 0.08, 0.15, 0.21, 2), (7.55, 0.025, 0.10, 0.22, 2)])
    p.fill(p.hull, base); p.fill(p.top, base); p.fill(p.under, 0xd9dcde); p.fill(p.tail, base); p.fill(p.fin, base)
    p.sides { c in
        q.poly(c, B, [(0.3, -0.12), (1.6, -0.16), (3.4, -0.10), (5.2, 0.12), (7.7, 0.32), (7.7, 0.20), (5.2, -0.02), (3.4, -0.24), (1.6, -0.28), (0.3, -0.20)]); q.poly(c, G, [(0.3, -0.23), (1.6, -0.32), (3.4, -0.28), (5.2, -0.06), (7.7, 0.17), (7.7, 0.14), (5.2, -0.10), (3.4, -0.33), (1.6, -0.36), (0.3, -0.26)])
        q.pane(c, [(2.08, 0.9), (2.06, 0.50), (2.22, 0.36), (2.52, 0.40), (2.72, 0.74), (2.78, 0.9)], frame: 0.035) // windscreen
        q.pane(c, [(2.62, 0.34), (2.86, 0.72), (3.36, 0.77), (3.40, 0.30)], frame: 0.035); q.pane(c, [(3.52, 0.30), (3.49, 0.77), (3.92, 0.73), (4.42, 0.44), (4.30, 0.33)], frame: 0.035)
        q.line(c, [(2.50, 0.30), (2.56, -0.30), (3.45, -0.34), (3.45, 0.80), (2.84, 0.77), (2.50, 0.30)], 0.009, 0x101418, 0.6); q.line(c, [(3.28, 0.12), (3.40, 0.12)], 0.03, 0x30363b, 0.9) // door and handle
        q.line(c, [(1.95, -0.6), (1.95, 0.6)], 0.008); q.line(c, [(0.5, 0.05), (1.95, 0.05)], 0.008); q.line(c, [(5.4, -0.4), (5.4, 0.7)], 0.006); q.line(c, [(4.5, -0.02), (4.95, 0.02), (4.95, 0.28), (4.5, 0.25), (4.5, -0.02)], 0.007, 0x101418, 0.4)
        q.poly(c, 0x23282d, [(1.20, -0.26), (1.60, -0.28), (1.60, -0.34), (1.20, -0.32)])
    }
    p.sides { c in p.line(c, [(q.z(2.0), p.around / 4), (q.z(2.85), p.around / 4)], 0.05, base, 1) }
    for l in [true, false] { p.text("SR22", 0.20, G, left: l, z: q.z(5.75), y: 0.17, slant: 0.2); p.text("CIRRUS", 0.10, G, left: l, z: q.z(1.42), y: 0.16) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for m in [-1.0, 1] {
        p.poly(c, B, [(m * 5.35, 1), (m * 6, 1), (m * 6, -2), (m * 5.22, -2)]); p.poly(c, G, [(m * 5.27, 1), (m * 5.31, 1), (m * 5.18, -2), (m * 5.14, -2)])
        for x in [1.2, 2.2, 3.15, 4.2] { p.line(c, [(m * x, -2), (m * x, 1)], 0.006, 0x101418, 0.2) }; if !low { p.poly(c, 0x2b2f33, [(m * 0.62, 0.1), (m * 0.98, 0.1), (m * 0.98, -1.1), (m * 0.62, -1.1)]) }
        p.line(c, [(m * 0.6, 0.38), (m * 5.7, 0.10)], 0.05, 0x24292d, 0.55); let g = m * 1.55; c.setFillColor(Plane.color(0x202428, 0.8)); c.fillEllipse(in: CGRect(x: g, y: -0.1, width: 0.08, height: 0.08))
    } } }
    p.on(p.tail) { c in for m in [-1.0, 1] { p.poly(c, B, [(m * 1.72, -3), (m * 2.1, -3), (m * 2.1, -5.2), (m * 1.66, -5.2)]) } }
    p.on(p.fin) { c in p.poly(c, B, [(-5.4, 0.55), (-2.6, 1.15), (-2.6, 1.7), (-5.4, 1.7)]); p.poly(c, G, [(-5.4, 0.47), (-2.6, 1.07), (-2.6, 1.11), (-5.4, 0.51)]) }

    p.body(a[paint], s, sides: 56, step: 0.1)
    for m in [-1.0, 1] { p.body(a[black], [.init(q.z(0.44), 0.085, 0.075, 0.06, x: 0.245 * m, e: 2.4), .init(q.z(0.50), 0.085, 0.075, 0.06, x: 0.245 * m, e: 2.4)], sides: 20, step: 0.1); p.tube(a[burnt], V3(0.26 * m, -0.42, q.z(1.3)), V3(0.28 * m, -0.58, q.z(1.62)), 0.04) }
    p.body(a[black], [.init(q.z(0.50), 0.15, 0.06, -0.27, e: 2.6), .init(q.z(0.58), 0.15, 0.06, -0.27, e: 2.6)], sides: 20, step: 0.1)
    // The outer part of the front edge steps forward, which keeps the ailerons working in a stall
    p.pair("airframe", paint, [q.sec(0.35, 2.18, 1.66, -0.40, 0.15), q.sec(0.72, 2.28, 1.50, -0.37, 0.15), q.sec(3.30, 2.42, 1.16, -0.18, 0.145), q.sec(3.33, 2.36, 1.22, -0.178, 0.145), q.sec(5.50, 2.50, 0.86, -0.02, 0.13), q.sec(5.72, 2.58, 0.72, 0.03, 0.12), q.sec(5.84, 2.72, 0.52, 0.12, 0.10)], .wing, camber: 0.02, flaps: [("flap", 0.78, 3.22, 0.74, "flaps", -32, -32), ("aileron", 3.36, 5.40, 0.76, "aileron", -20, 20)], round: 0.05)
    p.pair("airframe", paint, [q.sec(0.05, 6.35, 1.12, 0.24, 0.09), q.sec(1.96, 6.68, 0.64, 0.24, 0.09)], .tail, camber: 0, flaps: [("elevator", 0.16, 1.82, 0.60, "elevator", 24, 24)], round: 0.10)
    p.wing("airframe", paint, [q.sec(0.32, 5.10, 2.35, 0, 0.03), q.sec(0.55, 5.95, 1.62, 0, 0.08), q.sec(1.47, 6.98, 0.86, 0, 0.09)], .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder", from: 0.5, to: 1.36, at: 0.62, drive: "rudder", factor: 22)], round: 0.08)
    for m in [-1.0, 1] { let g = p["gear"], w = V3(1.60 * m, -1.09, q.z(3.05))
        p.loft(g[body], [(0.62, -0.42, 0.11), (1.0, -0.66, 0.10), (1.36, -0.90, 0.09), (1.54, -1.05, 0.08)].map { (x, y, c) in (0..<14).map { k in let t = Double(k) / 14 * 2 * .pi; return Corner(p: V3(x * m + sin(t) * 0.018, y + sin(t) * 0.022, q.z(3.02) + cos(t) * c)) } }); p.wheel(g, w, 0.19, 0.13)
        p.body(g[body], [.init(w.z + 0.42, 0.015, 0.02, -1.04, x: w.x), .init(w.z + 0.30, 0.085, 0.12, -1.04, x: w.x, low: 0.8), .init(w.z, 0.115, 0.20, -1.04, x: w.x, low: 0.75), .init(w.z - 0.38, 0.085, 0.13, -1.0, x: w.x, low: 0.8), .init(w.z - 0.86, 0.012, 0.02, -0.94, x: w.x)], sides: 24, step: 0.06) }
    let g = p["gear"], n = V3(0, -1.11, q.z(0.98)); p.wheel(g, n, 0.17, 0.11); p.tube(g[body], V3(0, -0.40, q.z(1.35)), V3(0, -0.90, q.z(1.02)), 0.045)
    p.body(g[body], [.init(n.z + 0.38, 0.015, 0.02, -1.06), .init(n.z + 0.27, 0.075, 0.11, -1.05, low: 0.8), .init(n.z, 0.10, 0.185, -1.05, low: 0.72), .init(n.z - 0.35, 0.07, 0.12, -1.02, low: 0.8), .init(n.z - 0.72, 0.01, 0.02, -0.98)], sides: 24, step: 0.06)
    p.tube(a[dark], V3(0, 0.88, q.z(3.9)), V3(0, 1.10, q.z(4.05)), 0.008); p.spun(a[blue], V3(0, 0.90, q.z(3.45)), axis: V3(0, 1, 0), [(0, 0.05), (0.05, 0.04), (0.07, 0)], sides: 14)
    q.propeller(at: q.z(0.33), r: 0.99, spinner: (0.205, 0.33), tip: body, cone: body, chord: 0.17)
    try p.save(dir)
}

extension Real {
    /// A cross-section with an edge along each side: half width, height of the edge, underside, top, and how square the lower and upper halves are.
    struct Cut { var x, w, y, low, top, el, eu: Double; init(_ x: Double, _ w: Double, _ y: Double, _ low: Double, _ top: Double, _ el: Double, _ eu: Double) { self.x = x; self.w = w; self.y = y; self.low = low; self.top = top; self.el = el; self.eu = eu } }
    func edged(_ m: Mesh, _ cuts: [Cut], sides: Int = 64, step: Double = 0.2) {
        let a = Plane.smooth(cuts.map { Plane.St(nose - $0.x, $0.w, $0.y - $0.low, $0.y, e: $0.el) }, step: step), b = Plane.smooth(cuts.map { Plane.St(nose - $0.x, $0.w, $0.top - $0.y, $0.y, e: $0.eu) }, step: step)
        p.loft(m, zip(a, b).map { lo, up in let l = p.ring(lo, sides), u = p.ring(up, sides); return (0...sides).map { l[$0].p.y < lo.y ? l[$0] : u[$0] } }, wrap: false)
    }
    /// Skin through four-cornered (or more) loops, with straight sides. Points: x behind the nose, left, up.
    func panel(_ m: Mesh, _ loops: [[V3]], paint: Bool = true, caps: (Bool, Bool) = (false, false), out: Bool = true) {
        p.loft(m, loops.map { l in var r: [Corner] = []; for i in 0..<l.count { let a = l[i], b = l[(i + 1) % l.count]; for k in 0..<4 { let v = a + (b - a) * (Double(k) / 4), g = V3(v.y, v.z, nose - v.x); r.append(Corner(p: g, uv: paint ? p.hull.uv(V2(g.z, (atan2(g.y, abs(g.x)) / (2 * .pi) + 0.25) * (g.x < 0 ? -1 : 1) + (g.x < 0 ? 1 : 0))) : V2(0, 0))) } }; return r }, caps: caps, out: out)
    }
    /// A round jet pipe with petals.
    func nozzle(_ c: V3, _ x0: Double, _ x1: Double, _ r0: Double, _ r1: Double, petals: Int = 20) {
        let a = p["airframe"], z0 = z(x0), z1 = z(x1), C = V3(c.x, c.y, 0), m = (z0 + z1) / 2
        p.spun(a[burnt], C, [(z0, r0), (m, r0 * 0.97), (z1 + 0.25 * (m - z1), r1 * 1.08), (z1, r1), (z1, r1 - 0.02), (m, r0 * 0.86), (z0 + 0.1, r0 * 0.7)], sides: 40); p.spun(a[black], C, [(z0 + 0.1, r0 * 0.71), (z0 + 0.15, 0)], sides: 32)
        for k in 0..<petals { let q = Double(k) / Double(petals) * 2 * .pi, d = V3(cos(q), sin(q), 0); p.tube(a[dark], C + d * (r0 * 0.975) + V3(0, 0, m), C + d * (r1 + 0.003) + V3(0, 0, z1 + 0.01), 0.010, sides: 5) }
    }
    func badge(_ c: CGContext, _ x: Double, _ z: Double, _ r: Double, _ hex: Int) {
        c.saveGState(); c.translateBy(x: x, y: z); c.scaleBy(x: r / 0.4, y: r / 0.4); c.setStrokeColor(Plane.color(hex, 0.8)); c.setLineWidth(0.05); c.strokeEllipse(in: CGRect(x: -0.4, y: -0.4, width: 0.8, height: 0.8)); p.poly(c, hex, [(0, 0.3), (0.1, 0), (0.3, -0.18), (0, -0.08), (-0.3, -0.18), (-0.1, 0)]); c.restoreGState()
    }
}

// ---- F/A-18C Hornet: 17.07 m long, 11.43 m across. Long front extensions, fins ahead of the tailplanes, two round pipes ----
func hornet() throws {
    let L = 0x9aa4ab, D = 0x7b868e, K = 0x4b545b, ink = 0x2f363c
    let p = Plane("f18", z: (-7.2, 10.1), around: 4.4, wing: (5.8, -3.2, 5.8), tail: (3.4, -7.2, -3.6), fin: (-5.6, -0.9, 0, 2.7)), q = Real(p, nose: 10), a = p["airframe"]
    let s = q.hull([(0, 0.02, 0.02, -0.26, 2), (0.4, 0.13, 0.13, -0.24, 2), (1.2, 0.31, 0.31, -0.18, 2), (2.2, 0.45, 0.46, -0.11, 2.1), (3.3, 0.53, 0.60, -0.04, 2.1), (4.4, 0.56, 0.70, 0.0, 2.2), (5.6, 0.57, 0.78, 0.04, 2.3), (7.0, 0.60, 0.82, 0.06, 2.4), (8.6, 0.68, 0.78, 0.05, 2.6), (10.4, 0.86, 0.70, 0.03, 3), (12.6, 1.0, 0.60, 0.0, 3.2), (14.4, 0.98, 0.51, 0.0, 3), (15.4, 0.90, 0.45, 0.0, 2.8)])
    p.fill(p.hull, L); p.fill(p.top, D); p.fill(p.under, 0xa9b2b7); p.fill(p.tail, D); p.fill(p.fin, L)
    p.sides { c in
        q.poly(c, D, [(1.9, 0.12), (3.4, 0.30), (6.5, 0.42), (9, 0.36), (15.6, 0.22), (15.6, 0.9), (1.9, 0.9)]); q.poly(c, 0x868f95, [(-0.1, 1), (-0.1, -1), (1.72, -1), (1.72, 1)])
        q.poly(c, 0x2b3034, [(2.0, 0.8), (2.0, 0.22), (3.4, 0.36), (3.9, 0.62), (3.9, 0.8)]); p.poly(c, 0x1f2327, [(q.z(3.6), 1.2), (q.z(3.7), 0.72), (q.z(6.4), 0.72), (q.z(6.7), 1.2)])
        for x in [1.72, 2.6, 3.5, 5.0, 6.6, 7.9, 9.4, 10.8, 12.2, 13.6, 14.8] { q.line(c, [(x, -0.9), (x, 0.9)], 0.012, 0x14181b, 0.35) }
        q.line(c, [(1.9, -0.05), (8.6, 0.0)], 0.010, 0x14181b, 0.3); q.line(c, [(2.7, -0.42), (3.4, -0.45), (3.4, -0.16), (2.7, -0.14), (2.7, -0.42)], 0.010, 0x14181b, 0.4)
        q.poly(c, ink, [(2.15, 0.17), (2.55, 0.21), (2.55, 0.17), (2.15, 0.13)])
    }
    for l in [true, false] { p.text("18", 0.36, ink, left: l, z: q.z(3.05), y: -0.02) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for m in [-1.0, 1] {
        for x in [2.3, 3.2, 4.0, 4.9] { p.line(c, [(m * x, -3), (m * x, 1.2)], 0.010, 0x14181b, 0.3) }; p.line(c, [(m * 1.8, 0.35), (m * 5.6, -1.52)], 0.012, 0x14181b, 0.4)
        p.poly(c, K, [(m * 5.45, 0), (m * 5.9, 0), (m * 5.9, -3.3), (m * 5.45, -3.3)]); q.badge(c, m * 3.75, -1.55, 0.42, low ? K : ink)
        if !low { p.poly(c, 0x3a4147, [(m * 0.9, 4.0), (m * 1.25, 3.4), (m * 1.25, 1.6), (m * 0.9, 1.6)]) } // walkway on the extension
    } } }
    p.on(p.tail) { c in for m in [-1.0, 1] { p.poly(c, K, [(m * 3.05, -3), (m * 3.5, -3), (m * 3.5, -7.3), (m * 3.05, -7.3)]); p.line(c, [(m * 1.2, -4.6), (m * 3.1, -6.5)], 0.010, 0x14181b, 0.35) } }
    p.on(p.fin) { c in p.poly(c, K, [(-5.7, 2.2), (-0.8, 2.2), (-0.8, 2.8), (-5.7, 2.8)]); p.poly(c, 0x243a5c, [(-5.7, 1.62), (-0.8, 1.62), (-0.8, 2.02), (-5.7, 2.02)]); p.poly(c, 0xd9dde0, [(-5.7, 1.55), (-0.8, 1.55), (-0.8, 1.60), (-5.7, 1.60)]) }

    p.body(a[matt], s, sides: 56, step: 0.18)
    let main: [Plane.Sec] = [q.sec(1.75, 8.92, 4.02, 0.20, 0.05), q.sec(5.70, 10.92, 1.90, 0.02, 0.045)]
    p.pair("airframe", matt, main, .wing, camber: 0.010, flaps: [("flap", 1.8, 3.75, 0.74, "flaps", -36, -36), ("aileron", 3.8, 5.4, 0.74, "aileron", -22, 22)], round: 0.03)
    // The long curved extensions that run from beside the windscreen to the wing
    p.pair("airframe", matt, [q.sec(0.35, 4.35, 8.4, 0.28, 0.020), q.sec(0.62, 4.75, 8.0, 0.27, 0.018), q.sec(0.82, 5.30, 7.4, 0.26, 0.018), q.sec(1.02, 6.10, 6.6, 0.25, 0.019), q.sec(1.22, 7.00, 5.7, 0.235, 0.021), q.sec(1.45, 7.85, 4.9, 0.22, 0.026), q.sec(1.66, 8.55, 4.35, 0.205, 0.035), q.sec(1.78, 8.94, 3.98, 0.198, 0.045)], .wing, camber: 0, round: 0.004)
    for m in [-1.0, 1] { let x = 0.94 * m, side = m > 0 ? "L" : "R"
        // D-shaped intakes tucked under the extensions, standing off the body
        let pod: [(Double, Double, Double, Double, Double)] = [(8.15, 0.33, 0.47, -0.28, 3.2), (8.9, 0.37, 0.52, -0.26, 3.4), (10.4, 0.40, 0.55, -0.22, 3.4), (12.4, 0.40, 0.52, -0.14, 3), (14.2, 0.40, 0.48, -0.04, 2.5), (15.45, 0.42, 0.45, 0, 2.1)]
        func shift(_ s: [Plane.St]) -> [Plane.St] { s.map { var r = $0; r.x = r.z < q.z(12) ? x + (0.49 * m - x) * min(1, (q.z(12) - r.z) / 3.2) : x; return r } }
        p.body(a[matt], shift(q.st(pod)), sides: 40, caps: (false, true)); p.body(a[matt], shift(q.st([(8.15, 0.33, 0.47, -0.28, 3.2), (8.19, 0.30, 0.44, -0.28, 3.2)])), sides: 40, step: 0.1, caps: (false, false), out: false); p.body(a[black], shift(q.st([(8.19, 0.30, 0.44, -0.28, 3.2), (9.8, 0.27, 0.38, -0.24, 2.6)])), sides: 40, caps: (false, true), out: false)
        q.nozzle(V3(0.49 * m, 0, 0), 15.4, 16.55, 0.45, 0.34)
        q.fire(V3(0.49 * m, 0, q.z(16.4)), wide: 0.30, far: 3.4)
        p.wing("airframe", matt, [q.sec(0, 11.05, 3.35, 0, 0.05), q.sec(2.60, 13.42, 1.42, 0, 0.035)], .fin, base: V3(0.86 * m, 0.42, 0), out: normalize(V3(0.364 * m, 1, 0)), up: normalize(V3(1, -0.364 * m, 0)), camber: 0, flaps: [.init(node: "rudder" + side, from: 0.55, to: 1.75, at: 0.72, drive: "rudder", factor: 24)], round: 0.06)
        p.wing("stab" + side, matt, [q.sec(0.98, 13.95, 2.40, 0, 0.045), q.sec(3.29, 16.05, 1.02, -0.08, 0.035)], .tail, out: V3(m, 0, 0), camber: 0, round: 0.06)
        p.turn("stab" + side, "elevator", 15, 0, V3(0, 0, q.z(15.45)), V3(1, 0, 0)); p.turn("stab" + side, "aileron", -7 * m, 0, V3(0, 0, q.z(15.45)), V3(1, 0, 0))
        let t = V3(5.80 * m, 0.02, 0); p.spun(a[white], t, [(q.z(10.15), 0), (q.z(10.25), 0.045), (q.z(10.45), 0.0635), (q.z(13.05), 0.0635), (q.z(13.05), 0)], sides: 16); p.spun(a[dark], t, [(q.z(10.12), 0), (q.z(10.18), 0.032), (q.z(10.28), 0.050)], sides: 16)
        for g in 0..<4 { let w = Double(g) * 90 * rad + 0.78, d = V3(cos(w), sin(w), 0); for (x0, l) in [(10.55, 0.16), (12.75, 0.24)] { let c = t + V3(0, 0, q.z(x0)); a[dark].t += [Corner(p: c + d * 0.05), Corner(p: c + d * (0.05 + l) - V3(0, 0, 0.12)), Corner(p: c + d * 0.05 - V3(0, 0, 0.28)), Corner(p: c + d * 0.05 - V3(0, 0, 0.28)), Corner(p: c + d * (0.05 + l) - V3(0, 0, 0.12)), Corner(p: c + d * (0.05 + l) - V3(0, 0, 0.28))] } }
        for (px, le) in [(2.45, 9.35), (3.45, 9.85)] { p.loft(a[grey], [-0.02, -0.36].map { y in (0..<12).map { k in let g = Double(k) / 12 * 2 * .pi; return Corner(p: V3(px * m + sin(g) * 0.05, 0.12 + y, q.z(le + 1.2) + cos(g) * 0.95)) } }) } // pylons
        let g = p["gear" + side], T = V3(0.98 * m, -0.45, q.z(10.55)), A = V3(1.42 * m, -1.735, q.z(11.0)); q.leg(g, top: T, axle: A, r: 0.085, wheels: [V3(1.60 * m, -1.735, q.z(11.0))], 0.375, 0.27, brace: V3(0.6 * m, -0.5, q.z(10.2))); p.turn("gear" + side, "gear", 88, -88, T, V3(1, 0, 0))
    }
    let can = q.st([(3.35, 0.04, 0.03, 0.50, 2), (3.9, 0.27, 0.24, 0.52, 2), (4.6, 0.39, 0.46, 0.55, 2.1), (5.2, 0.42, 0.56, 0.57, 2.1), (5.9, 0.38, 0.49, 0.60, 2), (6.7, 0.24, 0.29, 0.66, 2), (7.5, 0.08, 0.09, 0.74, 2)])
    p.body(p["canopy"][glass], can, step: 0.12); p.hoop(p["canopy"][dark], can, z: q.z(4.32), r: 0.022, above: 0.54, lean: -0.3); p.hoop(p["canopy"][dark], can, z: q.z(6.15), r: 0.02, above: 0.58)
    p.pilot(V3(0, 0.92, q.z(5.02)), helmet: white); p.body(p["pilot"][black], [.init(q.z(4.0), 0.22, 0.09, 0.62), .init(q.z(4.38), 0.33, 0.12, 0.62), .init(q.z(4.40), 0.02, 0.02, 0.62)], sides: 24)
    p.tube(a[steel], V3(0.12, -0.28, q.z(0.9)), V3(0.24, -0.38, q.z(0.55)), 0.010); p.tube(a[steel], V3(0, 0.10, q.z(2.6)), V3(0, 0.44, q.z(2.72)), 0.012)
    let g = p["gearN"], T = V3(0, -0.5, q.z(5.35)), A = V3(0, -1.83, q.z(5.52)); q.leg(g, top: T, axle: A, r: 0.075, wheels: [V3(0.17, -1.83, q.z(5.52)), V3(-0.17, -1.83, q.z(5.52))], 0.28, 0.14, brace: V3(0, -0.5, q.z(6.0))); p.turn("gearN", "gear", -95, 95, T, V3(1, 0, 0))
    try p.save(dir)
}

// ---- F-22 Raptor: 18.92 m long, 13.56 m across. Edges all along a few directions, slanted intakes, flat jet pipes ----
func raptor() throws {
    let L = 0x7d8890, D = 0x606b74, K = 0x4a545c, ink = 0x2b3238
    let p = Plane("f22", z: (-8.5, 10.7), around: 6.4, wing: (6.9, -3.4, 4.6), tail: (4.5, -8.5, -3.4), fin: (-5.9, -1.3, 0, 3.0)), q = Real(p, nose: 10.6), a = p["airframe"]
    p.fill(p.hull, L); p.fill(p.top, D); p.fill(p.under, 0x8c969d); p.fill(p.tail, D); p.fill(p.fin, L)
    let top = p.around / 4
    p.sides { c in
        var w: [(Double, Double)] = []; for k in 0...70 { let x = 1.6 + Double(k) * 0.25; w.append((q.z(x), 0.42 + 0.16 * sin(x * 1.1) + 0.07 * sin(x * 2.7))) }; p.poly(c, D, w + [(q.z(19.1), 2), (q.z(1.6), 2)])
        p.poly(c, 0x707b83, [(q.z(-0.1), 2), (q.z(-0.1), -2), (q.z(1.75), -2), (q.z(1.95), 0), (q.z(1.75), 2)]); p.poly(c, 0x1f2327, [(q.z(3.5), 2), (q.z(3.7), 1.0), (q.z(5.9), 1.0), (q.z(6.3), 2)])
        for x in [3.0, 4.6, 7.4, 9.3, 11.2, 13.0, 14.8] { p.line(c, [(q.z(x), -top), (q.z(x + 0.25), -top / 2), (q.z(x), 0), (q.z(x + 0.25), top / 2), (q.z(x), top)], 0.012, 0x14181b, 0.35) } // sawtooth joints
        p.line(c, [(q.z(6.6), -0.62), (q.z(6.9), -0.35), (q.z(9.6), -0.35), (q.z(9.9), -0.62), (q.z(9.6), -0.9), (q.z(6.9), -0.9), (q.z(6.6), -0.62)], 0.012, 0x14181b, 0.4)
    }
    for l in [true, false] { p.text("22", 0.34, ink, left: l, z: q.z(3.0), y: -0.32) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for m in [-1.0, 1] {
        if !low { var w: [(Double, Double)] = []; for k in 0...30 { let x = 0.8 + Double(k) * 0.2; w.append((m * x, -0.4 - x * 0.18 + 0.7 * sin(x * 1.5))) }; p.poly(c, L, w + [(m * 7, -4), (m * 0.8, -4)]) }
        p.line(c, [(m * 2.2, 1.95), (m * 6.6, -2.02)], 0.012, 0x14181b, 0.45); for x in [3.3, 4.6, 5.8] { p.line(c, [(m * x, -4.5), (m * x, 2)], 0.010, 0x14181b, 0.28) }
        p.line(c, [(m * 6.78, -1.5), (m * 6.6, -1.42), (m * 2.0, 2.75)], 0.09, 0x8f999f, 0.8); q.badge(c, m * 4.3, -1.55, 0.45, low ? K : ink)
    } } }
    p.on(p.tail) { c in for m in [-1.0, 1] { p.line(c, [(m * 2.4, -5.0), (m * 4.35, -6.8)], 0.07, 0x8f999f, 0.8); p.line(c, [(m * 2.4, -7.2), (m * 4.2, -7.0)], 0.010, 0x14181b, 0.3) } }
    p.on(p.fin) { c in p.poly(c, D, [(-6, 2.1), (-1, 2.5), (-1, 3.1), (-6, 3.1)]); p.poly(c, 0x243a5c, [(-6, 1.55), (-1, 1.95), (-1, 2.15), (-6, 1.75)]) }

    q.edged(a[matt], [.init(0, 0.02, -0.26, -0.28, -0.24, 1.6, 1.6), .init(0.5, 0.20, -0.24, -0.38, -0.08, 1.7, 1.6), .init(1.6, 0.50, -0.18, -0.58, 0.18, 1.8, 1.6), .init(3.0, 0.78, -0.10, -0.72, 0.42, 1.9, 1.6), .init(4.5, 0.98, -0.02, -0.80, 0.60, 2, 1.6), .init(6.2, 1.16, 0.06, -0.84, 0.74, 2.4, 1.7), .init(8.0, 1.62, 0.12, -0.86, 0.78, 3.2, 1.8), .init(10.0, 2.02, 0.12, -0.86, 0.74, 3.6, 2.0), .init(12.5, 2.15, 0.11, -0.80, 0.66, 3.6, 2.4), .init(14.8, 2.05, 0.10, -0.62, 0.54, 3.2, 2.8), .init(16.5, 1.42, 0.06, -0.38, 0.40, 3, 3)])
    let main: [Plane.Sec] = [q.sec(1.3, 7.25, 8.18, 0.12, 0.045), q.sec(2.1, 7.90, 7.27, 0.12, 0.050), q.sec(6.45, 11.82, 2.02, -0.10, 0.043), q.sec(6.78, 12.62, 1.02, -0.12, 0.040)]
    p.pair("airframe", matt, main, .wing, camber: 0.004, flaps: [("flap", 2.3, 4.45, 0.80, "flaps", -32, -32), ("aileron", 4.5, 6.2, 0.74, "aileron", -20, 20)], round: 0.015)
    p.pair("airframe", matt, [q.sec(0.75, 4.9, 6, 0.06, 0.012), q.sec(1.15, 6.1, 5, 0.08, 0.016), q.sec(1.75, 7.45, 4, 0.11, 0.022), q.sec(2.12, 7.92, 3.6, 0.12, 0.03)], .wing, camber: 0, round: 0.004)
    for m in [-1.0, 1] { let side = m > 0 ? "L" : "R"
        // Intakes: a leaning four-sided mouth, set off from the body, its top further forward than its bottom
        func mouth(_ x: Double, _ k: Double, _ s: Double) -> [V3] { let c = V3(0, 1.52, -0.26), q4 = [V3(x, 1.16, 0.24), V3(x + 0.10, 2.02, 0.14), V3(x + 0.95 * k, 1.66, -0.84), V3(x + 0.80 * k, 1.06, -0.80)]; return q4.map { V3($0.x, (c.y + ($0.y - c.y) * s) * m, c.z + ($0.z - c.z) * s) } }
        q.panel(a[matt], [mouth(6.2, 1, 1), [V3(8.2, 1.0 * m, 0.40), V3(8.2, 2.12 * m, 0.13), V3(8.5, 1.78 * m, -0.86), V3(8.5, 0.95 * m, -0.84)], [V3(10.4, 0.9 * m, 0.42), V3(10.4, 2.16 * m, 0.12), V3(10.4, 1.88 * m, -0.84), V3(10.4, 0.8 * m, -0.84)], [V3(13.4, 0.9 * m, 0.4), V3(13.4, 2.14 * m, 0.1), V3(13.4, 1.9 * m, -0.68), V3(13.4, 0.8 * m, -0.70)], [V3(16.2, 0.8 * m, 0.3), V3(16.2, 1.7 * m, 0.08), V3(16.2, 1.5 * m, -0.34), V3(16.2, 0.7 * m, -0.34)]])
        q.panel(a[matt], [mouth(6.2, 1, 1), mouth(6.25, 1, 0.94)], out: false); q.panel(a[black], [mouth(6.25, 1, 0.94), [V3(8.4, 1.1 * m, 0.2), V3(8.4, 1.85 * m, 0.08), V3(8.5, 1.65 * m, -0.7), V3(8.5, 1.0 * m, -0.7)]], paint: false, caps: (false, true), out: false)
        // Flat pipes that end in a wedge above and below
        func flat(_ x: Double, _ h: Double, _ i: Double = 0) -> [V3] { [V3(x, (0.10 + i) * m, h), V3(x, (1.12 - i) * m, h), V3(x, (1.12 - i) * m, -h), V3(x, (0.10 + i) * m, -h)] }
        q.panel(a[grey], [flat(16.0, 0.38), flat(16.8, 0.33)], paint: false); for u in [1.0, -1] { // the two flaps, each a wedge with a pointed end
            q.panel(a[burnt], [[V3(16.8, 0.11 * m, 0.33 * u), V3(16.8, 1.11 * m, 0.33 * u), V3(16.8, 1.11 * m, 0.20 * u), V3(16.8, 0.11 * m, 0.20 * u)], [V3(17.6, 0.13 * m, 0.22 * u), V3(17.6, 1.09 * m, 0.22 * u), V3(17.6, 1.09 * m, 0.14 * u), V3(17.6, 0.13 * m, 0.14 * u)], [V3(17.95, 0.40 * m, 0.16 * u), V3(17.95, 0.80 * m, 0.16 * u), V3(17.95, 0.80 * m, 0.13 * u), V3(17.95, 0.40 * m, 0.13 * u)]], paint: false, caps: (true, true)) }
        q.panel(a[black], [flat(16.82, 0.30, 0.02), flat(16.4, 0.26, 0.06)], paint: false, caps: (false, true), out: false); q.panel(a[black], [flat(16.795, 0.32, 0.01), flat(16.82, 0.30, 0.02)], paint: false, caps: (true, false))
        q.fire(V3(0.61 * m, 0, q.z(17.2)), wide: 0.34, far: 3.6, flat: 0.45)
        p.body(a[matt], [.init(q.z(13.6), 0.42, 0.30, 0.06, x: 1.75 * m, e: 2.6), .init(q.z(15.6), 0.38, 0.24, 0.05, x: 1.66 * m, e: 2.6), .init(q.z(17.2), 0.26, 0.12, 0.05, x: 1.55 * m, e: 2.4), .init(q.z(18.0), 0.10, 0.03, 0.05, x: 1.50 * m)], sides: 28) // booms that carry the tailplanes
        p.wing("airframe", matt, [q.sec(0, 11.95, 4.35, 0, 0.045), q.sec(2.95, 13.55, 2.05, 0, 0.035)], .fin, base: V3(1.72 * m, 0.36, 0), out: normalize(V3(0.532 * m, 1, 0)), up: normalize(V3(1, -0.532 * m, 0)), camber: 0, flaps: [.init(node: "rudder" + side, from: 0.45, to: 2.45, at: 0.70, drive: "rudder", factor: 24)], round: 0.03)
        let S = [q.sec(1.80, 14.20, 4.05, 0.05, 0.03), q.sec(2.55, 14.88, 4.04, 0.04, 0.03), q.sec(4.42, 16.56, 1.72, 0.0, 0.03)]
        p.wing("stab" + side, matt, S, .tail, out: V3(m, 0, 0), camber: 0, round: 0.03); p.turn("stab" + side, "elevator", 15, 0, V3(0, 0.05, q.z(16.6)), V3(1, 0, 0)); p.turn("stab" + side, "aileron", -7 * m, 0, V3(0, 0.05, q.z(16.6)), V3(1, 0, 0))
        let g = p["gear" + side], T = V3(1.35 * m, -0.6, q.z(11.2)), A = V3(1.50 * m, -1.60, q.z(11.4)); q.leg(g, top: T, axle: A, r: 0.09, wheels: [V3(1.68 * m, -1.60, q.z(11.4))], 0.45, 0.30, brace: V3(0.95 * m, -0.6, q.z(10.9))); p.turn("gear" + side, "gear", 88 * m, -88 * m, T, V3(0, 0, 1))
    }
    let can = q.st([(3.15, 0.04, 0.03, 0.30, 2), (3.7, 0.30, 0.25, 0.36, 2), (4.4, 0.43, 0.46, 0.42, 2.1), (5.0, 0.46, 0.56, 0.46, 2.1), (5.8, 0.42, 0.50, 0.51, 2), (6.7, 0.28, 0.28, 0.60, 2), (7.5, 0.08, 0.07, 0.72, 2)])
    p.body(p["canopy"][glass], can, step: 0.12) // one piece, with no frame
    p.pilot(V3(0, 0.82, q.z(4.85)), helmet: grey); p.body(p["pilot"][black], [.init(q.z(3.75), 0.22, 0.10, 0.48), .init(q.z(4.18), 0.34, 0.13, 0.50), .init(q.z(4.20), 0.02, 0.02, 0.50)], sides: 24)
    let g = p["gearN"], T = V3(0, -0.6, q.z(5.2)), A = V3(0, -1.76, q.z(5.36)); q.leg(g, top: T, axle: A, r: 0.075, wheels: [A], 0.29, 0.22, brace: V3(0, -0.6, q.z(5.9))); p.turn("gearN", "gear", -95, 95, T, V3(1, 0, 0))
    try p.save(dir)
}

// ---- SR-71 Blackbird: 32.74 m long, 16.94 m across. A thin body with sharp edges, a delta wing, and an engine in the middle of each half ----
func blackbird() throws {
    let B = 0x17191c, S = 0x202327, line = 0x0b0d0f, red = 0x8c2326, pale = 0xb9bdc0
    let p = Plane("sr71", z: (-11.8, 21.1), around: 5.2, wing: (8.6, -9.6, 19.6), tail: (1, 0, 1), fin: (-9.4, -3.6, 0, 2.9)), q = Real(p, nose: 21), a = p["airframe"]
    let s = q.hull([(1.3, 0.05, 0.05, 0.10, 2), (1.9, 0.22, 0.17, 0.10, 2), (3.0, 0.42, 0.36, 0.11, 2), (4.6, 0.60, 0.58, 0.13, 2), (6.4, 0.73, 0.76, 0.14, 2), (8.5, 0.80, 0.84, 0.12, 2), (11, 0.82, 0.84, 0.08, 2), (15, 0.82, 0.82, 0.04, 2), (22, 0.82, 0.80, 0.02, 2), (26, 0.76, 0.70, 0.04, 2), (29, 0.54, 0.48, 0.08, 2), (31.4, 0.24, 0.20, 0.12, 2), (32.7, 0.04, 0.04, 0.14, 2)])
    p.fill(p.hull, B); p.fill(p.top, B); p.fill(p.under, 0x141619); p.fill(p.tail, B); p.fill(p.fin, B)
    p.sides { c in
        for x in [3.2, 4.8, 8.2, 9.8, 11.6, 13.4, 15.2, 17, 19, 21, 23, 25, 27, 29, 30.6] { q.line(c, [(x, -0.9), (x, 1.1)], 0.018, line, 0.55) }
        q.line(c, [(8.4, 0.52), (30, 0.42)], 0.014, line, 0.5); p.poly(c, 0x0f1113, [(q.z(4.4), 1.4), (q.z(5.4), 0.78), (q.z(8.4), 0.78), (q.z(9.2), 1.4)])
        q.poly(c, S, [(12, 0.62), (16.5, 0.62), (16.5, 0.86), (12, 0.86)])
    }
    for l in [true, false] { p.text("U.S. AIR FORCE", 0.30, pale, left: l, z: q.z(12.6), y: 0.46, weight: .bold) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for m in [-1.0, 1] {
        for k in 0..<9 { let z = 2.4 - Double(k) * 1.2; p.line(c, [(m * 0.8, z), (m * 8.6, z)], 0.016, line, 0.45) }; for x in [1.6, 2.6, 5.8, 6.8, 7.7] { p.line(c, [(m * x, -9.6), (m * x, 6)], 0.014, line, 0.45) }
        p.poly(c, S, [(m * 0.8, 3.0), (m * 2.1, 2.2), (m * 2.1, -8.2), (m * 0.8, -8.2)]) // corrugated panels
        for k in 0..<16 { let x = 0.88 + Double(k) * 0.08; p.line(c, [(m * x, 2.6), (m * x, -8.1)], 0.010, line, 0.35) }
        if !low { p.line(c, [(m * 1.9, 2.75), (m * 3.6, -0.2)], 0.05, red, 0.95); p.line(c, [(m * 5.7, -3.7), (m * 8.0, -7.6)], 0.05, red, 0.95); q.badge(c, m * 6.9, -7.2, 0.5, pale) }
    } } }
    p.on(p.fin) { c in for z in [-5.4, -6.8, -8.1] { p.line(c, [(z, 0), (z - 0.8, 3)], 0.014, line, 0.5) } }

    p.body(a[matt], s, sides: 56, step: 0.25); p.tube(a[steel], V3(0, 0.10, q.z(1.5)), V3(0, 0.10, q.z(0.05)), 0.030, 0.010)
    // The thin blended edges from the nose to the wing, then the delta
    p.pair("airframe", matt, [q.sec(0.10, 1.75, 29.0, 0.06, 0.006), q.sec(0.45, 2.55, 27.6, 0.05, 0.010), q.sec(0.75, 4.05, 26.0, 0.04, 0.013), q.sec(1.05, 7.00, 23.1, 0.03, 0.017), q.sec(1.32, 11.2, 18.9, 0.02, 0.020), q.sec(1.55, 15.8, 14.3, 0.01, 0.024), q.sec(1.72, 17.6, 12.5, 0.01, 0.026)], .wing, camber: 0, round: 0.004)
    p.pair("airframe", matt, [q.sec(0.7, 16.6, 13.6, 0.01, 0.028), q.sec(1.70, 17.55, 12.57, 0.01, 0.030), q.sec(7.75, 28.0, 1.72, -0.04, 0.040), q.sec(8.30, 28.8, 0.86, -0.10, 0.040), q.sec(8.47, 29.2, 0.42, -0.14, 0.040)], .wing, camber: 0, flaps: [("flap", 1.0, 3.5, 0.88, "elevator", 16, 16), ("elevon", 5.6, 7.7, 0.80, "elevator", 16, 16)], round: 0.10)
    for (n, m) in [("elevonL", 1.0), ("elevonR", -1), ("flapL", 1), ("flapR", -1)] { var t = p[n].moves[0]; t["drive"] = "aileron"; t["factor"] = -12 * m; p[n].moves.append(t) }
    for m in [-1.0, 1] { let x = 4.55 * m, c = V3(x, 0.02, q.nose), side = m > 0 ? "L" : "R"
        func Z(_ q: [(Double, Double)]) -> [(Double, Double)] { q.map { (-$0.0, $0.1) } }
        p.spun(a[dark], c, Z([(17.3, 0.70), (18.2, 0.79), (20.0, 0.87), (23.0, 0.91), (26.5, 0.91), (28.4, 0.88)]), sides: 48); p.spun(a[steel], c, Z([(17.3, 0.70), (17.26, 0.685), (17.36, 0.66)]), sides: 48); p.spun(a[black], c, Z([(17.36, 0.66), (19.2, 0.58), (19.2, 0)]), sides: 40, out: false)
        p.spun(a[dark], c, Z([(15.55, 0), (15.75, 0.045), (17.4, 0.42), (18.6, 0.52), (19.2, 0.5)]), sides: 40) // the spike in the mouth
        p.spun(a[dark], c, Z([(28.4, 0.88), (29.3, 0.85), (30.2, 0.78), (30.9, 0.70), (30.9, 0.67), (30.0, 0.70), (29.2, 0.58)]), sides: 48); p.spun(a[black], c, Z([(29.2, 0.585), (29.15, 0)]), sides: 36)
        for k in 0..<26 { let g = Double(k) / 26 * 2 * .pi, d = V3(cos(g), sin(g), 0); p.tube(a[burnt], c + d * 0.853 - V3(0, 0, 29.3), c + d * 0.703 - V3(0, 0, 30.88), 0.014, sides: 5) }
        for k in 0..<18 { let g = Double(k) / 18 * 2 * .pi, d = V3(cos(g), sin(g), 0); p.tube(a[black], c + d * 0.90 - V3(0, 0, 25.2), c + d * 0.90 - V3(0, 0, 25.9), 0.026, sides: 5) } // doors that let air by
        q.fire(V3(x, 0.02, q.z(30.6)), wide: 0.58, far: 7.5)
        p.wing("airframe", matt, [q.sec(0, 24.6, 5.0, 0, 0.055), q.sec(0.55, 25.35, 4.15, 0, 0.05)], .fin, base: V3(x, 0.62, 0), out: normalize(V3(-0.268 * m, 1, 0)), up: normalize(V3(1, 0.268 * m, 0)), camber: 0, round: 0.01)
        let n = "stab" + side, R = V3(x, 0.62, 0), O2 = normalize(V3(-0.268 * m, 1, 0)); p.wing(n, matt, [q.sec(0.56, 25.35, 4.15, 0, 0.05), q.sec(2.72, 27.75, 1.95, 0, 0.04)], .fin, base: R, out: O2, up: normalize(V3(1, 0.268 * m, 0)), camber: 0, round: 0.05); p.turn(n, "rudder", 18, 0, R + V3(0, 0, q.z(27.6)), O2) // the whole fin turns
        let g = p["gear" + side], T = V3(2.45 * m, -0.15, q.z(22.1)), A = V3(2.54 * m, -1.90, q.z(22.3)); q.leg(g, top: T, axle: A, r: 0.13, wheels: [V3(2.12 * m, -1.90, q.z(22.3)), V3(2.54 * m, -1.90, q.z(22.3)), V3(2.96 * m, -1.90, q.z(22.3))], 0.45, 0.27, brace: V3(1.5 * m, -0.3, q.z(22.1))); p.turn("gear" + side, "gear", 88 * m, -88 * m, T, V3(0, 0, 1))
    }
    let can = q.st([(4.75, 0.04, 0.03, 0.62, 2), (5.5, 0.28, 0.24, 0.68, 1.9), (6.4, 0.40, 0.38, 0.74, 1.9), (7.2, 0.40, 0.40, 0.76, 1.9), (8.6, 0.30, 0.30, 0.78, 2), (10.0, 0.12, 0.13, 0.80, 2), (11, 0.03, 0.04, 0.84, 2)])
    p.body(p["canopy"][glass], q.st([(4.75, 0.04, 0.03, 0.62, 2), (5.5, 0.28, 0.24, 0.68, 1.9), (6.4, 0.40, 0.38, 0.74, 1.9), (7.2, 0.40, 0.40, 0.76, 1.9)]), step: 0.12, caps: (true, false)); p.body(p["canopy"][dark], [q.st([(7.2, 0.40, 0.40, 0.76, 1.9)])[0]] + Array(can.dropFirst(4)), step: 0.2)
    for x in [5.55, 6.35, 7.15] { p.hoop(p["canopy"][dark], can, z: q.z(x), r: 0.032, above: 0.74, lean: -0.15) }; p.hoop(p["canopy"][black], can, z: q.z(8.4), r: 0.028, above: 0.78)
    p.pilot(V3(0, 0.96, q.z(6.75)), helmet: white); p.body(p["pilot"][black], [.init(q.z(5.6), 0.20, 0.08, 0.76), .init(q.z(6.05), 0.30, 0.10, 0.78), .init(q.z(6.07), 0.02, 0.02, 0.78)], sides: 24)
    let g = p["gearN"], T = V3(0, -0.4, q.z(10.6)), A = V3(0, -2.03, q.z(10.8)); q.leg(g, top: T, axle: A, r: 0.09, wheels: [V3(0.2, -2.03, q.z(10.8)), V3(-0.2, -2.03, q.z(10.8))], 0.32, 0.17, brace: V3(0, -0.4, q.z(11.5))); p.turn("gearN", "gear", -95, 95, T, V3(1, 0, 0))
    try p.save(dir)
}

// ---- Airliners. The three share how they are put together; every size and outline is their own ----
struct Liner {
    var name = "", label = "", nose = 0.0, around = 12.4
    var hull: [(Double, Double, Double, Double, Double)] = [], belly: [(Double, Double, Double, Double, Double)] = []
    var wing: [(Double, Double, Double, Double, Double)] = [], flaps: [(String, Double, Double, Double, String, Double, Double)] = [], wingZ = (0.0, 0.0), span = 0.0, wingRound = 0.06
    var tail: [(Double, Double, Double, Double, Double)] = [], tailSpan = 0.0, elevator = (0.0, 0.0), tailZ = (0.0, 0.0)
    var fin: [(Double, Double, Double, Double)] = [], rudder = (0.0, 0.0), finZ = (0.0, 0.0, 0.0) // the last is its height
    var engine = V3(0, 0, 0), wide = 0.0, long = 0.0, flat = 0.0, teeth = 0, blades = 22, pylon = 0.0 // engine.x left, .y up, .z behind the nose; flat: how much of the underside is cut off
    var windows = (0.0, 0.0, 0.0), window = (0.0, 0.0, 0.0), gap: [(Double, Double)] = [], doors: [Double] = [], door = (0.0, 0.0), exits: [Double] = []
    var panes: [[(Double, Double)]] = [], post = (0.0, 0.0, 0.0)
    var mainTop = V3(0, 0, 0), mainAxle = V3(0, 0, 0), mainWheels: [V3] = [], mainR = (0.0, 0.0), noseTop = V3(0, 0, 0), noseAxle = V3(0, 0, 0), noseR = (0.0, 0.0), leg = 0.15
    var outer: V3?, outerPylon = 0.0, body: (V3, V3, [V3])?, upper: (Double, Double, Double)? // for the very large: a second engine each side, legs under the body, windows upstairs
    var tracks: [(Double, Double, Double, Double)] = [], main = 0, second = 0, base = 0xf1f3f3, low = 0xaab3ba, cone = (0.0, 0.0, 0.0)
}
func liner(_ k: Liner, paint livery: (Real, CGContext) -> Void) throws {
    let p = Plane(k.name, z: (k.cone.0 - 0.2, k.nose + 0.1), around: k.around, wing: (k.span, k.wingZ.0, k.wingZ.1), tail: (k.tailSpan, k.tailZ.0, k.tailZ.1), fin: (k.finZ.0, k.finZ.1, 0, k.finZ.2)), q = Real(p, nose: k.nose), a = p["airframe"]
    let accent = mat("orange", k.main, 0.1, 0.35), cowl = mat("navy", ["a320": 0x1f7a8c, "b738": 0xaab2b8, "b789": 0x1c46a0, "b744": 0x0f3d46, "a388": 0x3d2466, "b77w": 0xd6333f][k.name] ?? k.base, 0.12, 0.3), s = q.hull(k.hull), wide = k.around / 12.4
    p.fill(p.hull, k.base); p.fill(p.top, 0xa9b1b7); p.fill(p.under, 0xb6bdc2); p.fill(p.tail, 0xb4bbc0); p.fill(p.fin, k.main)
    // A made-up airline's mark on the fin: none is a real one's
    p.on(p.fin) { c in
        let f = k.fin[k.fin.count - 2], x = k.nose - (f.1 + f.2 * 0.55), y = f.0 * 0.62, r = k.finZ.2 * 0.17
        func shape(_ hex: Int, _ at: [(Double, Double)]) { p.poly(c, hex, at.map { (x + $0.0 * r, y + $0.1 * r) }) }
        func ring(_ hex: Int, _ d: Double, _ n: Int = 28) { shape(hex, (0..<n).map { (d * cos(Double($0) / Double(n) * 2 * .pi), d * sin(Double($0) / Double(n) * 2 * .pi)) }) }
        finArt(p, c, k.name, x, y, r, k.main, k.second)
    }
    p.sides { c in
        livery(q, c); let back = k.windows.1
        for x in stride(from: k.nose * 0.26, through: back + 3, by: 2.7) { p.line(c, [(q.z(x), -k.around / 4), (q.z(x), k.around / 4)], 0.018, 0x20262b, 0.14) }
        var x = k.windows.0; while x < back { if !k.gap.contains(where: { x > $0.0 && x < $0.1 }) { let g = q.at(x, k.windows.2); p.pane(c, CGPath(roundedRect: CGRect(x: g.0 - k.window.0 / 2, y: g.1 - k.window.1 / 2, width: k.window.0, height: k.window.1), cornerWidth: k.window.0 * 0.42, cornerHeight: k.window.0 * 0.42, transform: nil)) }; x += k.window.2 }
        if let u = k.upper { var x = u.0; while x < u.1 { let g = q.at(x, u.2); p.pane(c, CGPath(roundedRect: CGRect(x: g.0 - k.window.0 / 2, y: g.1 - k.window.1 / 2, width: k.window.0, height: k.window.1), cornerWidth: k.window.0 * 0.42, cornerHeight: k.window.0 * 0.42, transform: nil)); x += k.window.2 } }
        for d in k.doors { q.box(c, d, k.door.1 * 0.17, k.door.0, k.door.1, 0.035, 0.14); let g = q.at(d, k.windows.2 + 0.1); p.pane(c, CGPath(roundedRect: CGRect(x: g.0 - 0.08, y: g.1 - 0.11, width: 0.16, height: 0.22), cornerWidth: 0.06, cornerHeight: 0.06, transform: nil)) }
        for e in k.exits { q.box(c, e, k.windows.2 - 0.05, 0.50, 0.95, 0.028, 0.1) }
        for e in [k.nose * 0.55, k.windows.1 - 2.5] { q.box(c, e, -1.05 * wide, 1.8 * wide, 1.25 * wide, 0.028, 0.05, 0.45) }
        for w in k.panes { q.pane(c, w, frame: 0.11 * wide) }
        for u in [-1.0, 1] { p.line(c, [(q.z(k.post.0), u * k.around / 4), (q.z(k.post.1), u * k.around / 4)], u > 0 ? k.post.2 : 0, k.base, 1) }
    }
    for ch in [p.top, p.under] { p.on(ch) { c in for m in [-1.0, 1] {
        let W = k.wing, tip = W[W.count - 2].0; for x in stride(from: W[0].0 + 1.5, through: tip - 0.5, by: 1.7 * wide) { p.line(c, [(m * x, k.wingZ.0), (m * x, k.wingZ.1)], 0.02, 0x20262b, 0.16) }
        let edge = W.filter { $0.0 <= k.span * 0.93 }; p.line(c, edge.map { (m * $0.0, k.nose - $0.1 - 0.10 * wide) }, 0.30 * wide, 0xdfe4e6, 0.95); p.line(c, edge.map { (m * $0.0, k.nose - $0.1 - $0.2 * 0.2 - 0.25) }, 0.03, 0x20262b, 0.35); p.line(c, edge.map { (m * $0.0, k.nose - $0.1 - $0.2 * 0.62) }, 0.03, 0x20262b, 0.35)
        if ch.r == p.top.r { for j in 0..<4 { let f = 0.42 + Double(j) * 0.085, x = k.span * f, g = W.lastIndex { $0.0 <= x }!, u = W[g], v = W[min(g + 1, W.count - 1)], t = (x - u.0) / max(v.0 - u.0, 0.01), z = k.nose - (u.1 + (v.1 - u.1) * t) - (u.2 + (v.2 - u.2) * t) * 0.60, w = k.span * 0.078, sl = (v.1 + v.2 * 0.6 - u.1 - u.2 * 0.6) / max(v.0 - u.0, 0.01); p.poly(c, 0x929ba2, [(m * x, z), (m * (x + w), z - w * sl), (m * (x + w), z - w * sl - 0.5 * wide), (m * x, z - 0.5 * wide)]); p.line(c, [(m * x, z), (m * (x + w), z - w * sl), (m * (x + w), z - w * sl - 0.5 * wide), (m * x, z - 0.5 * wide), (m * x, z)], 0.025, 0x20262b, 0.45) } }
    } } }
    p.on(p.tail) { c in for m in [-1.0, 1] { p.line(c, k.tail.map { (m * $0.0, k.nose - $0.1 - 0.08) }, 0.22 * wide, 0xdfe4e6, 0.95); p.line(c, k.tail.map { (m * $0.0, k.nose - $0.1 - $0.2 * 0.68) }, 0.025, 0x20262b, 0.35) } }

    p.body(a[paint], s, sides: 72, step: 0.3 * wide); p.body(a[grey], q.st(k.belly), sides: 40, step: 0.4)
    p.spun(a[burnt], V3(0, k.cone.1, k.cone.0 + 0.1), [(0.1, k.cone.2), (-0.10, k.cone.2 * 0.92), (-0.10, k.cone.2 * 0.7), (0.05, k.cone.2 * 0.6), (0.05, 0)], sides: 20)
    p.pair("airframe", paint, k.wing.map { q.sec($0.0, $0.1, $0.2, $0.3, $0.4) }, .wing, camber: 0.014, flaps: k.flaps, round: k.wingRound)
    p.pair("airframe", paint, k.tail.map { q.sec($0.0, $0.1, $0.2, $0.3, $0.4) }, .tail, camber: 0, flaps: [("elevator", k.elevator.0, k.elevator.1, 0.70, "elevator", 20, 20)], round: 0.12)
    p.wing("airframe", paint, k.fin.map { q.sec($0.0, $0.1, $0.2, 0, $0.3) }, .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder", from: k.rudder.0, to: k.rudder.1, at: 0.69, drive: "rudder", factor: 22)], round: 0.14)
    for m in [-1.0, 1] { let side = m > 0 ? "L" : "R", R = k.wide, L = k.long
        for (E, pylon, tag) in [(k.engine, k.pylon, "")] + (k.outer.map { [($0, k.outerPylon, "2")] } ?? []) { let c = V3(E.x * m, E.y, k.nose - E.z)
        // Cowling: a turned shape whose underside is pressed flat where the real one is
        func press(_ mesh: Mesh, _ from: Int) { for i in from..<mesh.t.count { let z = mesh.t[i].p.z - c.z, f = max(0, min(1, 1 + z / (L * 0.8))), y = mesh.t[i].p.y - c.y, limit = -R * (1 - k.flat); if k.flat > 0, y < limit { mesh.t[i].p.y = c.y + y + (limit - y) * f; mesh.t[i].p.x += (mesh.t[i].p.x - c.x) * 0.10 * f } } }
        let sleeve = "sleeve" + side + tag // the back of the cowling, which slides away after landing and lets the thrust out forwards through the grilles under it
        p[sleeve].moves = [["kind": "slide", "drive": "reverse", "factor": 0.23 * L, "centre": [0, 0, 0], "axis": [0, 0, -1]]]
        func shell(_ mt: Mat, _ prof: [(Double, Double)], out: Bool = true, sides: Int = 48, on node: Node? = nil) { let g = (node ?? a)[mt], n = g.t.count; p.spun(g, c, prof.map { (-$0.0 * L, $0.1 * R) }, sides: sides, out: out); press(g, n) }
        shell(steel, [(0.045, 0.94), (0.012, 0.90), (0, 0.855), (0.012, 0.81), (0.05, 0.785)]); shell(cowl, [(0.045, 0.94), (0.14, 0.985), (0.32, 1.0), (0.525, 0.988), (0.527, 0.955)]); shell(cowl, [(0.527, 0.955), (0.53, 0.988), (0.55, 0.985), (0.78, 0.91), (0.94, 0.825)], on: p[sleeve])
        shell(dark, [(0.52, 0.955), (0.66, 0.925), (0.80, 0.865)]); for j in 0..<7 { let x = 0.545 + Double(j) * 0.034, r = 0.960 - Double(j) * 0.0125; shell(steel, [(x, r - 0.012), (x + 0.004, r + 0.004), (x + 0.011, r + 0.002), (x + 0.013, r - 0.014)], sides: 32) } // the grilles
        shell(grey, [(0.05, 0.785), (0.15, 0.79), (0.27, 0.80)], out: false); p.spun(a[black], c, [(-0.27 * L, R * 0.80), (-0.27 * L, 0)], sides: 40)
        shell(accent, [(0.60, 0.978), (0.66, 0.960)], on: p[sleeve])
        if k.teeth > 0 { let n = k.teeth * 2; p.loft(p[sleeve][cowl], [0, 1, 2].map { r in (0..<n).map { j in let g = Double(j) / Double(n) * 2 * .pi, tip = j % 2 == 0, x = r == 0 ? 0.94 : r == 1 ? (tip ? 1.0 : 0.945) : 0.93, rr = (r == 0 ? 0.825 : r == 1 ? (tip ? 0.785 : 0.82) : 0.775) * R; return Corner(p: c + V3(cos(g) * rr, sin(g) * rr, -x * L)) } }, caps: (false, false)) } // toothed edge that quietens the jet
        else { shell(cowl, [(0.94, 0.825), (1.0, 0.79), (1.0, 0.77), (0.9, 0.80)], on: p[sleeve]) }
        p.spun(a[dark], c, [(-0.90 * L, R * 0.80), (-0.90 * L, R * 0.45)], sides: 40)
        p.spun(a[burnt], c, [(-0.88 * L, R * 0.60), (-1.02 * L, R * 0.575), (-1.24 * L, R * 0.42), (-1.24 * L, R * 0.395), (-1.16 * L, R * 0.36)], sides: 36); p.spun(a[steel], c, [(-1.16 * L, R * 0.36), (-1.24 * L, R * 0.29), (-1.43 * L, 0.02)], sides: 28)
        let fan = "fan" + side + tag, f = p[fan], F = -0.24 * L; p.turn(fan, "spin", 40, 0, c, V3(0, 0, 1)); p.spun(f[grey], c, [(F, R * 0.24), (F + 0.22 * R, R * 0.21), (F + 0.42 * R, R * 0.11), (F + 0.50 * R, 0)], sides: 28)
        f[white].t += [Corner(p: c + V3(0.02 * R, 0.165 * R, F + 0.36 * R)), Corner(p: c + V3(0.09 * R, 0.07 * R, F + 0.475 * R)), Corner(p: c + V3(-0.03 * R, 0.10 * R, F + 0.455 * R))]
        for j in 0..<k.blades { let g = Double(j) / Double(k.blades) * 2 * .pi, d = V3(sin(g), cos(g), 0), e = V3(cos(g), -sin(g), 0), w = R * 1.05 / Double(k.blades) * 2.1; func b(_ r: Double, _ s: Double, _ tw: Double) -> (V3, V3) { let v = e * (cos(tw) * w * s) + V3(0, 0, sin(tw) * w * s), m = c + d * (r * R) + V3(0, 0, F + 0.12 * R); return (m - v, m + v) }
            let r = [b(0.20, 0.5, 1.0), b(0.50, 0.85, 0.75), b(0.77, 1.05, 0.5)]; for i in 0..<2 { p.quad(f[steel], Corner(p: r[i].0), Corner(p: r[i].1), Corner(p: r[i + 1].1), Corner(p: r[i + 1].0)) } }
        let under = pylon - c.y; p.loft(a[cowl], [(R * 0.55, -0.35 * L, -1.15 * L, 0.10), (R * 0.93, -0.30 * L, -1.35 * L, 0.17), (under * 0.6 + R * 0.4, -0.62 * L, -1.55 * L, 0.17), (under, -0.95 * L, -1.7 * L, 0.15)].map { (y, z0, z1, w) in (0..<20).map { j in let t = Double(j) / 20 * 2 * .pi, zc = (z0 + z1) / 2, h = (z0 - z1) / 2; return Corner(p: V3(c.x + sin(t) * w * wide, c.y + y, c.z + zc + cos(t) * h)) } })
        }
        for (x, at, y, l) in k.tracks { let z = q.z(at); p.body(a[grey], [.init(z + l * 0.55, 0.02, 0.02, y, x: x * m), .init(z + l * 0.2, 0.11 * wide, 0.17 * wide, y - 0.04, x: x * m), .init(z - l * 0.25, 0.09 * wide, 0.13 * wide, y - 0.05, x: x * m), .init(z - l * 0.6, 0.015, 0.02, y - 0.02, x: x * m)], sides: 16, step: 0.25) }
        func G(_ v: V3) -> V3 { V3(v.x * m, v.y, q.z(v.z)) }
        let n = "gear" + side; q.leg(p[n], top: G(k.mainTop), axle: G(k.mainAxle), r: k.leg, wheels: k.mainWheels.map(G), k.mainR.0, k.mainR.1, brace: G(V3(k.mainTop.x - 1.1 * wide, k.mainTop.y - 0.2, k.mainTop.z))); p.tube(p[n][white], G(k.mainTop + V3(0, -0.2, -1.1 * wide)), G(k.mainTop + (k.mainAxle - k.mainTop) * 0.5), k.leg * 0.4); p.turn(n, "gear", 86 * m, -86 * m, G(k.mainTop), V3(0, 0, 1))
        if let b = k.body { let n = "gearB" + side; q.leg(p[n], top: G(b.0), axle: G(b.1), r: k.leg, wheels: b.2.map(G), k.mainR.0, k.mainR.1, brace: G(b.0 + V3(0, 0, -1.6))); p.turn(n, "gear", -86, 86, G(b.0), V3(1, 0, 0)) }
    }
    let g = p["gearN"], T = V3(0, k.noseTop.y, q.z(k.noseTop.z)), A = V3(0, k.noseAxle.y, q.z(k.noseAxle.z)); q.leg(g, top: T, axle: A, r: k.leg * 0.68, wheels: [A + V3(k.noseAxle.x, 0, 0), A - V3(k.noseAxle.x, 0, 0)], k.noseR.0, k.noseR.1, brace: T + V3(0, 0, 0.95 * wide)); p.turn("gearN", "gear", -95, 95, T, V3(1, 0, 0))
    let roof = s.map { $0.y + $0.h }.max()!; for x in [k.nose * 0.5, k.nose * 1.15] { p.loft(a[white], [(roof - 0.04, 0.0), (roof + 0.3, -0.18)].map { y, b in (0..<12).map { j in let t = Double(j) / 12 * 2 * .pi; return Corner(p: V3(sin(t) * 0.02, y, q.z(x) + b + cos(t) * 0.2)) } }) }
    p.spun(a[accent], V3(0, roof - 0.02, q.z(k.nose * 0.85)), axis: V3(0, 1, 0), [(0, 0.1), (0.1, 0.08), (0.14, 0)], sides: 16)
    try p.save(dir)
}

// A320: 37.57 m long, 35.8 m across with its upright tips. Round nose, 3.95 m wide
func airbus() throws {
    var k = Liner(); k.name = "a320"; k.nose = 17.1; k.around = 12.7; k.main = 0x1f7a8c; k.second = 0x12495a
    k.hull = [(0, 0.04, 0.04, -0.62, 2), (0.15, 0.37, 0.34, -0.61, 2), (0.6, 0.82, 0.76, -0.54, 2), (1.3, 1.22, 1.17, -0.40, 2), (2.2, 1.56, 1.60, -0.20, 2), (3.4, 1.83, 1.93, -0.06, 2), (5.0, 1.965, 2.06, 0, 2), (6.2, 1.975, 2.07, 0, 2), (24.3, 1.975, 2.07, 0, 2), (27.5, 1.80, 1.87, 0.18, 2), (31, 1.30, 1.42, 0.58, 2), (34.4, 0.70, 0.82, 1.02, 2), (36.8, 0.30, 0.38, 1.30, 2), (37.35, 0.18, 0.23, 1.36, 2)]
    k.belly = [(10.4, 0.3, 0.1, -1.85, 2.4), (11.8, 1.75, 0.55, -1.70, 2.8), (14.5, 2.08, 0.72, -1.62, 3), (18.6, 2.08, 0.72, -1.62, 3), (20.8, 1.5, 0.45, -1.7, 2.6), (22.2, 0.2, 0.08, -1.9, 2.2)]
    k.wing = [(1.0, 11.35, 6.75, -1.28, 0.14), (1.97, 11.90, 6.12, -1.20, 0.14), (6.40, 14.22, 3.82, -0.78, 0.118), (16.75, 19.62, 1.62, 0.16, 0.10), (17.10, 19.88, 1.52, 0.26, 0.09), (17.36, 20.14, 1.40, 0.52, 0.085), (17.52, 20.42, 1.26, 0.95, 0.08), (17.86, 21.35, 0.62, 2.55, 0.07)]
    k.flaps = [("flapA", 2.3, 6.3, 0.80, "flaps", -34, -34), ("flapB", 6.45, 13.0, 0.75, "flaps", -32, -32), ("aileron", 13.2, 16.5, 0.73, "aileron", -18, 18)]; k.span = 18.0; k.wingZ = (-6.0, 6.6)
    k.tail = [(0.3, 31.0, 4.2, 0.82, 0.10), (6.22, 34.75, 1.45, 1.40, 0.09)]; k.tailSpan = 6.4; k.tailZ = (-19.9, -13.6); k.elevator = (0.9, 6.0)
    k.fin = [(1.4, 27.6, 7.6, 0.03), (2.0, 29.2, 6.1, 0.09), (7.86, 34.15, 2.15, 0.09)]; k.rudder = (2.25, 7.6); k.finZ = (-20.0, -10.2, 8.0)
    k.engine = V3(5.75, -1.98, 10.9); k.wide = 1.17; k.long = 3.35; k.pylon = -0.98; k.blades = 26
    k.windows = (6.55, 29.2, 0.52); k.window = (0.23, 0.33, 0.533); k.gap = [(14.35, 14.45)]; k.doors = [5.15, 30.35]; k.door = (0.83, 1.85); k.exits = [15.0, 16.07]
    k.panes = [[(1.62, 2.2), (1.55, 0.86), (1.93, 0.62), (2.52, 1.26), (2.62, 2.2)], [(2.03, 0.60), (2.60, 1.24), (3.10, 1.28), (2.80, 0.56)], [(2.92, 0.56), (3.20, 1.28), (3.45, 1.22), (3.72, 0.92), (3.72, 0.60)]]; k.post = (1.3, 2.9, 0.13)
    k.mainTop = V3(3.55, -1.05, 17.55); k.mainAxle = V3(3.80, -3.22, 17.71); k.mainWheels = [V3(3.34, -3.22, 17.71), V3(4.26, -3.22, 17.71)]; k.mainR = (0.58, 0.40); k.noseTop = V3(0, -1.7, 4.85); k.noseAxle = V3(0.25, -3.42, 5.07); k.noseR = (0.38, 0.22); k.leg = 0.15
    k.tracks = [(3.9, 17.75, -1.12, 2.3), (7.9, 18.25, -0.80, 2.1), (11.2, 19.35, -0.50, 1.8)]; k.cone = (-20.3, 1.37, 0.18)
    try liner(k) { q, c in sideArt(q, c, "a320", k.low) }
}
// ---- liveries: every airline here is invented ----
func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ n: Int = 20) -> [(Double, Double)] {
    var out: [(Double, Double)] = []
    for i in 0..<n { let t = Double(i) / Double(n) * 2 * Double.pi; out.append((x + w * cos(t), y + h * sin(t))) }
    return out
}
/// A band whose top edge is a wave, filled down to the keel.
func swell(_ from: Double, _ to: Double, _ y: Double, _ high: Double, _ long: Double, _ shift: Double, _ keel: Double) -> [(Double, Double)] {
    var out: [(Double, Double)] = []
    var x = from
    while x <= to { out.append((x, y + high * sin((x + shift) / long * 2 * Double.pi))); x += long / 12 }
    out.append((to, keel)); out.append((from, keel))
    return out
}
/// A small fish heading for the nose.
func fish(_ q: Real, _ c: CGContext, _ x: Double, _ y: Double, _ r: Double, _ hex: Int, _ eye: Int) {
    q.poly(c, hex, oval(x, y, r, r * 0.38))
    q.poly(c, hex, [(x + r * 0.8, y), (x + r * 1.6, y + r * 0.42), (x + r * 1.35, y), (x + r * 1.6, y - r * 0.42)])
    q.poly(c, eye, oval(x - r * 0.6, y + r * 0.07, r * 0.1, r * 0.1, 8))
}
func sideArt(_ q: Real, _ c: CGContext, _ name: String, _ low: Int) {
    let white = 0xffffff
    func belly(_ hex: Int, _ at: [(Double, Double)]) { q.poly(c, hex, at) }
    switch name {
    case "a320": // Sardine Air: the sea along the belly, with the shoal
        belly(low, [(-1, -1.35), (38, -1.35), (38, -4), (-1, -4)])
        belly(0x9fd8dc, swell(3, 39, -0.35, 0.22, 7, 0, -4))
        belly(0x1f7a8c, swell(4, 39, -0.75, 0.25, 6, 2, -4))
        belly(0x12495a, swell(6, 39, -1.30, 0.20, 5, 4, -4))
        belly(0x1f7a8c, [(28.5, -1.2), (31, 0.2), (33, 2.6), (39, 2.6), (39, -4), (28.5, -4)])
        var x = 7.0, n = 0
        while x < 28 { fish(q, c, x, n % 2 == 0 ? -0.95 : -1.25, 0.42, 0xeef6f7, 0x12495a); x += 1.75; n += 1 }
        titles(q, c, "Sardine Air", 1.30, 0x12495a, 9.4, 1.50)
        titles(q, c, "PACKED WITH CARE", 0.36, 0x1f7a8c, 20.5, 1.40)
    case "b738": // Ryan-Bare: the paint was never finished
        belly(low, [(-1, -1.30), (40, -1.30), (40, -4), (-1, -4)])
        belly(0xaab2b8, [(21, 3), (23.5, 1.9), (22, 1.2), (25, 0.5), (21.5, -0.4), (24, -1.1), (22.5, -3), (41, -3), (41, 3)])
        belly(0xb9c63f, [(17.5, -0.35), (21.8, -0.25), (21.6, -1.35), (17.7, -1.45)])
        belly(0xb9c63f, [(27, 1.5), (30.5, 1.4), (30.4, 0.2), (27.2, 0.3)])
        belly(0xc8ced2, [(6, -0.6), (9.5, -0.55), (9.3, -1.5), (6.2, -1.45)])
        for (x, y) in [(17.4, -0.35), (21.4, -0.3), (26.9, 1.5), (30.2, 1.35), (6.0, -0.6), (9.2, -0.55)] { belly(0xe9d79a, [(x - 0.35, y - 0.1), (x + 0.25, y + 0.28), (x + 0.45, y + 0.05), (x - 0.15, y - 0.33)]) }
        var x = 23.5
        while x < 36 { for y in [-0.9, 0.0, 0.9] { belly(0x6f777d, oval(x, y, 0.06, 0.06, 6)) }; x += 0.9 }
        titles(q, c, "Ryan-Bare", 1.20, 0x16181a, 10.0, 1.48)
        titles(q, c, "WE GET YOU THERE. THAT'S IT.", 0.34, 0x16181a, 11.0, -0.20)
        titles(q, c, "PAINT EXTRA", 0.42, 0x5a6410, 19.6, -0.88)
    case "b789": // Brittle Airways: fine china, already cracked
        belly(low, [(-1, -1.85), (63, -1.85), (63, -5), (-1, -5)])
        belly(0x1c46a0, swell(6, 64, -1.25, 0.16, 3.2, 0, -5))
        belly(0xffffff, swell(7, 64, -1.75, 0.16, 3.2, 1.6, -2.15))
        var x = 9.0
        while x < 46 { for i in 0..<5 { let t = Double(i) / 5 * 2 * Double.pi; belly(white, oval(x + 0.34 * cos(t), -2.55 + 0.34 * sin(t), 0.22, 0.22, 10)) }; belly(0x8fb0ea, oval(x, -2.55, 0.17, 0.17, 10)); x += 2.6 }
        belly(0x1c46a0, [(47, -3), (52, -0.6), (56, 1.4), (59, 4), (66, 4), (66, -3)])
        for (ax, ay) in [(13.0, 2.9), (31.0, 2.9), (43.0, -1.2)] {
            var at: [(Double, Double)] = [(ax, ay)]
            for (dx, dy) in [(0.9, -0.8), (0.3, -1.4), (1.5, -2.1), (1.1, -2.9), (2.0, -3.9)] { at.append((ax + dx, ay + dy)) }
            q.line(c, at, 0.07, 0x2b3038, 0.9)
            q.line(c, [at[2], (ax + 2.1, ay - 1.3), (ax + 2.6, ay - 1.7)], 0.045, 0x2b3038, 0.9)
        }
        titles(q, c, "Brittle Airways", 1.75, 0x1c46a0, 21.0, 1.75)
        belly(0xc8242c, [(35.2, 0.15), (43.2, 0.15), (43.2, -0.95), (35.2, -0.95)])
        titles(q, c, "FRAGILE", 0.78, white, 39.2, -0.40)
        titles(q, c, "HANDLE WITH CARE", 0.46, 0x1c46a0, 20.5, -0.55)
    case "b744": // Quant-Us: nobody can work out when it leaves
        belly(low, [(-1, -1.95), (70, -1.95), (70, -6), (-1, -6)])
        belly(0x0f3d46, swell(5, 71, -1.55, 0.10, 20, 0, -6))
        var x = 6.0
        while x < 62 { q.line(c, [(x, -1.55), (x, -3.2)], 0.035, 0x6fb7b0, 0.6); x += 1.6 }
        for y in [-2.1, -2.7] { q.line(c, [(6, y), (62, y)], 0.035, 0x6fb7b0, 0.6) }
        for (hex, shift, wide) in [(0xff9f1c, 0.0, 0.17), (0x35c7b5, 3.1, 0.10)] {
            var at: [(Double, Double)] = [], z = 5.0
            while z < 60 { let grow = 0.15 + (z - 5) / 55 * 1.25; at.append((z, -1.35 + grow * sin((z + shift) / 6.5 * 2 * Double.pi))); z += 0.5 }
            q.line(c, at, wide, hex, 1)
            for i in stride(from: 6, to: at.count, by: 9) { belly(hex, oval(at[i].0, at[i].1, 0.22, 0.22, 10)) }
        }
        belly(0x0f3d46, [(56, -3), (60, -0.4), (63.5, 2.0), (66, 5), (73, 5), (73, -3)])
        titles(q, c, "Quant-Us", 2.30, 0x0f3d46, 27.0, 1.70)
        titles(q, c, "ETA \u{2248} PENDING", 0.62, 0xd9780a, 41.0, 1.55)
    case "a388": // Mirage Air: a desert horizon that shimmers
        belly(low, [(-1, -2.4), (73, -2.4), (73, -7), (-1, -7)])
        belly(0xe9c48a, swell(5, 74, -1.55, 0.35, 23, 0, -7))
        belly(0xd99a55, swell(9, 74, -2.15, 0.45, 19, 7, -7))
        belly(0x8a3f6b, swell(14, 74, -2.85, 0.40, 26, 3, -7))
        belly(0x3d2466, swell(20, 74, -3.35, 0.30, 17, 9, -7))
        for i in 0..<7 { let y = -0.85 - Double(i) * 0.27, from = 30.0 + Double(i * i % 5) * 2.5; q.line(c, [(from, y), (from + 9 + Double(i), y)], 0.09, 0xd99a55, 0.75) }
        belly(0x3d2466, [(52, -3), (58, -0.9), (63, 1.8), (66, 6), (75, 6), (75, -3)])
        belly(0xe9c48a, [(49.5, -3), (52, -3), (58, -0.9), (63, 1.8), (66, 6), (64.6, 6), (61.4, 1.8), (56, -1.0)])
        titles(q, c, "Mirage Air", 3.10, 0x3d2466, 22.0, 0.95)
        titles(q, c, "ALMOST LUXURY", 0.80, 0x8a3f6b, 41.0, 0.80)
    case "b77w": // Divided: torn down the middle, names and all
        belly(low, [(-1, -1.95), (74, -1.95), (74, -5), (-1, -5)])
        var tear: [(Double, Double)] = []
        for i in 0...8 { tear.append((36 + (i % 2 == 0 ? -1.2 : 1.2), 4.0 - Double(i))) }
        belly(0x1556a8, [(5, -0.9), (5, -5)] + [(35.2, -5)] + tear.reversed().map { ($0.0 - 0.8, min($0.1, -0.9)) } + [(35.2, -0.9)])
        belly(0xd6333f, [(75, -5), (75, -0.9)] + [(36.8, -0.9)] + tear.map { ($0.0 + 0.8, min($0.1, -0.9)) } + [(36.8, -5)])
        belly(0x1556a8, [(tear[0].0 - 3.4, 4)] + tear.map { ($0.0 - 3.4, $0.1) } + tear.reversed().map { ($0.0 - 1.0, $0.1) })
        belly(0xd6333f, [(tear[0].0 + 1.0, 4)] + tear.map { ($0.0 + 1.0, $0.1) } + tear.reversed().map { ($0.0 + 3.4, $0.1) })
        belly(0xd6333f, [(60, -3), (63, -0.6), (66, 1.6), (68, 5), (75, 5), (75, -3)])
        let noseLeft = c.ctm.d > 0 // the halves of the name swap places on the other side, so that it reads the right way
        titles(q, c, "DIVI", 2.20, 0x1556a8, noseLeft ? 25.5 : 46.5, 1.85)
        titles(q, c, "DED", 2.20, 0xd6333f, noseLeft ? 46.5 : 25.5, 1.85)
        titles(q, c, "SEATS TOGETHER NOT INCLUDED", 0.55, 0x1c2430, 19.0, -0.30)
    default: // Scare France: a night flight through a storm
        belly(0x241a45, swell(9, 63, -0.10, 0.22, 9, 0, -3))
        belly(0x4a2f7a, swell(14, 63, -0.65, 0.18, 7, 3, -3))
        for x in [17.0, 27.0, 37.0, 47.0] { belly(0xffd23e, [(x + 0.9, 0.05), (x - 0.3, -0.75), (x + 0.35, -0.75), (x - 0.7, -1.6), (x + 1.25, -0.52), (x + 0.55, -0.52), (x + 1.7, 0.05)]) }
        for x in [22.5, 32.5, 42.5] { belly(0xf4f5f4, [(x, -0.55), (x + 0.35, -0.3), (x + 0.5, -0.5), (x + 0.65, -0.3), (x + 1.0, -0.55), (x + 1.9, -0.25), (x + 1.5, -0.8), (x + 1.15, -0.65), (x + 0.5, -0.95), (x - 0.15, -0.65), (x - 0.5, -0.8), (x - 0.9, -0.25)]) }
        titles(q, c, "Scare France", 0.95, 0x241a45, 17.0, 0.95)
        titles(q, c, "HOLD ON", 0.42, 0x4a2f7a, 33.0, 0.88)
    }
}
/// The tail of each, painted on a fin already filled with the airline's main colour. Drawn the same from both sides, so no lettering.
func finArt(_ p: Plane, _ c: CGContext, _ name: String, _ x: Double, _ y: Double, _ r: Double, _ main: Int, _ second: Int) {
    func shape(_ hex: Int, _ at: [(Double, Double)]) { p.poly(c, hex, at.map { (x + $0.0 * r, y + $0.1 * r) }) }
    func stroke(_ hex: Int, _ w: Double, _ at: [(Double, Double)]) { p.line(c, at.map { (x + $0.0 * r, y + $0.1 * r) }, w * r, hex, 1) }
    func disc(_ hex: Int, _ a: Double, _ b: Double, _ w: Double, _ h: Double) { shape(hex, oval(a, b, w, h, 24)) }
    func wave(_ hex: Int, _ at: Double, _ high: Double, _ shift: Double) { shape(hex, swell(-8, 8, at, high, 2.6, shift, -9)) }
    switch name {
    case "a320":
        wave(0x9fd8dc, -1.0, 0.25, 0); wave(0x12495a, -1.5, 0.25, 1.3)
        disc(0xffffff, 0, 0.35, 1.5, 0.62); shape(0xffffff, [(-1.2, 0.35), (-2.3, 1.05), (-2.0, 0.35), (-2.3, -0.35)])
        disc(main, 0.9, 0.5, 0.13, 0.13); stroke(main, 0.08, [(0.4, 0.88), (0.2, 0.35), (0.4, -0.18)])
        for (a, b, d) in [(2.0, 1.2, 0.18), (2.35, 1.8, 0.12), (1.75, 2.2, 0.09)] { disc(0xcdeef0, a, b, d, d) }
    case "b738":
        shape(second, [(-4, -2.2), (0.6, 1.9), (1.5, 1.4), (1.0, 1.0), (2.3, 1.3), (-2.4, -2.9)])
        for (a, b) in [(1.6, 1.9), (2.1, 0.8), (-0.4, -2.0), (0.9, -1.1)] { disc(second, a, b, 0.13, 0.17) }
        for i in -4...4 { disc(0x6f777d, Double(i) * 0.55, -0.2 + Double(i) * 0.02, 0.07, 0.07) }
        shape(0xe9d79a, [(-2.2, 1.5), (-0.7, 2.3), (-0.45, 1.9), (-1.95, 1.1)])
    case "b789":
        shape(0xffffff, [(-1.5, 0.7), (1.5, 0.7), (1.15, -0.7), (0.6, -1.15), (-0.6, -1.15), (-1.15, -0.7)])
        stroke(0xffffff, 0.24, [(1.35, 0.35), (2.2, 0.25), (2.1, -0.45), (1.1, -0.65)])
        shape(0xffffff, [(-2.0, -1.35), (2.0, -1.35), (1.5, -1.65), (-1.5, -1.65)])
        stroke(main, 0.13, [(-1.45, 0.15), (1.45, 0.15)])
        stroke(second, 0.15, [(-0.1, 0.75), (0.35, 0.15), (-0.15, -0.35), (0.25, -0.7), (0.0, -1.2)])
    case "b744":
        for i in -4...4 { stroke(0x2f6a70, 0.04, [(Double(i) * 0.8, -4), (Double(i) * 0.8, 4)]); stroke(0x2f6a70, 0.04, [(-4, Double(i) * 0.8), (4, Double(i) * 0.8)]) }
        for (hex, shift, w) in [(second, 0.0, 0.24), (0x35c7b5, 1.6, 0.14)] {
            var at: [(Double, Double)] = []
            for i in 0...40 { let a = -2.8 + Double(i) * 0.14; at.append((a, (0.35 + Double(i) / 40) * sin(a * 2.2 + shift))) }
            stroke(hex, w, at)
        }
        disc(0xffffff, 0, 0, 0.28, 0.28)
    case "a388":
        var sun: [(Double, Double)] = []
        for i in 0...18 { let t = Double(i) / 18 * Double.pi; sun.append((1.6 * cos(t), 1.6 * sin(t))) }
        shape(0xe9c48a, sun)
        for (b, w) in [(-0.35, 2.3), (-0.8, 1.7), (-1.2, 1.15), (-1.55, 0.6)] { shape(second, [(-w, b), (w, b), (w - 0.15, b + 0.22), (-w + 0.15, b + 0.22)]) }
        wave(0x8a3f6b, -2.0, 0.3, 0.8)
    case "b77w":
        var tear: [(Double, Double)] = []
        for i in 0...10 { tear.append((i % 2 == 0 ? -0.5 : 0.5, 5.0 - Double(i))) }
        shape(second, [(6, 5)] + tear + [(6, -5)])
        shape(0xffffff, tear.map { ($0.0 - 0.18, $0.1) } + tear.reversed().map { ($0.0 + 0.18, $0.1) })
    default:
        shape(0xffd23e, [(0.5, 1.6), (-0.9, -0.15), (-0.1, -0.15), (-0.6, -1.7), (1.0, 0.3), (0.15, 0.3), (1.2, 1.6)])
    }
}
/// The name along the side, right way round on both sides.
func titles(_ q: Real, _ c: CGContext, _ s: String, _ size: Double, _ hex: Int, _ x: Double, _ y: Double) { let g = q.at(x, y), left = c.ctm.d > 0; c.saveGState(); c.translateBy(x: g.0, y: g.1); c.scaleBy(x: left ? -1 : 1, y: 1); c.scaleBy(x: size / 100, y: size / 100); c.concatenate(CGAffineTransform(a: 1, b: 0, c: 0.15, d: 1, tx: 0, ty: 0)); q.p.write(s, hex, .heavy, c); c.restoreGState() }

// 737-800: 39.47 m long, 35.79 m across. Pointed nose, low legs, cowlings pressed flat underneath, a long ridge running into the fin
func boeing737() throws {
    var k = Liner(); k.name = "b738"; k.nose = 19.1; k.around = 12.2; k.main = 0xaab2b8; k.second = 0xb9c63f
    k.hull = [(0, 0.03, 0.03, -0.62, 2), (0.2, 0.30, 0.27, -0.60, 2), (0.8, 0.72, 0.68, -0.52, 2), (1.5, 1.05, 1.02, -0.42, 2), (2.0, 1.25, 1.28, -0.30, 2), (2.6, 1.46, 1.60, -0.15, 2), (3.4, 1.67, 1.82, -0.06, 2), (4.8, 1.85, 1.98, 0, 2), (6, 1.88, 2.005, 0, 2), (25, 1.88, 2.005, 0, 2), (28.5, 1.72, 1.80, 0.17, 2), (32.5, 1.20, 1.33, 0.58, 2), (36, 0.64, 0.77, 1.00, 2), (38.6, 0.26, 0.36, 1.26, 2), (39.3, 0.12, 0.24, 1.32, 2)]
    k.belly = [(11.6, 0.3, 0.1, -1.80, 2.4), (13.2, 1.65, 0.50, -1.62, 2.8), (16, 1.98, 0.64, -1.56, 3), (20.8, 1.98, 0.64, -1.56, 3), (23, 1.4, 0.4, -1.65, 2.6), (24.6, 0.2, 0.08, -1.85, 2.2)]
    k.wing = [(1.0, 12.7, 8.4, -1.32, 0.13), (1.88, 13.55, 7.45, -1.24, 0.13), (4.6, 15.85, 5.15, -0.96, 0.12), (5.8, 16.52, 4.50, -0.84, 0.115), (16.7, 22.20, 1.72, 0.30, 0.10), (17.05, 22.45, 1.62, 0.40, 0.09), (17.32, 22.72, 1.48, 0.68, 0.085), (17.50, 23.05, 1.30, 1.12, 0.08), (17.88, 24.10, 0.62, 2.80, 0.07)]
    k.flaps = [("flapA", 2.1, 5.7, 0.80, "flaps", -36, -36), ("flapB", 5.9, 12.3, 0.75, "flaps", -34, -34), ("aileron", 12.6, 16.3, 0.74, "aileron", -18, 18)]; k.span = 18.0; k.wingZ = (-6.0, 6.6)
    k.tail = [(0.3, 32.6, 4.6, 0.70, 0.10), (7.17, 36.85, 1.45, 1.42, 0.09)]; k.tailSpan = 7.3; k.tailZ = (-20.0, -13.3); k.elevator = (1.0, 6.9)
    k.fin = [(1.5, 25.4, 11.0, 0.02), (2.02, 27.6, 9.2, 0.04), (2.55, 30.6, 6.45, 0.08), (9.18, 36.35, 1.98, 0.09)]; k.rudder = (2.7, 8.9); k.finZ = (-20.2, -6.2, 9.3)
    k.engine = V3(4.83, -1.90, 12.75); k.wide = 1.07; k.long = 3.45; k.flat = 0.13; k.pylon = -1.04; k.blades = 24
    k.windows = (6.2, 31.0, 0.50); k.window = (0.24, 0.34, 0.508); k.gap = [(13.0, 13.4)]; k.doors = [4.9, 32.1]; k.door = (0.80, 1.80); k.exits = [16.6, 17.6]
    k.panes = [[(1.98, 2.2), (1.86, 0.74), (2.22, 0.60), (2.66, 1.22), (2.72, 2.2)], [(2.32, 0.58), (2.74, 1.20), (3.22, 1.24), (3.02, 0.54)], [(3.13, 0.54), (3.33, 1.22), (3.78, 0.98), (3.70, 0.58)]]; k.post = (1.7, 3.0, 0.14)
    k.mainTop = V3(2.75, -1.0, 19.5); k.mainAxle = V3(2.86, -2.78, 19.69); k.mainWheels = [V3(2.43, -2.78, 19.69), V3(3.29, -2.78, 19.69)]; k.mainR = (0.565, 0.40); k.noseTop = V3(0, -1.6, 3.9); k.noseAxle = V3(0.2, -3.00, 4.09); k.noseR = (0.345, 0.20); k.leg = 0.14
    k.tracks = [(3.6, 20.7, -1.18, 2.3), (7.4, 21.0, -0.86, 2.2), (10.6, 21.95, -0.55, 1.9)]; k.cone = (-20.15, 1.33, 0.13)
    try liner(k) { q, c in sideArt(q, c, "b738", k.low) }
}

// 787-9: 62.8 m long, 60.1 m across. Wide body, smooth nose, wings that sweep up to raked points, toothed engine edges
func dreamliner() throws {
    var k = Liner(); k.name = "b789"; k.nose = 31; k.around = 18.4; k.main = 0x1c46a0; k.second = 0xc8242c
    k.hull = [(0, 0.05, 0.05, -0.98, 2), (0.25, 0.55, 0.50, -0.96, 2), (1.0, 1.17, 1.10, -0.80, 2), (2.2, 1.77, 1.75, -0.54, 2), (3.8, 2.31, 2.38, -0.28, 2), (5.8, 2.70, 2.82, -0.08, 2), (8.2, 2.885, 2.97, 0, 2), (40.5, 2.885, 2.97, 0, 2), (46, 2.62, 2.72, 0.24, 2), (51.5, 1.87, 2.00, 0.86, 2), (57, 0.98, 1.16, 1.55, 2), (61.3, 0.38, 0.48, 1.98, 2), (62.6, 0.14, 0.22, 2.08, 2)]
    k.belly = [(18.2, 0.4, 0.1, -2.7, 2.4), (20.6, 2.5, 0.75, -2.42, 2.8), (25, 3.0, 1.0, -2.32, 3), (32.5, 3.0, 1.0, -2.32, 3), (36, 2.1, 0.6, -2.45, 2.6), (38.4, 0.3, 0.1, -2.75, 2.2)]
    k.wing = [(1.5, 19.8, 13.3, -1.82, 0.13), (2.9, 20.9, 11.9, -1.68, 0.13), (9.8, 25.75, 7.05, -0.92, 0.112), (17.5, 31.05, 4.75, 0.05, 0.10), (25.2, 36.35, 2.75, 1.45, 0.095), (27.4, 38.35, 2.05, 2.05, 0.085), (29.0, 40.35, 1.25, 2.62, 0.08), (30.06, 42.0, 0.38, 3.06, 0.08)]
    k.flaps = [("flapA", 3.4, 9.2, 0.83, "flaps", -34, -34), ("flapB", 10.9, 18.6, 0.77, "flaps", -32, -32), ("aileron", 19.0, 24.8, 0.76, "aileron", -18, 18)]; k.span = 30.3; k.wingZ = (-12.0, 11.6); k.wingRound = 0.10
    k.tail = [(0.4, 50.6, 6.9, 1.35, 0.10), (9.4, 57.3, 2.15, 2.15, 0.09), (9.9, 58.0, 1.45, 2.2, 0.085)]; k.tailSpan = 10.0; k.tailZ = (-28.8, -19.2); k.elevator = (1.3, 9.0)
    k.fin = [(2.2, 44.2, 13.0, 0.03), (3.0, 46.6, 10.4, 0.08), (11.3, 54.3, 3.55, 0.09), (12.0, 55.2, 2.6, 0.085)]; k.rudder = (3.6, 11.4); k.finZ = (-27.2, -13.0, 12.2)
    k.engine = V3(9.73, -2.62, 19.6); k.wide = 1.80; k.long = 4.7; k.teeth = 18; k.pylon = -1.22; k.blades = 18
    k.windows = (9.4, 49.5, 0.78); k.window = (0.30, 0.48, 0.61); k.gap = [(20.2, 21.6), (37.0, 38.4)]; k.doors = [7.7, 20.9, 37.7, 50.5]; k.door = (1.07, 2.05)
    k.panes = [[(2.55, 3.0), (2.45, 0.70), (3.20, 0.42), (4.15, 1.46), (4.15, 3.0)], [(3.36, 0.40), (4.30, 1.44), (5.35, 1.44), (5.55, 0.86), (5.10, 0.42)]]; k.post = (2.1, 4.6, 0.17)
    k.mainTop = V3(4.5, -1.7, 31.4); k.mainAxle = V3(4.9, -4.33, 31.7); k.mainWheels = [V3(4.25, -4.33, 30.97), V3(5.55, -4.33, 30.97), V3(4.25, -4.33, 32.43), V3(5.55, -4.33, 32.43)]; k.mainR = (0.67, 0.50); k.noseTop = V3(0, -2.4, 5.6); k.noseAxle = V3(0.33, -4.49, 5.87); k.noseR = (0.51, 0.36); k.leg = 0.23
    k.tracks = [(6.4, 32.6, -1.55, 3.6), (13.2, 34.5, -0.75, 3.2), (18.6, 36.6, 0.0, 2.8)]; k.cone = (-31.5, 2.09, 0.14)
    try liner(k) { q, c in sideArt(q, c, "b789", k.low) }
}

// ---- Cessna 172S: 8.28 m long, 11 m across. The wing on top, held by struts, and a cabin with windows all round ----
func skyhawk() throws {
    let B = 0x1d3f73, R = 0xb5231f, base = 0xf4f4f1, body = mat("white", base, 0.1, 0.32), red = mat("orange", R, 0.1, 0.3)
    let p = Plane("c172", z: (-5.4, 2.7), around: 4.4, wing: (5.6, -1.3, 0.7), tail: (1.8, -5.4, -3.8), fin: (-5.8, -2.6, 0, 1.6)), q = Real(p, nose: 2.6), a = p["airframe"]
    let s = q.hull([(0.40, 0.23, 0.21, 0, 2.1), (0.45, 0.38, 0.32, -0.02, 2.4), (0.72, 0.44, 0.39, -0.04, 2.7), (1.2, 0.47, 0.44, -0.06, 2.8), (1.72, 0.50, 0.485, -0.05, 2.8), (1.95, 0.515, 0.54, 0.0, 2.8), (2.35, 0.53, 0.69, 0.14, 2.8), (2.7, 0.545, 0.75, 0.195, 2.9), (3.6, 0.54, 0.74, 0.195, 2.9), (4.2, 0.48, 0.63, 0.15, 2.7), (4.9, 0.36, 0.46, 0.13, 2.5), (5.8, 0.23, 0.32, 0.14, 2.2), (6.8, 0.125, 0.21, 0.16, 2), (7.6, 0.05, 0.13, 0.18, 2), (7.85, 0.02, 0.09, 0.18, 2)])
    for c in [p.hull, p.top, p.tail, p.fin] { p.fill(c, base) }; p.fill(p.under, 0xe2e4e4)
    p.sides { c in
        q.poly(c, B, [(0.3, 0.03), (1.7, 0.02), (4.4, 0.04), (7.9, 0.27), (7.9, 0.17), (4.4, -0.12), (1.7, -0.14), (0.3, -0.10)]); q.poly(c, R, [(0.3, -0.13), (1.7, -0.17), (4.4, -0.15), (7.9, 0.15), (7.9, 0.11), (4.4, -0.20), (1.7, -0.22), (0.3, -0.17)])
        q.pane(c, [(1.90, 1.0), (1.88, 0.52), (2.06, 0.38), (2.30, 0.40), (2.50, 0.78), (2.55, 1.0)], frame: 0.04)
        q.pane(c, [(2.40, 0.30), (2.62, 0.76), (3.18, 0.77), (3.20, 0.28)], frame: 0.035); q.pane(c, [(3.32, 0.28), (3.30, 0.77), (3.80, 0.72), (3.95, 0.32)], frame: 0.035); q.pane(c, [(4.10, 0.40), (3.98, 0.70), (4.42, 0.58), (4.82, 0.46)], frame: 0.03)
        q.line(c, [(2.30, 0.26), (2.34, -0.38), (3.22, -0.40), (3.26, 0.80)], 0.010, 0x101418, 0.6); q.line(c, [(3.02, 0.12), (3.16, 0.12)], 0.035, 0x30363b, 0.9)
        for x in [1.72, 5.2] { q.line(c, [(x, -0.5), (x, 0.6)], 0.008) }; q.line(c, [(0.5, 0.12), (1.72, 0.12)], 0.008)
        for k in 0..<4 { q.line(c, [(0.95, -0.24 - Double(k) * 0.04), (1.2, -0.24 - Double(k) * 0.04)], 0.016, 0x15181b, 0.8) }
    }
    p.sides { c in p.line(c, [(q.z(1.85), p.around / 4), (q.z(2.6), p.around / 4)], 0.03, base, 1) }
    for l in [true, false] { p.text("N172SB", 0.24, B, left: l, z: q.z(5.75), y: 0.02) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for m in [-1.0, 1] {
        p.poly(c, B, [(m * 4.95, 1), (m * 5.7, 1), (m * 5.7, -2), (m * 4.95, -2)]); p.poly(c, R, [(m * 4.84, 1), (m * 4.91, 1), (m * 4.91, -2), (m * 4.84, -2)])
        for x in [0.6, 1.4, 2.2, 3.0, 3.8, 4.6] { p.line(c, [(m * x, -2), (m * x, 1)], 0.006, 0x101418, 0.2) }; for k in 0..<18 where !low { let x = 2.9 + Double(k) * 0.12; p.line(c, [(m * x, -0.72), (m * x, -1.15)], 0.012, 0x101418, 0.12) } // pressed ridges
        if !low { let g = m * 1.9; c.setFillColor(Plane.color(R, 0.9)); c.fillEllipse(in: CGRect(x: g, y: -0.05, width: 0.1, height: 0.1)) }
    } } }
    p.on(p.fin) { c in p.poly(c, B, [(-5.8, 0.75), (-2.6, 1.5), (-2.6, 1.7), (-5.8, 1.7)]); p.poly(c, R, [(-5.8, 0.68), (-2.6, 1.43), (-2.6, 1.47), (-5.8, 0.72)]) }

    p.body(a[paint], s, sides: 56, step: 0.1)
    for m in [-1.0, 1] { p.body(a[black], [.init(q.z(0.43), 0.09, 0.075, 0.07, x: 0.25 * m, e: 2.4), .init(q.z(0.50), 0.09, 0.075, 0.07, x: 0.25 * m, e: 2.4)], sides: 20, step: 0.1)
        // One strut each side, from under the door to the middle of the wing
        p.loft(a[body], [V3(0.50 * m, -0.40, q.z(2.62)), V3(2.72 * m, 0.93, q.z(2.72))].map { o in (0..<14).map { k in let t = Double(k) / 14 * 2 * .pi; return Corner(p: o + V3(sin(t) * 0.012, sin(t) * 0.024, cos(t) * 0.075)) } }) }
    p.tube(a[burnt], V3(-0.2, -0.42, q.z(1.35)), V3(-0.22, -0.60, q.z(1.55)), 0.035); p.body(a[black], [.init(q.z(0.50), 0.13, 0.055, -0.27, e: 2.6), .init(q.z(0.58), 0.13, 0.055, -0.27, e: 2.6)], sides: 20, step: 0.1)
    p.pair("airframe", paint, [q.sec(0.0, 2.14, 1.63, 0.93, 0.125), q.sec(2.62, 2.14, 1.63, 1.00, 0.125), q.sec(5.28, 2.32, 1.14, 1.08, 0.115), q.sec(5.50, 2.42, 0.98, 1.06, 0.10)], .wing, camber: 0.022, flaps: [("flap", 0.62, 2.60, 0.72, "flaps", -32, -32), ("aileron", 2.68, 5.12, 0.76, "aileron", -20, 20)], round: 0.10)
    p.pair("airframe", paint, [q.sec(0.04, 6.45, 1.36, 0.22, 0.09), q.sec(1.70, 6.82, 0.80, 0.22, 0.09)], .tail, camber: 0, flaps: [("elevator", 0.14, 1.60, 0.60, "elevator", 24, 24)], round: 0.10)
    p.wing("airframe", paint, [q.sec(0.20, 5.05, 2.65, 0, 0.02), q.sec(0.44, 6.25, 1.55, 0, 0.07), q.sec(1.46, 7.10, 0.92, 0, 0.09)], .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder", from: 0.42, to: 1.36, at: 0.62, drive: "rudder", factor: 22)], round: 0.07)
    let g = p["gear"]
    func shoe(_ w: V3, _ k: Double) { p.body(g[body], [.init(w.z + 0.40 * k, 0.015, 0.02, w.y + 0.04, x: w.x), .init(w.z + 0.28 * k, 0.08, 0.12, w.y + 0.04, x: w.x, low: 0.8), .init(w.z, 0.11 * k, 0.20 * k, w.y + 0.04, x: w.x, low: 0.72), .init(w.z - 0.36 * k, 0.08, 0.13, w.y + 0.07, x: w.x, low: 0.8), .init(w.z - 0.80 * k, 0.012, 0.02, w.y + 0.12, x: w.x)], sides: 24, step: 0.06) }
    for m in [-1.0, 1] { let w = V3(1.27 * m, -1.05, q.z(3.12)); p.tube(g[body], V3(0.42 * m, -0.44, q.z(3.08)), w + V3(-0.05 * m, 0.02, 0), 0.040, 0.026); p.wheel(g, w, 0.21, 0.15); shoe(w, 1) }
    let n = V3(0, -1.07, q.z(1.18)); p.wheel(g, n, 0.19, 0.13); p.tube(g[steel], V3(0, -0.38, q.z(1.42)), V3(0, -0.88, q.z(1.20)), 0.038); shoe(n, 0.92)
    p.tube(a[dark], V3(0.12, 0.93, q.z(3.9)), V3(0.12, 1.28, q.z(4.15)), 0.007); p.spun(a[red], V3(0, 1.42, q.z(7.5)), axis: V3(0, 1, 0), [(0, 0.05), (0.06, 0.04), (0.09, 0)], sides: 14)
    q.propeller(at: q.z(0.34), r: 0.95, blades: 2, spinner: (0.19, 0.32), tip: body, cone: body, chord: 0.17)
    try p.save(dir)
}

// ---- Spitfire Mk IX: 9.47 m long, 11.23 m across. The oval wing, a deep narrow body and a tail wheel ----
func spitfire() throws {
    let G = 0x4d5a45, S = 0x67727a, U = 0x929ca3, sky = 0xc3cdb4, blue = 0x1d2a4d, red = 0x8e2420, yellow = 0xd8a820, cone = mat("cone", sky, 0.1, 0.45), tip = mat("tip", yellow, 0.1, 0.4)
    let p = Plane("spit", z: (-6.4, 3.1), around: 3.4, wing: (5.8, -2.5, 1.0), tail: (1.75, -6.3, -4.4), fin: (-6.6, -4.2, 0, 1.6)), q = Real(p, nose: 3.0), a = p["airframe"]
    let s = q.hull([(0.63, 0.325, 0.325, -0.02, 2), (0.9, 0.35, 0.37, -0.03, 2.1), (1.5, 0.385, 0.44, -0.04, 2.3), (2.3, 0.415, 0.53, -0.04, 2.3), (3.1, 0.44, 0.60, -0.01, 2.2), (3.8, 0.455, 0.65, 0.03, 2.1), (4.6, 0.43, 0.63, 0.06, 2), (5.6, 0.33, 0.52, 0.09, 2), (6.8, 0.205, 0.36, 0.14, 2), (8.0, 0.105, 0.22, 0.19, 2), (8.8, 0.045, 0.12, 0.22, 2), (9.0, 0.02, 0.07, 0.22, 2)])
    p.fill(p.hull, G); p.fill(p.top, G); p.fill(p.under, U); p.fill(p.tail, G); p.fill(p.fin, G)
    /// A roundel, squashed or stretched to come out round on its chart.
    func roundel(_ c: CGContext, _ x: Double, _ y: Double, _ r: Double, _ rings: [(Double, Int)]) { for (k, h) in rings { c.setFillColor(Plane.color(h)); c.fillEllipse(in: CGRect(x: x - r * k, y: y - r * k, width: 2 * r * k, height: 2 * r * k)) } }
    p.sides { c in
        for k in 0..<3 { let x = 1.5 + Double(k) * 2.7; var w: [(Double, Double)] = []; for j in 0...12 { let t = Double(j) / 12; w.append((q.z(x + 0.55 * sin(t * 7 + Double(k)) + t * 0.6), -0.9 + t * 1.8)) }; for j in (0...12).reversed() { let t = Double(j) / 12; w.append((q.z(x + 1.25 + 0.45 * sin(t * 6 + 2 + Double(k)) + t * 0.6), -0.9 + t * 1.8)) }; p.poly(c, S, w) } // two greys and greens in waves
        q.poly(c, U, [(0.5, -0.24), (2.4, -0.34), (5.0, -0.30), (7.2, -0.06), (9.1, 0.16), (9.1, -0.8), (0.5, -0.8)]); p.poly(c, sky, [(q.z(7.05), -1), (q.z(7.50), -1), (q.z(7.50), 1), (q.z(7.05), 1)])
        let g = q.at(6.1, 0.12); roundel(c, g.0, g.1, 0.40, [(1.0, yellow), (0.88, blue), (0.55, 0xe6e6df), (0.40, red)])
        for x in [1.0, 1.75, 2.5, 3.35, 4.9, 5.5, 6.7, 8.0] { q.line(c, [(x, -0.6), (x, 0.7)], 0.007, 0x101418, 0.4) }; q.line(c, [(0.65, 0.10), (2.5, 0.12)], 0.007, 0x101418, 0.4); q.line(c, [(0.65, -0.20), (2.5, -0.28)], 0.007, 0x101418, 0.4)
        q.line(c, [(3.85, 0.58), (3.88, 0.12), (4.45, 0.10), (4.5, 0.56)], 0.010, 0x101418, 0.55); p.poly(c, 0x24292a, [(q.z(3.55), 1), (q.z(3.65), 0.62), (q.z(4.75), 0.62), (q.z(5.1), 1)])
        for k in 0..<26 { let x = 0.8 + Double(k) * 0.07, g = q.at(x, 0.30); c.setFillColor(Plane.color(0x14181a, 0.35)); c.fillEllipse(in: CGRect(x: g.0, y: g.1, width: 0.012, height: 0.012)) }
        q.poly(c, 0x2c2a27, [(1.0, 0.05), (2.3, 0.02), (3.4, -0.10), (3.4, -0.22), (2.3, -0.14), (1.0, -0.06)]) // soot
    }
    for l in [true, false] { p.text("SB", 0.55, sky, left: l, z: q.z(5.25), y: 0.08); p.text("S", 0.55, sky, left: l, z: q.z(6.82), y: 0.13) }
    p.on(p.top) { c in for m in [-1.0, 1] {
        for k in 0..<3 { let x = 0.6 + Double(k) * 1.9; p.poly(c, S, (0...12).map { j in let t = Double(j) / 12; return (m * (x + 0.35 * sin(t * 6 + Double(k)) + t * 0.5), 1 - t * 3.5) } + (0...12).reversed().map { j in let t = Double(j) / 12; return (m * (x + 0.95 + 0.30 * sin(t * 5 + 1 + Double(k)) + t * 0.5), 1 - t * 3.5) }) }
        roundel(c, m * 3.95, -0.72, 0.66, [(1, blue), (0.42, red)]); for x in [1.2, 2.1, 3.0, 4.9] { p.line(c, [(m * x, -2.4), (m * x, 1)], 0.007, 0x101418, 0.35) }; p.poly(c, 0x23282a, [(m * 0.5, 0.2), (m * 0.78, 0.2), (m * 0.78, -1.5), (m * 0.5, -1.5)])
        p.line(c, (0...14).map { j in let x = 2.4 + Double(j) * 0.22; return (m * x, 0.55 - 0.27 * (2.54 - 2.54 * sqrt(max(0, 1 - x * x / 31.5))) - 0.05) }, 0.08, yellow, 0.9)
    } }
    p.on(p.under) { c in for m in [-1.0, 1] { roundel(c, m * 3.95, -0.72, 0.62, [(1, blue), (0.72, 0xe6e6df), (0.38, red)]); for x in [1.2, 2.1, 3.0, 4.9] { p.line(c, [(m * x, -2.4), (m * x, 1)], 0.007, 0x101418, 0.35) }; p.line(c, [(m * 0.85, 0.1), (m * 1.9, -0.02), (m * 2.05, -0.35), (m * 1.85, -0.62), (m * 0.85, -0.22)], 0.012, 0x101418, 0.5) } }
    p.on(p.tail) { c in for m in [-1.0, 1] { p.poly(c, S, [(m * 0.6, -4), (m * 1.2, -4), (m * 1.7, -6.5), (m * 0.9, -6.5)]) } }
    p.on(p.fin) { c in p.poly(c, S, [(-6.7, 0.9), (-4, 1.2), (-4, 1.7), (-6.7, 1.7)]); p.poly(c, red, [(-5.05, 0.42), (-4.85, 0.42), (-4.85, 1.0), (-5.05, 1.0)]); p.poly(c, 0xe6e6df, [(-5.25, 0.42), (-5.05, 0.42), (-5.05, 1.0), (-5.25, 1.0)]); p.poly(c, blue, [(-5.45, 0.42), (-5.25, 0.42), (-5.25, 1.0), (-5.45, 1.0)]) }

    p.body(a[matt], s, sides: 56, step: 0.1)
    func chord(_ x: Double) -> Double { 2.54 * sqrt(max(0.001, 1 - x * x / 31.5)) }
    p.pair("airframe", matt, [0.25, 0.9, 1.5, 2.1, 2.7, 3.3, 3.8, 4.3, 4.7, 5.0, 5.25, 5.42, 5.54, 5.60].map { x in q.sec(x, 2.42 + 0.27 * (2.54 - chord(x)), chord(x), -0.44 + max(0, x - 0.9) * 0.105, 0.135 - x * 0.012) }, .wing, camber: 0.018, flaps: [("flap", 0.95, 2.85, 0.80, "flaps", -45, -45), ("aileron", 3.0, 5.0, 0.78, "aileron", -20, 20)], round: 0.006)
    p.pair("airframe", matt, [q.sec(0.04, 7.55, 1.32, 0.24, 0.09), q.sec(0.7, 7.66, 1.18, 0.24, 0.09), q.sec(1.15, 7.82, 0.95, 0.24, 0.085), q.sec(1.42, 8.0, 0.68, 0.24, 0.08), q.sec(1.58, 8.18, 0.36, 0.24, 0.08)], .tail, camber: 0, flaps: [("elevator", 0.12, 1.40, 0.60, "elevator", 24, 24)], round: 0.02)
    p.wing("airframe", matt, [q.sec(0.18, 7.35, 2.02, 0, 0.05), q.sec(0.45, 7.72, 1.68, 0, 0.08), q.sec(0.9, 8.02, 1.36, 0, 0.085), q.sec(1.2, 8.24, 1.06, 0, 0.08), q.sec(1.38, 8.46, 0.72, 0, 0.08), q.sec(1.47, 8.64, 0.42, 0, 0.08)], .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder", from: 0.25, to: 1.36, at: 0.56, drive: "rudder", factor: 24)], round: 0.02)
    for m in [-1.0, 1] { let side = m > 0 ? "L" : "R"
        for k in 0..<6 { let x = 1.02 + Double(k) * 0.22, o = V3(0.36 * m, 0.13, q.z(x)); p.body(a[burnt], [.init(o.z + 0.05, 0.035, 0.05, 0.13, x: 0.37 * m), .init(o.z - 0.05, 0.045, 0.05, 0.12, x: 0.43 * m), .init(o.z - 0.14, 0.025, 0.045, 0.10, x: 0.49 * m)], sides: 14, step: 0.05); _ = o }
        p.body(a[matt], [.init(q.z(3.32), 0.33, 0.13, -0.56, x: 1.72 * m, e: 4), .init(q.z(3.9), 0.34, 0.15, -0.55, x: 1.72 * m, e: 4), .init(q.z(4.65), 0.33, 0.10, -0.48, x: 1.72 * m, e: 4)], sides: 32, step: 0.1); p.body(a[black], [.init(q.z(3.31), 0.30, 0.10, -0.56, x: 1.72 * m, e: 4), .init(q.z(3.33), 0.30, 0.10, -0.56, x: 1.72 * m, e: 4)], sides: 28, step: 0.1) // a radiator under each wing
        p.tube(a[dark], V3(2.35 * m, -0.29, q.z(2.95)), V3(2.35 * m, -0.29, q.z(1.95)), 0.040, 0.026); p.tube(a[dark], V3(2.68 * m, -0.255, q.z(2.9)), V3(2.68 * m, -0.255, q.z(2.48)), 0.035)
        let g = p["gear" + side], T = V3(0.80 * m, -0.46, q.z(2.62)), A = V3(0.86 * m, -1.50, q.z(2.38)); q.leg(g, top: T, axle: A, r: 0.055, wheels: [A + V3(0.09 * m, 0, 0)], 0.30, 0.17)
        p.loft(g[grey], [0.0, 0.012].map { h in [V3(T.x + 0.12 * m, -0.52, T.z + 0.16), V3(T.x + 0.12 * m, -0.52, T.z - 0.16), V3(A.x + 0.20 * m, -1.34, A.z - 0.18), V3(A.x + 0.20 * m, -1.34, A.z + 0.18)].map { Corner(p: $0 + V3(h * m, 0, 0)) } }); p.turn("gear" + side, "gear", -84 * m, 84 * m, T, V3(0, 0, 1)) // the narrow legs fold outwards
    }
    p.tube(a[steel], V3(0, 0.02, q.z(8.15)), V3(0, -0.24, q.z(8.35)), 0.022); p.wheel(a2(p), V3(0, -0.28, q.z(8.38)), 0.13, 0.08)
    let can = q.st([(3.42, 0.05, 0.04, 0.56, 2), (3.65, 0.24, 0.24, 0.58, 2.1), (3.95, 0.30, 0.38, 0.60, 2.1), (4.35, 0.315, 0.42, 0.61, 2.1), (4.8, 0.29, 0.35, 0.60, 2), (5.35, 0.22, 0.20, 0.58, 2), (6.1, 0.08, 0.06, 0.56, 2)])
    p.body(p["canopy"][glass], can, sides: 48, step: 0.08); for x in [3.9, 4.75] { p.hoop(p["canopy"][dark], can, z: q.z(x), r: 0.016, above: 0.60, lean: x < 4 ? -0.3 : 0) }
    p.pilot(V3(0, 0.80, q.z(4.42)), helmet: leather); p.body(p["pilot"][black], [.init(q.z(3.65), 0.20, 0.07, 0.58), .init(q.z(3.9), 0.28, 0.10, 0.58), .init(q.z(3.92), 0.02, 0.02, 0.58)], sides: 24); p.tube(a[steel], V3(0, 0.62, q.z(5.6)), V3(0, 1.12, q.z(5.68)), 0.018, 0.008)
    q.propeller(at: q.z(0.60), r: 1.62, blades: 4, spinner: (0.33, 0.60), tip: tip, cone: cone, chord: 0.27)
    try p.save(dir)
}
func a2(_ p: Plane) -> Node { p["airframe"] }

// ---- F-16C Fighting Falcon: 15.06 m long, 10 m across. One big intake under the pilot, one pipe, wings that blend into the body ----
func falcon() throws {
    let L = 0x96a1a8, D = 0x6f7b84, K = 0x4b555c, ink = 0x2f363c
    let p = Plane("f16", z: (-6.6, 8.8), around: 4.0, wing: (5.1, -3.2, 5.2), tail: (2.9, -6.7, -3.6), fin: (-6.7, -0.9, 0, 3.0)), q = Real(p, nose: 8.6), a = p["airframe"]
    let s = q.hull([(0, 0.02, 0.02, -0.06, 2), (0.4, 0.12, 0.12, -0.05, 2), (1.2, 0.28, 0.28, 0, 2), (2.2, 0.41, 0.42, 0.03, 2), (3.3, 0.49, 0.54, 0.06, 2.1), (4.5, 0.55, 0.62, 0.09, 2.2), (6.0, 0.64, 0.64, 0.11, 2.4), (8.0, 0.76, 0.64, 0.08, 2.7), (10.0, 0.80, 0.64, 0.04, 2.8), (12.0, 0.70, 0.62, 0.0, 2.5), (13.4, 0.58, 0.57, 0.0, 2.1), (14.05, 0.53, 0.53, 0.0, 2)])
    p.fill(p.hull, L); p.fill(p.top, D); p.fill(p.under, 0xa6afb4); p.fill(p.tail, D); p.fill(p.fin, L)
    p.sides { c in
        q.poly(c, D, [(2.0, 0.16), (3.6, 0.34), (7, 0.42), (14.2, 0.24), (14.2, 1), (2.0, 1)]); q.poly(c, 0x838d94, [(-0.1, 1), (-0.1, -1), (1.55, -1), (1.55, 1)])
        q.poly(c, 0x2b3034, [(1.7, 0.8), (1.7, 0.30), (2.7, 0.40), (3.0, 0.60), (3.0, 0.9)]); p.poly(c, 0x1f2327, [(q.z(2.9), 1.2), (q.z(3.0), 0.68), (q.z(5.6), 0.72), (q.z(6.0), 1.2)])
        for x in [1.55, 2.4, 3.4, 5.0, 6.2, 7.6, 9.0, 10.4, 11.8, 13.0] { q.line(c, [(x, -0.7), (x, 0.8)], 0.010, 0x14181b, 0.35) }; q.line(c, [(1.7, 0.0), (6.5, 0.04)], 0.009, 0x14181b, 0.3); q.poly(c, ink, [(1.95, 0.15), (2.35, 0.19), (2.35, 0.15), (1.95, 0.11)])
    }
    for l in [true, false] { p.text("16", 0.30, ink, left: l, z: q.z(2.75), y: 0.02) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for m in [-1.0, 1] {
        for x in [1.7, 2.5, 3.3, 4.1] { p.line(c, [(m * x, -3), (m * x, 1.6)], 0.009, 0x14181b, 0.3) }; p.line(c, [(m * 1.0, 1.30), (m * 4.6, -1.78)], 0.011, 0x14181b, 0.4); q.badge(c, m * 3.4, -1.75, 0.40, low ? K : ink); if !low { p.poly(c, 0x3a4147, [(m * 0.75, 3.4), (m * 1.0, 2.6), (m * 1.0, 0.8), (m * 0.75, 0.8)]) }
    } } }
    p.on(p.tail) { c in for m in [-1.0, 1] { p.line(c, [(m * 1.0, -4.3), (m * 2.7, -5.9)], 0.010, 0x14181b, 0.35) } }
    p.on(p.fin) { c in p.poly(c, 0x7c1f22, [(-6.8, 2.55), (-0.8, 2.55), (-0.8, 2.78), (-6.8, 2.78)]); p.poly(c, 0xd9dde0, [(-6.8, 2.49), (-0.8, 2.49), (-0.8, 2.54), (-6.8, 2.54)]); p.poly(c, K, [(-6.8, 2.80), (-0.8, 2.80), (-0.8, 3.1), (-6.8, 3.1)]) }

    p.body(a[matt], s, sides: 56, step: 0.18)
    let pod: [(Double, Double, Double, Double, Double)] = [(4.65, 0.50, 0.31, -0.66, 2.5), (5.3, 0.54, 0.38, -0.64, 2.6), (6.6, 0.58, 0.44, -0.55, 2.8), (8.6, 0.60, 0.42, -0.46, 2.8), (10.6, 0.50, 0.30, -0.38, 2.6), (12.2, 0.30, 0.14, -0.42, 2.2)] // the intake, standing off the belly
    p.body(a[matt], q.st(pod), sides: 48, caps: (false, true)); p.body(a[matt], q.st([(4.65, 0.50, 0.31, -0.66, 2.5), (4.70, 0.465, 0.275, -0.66, 2.5)]), sides: 48, step: 0.1, caps: (false, false), out: false); p.body(a[black], q.st([(4.70, 0.465, 0.275, -0.66, 2.5), (6.4, 0.38, 0.30, -0.5, 2.2)]), sides: 48, caps: (false, true), out: false); p.body(a[matt], q.st([(4.75, 0.05, 0.10, -0.42, 2.6), (5.2, 0.32, 0.12, -0.42, 2.6), (7.0, 0.42, 0.14, -0.40, 2.6)]), sides: 24)
    p.pair("airframe", matt, [q.sec(0.60, 6.80, 4.62, 0.10, 0.04), q.sec(0.95, 7.10, 4.32, 0.09, 0.042), q.sec(4.60, 10.18, 1.08, 0.04, 0.04)], .wing, camber: 0.006, flaps: [("flap", 1.0, 3.45, 0.77, "flaps", -22, -22)], round: 0.02)
    for (n, m) in [("flapL", 1.0), ("flapR", -1)] { var t = p[n].moves[0]; t["drive"] = "aileron"; t["factor"] = -20 * m; p[n].moves.append(t) } // one surface does the work of both
    p.pair("airframe", matt, [q.sec(0.36, 3.5, 8.0, 0.13, 0.012), q.sec(0.52, 4.1, 7.4, 0.13, 0.014), q.sec(0.70, 5.0, 6.4, 0.12, 0.017), q.sec(0.88, 6.1, 5.3, 0.11, 0.022), q.sec(1.02, 7.0, 4.4, 0.10, 0.032), q.sec(1.12, 7.25, 4.15, 0.09, 0.040)], .wing, camber: 0, round: 0.004)
    q.nozzle(V3(0, 0, 0), 14.0, 14.98, 0.54, 0.42, petals: 24); q.fire(V3(0, 0, q.z(14.8)), wide: 0.38, far: 4.0)
    p.wing("airframe", matt, [q.sec(0.40, 9.55, 4.6, 0, 0.02), q.sec(0.72, 10.75, 3.35, 0, 0.05), q.sec(2.92, 13.10, 1.35, 0, 0.035)], .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder", from: 0.85, to: 2.55, at: 0.74, drive: "rudder", factor: 24)], round: 0.05)
    p.body(a[grey], [.init(q.z(12.4), 0.05, 0.05, 0.62), .init(q.z(13.2), 0.14, 0.13, 0.64), .init(q.z(14.6), 0.13, 0.12, 0.64), .init(q.z(14.8), 0.05, 0.05, 0.64)], sides: 20)
    for m in [-1.0, 1] { let side = m > 0 ? "L" : "R"
        p.body(a[matt], [.init(q.z(10.4), 0.10, 0.10, 0.02, x: 0.72 * m, e: 2.4), .init(q.z(12.2), 0.17, 0.14, 0, x: 0.68 * m, e: 2.6), .init(q.z(14.2), 0.14, 0.06, 0, x: 0.66 * m, e: 2.6), .init(q.z(14.7), 0.10, 0.02, 0, x: 0.66 * m)], sides: 20)
        p.wing("stab" + side, matt, [q.sec(0.82, 12.25, 2.25, -0.02, 0.045), q.sec(2.79, 13.95, 0.80, -0.36, 0.035)], .tail, out: V3(m, 0, 0), camber: 0, round: 0.05); p.turn("stab" + side, "elevator", 15, 0, V3(0, 0, q.z(13.6)), V3(1, 0, 0)); p.turn("stab" + side, "aileron", -7 * m, 0, V3(0, 0, q.z(13.6)), V3(1, 0, 0))
        p.wing("airframe", matt, [q.sec(0, 10.9, 1.45, 0, 0.03), q.sec(0.62, 11.45, 0.85, 0, 0.03)], .fin, base: V3(0.42 * m, -0.44, 0), out: normalize(V3(0.27 * m, -1, 0)), up: normalize(V3(1, 0.27 * m, 0)), camber: 0, round: 0.03)
        let t = V3(4.74 * m, 0.04, 0); p.spun(a[white], t, [(q.z(9.15), 0), (q.z(9.25), 0.045), (q.z(9.45), 0.0635), (q.z(12.05), 0.0635), (q.z(12.05), 0)], sides: 16); p.spun(a[dark], t, [(q.z(9.12), 0), (q.z(9.18), 0.032), (q.z(9.28), 0.050)], sides: 16)
        for g in 0..<4 { let w = Double(g) * 90 * rad + 0.78, d = V3(cos(w), sin(w), 0); for (x0, l) in [(9.55, 0.16), (11.75, 0.24)] { let c = t + V3(0, 0, q.z(x0)), v = [c + d * 0.05, c + d * (0.05 + l) - V3(0, 0, 0.12), c + d * (0.05 + l) - V3(0, 0, 0.28), c + d * 0.05 - V3(0, 0, 0.28)]; for i in [0, 1, 2, 0, 2, 3, 2, 1, 0, 3, 2, 0] { a[dark].t.append(Corner(p: v[i])) } } }
        p.loft(a[grey], [0.02, -0.30].map { y in (0..<12).map { k in let g = Double(k) / 12 * 2 * .pi; return Corner(p: V3(2.75 * m + sin(g) * 0.05, y, q.z(10.3) + cos(g) * 0.85)) } })
        let g = p["gear" + side], T = V3(0.52 * m, -0.70, q.z(9.0)), A = V3(1.10 * m, -1.62, q.z(9.25)); q.leg(g, top: T, axle: A, r: 0.075, wheels: [V3(1.22 * m, -1.62, q.z(9.25))], 0.33, 0.22, brace: V3(0.35 * m, -0.8, q.z(8.5))); p.turn("gear" + side, "gear", 88, -88, T, V3(1, 0, 0))
    }
    let can = q.st([(2.55, 0.04, 0.03, 0.42, 2), (3.1, 0.28, 0.27, 0.46, 2), (3.8, 0.41, 0.50, 0.50, 2.1), (4.5, 0.44, 0.57, 0.53, 2.1), (5.2, 0.40, 0.46, 0.57, 2), (6.0, 0.24, 0.25, 0.63, 2), (6.8, 0.06, 0.07, 0.70, 2)])
    p.body(p["canopy"][glass], can, step: 0.12); p.hoop(p["canopy"][dark], can, z: q.z(5.05), r: 0.022, above: 0.57) // a clear bubble, with its one frame behind the pilot
    p.pilot(V3(0, 0.90, q.z(4.35)), helmet: grey); p.body(p["pilot"][black], [.init(q.z(3.2), 0.20, 0.09, 0.54), .init(q.z(3.6), 0.30, 0.12, 0.56), .init(q.z(3.62), 0.02, 0.02, 0.56)], sides: 24); p.tube(a[steel], V3(0, -0.06, q.z(0.05)), V3(0, -0.06, q.z(-0.42)), 0.012, 0.006)
    let g = p["gearN"], T = V3(0, -0.92, q.z(5.75)), A = V3(0, -1.73, q.z(5.62)); q.leg(g, top: T, axle: A, r: 0.06, wheels: [A], 0.22, 0.15, brace: V3(0, -0.92, q.z(6.3))); p.turn("gearN", "gear", 95, -95, T, V3(1, 0, 0))
    try p.save(dir)
}

// 747-400: 70.66 long, 64.4 m across. The hump with the flight deck on top, four engines, sixteen main wheels
func jumbo() throws {
    var k = Liner(); k.name = "b744"; k.nose = 32.5; k.around = 21.4; k.main = 0x0f3d46; k.second = 0xff9f1c
    k.hull = [(0, 0.05, 0.05, -1.15, 2), (0.3, 0.62, 0.60, -1.10, 2), (1.2, 1.40, 1.45, -0.75, 2), (2.6, 2.10, 2.38, -0.22, 2), (4.2, 2.60, 3.18, 0.18, 2), (6.2, 3.00, 3.74, 0.52, 2), (8.5, 3.20, 3.95, 0.66, 2), (11, 3.25, 3.98, 0.70, 2), (19.5, 3.25, 3.98, 0.70, 2), (22.5, 3.25, 3.74, 0.46, 2), (25.5, 3.25, 3.38, 0.12, 2), (28, 3.25, 3.27, 0, 2), (46, 3.25, 3.25, 0, 2), (52, 2.92, 2.95, 0.30, 2), (59, 1.95, 2.10, 1.05, 2), (65, 0.95, 1.15, 1.80, 2), (68.6, 0.35, 0.45, 2.20, 2), (69.4, 0.15, 0.20, 2.25, 2)]
    k.belly = [(18.0, 0.4, 0.1, -3.0, 2.4), (20.5, 2.6, 0.80, -2.72, 2.8), (25, 3.35, 1.12, -2.55, 3), (36, 3.35, 1.12, -2.55, 3), (39.5, 2.3, 0.7, -2.72, 2.6), (42, 0.3, 0.1, -3.05, 2.2)]
    k.wing = [(1.5, 19.6, 16.2, -1.95, 0.13), (3.25, 21.1, 14.8, -1.85, 0.13), (11.7, 28.4, 9.5, -0.90, 0.105), (20.0, 35.6, 7.0, 0.35, 0.095), (30.2, 44.4, 4.1, 1.95, 0.09), (30.9, 45.1, 3.5, 2.15, 0.085), (31.4, 45.9, 2.8, 2.75, 0.08), (32.2, 47.5, 1.4, 4.0, 0.075)]
    k.flaps = [("flapA", 3.8, 10.6, 0.84, "flaps", -34, -34), ("flapB", 12.8, 21.6, 0.78, "flaps", -32, -32), ("aileron", 22.4, 29.6, 0.76, "aileron", -18, 18)]; k.span = 32.4; k.wingZ = (-17.0, 13.2); k.wingRound = 0.10
    k.tail = [(0.5, 57.6, 10.0, 1.60, 0.10), (11.08, 67.0, 2.7, 2.95, 0.09)]; k.tailSpan = 11.3; k.tailZ = (-38.0, -24.8); k.elevator = (1.5, 10.6)
    k.fin = [(2.6, 48.5, 18.0, 0.03), (3.6, 53.0, 13.0, 0.08), (13.1, 63.6, 4.4, 0.09), (13.95, 64.8, 3.0, 0.085)]; k.rudder = (4.0, 13.0); k.finZ = (-36.6, -15.8, 14.2)
    k.engine = V3(11.7, -2.80, 24.0); k.outer = V3(20.8, -1.70, 31.6); k.outerPylon = 0.10; k.wide = 1.36; k.long = 4.4; k.pylon = -1.20; k.blades = 30
    k.windows = (8.0, 59.0, 0.10); k.window = (0.26, 0.38, 0.508); k.gap = [(9.6, 11.4), (19.0, 20.8), (31.2, 33.0), (44.0, 45.8), (56.2, 58.0)]; k.doors = [10.5, 19.9, 32.1, 44.9, 57.1]; k.door = (1.07, 1.93); k.upper = (8.3, 19.6, 2.95)
    k.panes = [[(3.30, 6), (3.12, 2.18), (3.95, 1.95), (4.72, 2.98), (4.72, 6)], [(4.10, 1.93), (4.86, 2.96), (5.66, 3.02), (5.46, 1.95)], [(5.60, 1.95), (5.82, 3.02), (6.55, 2.72), (6.50, 2.0)]]; k.post = (2.9, 5.1, 0.17)
    k.mainTop = V3(4.9, -2.1, 32.2); k.mainAxle = V3(5.5, -4.78, 32.6); k.mainWheels = [V3(4.9, -4.78, 31.87), V3(6.1, -4.78, 31.87), V3(4.9, -4.78, 33.33), V3(6.1, -4.78, 33.33)]; k.body = (V3(1.9, -2.6, 35.2), V3(1.92, -4.78, 35.6), [V3(1.37, -4.78, 34.87), V3(2.47, -4.78, 34.87), V3(1.37, -4.78, 36.33), V3(2.47, -4.78, 36.33)]); k.mainR = (0.62, 0.46); k.noseTop = V3(0, -2.7, 7.6); k.noseAxle = V3(0.46, -4.78, 7.95); k.noseR = (0.62, 0.42); k.leg = 0.24
    k.tracks = [(7.4, 36.2, -1.65, 4.0), (15.6, 37.8, -0.55, 3.4), (20.4, 40.4, 0.15, 3.0)]; k.cone = (-37.0, 2.26, 0.17)
    try liner(k) { q, c in sideArt(q, c, "b744", k.low) }
}

// ---- Concorde: 61.7 m long, 25.6 m across. A needle of a body on one long curved wing ----
func concorde() throws {
    let W0 = 0xf4f5f4, B = 0x1f3a72, R = 0xb4252b, pale = mat("white", W0, 0.1, 0.3)
    let p = Plane("conc", z: (-26.0, 36.2), around: 9.8, wing: (13.0, -18.2, 20.5), tail: (1, 0, 1), fin: (-23.6, -5.5, 0, 7.4)), q = Real(p, nose: 36), a = p["airframe"]
    let s = q.hull([(0, 0.02, 0.02, -0.52, 2), (1.5, 0.20, 0.20, -0.48, 2), (4.0, 0.54, 0.58, -0.34, 2), (6.4, 0.88, 0.98, -0.18, 2), (8.4, 1.14, 1.33, -0.05, 2), (10.8, 1.36, 1.58, 0, 2), (13, 1.44, 1.65, 0, 2), (42, 1.44, 1.65, 0, 2), (48, 1.22, 1.40, 0.22, 2), (54, 0.78, 0.92, 0.55, 2), (59, 0.30, 0.38, 0.86, 2), (61.5, 0.04, 0.06, 1.0, 2)])
    for c in [p.hull, p.top, p.fin] { p.fill(c, W0) }; p.fill(p.under, 0xe3e6e6)
    p.sides { c in
        for x in stride(from: 9.0, through: 58, by: 3.1) { q.line(c, [(x, -1.7), (x, 1.7)], 0.018, 0x20262b, 0.14) }
        var x = 12.2; while x < 46 { if !(x > 24.6 && x < 26.2) { let g = q.at(x, 0.30); p.pane(c, CGPath(roundedRect: CGRect(x: g.0 - 0.08, y: g.1 - 0.11, width: 0.16, height: 0.22), cornerWidth: 0.06, cornerHeight: 0.06, transform: nil)) }; x += 0.50 }
        for d in [10.9, 25.4, 41.2] { q.box(c, d, 0.12, 0.76, 1.66, 0.035, 0.12) }
        q.pane(c, [(6.55, 3), (6.45, 0.52), (7.05, 0.42), (7.75, 0.98), (7.80, 3)], frame: 0.07); q.pane(c, [(7.18, 0.42), (7.86, 0.98), (8.55, 1.02), (8.42, 0.46)], frame: 0.06); q.pane(c, [(8.58, 0.48), (8.70, 1.02), (9.35, 0.95), (9.35, 0.55)], frame: 0.06)
        p.line(c, [(q.z(6.3), p.around / 4), (q.z(8.0), p.around / 4)], 0.10, W0, 1); q.line(c, [(6.35, -0.9), (6.35, 0.9)], 0.03, 0x20262b, 0.5); q.poly(c, 0x22272b, [(-0.1, -0.2), (-0.1, -0.8), (0.9, -0.8), (0.9, -0.2)])
    }
    p.sides { c in sideArt(q, c, "conc", W0) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for m in [-1.0, 1] {
        for k in 0..<13 { let z = 12.0 - Double(k) * 2.3; p.line(c, [(m * 1.4, z), (m * 12.8, z)], 0.02, 0x20262b, 0.13) }; for x in [3.8, 6.4, 9.2, 11.2] { p.line(c, [(m * x, -18), (m * x, 6)], 0.02, 0x20262b, 0.16) }; if !low { p.line(c, [(m * 1.5, -15.4), (m * 12, -15.2)], 0.035, 0x20262b, 0.35) }
    } } }
    p.on(p.fin) { c in p.poly(c, 0x241a45, [(-30, -1), (0, -1), (0, 9), (-30, 9)]); finArt(p, c, "conc", -18.5, 3.2, 1.6, 0x241a45, 0x4a2f7a) }

    p.body(a[paint], s, sides: 64, step: 0.3)
    // The front edge: a long shallow curve that steepens, then rounds off at the tip
    let edge: [(Double, Double, Double, Double, Double)] = [(1.0, 15.6, 37.4, -0.95, 0.016), (1.5, 17.0, 36.1, -0.98, 0.019), (2.1, 20.0, 33.2, -1.00, 0.022), (2.9, 24.3, 29.0, -1.02, 0.024), (3.8, 28.6, 24.8, -1.04, 0.026), (5.0, 33.0, 20.5, -1.06, 0.028), (6.4, 36.9, 16.7, -1.08, 0.029), (8.0, 40.5, 13.2, -1.12, 0.029), (9.6, 43.6, 10.0, -1.18, 0.028), (11.0, 46.4, 7.0, -1.26, 0.028), (12.0, 48.8, 4.4, -1.34, 0.028), (12.5, 50.6, 2.5, -1.38, 0.028), (12.78, 52.2, 0.8, -1.40, 0.028)]
    p.pair("airframe", paint, edge.map { q.sec($0.0, $0.1, $0.2, $0.3, $0.4) }, .wing, camber: 0.004, flaps: [("elevonA", 1.8, 3.6, 0.93, "elevator", 16, 16), ("elevonB", 6.7, 9.1, 0.86, "elevator", 16, 16), ("elevonC", 9.2, 11.6, 0.76, "elevator", 16, 16)], round: 0.02)
    for n in ["elevonB", "elevonC"] { for (side, m) in [("L", 1.0), ("R", -1)] { var t = p[n + side].moves[0]; t["drive"] = "aileron"; t["factor"] = -13 * m; p[n + side].moves.append(t) } }
    p.wing("airframe", paint, [q.sec(1.05, 41.0, 17.8, 0, 0.018), q.sec(1.7, 44.6, 14.4, 0, 0.03), q.sec(3.6, 49.0, 10.2, 0, 0.032), q.sec(5.6, 52.6, 6.4, 0, 0.032), q.sec(7.05, 55.6, 3.0, 0, 0.032)], .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudderA", from: 1.85, to: 4.1, at: 0.80, drive: "rudder", factor: 20), .init(node: "rudderB", from: 4.2, to: 6.8, at: 0.76, drive: "rudder", factor: 20)], round: 0.06)
    for m in [-1.0, 1] { let side = m > 0 ? "L" : "R"
        // Two engines to a box, with sharp square mouths
        func box(_ x: Double, _ l: Double, _ r: Double, _ t: Double, _ b: Double, _ lean: Double = 0) -> [V3] { [V3(x, l * m, t), V3(x, r * m, t), V3(x + lean, r * m, b), V3(x + lean, l * m, b)] }
        q.panel(a[pale], [box(38.6, 3.85, 6.65, -1.22, -2.62, 0.9), box(42, 3.82, 6.68, -1.15, -2.85), box(48, 3.85, 6.65, -1.12, -2.85), box(53.2, 3.90, 6.60, -1.10, -2.72)], paint: false)
        for u in [3.92, 5.30] { let v = u + 1.28; q.panel(a[steel], [box(38.55, u - 0.03, v + 0.03, -1.27, -2.60, 0.9), box(38.7, u, v, -1.32, -2.54, 0.9)], paint: false, out: false); q.panel(a[black], [box(38.7, u, v, -1.32, -2.54, 0.9), box(42.5, u + 0.1, v - 0.1, -1.4, -2.45)], paint: false, caps: (false, true), out: false)
            let c = V3((u + 0.64) * m, -1.92, 0); q.nozzle(c, 52.9, 54.6, 0.64, 0.56, petals: 18); q.fire(V3(c.x, c.y, q.z(54.3)), wide: 0.46, far: 5.5) }
        q.panel(a[steel], [box(53.15, 3.9, 6.6, -1.10, -2.72), box(53.2, 3.95, 6.55, -1.2, -2.6)], paint: false, caps: (false, true))
        let g = p["gear" + side], T = V3(3.45 * m, -1.35, q.z(38.0)), A = V3(3.86 * m, -4.45, q.z(38.4)); q.leg(g, top: T, axle: A, r: 0.17, wheels: [(-0.34, -0.83), (0.34, -0.83), (-0.34, 0.83), (0.34, 0.83)].map { A + V3($0.0, 0, $0.1) }, 0.60, 0.42, brace: V3(2.2 * m, -1.4, q.z(38.0))); p.tube(g[white], T + V3(0, 0, -1.4), T + (A - T) * 0.55, 0.07); p.turn("gear" + side, "gear", 86 * m, -86 * m, T, V3(0, 0, 1))
        p.wing("airframe", pale, [q.sec(0, 9.6, 1.7, 0, 0.03), q.sec(0.32, 10.6, 0.7, 0, 0.03)], .fin, base: V3(1.10 * m, -0.62, 0), out: V3(m, 0, 0), up: V3(0, 1, 0), camber: 0, round: 0.02) // the small strakes below the cockpit
    }
    p.tube(a[steel], V3(0, -0.52, q.z(0.02)), V3(0, -0.52, q.z(-0.75)), 0.018, 0.008); p.spun(a[mat("orange", R, 0.1, 0.35)], V3(0, 1.62, q.z(30)), axis: V3(0, 1, 0), [(0, 0.1), (0.1, 0.08), (0.14, 0)], sides: 16)
    let g = p["gearN"], T = V3(0, -1.3, q.z(20.4)), A = V3(0, -4.65, q.z(20.7)); q.leg(g, top: T, axle: A, r: 0.11, wheels: [V3(0.28, -4.65, q.z(20.7)), V3(-0.28, -4.65, q.z(20.7))], 0.40, 0.24, brace: V3(0, -1.4, q.z(21.8))); p.turn("gearN", "gear", -95, 95, T, V3(1, 0, 0))
    try p.save(dir)
}

// ---- A380-800: 72.7 m long, 79.75 across. Two decks the whole way, four engines, twenty-two wheels ----
func superjumbo() throws {
    var k = Liner(); k.name = "a388"; k.nose = 33.5; k.around = 24.2; k.main = 0x3d2466; k.second = 0xd99a55
    k.hull = [(0, 0.05, 0.05, -0.90, 2), (0.35, 0.75, 0.75, -0.86, 2), (1.3, 1.65, 1.80, -0.52, 2), (2.8, 2.45, 2.85, -0.06, 2), (4.6, 3.00, 3.55, 0.24, 2), (7, 3.40, 4.05, 0.44, 2), (9.5, 3.57, 4.20, 0.50, 2), (48, 3.57, 4.20, 0.50, 2), (54, 3.20, 3.75, 0.86, 2), (60.5, 2.20, 2.55, 1.65, 2), (67, 1.05, 1.30, 2.40, 2), (70.8, 0.40, 0.55, 2.75, 2), (71.8, 0.16, 0.22, 2.82, 2)]
    k.belly = [(19.0, 0.4, 0.1, -3.45, 2.4), (22, 3.0, 0.95, -3.1, 2.8), (27, 3.75, 1.30, -2.9, 3), (40, 3.75, 1.30, -2.9, 3), (44, 2.6, 0.8, -3.1, 2.6), (47, 0.3, 0.1, -3.45, 2.2)]
    k.wing = [(1.6, 20.5, 19.0, -2.45, 0.13), (3.6, 22.2, 17.4, -2.30, 0.13), (14.0, 30.6, 11.6, -0.95, 0.11), (25.0, 38.6, 8.2, 0.10, 0.095), (37.0, 47.4, 4.6, 1.55, 0.09), (38.4, 48.7, 3.9, 1.85, 0.085), (39.2, 49.7, 3.2, 2.35, 0.08), (39.9, 51.2, 2.2, 3.0, 0.075)]
    k.flaps = [("flapA", 4.2, 13.4, 0.84, "flaps", -34, -34), ("flapB", 15.6, 27.0, 0.78, "flaps", -32, -32), ("aileron", 28.5, 37.0, 0.76, "aileron", -18, 18)]; k.span = 40.1; k.wingZ = (-21.0, 13.4); k.wingRound = 0.10
    k.tail = [(0.6, 56.6, 12.2, 1.75, 0.10), (15.0, 69.0, 3.6, 3.4, 0.09)]; k.tailSpan = 15.2; k.tailZ = (-39.8, -22.8); k.elevator = (2.0, 14.2)
    k.fin = [(3.2, 47.0, 20.0, 0.03), (4.4, 52.4, 15.2, 0.08), (17.0, 66.0, 5.8, 0.09), (18.0, 67.6, 4.2, 0.085)]; k.rudder = (5.0, 16.8); k.finZ = (-39.5, -13.2, 18.2)
    k.engine = V3(14.9, -2.95, 27.6); k.outer = V3(25.7, -1.95, 35.2); k.outerPylon = 0.10; k.wide = 1.68; k.long = 5.3; k.pylon = -1.20; k.blades = 24
    k.windows = (9.0, 60.0, -0.35); k.window = (0.28, 0.40, 0.53); k.gap = [(10.4, 12.2), (22.0, 23.8), (33.6, 35.4), (47.4, 49.2), (56.6, 58.4)]; k.doors = [11.3, 22.9, 34.5, 48.3, 57.5]; k.door = (1.07, 1.93); k.upper = (11.0, 55.0, 2.45)
    k.panes = [[(2.75, 3.4), (2.65, 1.00), (3.45, 0.72), (4.45, 1.76), (4.45, 3.4)], [(3.62, 0.70), (4.60, 1.74), (5.70, 1.74), (5.90, 1.16), (5.45, 0.72)]]; k.post = (2.2, 4.9, 0.17)
    k.mainTop = V3(5.9, -2.4, 35.0); k.mainAxle = V3(6.2, -5.2, 35.4); k.mainWheels = [V3(5.5, -5.2, 34.5), V3(6.9, -5.2, 34.5), V3(5.5, -5.2, 36.3), V3(6.9, -5.2, 36.3)]
    k.body = (V3(2.3, -3.0, 38.6), V3(2.35, -5.2, 39.0), [V3(1.7, -5.2, 37.4), V3(3.0, -5.2, 37.4), V3(1.7, -5.2, 39.0), V3(3.0, -5.2, 39.0), V3(1.7, -5.2, 40.6), V3(3.0, -5.2, 40.6)]); k.mainR = (0.70, 0.52); k.noseTop = V3(0, -3.1, 7.4); k.noseAxle = V3(0.50, -5.22, 7.7); k.noseR = (0.64, 0.44); k.leg = 0.26
    k.tracks = [(9.4, 38.4, -2.1, 4.6), (18.5, 42.6, -0.95, 4.0), (24.4, 45.0, -0.35, 3.6)]; k.cone = (-39.2, 2.82, 0.18)
    try liner(k) { q, c in sideArt(q, c, "a388", k.low) }
}

// ---- 777-300ER: 73.9 m long, 64.8 across. A long twin with the biggest fans of any, on six-wheeled legs ----
func triple7() throws {
    var k = Liner(); k.name = "b77w"; k.nose = 33.5; k.around = 19.6; k.main = 0x1556a8; k.second = 0xd6333f
    k.hull = [(0, 0.05, 0.05, -1.05, 2), (0.3, 0.60, 0.55, -1.02, 2), (1.1, 1.27, 1.20, -0.85, 2), (2.4, 1.92, 1.90, -0.57, 2), (4.1, 2.50, 2.57, -0.30, 2), (6.2, 2.90, 3.02, -0.08, 2), (8.8, 3.10, 3.10, 0, 2), (52, 3.10, 3.10, 0, 2), (58, 2.80, 2.85, 0.25, 2), (63.5, 2.00, 2.10, 0.90, 2), (69, 1.05, 1.24, 1.65, 2), (72.4, 0.40, 0.50, 2.10, 2), (73.5, 0.15, 0.22, 2.20, 2)]
    k.belly = [(23.2, 0.4, 0.1, -2.9, 2.4), (26, 2.7, 0.80, -2.6, 2.8), (31, 3.25, 1.05, -2.5, 3), (40, 3.25, 1.05, -2.5, 3), (43.5, 2.3, 0.65, -2.65, 2.6), (46, 0.3, 0.1, -2.95, 2.2)]
    k.wing = [(1.6, 24.4, 15.2, -1.95, 0.13), (3.1, 25.5, 13.7, -1.82, 0.13), (10.5, 31.4, 8.4, -1.00, 0.112), (19.0, 37.4, 5.6, 0.0, 0.10), (27.5, 43.5, 3.4, 1.35, 0.095), (29.6, 45.4, 2.6, 1.95, 0.085), (31.4, 47.4, 1.6, 2.5, 0.08), (32.4, 49.2, 0.5, 2.9, 0.08)]
    k.flaps = [("flapA", 3.6, 10.0, 0.83, "flaps", -34, -34), ("flapB", 11.8, 20.2, 0.77, "flaps", -32, -32), ("aileron", 20.8, 27.0, 0.76, "aileron", -18, 18)]; k.span = 32.6; k.wingZ = (-16.5, 10.0); k.wingRound = 0.10
    k.tail = [(0.4, 61.4, 7.6, 1.45, 0.10), (10.2, 68.8, 2.35, 2.35, 0.09), (10.7, 69.6, 1.55, 2.4, 0.085)]; k.tailSpan = 10.8; k.tailZ = (-38.0, -27.0); k.elevator = (1.3, 9.8)
    k.fin = [(2.4, 54.2, 14.2, 0.03), (3.2, 56.8, 11.4, 0.08), (12.2, 65.2, 3.9, 0.09), (13.0, 66.2, 2.8, 0.085)]; k.rudder = (3.8, 12.3); k.finZ = (-36.6, -20.6, 13.2)
    k.engine = V3(9.61, -2.95, 24.4); k.wide = 1.96; k.long = 5.0; k.pylon = -1.22; k.blades = 22
    k.windows = (10.0, 60.5, 0.80); k.window = (0.27, 0.40, 0.55); k.gap = [(9.0, 10.6), (20.4, 22.0), (30.6, 32.2), (46.2, 47.8), (58.8, 60.4)]; k.doors = [9.8, 21.2, 31.4, 47.0, 59.6]; k.door = (1.07, 1.88)
    k.panes = [[(2.75, 3.2), (2.62, 0.74), (3.40, 0.46), (4.40, 1.52), (4.40, 3.2)], [(3.57, 0.44), (4.55, 1.50), (5.65, 1.50), (5.85, 0.90), (5.40, 0.46)]]; k.post = (2.2, 4.9, 0.17)
    k.mainTop = V3(5.2, -1.8, 36.6); k.mainAxle = V3(5.5, -4.30, 37.0); k.mainWheels = [V3(4.85, -4.30, 35.5), V3(6.15, -4.30, 35.5), V3(4.85, -4.30, 37.0), V3(6.15, -4.30, 37.0), V3(4.85, -4.30, 38.5), V3(6.15, -4.30, 38.5)]; k.mainR = (0.69, 0.52); k.noseTop = V3(0, -2.5, 5.9); k.noseAxle = V3(0.36, -4.46, 6.2); k.noseR = (0.54, 0.38); k.leg = 0.25
    k.tracks = [(7.0, 38.8, -1.65, 4.0), (14.2, 41.0, -0.80, 3.4), (20.2, 43.4, 0.0, 3.0)]; k.cone = (-40.4, 2.21, 0.15)
    try liner(k) { q, c in sideArt(q, c, "b77w", k.low) }
}

// ---- F-15C Eagle: 19.4 m long, 13 m across. A broad flat body, two square intakes, two upright fins ----
func eagle() throws {
    let L = 0x8a949c, D = 0x6c767e, K = 0x475058, ink = 0x2b3238
    let p = Plane("f15", z: (-9.9, 9.9), around: 6.6, wing: (6.6, -6.0, 2.2), tail: (4.4, -9.9, -4.8), fin: (-8.9, -2.9, 0, 3.4)), q = Real(p, nose: 9.7), a = p["airframe"]
    let s = q.hull([(0, 0.02, 0.02, -0.05, 2), (0.6, 0.18, 0.18, -0.05, 2), (1.6, 0.38, 0.40, -0.02, 2), (3.0, 0.58, 0.62, 0.06, 2.1), (4.6, 0.72, 0.78, 0.10, 2.3), (6.4, 0.95, 0.80, 0.08, 3), (8.5, 1.45, 0.72, 0.04, 4), (11, 1.75, 0.66, 0.02, 4), (14, 1.72, 0.60, 0.0, 4), (16.5, 1.50, 0.56, 0.0, 3.4), (17.6, 1.36, 0.52, 0.0, 2.8)])
    p.fill(p.hull, L); p.fill(p.top, D); p.fill(p.under, 0x99a2a9); p.fill(p.tail, D); p.fill(p.fin, L)
    p.sides { c in
        q.poly(c, D, [(2.5, 0.35), (5, 0.55), (18, 0.45), (18, 2), (2.5, 2)]); q.poly(c, 0x76808a, [(-0.1, 2), (-0.1, -2), (1.7, -2), (1.7, 2)])
        for x in [1.7, 3.2, 5.0, 7.0, 9.0, 11.2, 13.4, 15.6] { q.line(c, [(x, -0.8), (x, 0.9)], 0.011, 0x14181b, 0.35) }
        p.poly(c, 0x1f2327, [(q.z(3.6), 2), (q.z(3.8), 0.95), (q.z(5.4), 0.95), (q.z(5.8), 2)])
    }
    for l in [true, false] { p.text("15", 0.34, ink, left: l, z: q.z(3.2), y: -0.22) }
    for (ch, low) in [(p.top, false), (p.under, true)] { p.on(ch) { c in for m in [-1.0, 1] {
        for x in [2.6, 3.9, 5.2] { p.line(c, [(m * x, -4.8), (m * x, 1.5)], 0.010, 0x14181b, 0.3) }; p.line(c, [(m * 1.9, 1.4), (m * 6.3, -3.4)], 0.012, 0x14181b, 0.4); q.badge(c, m * 4.2, -3.0, 0.42, low ? K : ink)
    } } }
    p.on(p.fin) { c in p.poly(c, K, [(-9, 2.6), (-3, 2.9), (-3, 3.4), (-9, 3.4)]); p.poly(c, 0xc8a02c, [(-9, 2.35), (-3, 2.65), (-3, 2.85), (-9, 2.55)]) }

    p.body(a[matt], s, sides: 64, step: 0.2)
    p.pair("airframe", matt, [q.sec(1.5, 7.9, 7.4, 0.28, 0.05), q.sec(2.4, 8.9, 6.2, 0.28, 0.048), q.sec(6.2, 13.1, 2.3, 0.22, 0.035), q.sec(6.52, 13.75, 1.55, 0.22, 0.03)], .wing, camber: 0.004, flaps: [("flap", 1.9, 3.7, 0.80, "flaps", -30, -30), ("aileron", 3.8, 5.5, 0.76, "aileron", -20, 20)], round: 0.02)
    for m in [-1.0, 1] { let side = m > 0 ? "L" : "R"
        // Square mouths that lean forward at the top, and the trunks behind them
        func box(_ x: Double, _ i: Double, _ o: Double, _ t: Double, _ b: Double, _ lean: Double = 0) -> [V3] { [V3(x, i * m, t), V3(x, o * m, t), V3(x + lean, o * m, b), V3(x + lean, i * m, b)] }
        q.panel(a[matt], [box(5.6, 1.05, 1.95, 0.45, -0.68, 0.75), box(8.2, 0.90, 2.02, 0.42, -0.78), box(11.5, 0.70, 1.85, 0.30, -0.66), box(15.5, 0.40, 1.50, 0.30, -0.50), box(17.4, 0.22, 1.34, 0.34, -0.40)])
        q.panel(a[steel], [box(5.55, 1.02, 1.98, 0.48, -0.70, 0.75), box(5.68, 1.08, 1.92, 0.42, -0.64, 0.75)], paint: false, out: false); q.panel(a[black], [box(5.68, 1.08, 1.92, 0.42, -0.64, 0.75), box(8.0, 1.1, 1.8, 0.25, -0.55)], paint: false, caps: (false, true), out: false)
        let c = V3(0.72 * m, -0.04, 0); q.nozzle(c, 17.3, 19.0, 0.60, 0.47, petals: 22); q.fire(V3(c.x, c.y, q.z(18.8)), wide: 0.42, far: 4.2)
        p.body(a[matt], [.init(q.z(13.6), 0.24, 0.24, 0.10, x: 1.80 * m, e: 2.6), .init(q.z(17.4), 0.22, 0.18, 0.05, x: 1.72 * m, e: 2.6), .init(q.z(18.9), 0.08, 0.05, 0.04, x: 1.72 * m)], sides: 24) // booms that carry the tails
        p.wing("airframe", matt, [q.sec(0, 13.0, 4.2, 0, 0.045), q.sec(3.1, 15.9, 1.75, 0, 0.035)], .fin, base: V3(1.80 * m, 0.28, 0), out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder" + side, from: 0.4, to: 2.5, at: 0.72, drive: "rudder", factor: 24)], round: 0.04)
        let S = [q.sec(1.92, 15.3, 3.7, 0.02, 0.035), q.sec(3.0, 16.4, 3.0, 0.02, 0.032), q.sec(4.32, 18.0, 1.35, 0.02, 0.03)]
        p.wing("stab" + side, matt, S, .tail, out: V3(m, 0, 0), camber: 0, round: 0.04); p.turn("stab" + side, "elevator", 15, 0, V3(0, 0.02, q.z(17.3)), V3(1, 0, 0)); p.turn("stab" + side, "aileron", -7 * m, 0, V3(0, 0.02, q.z(17.3)), V3(1, 0, 0))
        let g = p["gear" + side], T = V3(1.30 * m, -0.62, q.z(11.2)), A = V3(1.42 * m, -1.66, q.z(11.4)); q.leg(g, top: T, axle: A, r: 0.09, wheels: [V3(1.60 * m, -1.66, q.z(11.4))], 0.44, 0.28, brace: V3(0.9 * m, -0.6, q.z(10.7))); p.turn("gear" + side, "gear", 88, -88, T, V3(1, 0, 0))
    }
    let can = q.st([(3.5, 0.04, 0.03, 0.62, 2), (4.1, 0.32, 0.28, 0.68, 2), (4.9, 0.45, 0.52, 0.72, 2.1), (5.7, 0.47, 0.60, 0.74, 2.1), (6.6, 0.44, 0.52, 0.76, 2), (7.6, 0.28, 0.26, 0.74, 2), (8.4, 0.08, 0.07, 0.72, 2)])
    p.body(p["canopy"][glass], can, step: 0.12); p.hoop(p["canopy"][dark], can, z: q.z(4.75), r: 0.022, above: 0.75)
    p.pilot(V3(0, 1.08, q.z(5.75)), helmet: grey); p.body(p["pilot"][black], [.init(q.z(4.5), 0.22, 0.10, 0.74), .init(q.z(5.05), 0.34, 0.13, 0.76), .init(q.z(5.07), 0.02, 0.02, 0.76)], sides: 24); p.tube(a[steel], V3(0, -0.05, q.z(0.05)), V3(0, -0.05, q.z(-0.18)), 0.012, 0.006)
    let g = p["gearN"], T = V3(0, -0.62, q.z(5.5)), A = V3(0, -1.80, q.z(5.62)); q.leg(g, top: T, axle: A, r: 0.075, wheels: [A], 0.29, 0.22, brace: V3(0, -0.62, q.z(6.2))); p.turn("gearN", "gear", -95, 95, T, V3(1, 0, 0))
    try p.save(dir)
}

// ---- P-51D Mustang: 9.83 m long, 11.3 across. Bare metal, square wingtips, a bubble canopy and the scoop under the belly ----
func mustang() throws {
    let M = 0xb9c0c4, olive = 0x4a5238, red = 0xa82a22, blue = 0x1d2a4d, ink = 0x15181a, cone = mat("cone", red, 0.1, 0.4), tip = mat("tip", 0xd8a820, 0.1, 0.4)
    let p = Plane("p51", z: (-6.9, 3.1), around: 3.5, wing: (5.75, -2.4, 1.1), tail: (2.1, -6.6, -4.6), fin: (-6.9, -4.4, 0, 1.9)), q = Real(p, nose: 3.0), a = p["airframe"]
    let s = q.hull([(0.63, 0.34, 0.34, 0.0, 2), (0.9, 0.37, 0.40, -0.01, 2.2), (1.6, 0.41, 0.48, -0.03, 2.5), (2.5, 0.43, 0.56, -0.05, 2.6), (3.4, 0.45, 0.62, -0.06, 2.5), (4.3, 0.45, 0.66, -0.06, 2.4), (5.2, 0.40, 0.64, -0.04, 2.3), (6.2, 0.31, 0.50, 0.08, 2.1), (7.4, 0.22, 0.38, 0.14, 2), (8.6, 0.12, 0.28, 0.20, 2), (9.5, 0.03, 0.10, 0.24, 2)])
    p.fill(p.hull, M); p.fill(p.top, M); p.fill(p.under, M); p.fill(p.tail, M); p.fill(p.fin, M)
    func star(_ c: CGContext, _ x: Double, _ y: Double, _ r: Double) { c.setFillColor(Plane.color(0xe8e8e2)); c.fill(CGRect(x: x - r * 1.9, y: y - r * 0.38, width: r * 3.8, height: r * 0.76)); for (k, h) in [(1.0, blue)] { c.setFillColor(Plane.color(h)); c.fillEllipse(in: CGRect(x: x - r * k, y: y - r * k, width: 2 * r * k, height: 2 * r * k)) }
        c.setFillColor(Plane.color(0xe8e8e2)); c.beginPath(); for i in 0..<10 { let t = Double(i) * .pi / 5, d = i % 2 == 0 ? r * 0.95 : r * 0.38; let pt = CGPoint(x: x + d * sin(t), y: y + d * cos(t)); if i == 0 { c.move(to: pt) } else { c.addLine(to: pt) } }; c.closePath(); c.fillPath() }
    p.sides { c in
        q.poly(c, olive, [(0.9, 0.30), (3.4, 0.46), (3.4, 2), (0.9, 2)]); q.poly(c, red, [(0.5, -2), (0.5, 2), (1.25, 2), (1.25, -2)]); p.poly(c, ink, [(q.z(7.0), -2), (q.z(7.45), -2), (q.z(7.45), 2), (q.z(7.0), 2)])
        let g = q.at(6.2, 0.10); star(c, g.0, g.1, 0.27)
        for x in [1.25, 2.1, 3.0, 4.2, 5.3, 6.6, 8.2] { q.line(c, [(x, -0.65), (x, 0.7)], 0.007, ink, 0.4) }; q.line(c, [(1.3, 0.12), (9.0, 0.20)], 0.007, ink, 0.35); q.poly(c, 0x2c2a27, [(1.3, 0.16), (2.5, 0.10), (3.5, -0.02), (3.5, -0.12), (2.5, -0.04), (1.3, 0.06)])
    }
    for l in [true, false] { p.text("SB", 0.50, ink, left: l, z: q.z(5.4), y: 0.06) }
    p.on(p.top) { c in for m in [-1.0, 1] { for x in [1.2, 2.2, 3.2, 4.4] { p.line(c, [(m * x, -2.2), (m * x, 1)], 0.007, ink, 0.35) }; p.poly(c, ink, [(m * 3.3, 1.2), (m * 3.6, 1.2), (m * 3.6, -2.4), (m * 3.3, -2.4)]) }; star(c, -3.95, -0.45, 0.42) }
    p.on(p.under) { c in for m in [-1.0, 1] { p.poly(c, ink, [(m * 3.3, 1.2), (m * 3.6, 1.2), (m * 3.6, -2.4), (m * 3.3, -2.4)]) }; star(c, 3.95, -0.45, 0.42) }
    p.on(p.fin) { c in p.poly(c, red, [(-6.9, 1.35), (-4.4, 1.45), (-4.4, 1.9), (-6.9, 1.9)]) }

    p.body(a[matt], s, sides: 56, step: 0.1)
    p.pair("airframe", matt, [q.sec(0.25, 2.00, 2.70, -0.48, 0.15), q.sec(1.25, 2.12, 2.48, -0.40, 0.14), q.sec(5.35, 2.72, 1.30, -0.05, 0.11), q.sec(5.64, 2.90, 0.98, -0.02, 0.09)], .wing, camber: 0.015, flaps: [("flap", 0.9, 2.9, 0.80, "flaps", -45, -45), ("aileron", 3.0, 5.1, 0.76, "aileron", -18, 18)], round: 0.008)
    p.pair("airframe", matt, [q.sec(0.04, 7.85, 1.45, 0.22, 0.09), q.sec(1.75, 8.35, 0.85, 0.22, 0.08), q.sec(2.02, 8.52, 0.62, 0.22, 0.08)], .tail, camber: 0, flaps: [("elevator", 0.12, 1.85, 0.62, "elevator", 24, 24)], round: 0.015)
    p.wing("airframe", matt, [q.sec(0.18, 7.35, 2.20, 0, 0.06), q.sec(0.45, 8.15, 1.48, 0, 0.09), q.sec(1.55, 8.60, 0.98, 0, 0.085), q.sec(1.72, 8.80, 0.68, 0, 0.08)], .fin, out: V3(0, 1, 0), up: V3(1, 0, 0), camber: 0, flaps: [.init(node: "rudder", from: 0.30, to: 1.60, at: 0.56, drive: "rudder", factor: 24)], round: 0.02)
    p.body(a[matt], q.st([(3.5, 0.30, 0.20, -0.72, 3), (4.2, 0.33, 0.27, -0.72, 3), (5.3, 0.28, 0.22, -0.62, 2.6), (6.3, 0.12, 0.08, -0.38, 2)]), sides: 32, caps: (false, true)); p.body(a[black], q.st([(3.52, 0.26, 0.16, -0.72, 3), (4.1, 0.20, 0.12, -0.70, 2.5)]), sides: 24, caps: (false, true), out: false) // the scoop
    for m in [-1.0, 1] { let side = m > 0 ? "L" : "R"
        for k in 0..<6 { let x = 1.25 + Double(k) * 0.22; p.body(a[burnt], [.init(q.z(x) + 0.05, 0.035, 0.05, 0.10, x: 0.40 * m), .init(q.z(x) - 0.06, 0.045, 0.05, 0.09, x: 0.46 * m), .init(q.z(x) - 0.14, 0.025, 0.045, 0.07, x: 0.50 * m)], sides: 14, step: 0.05) }
        p.tube(a[dark], V3(2.5 * m, -0.33, q.z(2.25)), V3(2.5 * m, -0.33, q.z(1.75)), 0.030)
        let g = p["gear" + side], T = V3(1.80 * m, -0.46, q.z(2.55)), A = V3(1.80 * m, -1.57, q.z(2.30)); q.leg(g, top: T, axle: A, r: 0.06, wheels: [A + V3(-0.10 * m, 0, 0)], 0.33, 0.19)
        p.loft(g[grey], [0.0, 0.012].map { h in [V3(T.x + 0.12 * m, -0.50, T.z + 0.18), V3(T.x + 0.12 * m, -0.50, T.z - 0.18), V3(A.x + 0.14 * m, -1.40, A.z - 0.20), V3(A.x + 0.14 * m, -1.40, A.z + 0.20)].map { Corner(p: $0 + V3(h * m, 0, 0)) } }); p.turn("gear" + side, "gear", 86 * m, -86 * m, T, V3(0, 0, 1)) // wide legs that fold inwards
    }
    p.tube(a[steel], V3(0, 0.0, q.z(8.2)), V3(0, -0.30, q.z(8.4)), 0.022); p.wheel(a2(p), V3(0, -0.34, q.z(8.43)), 0.15, 0.09)
    let can = q.st([(3.35, 0.05, 0.04, 0.54, 2), (3.7, 0.28, 0.28, 0.58, 2.1), (4.2, 0.35, 0.46, 0.60, 2.1), (4.9, 0.34, 0.44, 0.60, 2), (5.6, 0.22, 0.22, 0.56, 2), (6.2, 0.06, 0.05, 0.52, 2)])
    p.body(p["canopy"][glass], can, sides: 48, step: 0.08); p.hoop(p["canopy"][dark], can, z: q.z(3.85), r: 0.016, above: 0.60, lean: -0.3)
    p.pilot(V3(0, 0.82, q.z(4.45)), helmet: leather); p.body(p["pilot"][black], [.init(q.z(3.62), 0.20, 0.07, 0.58), .init(q.z(3.9), 0.28, 0.10, 0.58), .init(q.z(3.92), 0.02, 0.02, 0.58)], sides: 24); p.tube(a[steel], V3(0, 0.60, q.z(5.9)), V3(0, 1.10, q.z(6.0)), 0.016, 0.008)
    q.propeller(at: q.z(0.60), r: 1.70, blades: 4, spinner: (0.35, 0.68), tip: tip, cone: cone, chord: 0.30)
    try p.save(dir)
}

let only = Set(CommandLine.arguments.dropFirst(2)), makers: [(String, () throws -> Void)] = [("extra", extra300), ("sr22", cirrus), ("f18", hornet), ("f22", raptor), ("sr71", blackbird), ("a320", airbus), ("b738", boeing737), ("b789", dreamliner), ("c172", skyhawk), ("spit", spitfire), ("f16", falcon), ("b744", jumbo), ("conc", concorde), ("a388", superjumbo), ("b77w", triple7), ("f15", eagle), ("p51", mustang)]
for (name, make) in makers where only.isEmpty || only.contains(name) { try make() }
