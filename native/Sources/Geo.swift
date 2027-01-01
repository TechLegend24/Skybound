// Vectors and the WGS84 earth. Positions are earth-centred metres in Double;
// anything sent to the GPU is relative to the camera or a tile centre, in Float.
import Foundation
import simd

typealias D3 = SIMD3<Double>
typealias F3 = SIMD3<Float>
typealias F4 = SIMD4<Float>

let rad = Double.pi / 180
@inline(__always) func clamp<T: Comparable>(_ x: T, _ lo: T, _ hi: T) -> T { min(hi, max(lo, x)) }
@inline(__always) func reject(_ a: D3, _ n: D3) -> D3 { a - n * dot(a, n) }
@inline(__always) func approach(_ x: Double, _ t: Double, _ step: Double) -> Double { x + clamp(t - x, -step, step) }
func rotate(_ v: D3, _ k: D3, _ t: Double) -> D3 {
    let c = cos(t), s = sin(t)
    return v * c + cross(k, v) * s + k * (dot(k, v) * (1 - c))
}
/// Where the time of a frame goes, for the checks. Costs next to nothing when off.
enum Perf {
    static var on = false, parts: [String: Double] = [:]
    static var cpu: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
    @inline(__always) static func time<T>(_ name: String, _ f: () -> T) -> T {
        if !on || !Thread.isMainThread { return f() }
        let t = cpu, r = f(); parts[name, default: 0] += cpu - t; return r
    }
}
extension F3 { init(_ d: D3) { self.init(Float(d.x), Float(d.y), Float(d.z)) } }

enum Earth {
    static let a = 6378137.0, e2 = 0.00669437999014
    static func ecef(lon: Double, lat: Double, h: Double) -> D3 {
        let la = lat * rad, lo = lon * rad, s = sin(la), c = cos(la), n = a / sqrt(1 - e2 * s * s)
        return D3((n + h) * c * cos(lo), (n + h) * c * sin(lo), (n * (1 - e2) + h) * s)
    }
    static func up(lon: Double, lat: Double) -> D3 { D3(cos(lat * rad) * cos(lon * rad), cos(lat * rad) * sin(lon * rad), sin(lat * rad)) }
    static func geodetic(_ p: D3) -> (lon: Double, lat: Double, h: Double) {
        let r = hypot(p.x, p.y)
        var la = atan2(p.z, r * (1 - e2)), n = a
        for _ in 0..<4 { let s = sin(la); n = a / sqrt(1 - e2 * s * s); la = atan2(p.z + e2 * n * s, r) }
        let s = sin(la), h = r * cos(la) + p.z * s - a * a / n
        return (atan2(p.y, p.x) / rad, la / rad, h)
    }
    /// Web Mercator position, 0...1 on both axes.
    static func mercator(lon: Double, lat: Double) -> (u: Double, v: Double) {
        ((lon + 180) / 360, (1 - asinh(tan(clamp(lat, -85, 85) * rad)) / .pi) / 2)
    }
    /// How far a map square reaches from its middle, in metres in a straight line. Squares that touch the equator are much wider there than in their middle.
    static func reach(z: Int, x: Int, y: Int) -> Double {
        let n = Double(1 << z)
        func at(_ i: Double, _ j: Double) -> D3 { let q = lonLat(u: (Double(x) + i) / n, v: (Double(y) + j) / n); return ecef(lon: q.lon, lat: q.lat, h: 0) }
        let mid = at(0.5, 0.5); var far = 0.0
        for i in 0...4 { for j in 0...4 { far = max(far, length(at(Double(i) / 4, Double(j) / 4) - mid)) } }
        return far
    }
    static func lonLat(u: Double, v: Double) -> (lon: Double, lat: Double) { (u * 360 - 180, atan(sinh(.pi * (1 - 2 * v))) / rad) }
    static func move(_ lon: Double, _ lat: Double, heading: Double, by d: Double) -> (Double, Double) {
        (lon + d * sin(heading * rad) / (111320 * cos(lat * rad)), lat + d * cos(heading * rad) / 110570)
    }
}

/// Position plus the local up, east and north directions.
struct Local {
    var lon = 0.0, lat = 0.0, alt = 0.0
    var up = D3(0, 0, 1), east = D3(0, 1, 0), north = D3(1, 0, 0)
    init() {}
    init(_ p: D3) {
        (lon, lat, alt) = Earth.geodetic(p)
        up = Earth.up(lon: lon, lat: lat)
        east = normalize(D3(-p.y, p.x, 0))
        north = cross(up, east)
    }
    func direction(_ heading: Double) -> D3 { north * cos(heading * rad) + east * sin(heading * rad) }
}

/// The elevation source has broken points, most of them near coasts: a needle, sometimes kilometres high, often right beside a deep hole.
/// Takes out needles with such a hole next to them, needles too steep all round for real ground, and holes far below the sea in the middle of dry land.
/// Real peaks have ridges and no holes. metres: from one point to the next.
func despike(_ h: inout [Float], metres: Double = 38, side n: Int = 256) {
    func ring(_ x: Int, _ y: Int, _ r: Int) -> [Float] {
        var out: [Float] = []
        for j in -r...r { for i in -r...r where max(abs(i), abs(j)) == r { let a = x + i, b = y + j; if a >= 0 && b >= 0 && a < n && b < n { out.append(h[b * n + a]) } } }
        out.sort(); return out
    }
    /// A slope loses its height step by step; a needle has lost most of it at the very next point.
    func sheer(_ x: Int, _ y: Int, _ foot: Float) -> Bool { let v = h[y * n + x], r = ring(x, y, 1); return v - r[r.count / 2] > 0.6 * (v - foot) }
    /// A tower a kilometre or two higher than everything 240 m away from it, all round. Nothing on Earth is that sheer, so it is cut down to a steep peak.
    func towers() {
        let r = max(2, Int((240 / metres).rounded())), away = Float(r) * Float(metres); guard r < n / 2 else { return }
        for y in 0..<n { for x in 0..<n {
            let v = h[y * n + x]; guard v > 800 else { continue }
            func low(_ i: Int, _ j: Int) -> Bool { i < 0 || j < 0 || i >= n || j >= n || h[j * n + i] < v - away * 2 }
            guard low(x - r, y), low(x + r, y), low(x, y - r), low(x, y + r) else { continue }
            var top = true; for j in max(0, y - 2)...min(n - 1, y + 2) { for i in max(0, x - 2)...min(n - 1, x + 2) where h[j * n + i] > v { top = false } }; guard top else { continue }
            let c = ring(x, y, r), brim = c[c.count * 9 / 10]; guard v - brim > away * 4 else { continue }
            for j in max(0, y - r)...min(n - 1, y + r) { for i in max(0, x - r)...min(n - 1, x + r) { let d = hypotf(Float(i - x), Float(j - y)); if d < Float(r) { h[j * n + i] = min(h[j * n + i], brim + 1.2 * (Float(r) - d) * Float(metres)) } } }
        } }
    }
    let near = Float(metres * 3), wide = Float(metres * 6), deep = (h.min() ?? 0) < -30, high = (h.max() ?? 0) > 250
    guard deep || high else { return }
    if high { towers() }
    for _ in 0..<6 {
        var fixes: [(Int, Float)] = []
        for y in 0..<n { for x in 0..<n {
            let v = h[y * n + x]
            if deep, v < -30 { // a hole. The sea floor has more of the same around it
                let r = ring(x, y, 3), mid = r[r.count / 2]; if mid > 3, v < r[r.count / 10] - near * 0.5 { fixes.append((y * n + x, mid)) }
                continue
            }
            if deep, v > 60 {
                var hole: Float = 0
                for j in max(0, y - 3)...min(n - 1, y + 3) { for i in max(0, x - 3)...min(n - 1, x + 3) { hole = min(hole, h[j * n + i]) } }
                if hole < -30 {
                    let r = ring(x, y, 3), top = r[r.count * 9 / 10], mid = r[r.count / 2]
                    if v > top + 50, hole < -0.25 * v || mid > 3 && v > top + near * 0.9 && sheer(x, y, mid) { fixes.append((y * n + x, mid)); continue }
                }
            }
            if v > 250 {
                func low(_ i: Int, _ j: Int) -> Bool { i < 0 || j < 0 || i >= n || j >= n || h[j * n + i] < v - wide }
                guard low(x - 6, y), low(x + 6, y), low(x, y - 6), low(x, y + 6) else { continue }
                let c = ring(x, y, 3); guard v > c[c.count * 9 / 10] + max(200, near * 2), sheer(x, y, c[c.count / 2]) else { continue } // a real tower has some width
                let r = ring(x, y, 6); if v > r[r.count * 9 / 10] + max(200, wide * 1.15) { fixes.append((y * n + x, r[r.count / 2])) }
            }
        } }
        if fixes.isEmpty { return }
        for (i, v) in fixes { h[i] = v }
    }
}

/// The slope of open flat country from heights taken along a line, or nothing where the ground is hilly.
/// The elevation data puts bumps of a metre or two on salt flats and plains, which at landing speed would feel like flying into a bank.
func plainSlope(_ z: [Double], step: Double) -> Double? {
    guard z.count > 4 else { return nil }
    let n = Double(z.count), mid = (n - 1) / 2, mean = z.reduce(0, +) / n; var top = 0.0, under = 0.0
    for (i, h) in z.enumerated() { let x = Double(i) - mid; top += x * (h - mean); under += x * x }
    let k = top / under; var off = 0.0
    for (i, h) in z.enumerated() { let e = h - mean - (Double(i) - mid) * k; off = max(off, abs(e)) }
    return abs(k / step) < 0.06 && off < 6 ? k / step : nil
}

/// Real runways are smooth, but the elevation data has humps and dips of a few metres along them.
/// One gentle curve for a whole runway, from its first end (t = -1) to its last (t = 1), that ignores such bumps.
struct RunwayCurve {
    let a, b: SIMD2<Double>, c: SIMD4<Double> // ends in Web Mercator
    var floor = -Double.infinity
    /// through: heights it has to have, where another runway crosses it.
    init?(a: SIMD2<Double>, b: SIMD2<Double>, metres: Double, heights z: [Double], through: [(t: Double, z: Double)] = []) {
        guard z.count > 7, metres > 150 else { return nil }
        let n = z.count - 1; var c = SIMD4<Double>(z.sorted()[z.count / 2], 0, 0, 0)
        for round in 0..<14 { // points far from the curve count for less each time. A bend has to show clearly: noise alone makes none
            var m = simd_double4x4(diagonal: SIMD4(0, 0.03, metres < 600 ? 5 : 2, metres < 1500 ? 5 : 2)), r = SIMD4<Double>.zero
            for (k, z) in z.enumerated() { let v = Self.powers(Double(k) / Double(n) * 2 - 1), e = z - simd_dot(v, c), w = round == 0 ? 1 : 1 / (0.15 + e * e); m += simd_double4x4(columns: (v * w * v.x, v * w * v.y, v * w * v.z, v * w * v.w)); r += v * w * z }
            for q in through { let v = Self.powers(q.t), w = 1e5; m += simd_double4x4(columns: (v * w * v.x, v * w * v.y, v * w * v.z, v * w * v.w)); r += v * w * q.z }
            if abs(m.determinant) < 1e-12 { return nil }; c = m.inverse * r
        }
        self.a = a; self.b = b; self.c = c
    }
    private static func powers(_ t: Double) -> SIMD4<Double> { SIMD4(1, t, t * t, t * t * t) }
    func height(_ t: Double) -> Double { max(floor, simd_dot(Self.powers(clamp(t, -1, 1)), c)) }
    /// How far along a point is, -1 to 1, and its distance from the runway in Mercator units.
    func along(_ p: SIMD2<Double>) -> (t: Double, far: Double) { let d = b - a, s = clamp(simd_dot(p - a, d) / simd_dot(d, d), 0, 1); return (s * 2 - 1, simd_length(p - a - d * s)) }
    /// Where two runways meet, if they do.
    static func crossing(_ p: (a: SIMD2<Double>, b: SIMD2<Double>), _ q: (a: SIMD2<Double>, b: SIMD2<Double>)) -> (Double, Double)? {
        let u = p.b - p.a, v = q.b - q.a, k = u.x * v.y - u.y * v.x; guard abs(k) > 0.05 * simd_length(u) * simd_length(v) else { return nil }
        let d = q.a - p.a, s = (d.x * v.y - d.y * v.x) / k, t = (d.x * u.y - d.y * u.x) / k
        return s > -0.03 && s < 1.03 && t > -0.03 && t < 1.03 ? (clamp(s, 0, 1) * 2 - 1, clamp(t, 0, 1) * 2 - 1) : nil
    }

    /// Brings a tile of heights to within 5 cm of the curve along the runway, easing out to the ground at the sides. origin: the tile's corner in Mercator; scale: pixels per Mercator unit; size: metres per pixel.
    func level(_ h: inout [Float], origin: SIMD2<Double>, scale: Double, size: Double, side: Int = 256) {
        let a = (a - origin) * scale, b = (b - origin) * scale, len = simd_length(b - a), u = (b - a) / len, old = h, wide = 110 / size, lo = simd_min(a, b) - wide, hi = simd_max(a, b) + wide
        guard hi.x > 0, hi.y > 0, lo.x < Double(side), lo.y < Double(side) else { return }
        func at(_ p: SIMD2<Double>) -> Double {
            let x = clamp(p.x - 0.5, 0, Double(side) - 1.001), y = clamp(p.y - 0.5, 0, Double(side) - 1.001), i = Int(y) * side + Int(x), fx = x - x.rounded(.down), fy = y - y.rounded(.down)
            let top = Double(old[i]) * (1 - fx) + Double(old[i + 1]) * fx, low = Double(old[i + side]) * (1 - fx) + Double(old[i + side + 1]) * fx; return top * (1 - fy) + low * fy
        }
        for y in max(0, Int(lo.y))...min(side - 1, Int(hi.y)) { for x in max(0, Int(lo.x))...min(side - 1, Int(hi.x)) {
            let d = SIMD2(Double(x) + 0.5, Double(y) + 0.5) - a, s = simd_dot(d, u), off = abs(d.x * u.y - d.y * u.x) * size, past = max(0, -s, s - len) * size, far = hypot(off, past)
            if far > 110 { continue }
            let on = clamp(s, 0, len), line = height(on / len * 2 - 1), z = line + clamp(at(a + u * on) - line, -0.05, 0.05), k = clamp((110 - far) / 65, 0, 1), i = y * side + x
            h[i] = Float(z * k + Double(old[i]) * (1 - k))
        } }
    }
}

/// The ground of a whole airport, made to go with its runways. The elevation data is full of false bumps, up to 15 metres at some airports,
/// which would leave taxiways and terminals on little hills. Heights that differ over a wide area are real, and stay.
struct AirportGround {
    private var z: [Float] = [], k: [Float] = [], w = 0, h = 0, low = SIMD2<Double>.zero, step = 0.0 // k: 1 where the ground is replaced, 0 where it is left alone
    static let reach = 1200.0 // metres from a runway

    /// outlines: the airport's edge, in Mercator like the runways. metre: Mercator units. raw: the ground as the data has it.
    init?(_ runways: [RunwayCurve], _ outlines: [[SIMD2<Double>]], metre: Double, raw: (SIMD2<Double>) -> Double?) {
        let rings = outlines.filter { $0.count > 2 }.map { r in (p: r, lo: r.reduce(r[0], simd_min), hi: r.reduce(r[0], simd_max)) }
        guard !runways.isEmpty, !rings.isEmpty else { return nil }
        let far = Self.reach * metre
        let lo = simd_max(runways.reduce(runways[0].a) { simd_min($0, simd_min($1.a, $1.b)) } - far, rings.reduce(rings[0].lo) { simd_min($0, $1.lo) })
        let hi = simd_min(runways.reduce(runways[0].a) { simd_max($0, simd_max($1.a, $1.b)) } + far, rings.reduce(rings[0].hi) { simd_max($0, $1.hi) })
        guard hi.x > lo.x, hi.y > lo.y else { return nil }
        step = max(40 * metre, max(hi.x - lo.x, hi.y - lo.y) / 400); low = lo; w = Int((hi.x - lo.x) / step) + 2; h = Int((hi.y - lo.y) / step) + 2
        z = [Float](repeating: 0, count: w * h); k = z; var gap = z
        let close = simd_length_squared(SIMD2(110, 0) * metre)
        for j in 0..<h { for i in 0..<w {
            let p = lo + SIMD2(Double(i), Double(j)) * step; var sum = 0.0, all = 0.0, near = Double.infinity
            for r in runways { let q = r.along(p), d = q.far / metre, m = pow(d * d + 225, -1.5); sum += r.height(q.t) * m; all += m; near = min(near, d) }
            let n = j * w + i, ideal = sum / all; z[n] = Float(ideal); gap[n] = Float((raw(p) ?? ideal) - ideal)
            guard near < Self.reach else { continue }
            var inside = false, edge = close // squared distance to the outline, counted only up to where it stops mattering
            for r in rings where p.x > r.lo.x && p.y > r.lo.y && p.x < r.hi.x && p.y < r.hi.y {
                var odd = false, e = close, a = r.p[r.p.count - 1]
                for b in r.p { if (a.y > p.y) != (b.y > p.y), p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x) { odd.toggle() }
                    let d = b - a, l = simd_dot(d, d), s = l > 0 ? clamp(simd_dot(p - a, d) / l, 0, 1) : 0; e = min(e, simd_length_squared(p - a - d * s)); a = b }
                if odd { edge = inside ? max(edge, e) : e; inside = true }
            }
            if inside { let e = clamp((edge.squareRoot() / metre - 40) / 70, 0, 1), f = clamp((Self.reach - near) / 400, 0, 1); k[n] = Float(e * e * (3 - 2 * e) * f) }
        } }
        // What is left after averaging the gap over half a kilometre is a real rise or hollow, apart from the first few metres.
        let r = max(1, Int((250 * metre / step).rounded())); var side = gap
        for j in 0..<h { for i in 0..<w { let a = max(0, i - r), b = min(w - 1, i + r); side[j * w + i] = gap[(j * w + a)...(j * w + b)].reduce(0, +) / Float(b - a + 1) } }
        for i in 0..<w { for j in 0..<h { let a = max(0, j - r), b = min(h - 1, j + r); var s: Float = 0; for y in a...b { s += side[y * w + i] }
            let mean = s / Float(b - a + 1); z[j * w + i] += mean > 5 ? mean - 5 : mean < -5 ? mean + 5 : 0 } }
    }
    /// origin, scale: as for a runway. water: 0 on land, as the ground under water is level already.
    func level(_ g: inout [Float], origin: SIMD2<Double>, scale: Double, water: [UInt8]?, side: Int = 256) {
        let a = (low - origin) * scale, b = a + SIMD2(Double(w - 1), Double(h - 1)) * step * scale
        guard b.x > 0, b.y > 0, a.x < Double(side), a.y < Double(side) else { return }
        for y in max(0, Int(a.y))...min(side - 1, Int(b.y)) { for x in max(0, Int(a.x))...min(side - 1, Int(b.x)) {
            let n = y * side + x; if let water, water[n] > 64 { continue }
            let p = (SIMD2(Double(x) + 0.5, Double(y) + 0.5) / scale + origin - low) / step; guard p.x >= 0, p.y >= 0, p.x < Double(w - 1), p.y < Double(h - 1) else { continue }
            let i = Int(p.y) * w + Int(p.x), fx = Float(p.x - p.x.rounded(.down)), fy = Float(p.y - p.y.rounded(.down))
            func at(_ v: [Float]) -> Float { (v[i] * (1 - fx) + v[i + 1] * fx) * (1 - fy) + (v[i + w] * (1 - fx) + v[i + w + 1] * fx) * fy }
            let much = at(k); if much > 0 { g[n] += (at(z) - g[n]) * much }
        } }
    }
}

/// The runways of one airport, or several whose grounds touch, with everything needed to level them. All in Web Mercator.
struct AirfieldGroup {
    typealias Line = (a: SIMD2<Double>, b: SIMD2<Double>, m: Double)
    var lines: [Line] = [], outlines: [[SIMD2<Double>]] = [], metre = 0.0 // metre: in Mercator units

    static func make(_ lines: [Line], _ outlines: [[SIMD2<Double>]], metre: Double) -> [AirfieldGroup] {
        func span(_ l: [SIMD2<Double>]) -> (lo: SIMD2<Double>, hi: SIMD2<Double>) { (l.reduce(l[0], simd_min), l.reduce(l[0], simd_max)) }
        var out: [(lines: [Line], lo: SIMD2<Double>, hi: SIMD2<Double>)] = []; let gap = 1300 * metre
        for l in lines {
            var g = (lines: [l], lo: simd_min(l.a, l.b), hi: simd_max(l.a, l.b)), again = true
            while again { again = false
                if let i = out.firstIndex(where: { $0.lo.x < g.hi.x + gap && $0.hi.x > g.lo.x - gap && $0.lo.y < g.hi.y + gap && $0.hi.y > g.lo.y - gap }) { let o = out.remove(at: i); g = (g.lines + o.lines, simd_min(g.lo, o.lo), simd_max(g.hi, o.hi)); again = true }
            }
            out.append(g)
        }
        let rings = outlines.filter { $0.count > 2 }.map { ($0, span($0)) }
        return out.map { g in AirfieldGroup(lines: g.lines.sorted { ($0.m, $0.a.x) > ($1.m, $1.a.x) }, outlines: rings.filter { r in r.1.lo.x < g.hi.x && r.1.hi.x > g.lo.x && r.1.lo.y < g.hi.y && r.1.hi.y > g.lo.y }.map { $0.0 }, metre: metre) }
    }
    private var box: (lo: SIMD2<Double>, hi: SIMD2<Double>) { let far = AirportGround.reach * metre; return (lines.reduce(lines[0].a) { simd_min($0, simd_min($1.a, $1.b)) } - far, lines.reduce(lines[0].a) { simd_max($0, simd_max($1.a, $1.b)) } + far) }
    func touches(z: Int, x: Int, y: Int) -> Bool { let n = Double(1 << z), a = SIMD2(Double(x), Double(y)) / n, b = a + 1 / n, q = box; return q.lo.x < b.x && q.hi.x > a.x && q.lo.y < b.y && q.hi.y > a.y }
    /// Places close enough together to find every level 12 square needed.
    var spots: [SIMD2<Double>] {
        if outlines.isEmpty { return lines.flatMap { l in (0...8).map { l.a + (l.b - l.a) * (Double($0) / 8) } } }
        let q = box, n = max(1, Int((q.hi - q.lo).max() * 4096 * 2) + 1); return (0...n).flatMap { i in (0...n).map { j in q.lo + (q.hi - q.lo) * SIMD2(Double(i), Double(j)) / Double(n) } }
    }
    func level(_ raw: (SIMD2<Double>) -> Double?) -> (runways: [RunwayCurve], ground: AirportGround?) {
        let heights = lines.map { l -> [Double] in let n = max(8, Int(l.m / 25)); return (0...n).map { raw(l.a + (l.b - l.a) * (Double($0) / Double(n))) ?? 0 } }
        var curves = zip(lines, heights).map { RunwayCurve(a: $0.a, b: $0.b, metres: $0.m, heights: $1) }, meet = [[(t: Double, z: Double)]](repeating: [], count: lines.count)
        for i in lines.indices { for j in lines.indices where j > i { // both runways take the same height where they cross
            guard let p = curves[i], let q = curves[j], let (s, t) = RunwayCurve.crossing((p.a, p.b), (q.a, q.b)) else { continue }
            let k = lines[i].m / (lines[i].m + lines[j].m), z = p.height(s) * k + q.height(t) * (1 - k); meet[i].append((s, z)); meet[j].append((t, z))
        } }
        for i in lines.indices where !meet[i].isEmpty { curves[i] = RunwayCurve(a: lines[i].a, b: lines[i].b, metres: lines[i].m, heights: heights[i], through: meet[i]) ?? curves[i] }
        var out = curves.compactMap { $0 }; let all = heights.joined().sorted()
        if !all.isEmpty, all[all.count / 2] > 0.3 { for i in out.indices { out[i].floor = 1.2 } } // by the sea, clear of the water
        return (out, AirportGround(out, outlines, metre: metre, raw: raw))
    }
}

/// How dry lake beds are marked among the kinds of water. Low enough that nothing takes them for water.
let dryLake: UInt8 = 50
/// Salt flats are level to within a few centimetres, but the elevation data has bumps of several metres on some of them.
/// level: the height of the whole lake, where it reaches beyond this square.
func flattenDryLakes(_ h: inout [Float], _ water: [UInt8], side: Int = 256, level: Float? = nil) {
    var seen = [Bool](repeating: false, count: h.count)
    for start in 0..<h.count where water[start] == dryLake && !seen[start] {
        var body: [Int] = [], stack = [start]; seen[start] = true
        while let i = stack.popLast() {
            body.append(i); let x = i % side
            for j in [x > 0 ? i - 1 : -1, x < side - 1 ? i + 1 : -1, i - side, i + side] where j >= 0 && j < h.count && !seen[j] && water[j] == dryLake { seen[j] = true; stack.append(j) }
        }
        let sorted = body.map { h[$0] }.sorted(), mid = sorted[sorted.count / 2]
        if body.count > 100, sorted[sorted.count * 9 / 10] - sorted[sorted.count / 10] < 14 { let one = level.flatMap { abs($0 - mid) < 8 ? $0 : nil } ?? mid; for i in body { h[i] = one } }
    }
}

/// Levels the elevation where the map says there is water. `water` is 255 for sea, 128 for lakes and rivers, 0 for land.
/// The elevation data often includes buildings, piers, and faults that would leave hills in a harbour.
func flattenWater(_ h: inout [Float], _ water: [UInt8], side: Int = 256) {
    var seen = [Bool](repeating: false, count: h.count), stack: [Int] = []
    let old = h
    for start in 0..<h.count where water[start] > 64 && !seen[start] {
        if water[start] > 192 { h[start] = 0; continue }
        var body: [Int] = []; stack = [start]; seen[start] = true
        while let i = stack.popLast() {
            body.append(i); let x = i % side
            for j in [x > 0 ? i - 1 : -1, x < side - 1 ? i + 1 : -1, i - side, i + side] where j >= 0 && j < h.count && !seen[j] && water[j] > 64 && water[j] <= 192 { seen[j] = true; stack.append(j) }
        }
        let sorted = body.map { old[$0] }.sorted(), level = sorted[sorted.count / 5]
        if sorted[sorted.count * 7 / 10] - level < 4 { for i in body { h[i] = level } } // still water
        else { // a river that runs downhill follows its lowest nearby points
            for i in body { let x = i % side, y = i / side; var low = old[i]
                for b in max(0, y - 2)...min(side - 1, y + 2) { for a in max(0, x - 2)...min(side - 1, x + 2) where water[b * side + a] > 64 { low = min(low, old[b * side + a]) } }
                if level < 4, low > 3 { // close to the sea a river is flat, so a rise in it is false
                    for b in stride(from: max(0, y - 15), through: min(side - 1, y + 15), by: 3) { for a in stride(from: max(0, x - 15), through: min(side - 1, x + 15), by: 3) where water[b * side + a] > 64 { low = min(low, old[b * side + a]) } }
                }
                h[i] = max(low, level < 4 ? 0 : low) }
        }
    }
}

/// A runway: both ends, its painted numbers such as "13R/31L", and the airport it belongs to.
struct Strip: Equatable {
    var a, b: SIMD2<Double>, ref = "", airport = "" // longitude, latitude
    var length: Double { Self.metres(a, b) }
    static func offset(_ p: SIMD2<Double>, _ q: SIMD2<Double>) -> SIMD2<Double> { // metres east and north
        var x = q.x - p.x; if x > 180 { x -= 360 } else if x < -180 { x += 360 }
        return SIMD2(x * cos((p.y + q.y) / 2 * rad), q.y - p.y) * 111_195
    }
    static func metres(_ p: SIMD2<Double>, _ q: SIMD2<Double>) -> Double { let d = offset(p, q); return hypot(d.x, d.y) }
    static func bearing(_ p: SIMD2<Double>, _ q: SIMD2<Double>) -> Double { let d = offset(p, q), h = atan2(d.x, d.y) / rad; return h < 0 ? h + 360 : h }

    /// Joins pieces of the same runway that were cut at map tile edges, and drops repeats.
    /// The part before a moved threshold is often mapped by itself, as "13L" next to "13L/31R" and sometimes without the zero, so one shared number is enough.
    static func alike(_ a: String, _ b: String) -> Bool {
        func numbers(_ s: String) -> Set<String> { Set(s.uppercased().split(whereSeparator: { "/;-, ".contains($0) }).map { String($0.drop { $0 == "0" }) }) }
        return a == b || a.isEmpty || b.isEmpty || !numbers(a).isDisjoint(with: numbers(b))
    }
    static func joined(_ pieces: [Strip]) -> [Strip] {
        var out: [Strip] = []
        for piece in pieces.sorted(by: { $0.length > $1.length }) where piece.length > 1 {
            var s = piece, again = true
            while again {
                again = false
                for (i, o) in out.enumerated() where alike(o.ref, s.ref) {
                    let d = offset(o.a, o.b), l = hypot(d.x, d.y), u = d / l
                    let ends = [s.a, s.b].map { p -> (along: Double, off: Double) in let q = offset(o.a, p); return (q.x * u.x + q.y * u.y, abs(q.x * u.y - q.y * u.x)) }
                    guard ends.allSatisfy({ $0.off < 40 }), max(ends[0].along, ends[1].along) > -150, min(ends[0].along, ends[1].along) < l + 150 else { continue }
                    let all = [(0.0, o.a), (l, o.b), (ends[0].along, s.a), (ends[1].along, s.b)].sorted { $0.0 < $1.0 }
                    s = Strip(a: all[0].1, b: all[3].1, ref: o.ref.count < s.ref.count ? s.ref : o.ref, airport: o.airport.isEmpty ? s.airport : o.airport); out.remove(at: i); again = true; break
                }
            }
            out.append(s)
        }
        return out
    }
    /// Which end to land over from here: the nearer one, its number and the landing direction.
    func approach(from p: SIMD2<Double>) -> (at: SIMD2<Double>, number: String, heading: Double) {
        let near = Self.metres(p, a) <= Self.metres(p, b), at = near ? a : b, h = Self.bearing(at, near ? b : a)
        func turn(_ s: Substring) -> Double { guard let n = Double(s.prefix { $0.isNumber }) else { return 999 }; let d = abs(n * 10 - h).truncatingRemainder(dividingBy: 360); return min(d, 360 - d) }
        let tens = Int((h / 10).rounded()), best = ref.split(whereSeparator: { "/;-".contains($0) }).min { turn($0) < turn($1) }
        return (at, best.flatMap { turn($0) < 60 ? String($0) : nil } ?? String(format: "%02d", tens == 0 ? 36 : tens), h)
    }
}

/// One end of a runway to land over, and where an aircraft is compared with the ideal path down to it.
struct Approach: Equatable {
    var strip: Strip, fromB: Bool, slope = 0.0524, reach = 9000.0 // slope 0.0524 is the usual 3 degrees; reach: metres of path that clear the ground
    var at: SIMD2<Double> { fromB ? strip.b : strip.a }
    var far: SIMD2<Double> { fromB ? strip.a : strip.b }
    var heading: Double { Strip.bearing(at, far) }
    var number: String { strip.approach(from: at).number }
    var name: String { strip.airport.isEmpty ? "runway \(number)" : "\(strip.airport) \(number)" }
    static let touch = 300.0 // the path meets the ground this far past the end

    /// The runway a landing was made on. Where two cross, it is the one that points the way the aircraft does.
    static func landed(on strips: [Strip], _ p: SIMD2<Double>, heading: Double) -> (Approach, (out: Double, right: Double))? {
        strips.compactMap { r -> (Approach, (out: Double, right: Double), Double)? in
            let a = Approach(strip: r, fromB: abs(Airport.off(Strip.bearing(r.a, r.b), heading)) > 90), q = a.place(p)
            return abs(q.right) < 30 && q.out < 20 && q.out > -r.length ? (a, q, abs(Airport.off(a.heading, heading)) + abs(q.right) * 0.3) : nil
        }.min { $0.2 < $1.2 }.map { ($0.0, $0.1) }
    }

    /// out: metres still to go before the runway's end, negative once past it. right: metres right of the centreline.
    func place(_ p: SIMD2<Double>) -> (out: Double, right: Double) {
        let d = Strip.offset(at, p), h = heading * rad
        return (-(d.x * sin(h) + d.y * cos(h)), d.x * cos(h) - d.y * sin(h))
    }
    func point(out: Double, right: Double = 0) -> SIMD2<Double> {
        let h = heading * rad, x = -out * sin(h) + right * cos(h), y = -out * cos(h) - right * sin(h)
        return SIMD2(at.x + x / (111_195 * cos(at.y * rad)), at.y + y / 111_195)
    }
    /// Height above the runway's end that the path has here.
    func height(out: Double) -> Double { max(0, (out + Self.touch) * slope) }
    /// Where to steer now: a point on the centreline ahead, or well back from the runway when too close to line up.
    func aim(_ p: SIMD2<Double>, turn: Double, height: Double = 0) -> SIMD2<Double> {
        if tooHigh(p, height: height) { return point(out: clamp(height / slope, max(turn * 5, 3500), 14_000)) }
        let (out, right) = place(p), side = abs(right)
        if out <= 0 && out > -strip.length && side < 150 { return point(out: out - 600) }
        // Too far to the side, or already past it: go round and come in again.
        if out <= 0 || (side > 120 && side > out * 0.45) { return point(out: max(turn * 5, 3500)) }
        return point(out: out - max(side * 1.6, turn * 1.2))
    }
    /// Too far above the runway to get down in time, so go back out and descend. height: above the runway's end.
    func tooHigh(_ p: SIMD2<Double>, height: Double) -> Bool { height > 60 && height > (place(p).out + Self.touch) * 0.17 }
    /// Lower is easier: metres to fly to line up and land, with every degree of turning on the way counted as another 60.
    func effort(_ p: SIMD2<Double>, heading h: Double, turn: Double = 1000) -> Double {
        let next = aim(p, turn: turn), way = Strip.bearing(p, next)
        return Strip.metres(p, next) + Strip.metres(next, at) + (abs(Airport.off(way, h)) + abs(Airport.off(heading, way))) * 60
    }
    /// Whether another runway is so much easier that it is worth changing to. The margin stops the guide swapping back and forth in a turn.
    func beaten(by other: Approach, from p: SIMD2<Double>, heading h: Double, turn: Double = 1000) -> Bool {
        other.effort(p, heading: h, turn: turn) + 3000 + turn * 3 < effort(p, heading: h, turn: turn)
    }
}

/// All the runways of one airport.
struct Airport {
    var name: String, strips: [Strip], at: SIMD2<Double>
    static func grouped(_ strips: [Strip]) -> [Airport] {
        var out: [Airport] = []
        for s in strips {
            let mid = (s.a + s.b) / 2
            if let i = out.firstIndex(where: { Strip.metres($0.at, mid) < ($0.name == s.airport && !s.airport.isEmpty ? 7000 : $0.name.isEmpty || s.airport.isEmpty ? 1500 : 0) }) {
                out[i].strips.append(s); if out[i].name.isEmpty { out[i].name = s.airport }
                out[i].at = out[i].strips.reduce(.zero) { $0 + ($1.a + $1.b) / 2 } / Double(out[i].strips.count)
            } else { out.append(Airport(name: s.airport, strips: [s], at: mid)) }
        }
        return out
    }
    /// How far this airport is off a heading: negative to the left, positive to the right.
    static func off(_ bearing: Double, _ heading: Double) -> Double { (bearing - heading + 900).truncatingRemainder(dividingBy: 360) - 180 }
    /// The closest few within 60 degrees of the way you are flying. Ones already listed get a little more room, so they do not flicker.
    static func ahead(_ all: [Airport], from p: SIMD2<Double>, heading: Double, listed: [SIMD2<Double>] = [], most: Int = 3) -> [Airport] {
        let near = all.map { (port: $0, far: Strip.metres(p, $0.at)) }.filter { q in
            abs(off(Strip.bearing(p, q.port.at), heading)) < (listed.contains { Strip.metres($0, q.port.at) < 1500 } ? 70 : 60)
        }
        return near.sorted { $0.far < $1.far }.prefix(most).map(\.port)
    }
    /// The closest few whichever way they lie.
    static func closest(_ all: [Airport], to p: SIMD2<Double>, most: Int = 3) -> [Airport] { Array(all.sorted { Strip.metres(p, $0.at) < Strip.metres(p, $1.at) }.prefix(most)) }
    /// The runway end here that needs the least turning to land on.
    func best(from p: SIMD2<Double>, heading: Double, turn: Double = 1000, not barred: SIMD2<Double>? = nil) -> Approach? {
        strips.flatMap { [Approach(strip: $0, fromB: false), Approach(strip: $0, fromB: true)] }.filter { a in barred.map { Strip.metres($0, a.at) > 100 } ?? true }.min { $0.effort(p, heading: heading, turn: turn) < $1.effort(p, heading: heading, turn: turn) }
    }
}
