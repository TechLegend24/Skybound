// What stands and shines on the ground at airports: parked aircraft and their vehicles, taxiway and apron lights, and the turning beacon.
import Foundation
import Metal
import simd

typealias V2 = SIMD2<Double>

/// Where things go at one airport, worked out from the free map. Everything is in metres east and north of `origin`.
struct Layout {
    struct Poly { var p: [V2], lo, hi: V2
        init(_ p: [V2]) { self.p = p; lo = p.reduce(V2(repeating: .infinity)) { simd_min($0, $1) }; hi = p.reduce(V2(repeating: -.infinity)) { simd_max($0, $1) } }
        func near(_ q: V2, _ m: Double) -> Bool { q.x > lo.x - m && q.x < hi.x + m && q.y > lo.y - m && q.y < hi.y + m }
        func holds(_ q: V2) -> Bool {
            guard near(q, 0) else { return false }; var inside = false, j = p.count - 1
            for i in p.indices { if (p[i].y > q.y) != (p[j].y > q.y), q.x < (p[j].x - p[i].x) * (q.y - p[i].y) / (p[j].y - p[i].y) + p[i].x { inside.toggle() }; j = i }
            return inside
        }
        /// The closest point on the outline.
        func edge(_ q: V2) -> (at: V2, far: Double, along: V2) {
            var best = (at: q, far: Double.infinity, along: V2(1, 0)), j = p.count - 1
            for i in p.indices { let c = Layout.foot(q, p[j], p[i]), d = length(q - c); if d < best.far, p[i] != p[j] { best = (c, d, normalize(p[i] - p[j])) }; j = i }
            return best
        }
        var middle: V2 { p.reduce(.zero, +) / Double(p.count) }
        var size: Double { var a = 0.0, j = p.count - 1; for i in p.indices { a += p[j].x * p[i].y - p[i].x * p[j].y; j = i }; return abs(a) / 2 }
    }
    enum Kind: Int, CaseIterable { case narrow, twin, wide, light, tug, train, fuel, van
        var plane: Bool { rawValue < 4 }
        /// Which aircraft this is, seen from close by.
        var type: String { ["a320", "b738", "b789", "c172", "", "", "", ""][rawValue] }
        /// Across, from the nose to its middle, and from there to the tail.
        var span: Double { [35.8, 35.8, 60.1, 11, 2.4, 2, 2.6, 2.4][rawValue] }
        var nose: Double { [17.1, 19.1, 31, 2.3, 2.6, 6, 4.4, 3][rawValue] }
        var back: Double { [20.4, 20.4, 31.8, 5.9, 2.6, 6, 4.4, 3][rawValue] }
    }
    struct Prop { var kind: Kind, at: V2, dir: V2, seed: Double }
    /// One square of the map.
    struct Piece { var taxi: [[V2]] = [], ends: [(at: V2, dir: V2, path: Int)] = [], lamps: [V2] = [], aprons: [Poly] = [], gates: [V2] = [], walls: [Poly] = [] }

    var props: [Prop] = [], lamps: [V2] = [], masts: [V2] = [], pools: [V2] = [], beacon: V2?

    static func foot(_ q: V2, _ a: V2, _ b: V2) -> V2 { let d = b - a, l = dot(d, d); return l < 1e-9 ? a : a + d * clamp(dot(q - a, d) / l, 0, 1) }
    static func chance(_ p: V2, _ k: Double) -> Double { let s = sin(p.x * 12.9898 + p.y * 78.233 + k * 37.719) * 43758.5453; return s - floor(s) }

    static func read(_ k: TileKey, _ data: Data, _ origin: V2) -> Piece {
        var out = Piece(), raw: [[V2]] = []; let n = Double(1 << k.z)
        func place(_ p: V2) -> V2 { let g = Earth.lonLat(u: (Double(k.x) + p.x / 4096) / n, v: (Double(k.y) + p.y / 4096) / n); return Strip.offset(origin, V2(g.lon, g.lat)) }
        func inside(_ p: V2) -> Bool { p.x >= 0 && p.x < 4096 && p.y >= 0 && p.y < 4096 }
        MapTile.read(data, ["aeroway", "building"]) { f in
            if f.layer == "building" { if f.kind == 3 { for p in f.paths where p.count > 2 { out.walls.append(Poly(p.map(place))) } }; return }
            switch (f.tags["class"]?.text ?? "", f.kind) {
            case ("taxiway", 2): for p in f.paths where p.count > 1 { raw.append(p); out.taxi.append(p.map(place)) }
            case ("apron", 3): for p in f.paths where p.count > 2 { out.aprons.append(Poly(p.map(place))) }
            case ("gate", 1): for p in f.paths.joined() where inside(p) { out.gates.append(place(p)) }
            default: break
            }
        }
        let boxes = out.taxi.map(Poly.init)
        for (i, line) in out.taxi.enumerated() {
            for (q, from, r) in [(line[0], line[1], raw[i][0]), (line[line.count - 1], line[line.count - 2], raw[i][raw[i].count - 1])] where inside(r) && length(q - from) > 0.5 { // where a line simply stops, something parks
                let joined = boxes.enumerated().contains { j, b in guard j != i, b.near(q, 2.5) else { return false }; let l = out.taxi[j]; return (1..<l.count).contains { length(q - foot(q, l[$0 - 1], l[$0])) < 2.5 } }
                if !joined { out.ends.append((q, normalize(q - from), i)) }
            }
            var owed = 15.0 // a light every thirty metres along the middle
            for j in 1..<line.count { let a = line[j - 1], b = line[j], l = length(b - a); var at = owed
                while at < l { let t = at / l; if inside(raw[i][j - 1] + (raw[i][j] - raw[i][j - 1]) * t) { out.lamps.append(a + (b - a) * t) }; at += 30 }
                owed = at - l }
        }
        return out
    }

    /// runways: both ends of each, in the same metres.
    init(_ pieces: [Piece], runways: [(V2, V2)]) {
        let aprons = pieces.flatMap(\.aprons), walls = pieces.flatMap(\.walls), longest = runways.map { length($0.1 - $0.0) }.max() ?? 0
        let reach = runways.map { (a, b) -> (V2, V2) in let d = length(b - a) > 1 ? normalize(b - a) * 150 : .zero; return (a - d, b + d) } // and the ground just off each end
        func clearOfRunways(_ p: V2, _ m: Double) -> Bool { reach.allSatisfy { length(p - Self.foot(p, $0.0, $0.1)) > m } }
        let gates = pieces.flatMap(\.gates)
        func paved(_ p: V2) -> Bool { aprons.contains { $0.holds(p) } }
        func free(_ p: V2, _ m: Double) -> Bool { walls.allSatisfy { !$0.near(p, m) || !$0.holds(p) && $0.edge(p).far > m } }
        let lines = pieces.enumerated().flatMap { n, x in x.taxi.enumerated().map { (path: n * 100_000 + $0.offset, box: Poly($0.element)) } }
        /// Whether this aircraft fits here: off the runways, not in a wall, and with room for others to taxi past.
        func fits(_ k: Kind, _ at: V2, _ dir: V2, own: Int) -> Bool {
            let side = V2(dir.y, -dir.x), h = k.span / 2, big = k != .light, tail = at - dir * k.back, tips = [at + side * h, at - side * h]
            let wide = k.span / 2, gap = big ? 14.0 : 8
            guard clearOfRunways(at, (big ? 100 : 60) + wide), paved(at) || gates.contains(where: { length($0 - at - dir * k.nose) < 42 }) else { return false }
            for p in props where length(p.at - at) < (p.kind.span + k.span) / 2 + 3 { return false }
            for s in stride(from: -k.back, through: k.nose, by: 4) { if !free(at + dir * s, big ? 3 : 2) { return false } }
            for s in stride(from: -h, through: h, by: 4) { if !free(at + side * s, 2) { return false } }
            for (path, b) in lines where b.near(at, k.back + gap + 20) {
                for i in 1..<b.p.count { let a = b.p[i - 1], c = b.p[i], along = length(c - a) > 0.1 ? abs(dot(normalize(c - a), dir)) : 1
                    for q in tips where length(q - Self.foot(q, a, c)) < gap { return false }
                    let f = Self.foot(tail, a, c), off = abs(dot(f - at, side)); if length(f - tail) < gap, !(off < 6 && along > 0.85), !(path == own && along > 0.35) { return false }
                    let m = Self.foot(at, a, c); if length(m - at) < wide * 0.8, !(abs(dot(m - at, side)) < 6 && along > 0.85), path != own { return false } }
            }
            return true
        }
        func pick(_ at: V2) -> [Kind] { let two: [Kind] = Self.chance(at, 2) < 0.5 ? [.narrow, .twin] : [.twin, .narrow]; return longest > 2300 && Self.chance(at, 1) < 0.45 ? [.wide] + two : longest > 1500 ? two : [] }
        func park(_ nose: V2, _ dir: V2, own: Int) {
            guard props.count < 170, Self.chance(nose, 0) < 0.8 else { return }
            for k in pick(nose) { let at = nose - dir * k.nose; if fits(k, at, dir, own: own) { props.append(Prop(kind: k, at: at, dir: dir, seed: Self.chance(at, 3))); return } }
        }
        for (n, x) in pieces.enumerated() { for e in x.ends { park(e.at + e.dir * 4, e.dir, own: n * 100_000 + e.path) } }
        for g in gates where !props.contains(where: { length($0.at + $0.dir * $0.kind.nose - g) < 34 }) { // gates without a painted line: nose to the wall
            guard let w = walls.filter({ $0.near(g, 45) }).map({ ($0, $0.edge(g)) }).min(by: { $0.1.far < $1.1.far }), w.1.far < 45 else { continue }
            var out = V2(w.1.along.y, -w.1.along.x); if w.0.holds(w.1.at + out * 1.5) { out = -out }
            park(w.1.at + out * 9, -out, own: -1)
        }
        let liners = props
        if liners.count < 6 { // a small field: light aircraft in rows
            for a in aprons.sorted(by: { $0.size > $1.size }).prefix(6) where a.size > 500 {
                var best = (V2(1, 0), 0.0), j = a.p.count - 1; for i in a.p.indices { let d = a.p[i] - a.p[j]; if length(d) > best.1 { best = (normalize(d), length(d)) }; j = i }
                let u = best.0, v = V2(-u.y, u.x), r = min(length(a.hi - a.lo) / 2, 260), c = (a.lo + a.hi) / 2; var rows = 0
                for y in stride(from: -r, through: r, by: 21) { for x in stride(from: -r, through: r, by: 14.5) where rows < 14 { let at = c + u * x + v * y; if a.holds(at), Self.chance(at, 4) < 0.62, fits(.light, at, v, own: -1) { props.append(Prop(kind: .light, at: at, dir: v, seed: Self.chance(at, 3))); rows += 1 } } }
            }
        }
        for p in liners { // what works around an airliner
            let side = V2(p.dir.y, -p.dir.x), k = p.kind, w = k.span
            for (kind, at, dir, odds) in [(Kind.tug, p.at + p.dir * (k.nose + 5), -p.dir, 0.6), (.train, p.at + side * (w * 0.17) - p.dir * (k.back * 0.42), p.dir, 0.65), (.fuel, p.at + side * (w * 0.36) - p.dir * 9, p.dir, 0.45), (.van, p.at - side * (w * 0.13) + p.dir * (k.nose * 0.62), side, 0.5)] as [(Kind, V2, V2, Double)] {
                if Self.chance(at, 5) < odds, free(at, 3.5), kind != .tug || paved(at) || gates.contains(where: { length($0 - at) < 40 }) { props.append(Prop(kind: kind, at: at, dir: dir, seed: Self.chance(at, 6))) }
            }
        }
        lamps = Array(pieces.flatMap(\.lamps).filter { p in runways.allSatisfy { length(p - Self.foot(p, $0.0, $0.1)) > 32 } }.prefix(5200))
        for p in liners where masts.count < 70 { let m = p.at + p.dir * (p.kind.nose + 9); if masts.allSatisfy({ length($0 - m) > 62 }) { masts.append(m); pools.append(p.at + p.dir * (p.kind.nose * 0.3)) } }
        if masts.count < 3 { for a in aprons.sorted(by: { $0.size > $1.size }).prefix(5) where a.size > 2000 && a.holds(a.middle) && clearOfRunways(a.middle, 90) && masts.allSatisfy({ length($0 - a.middle) > 62 }) { masts.append(a.edge(a.middle).at); pools.append(a.middle) } }
        if let r = runways.max(by: { length($0.1 - $0.0) < length($1.1 - $1.0) }), longest > 100 { // the tower with the beacon: off to one side, on open ground
            let d = normalize(r.1 - r.0), s = V2(-d.y, d.x), m = (r.0 + r.1) / 2, home = pools.isEmpty ? m : pools.reduce(.zero, +) / Double(pools.count), way = dot(home - m, s) < 0 ? -s : s
            search: for far in stride(from: 260.0, through: 900, by: 40) { for along in stride(from: 0.0, through: longest * 0.4, by: 60) { for q in [m + way * far + d * along, m + way * far - d * along] {
                if clearOfRunways(q, 200), !paved(q), free(q, 12), lines.allSatisfy({ !$0.box.near(q, 45) || $0.box.edge(q).far > 45 }) { beacon = q; break search } } } }
            if beacon == nil { beacon = m + way * 260 }
        }
    }
}

/// The airports close by, with everything standing on them.
final class Aprons {
    struct Parked { var kind: Layout.Kind, pos, f, u: D3, seed: Double }
    /// Nothing here shines brighter than this, which keeps every light below the point where the picture starts to glow hard.
    static let brightest: Float = 4, soft: Float = 1.3
    static let green = F3(0.10, 1, 0.42), amber = F3(1, 0.62, 0.24)
    private struct Spot { var at: V2, pos: D3? }
    private struct Site { var origin: V2, layout: Layout?, busy = true, retry = 0.0, count = 0, spots: [Spot] = [], cursor = 0, known = false, beacon: D3? = nil, used = 0.0, major = false }
    private var sites: [String: Site] = [:]
    private let globe: Globe
    private(set) var parked: [Parked] = [], pools: [D3] = [], towers: [Parked] = [], version = 0
    private(set) var settled = false // everything close by has been placed
    init(_ globe: Globe) { self.globe = globe }
    func clear() { if !sites.isEmpty { version += 1 }; sites = [:]; parked = []; pools = []; towers = []; settled = false }

    /// What the beacon shows an eye in this direction: a green beam and a white one, back to back, going round once in five seconds.
    static func beacon(_ bearing: Double, _ time: Double) -> (light: Double, green: Bool) {
        let a = (time / 5 * 360 - bearing).truncatingRemainder(dividingBy: 360), b = a < 0 ? a + 360 : a, white = b > 90 && b < 270, off = white ? b - 180 : b > 180 ? b - 360 : b
        return (exp(-off * off / 98), !white)
    }

    func update(_ ports: [Airport], here: V2, now: Double, height: (V2) -> Double?) {
        let near = ports.filter { Strip.metres($0.at, here) < 30_000 }.sorted { Strip.metres($0.at, here) < Strip.metres($1.at, here) }.prefix(9)
        var close = 0; settled = !near.isEmpty
        for p in near {
            guard let long = p.strips.max(by: { $0.length < $1.length }), long.length > 700 else { continue }
            let mid = (long.a + long.b) / 2, id = String(format: "%.3f,%.3f", mid.x, mid.y), far = Strip.metres(p.at, here)
            if sites[id] == nil { sites[id] = Site(origin: mid, layout: nil, busy: false, major: long.length > 1500) }
            sites[id]!.used = now
            if far < 11_000 { close += 1; if close <= 3 { let s = sites[id]!; if !s.busy, s.retry < now, s.layout == nil || s.count != p.strips.count { load(id, p, now) }; if !s.known { settled = false } } }
        }
        for (k, s) in sites where now - s.used > 20 { sites[k] = nil; if s.layout != nil { version += 1 } }
        for id in sites.keys { settle(id, now, height) }
    }

    private func load(_ id: String, _ port: Airport, _ now: Double) {
        let o = sites[id]!.origin; sites[id]!.busy = true; sites[id]!.count = port.strips.count
        let n = 16384.0, ends = port.strips.flatMap { [$0.a, $0.b] }.map { Earth.mercator(lon: $0.x, lat: $0.y) }, pad = 0.35
        var x0 = Int((ends.map(\.u).min()! * n - pad).rounded(.down)), x1 = Int((ends.map(\.u).max()! * n + pad).rounded(.down)), y0 = Int((ends.map(\.v).min()! * n - pad).rounded(.down)), y1 = Int((ends.map(\.v).max()! * n + pad).rounded(.down))
        while x1 - x0 > 6 { x0 += 1; x1 -= 1 }; while y1 - y0 > 6 { y0 += 1; y1 -= 1 }
        let keys = (y0...y1).flatMap { y in (x0...x1).map { TileKey(z: 14, x: ($0 + 16384) % 16384, y: clamp(y, 0, 16383)) } }, ways = port.strips.map { (Strip.offset(o, $0.a), Strip.offset(o, $0.b)) }
        var got: [(TileKey, Data)] = [], left = keys.count, bad = false
        for k in keys { globe.vectors.fetch(k) { [weak self] d, ok in
            if let d { got.append((k, d)) }; if !ok { bad = true }; left -= 1; guard left == 0 else { return }
            let all = got, failed = bad
            DispatchQueue.global(qos: .utility).async {
                let made = Layout(all.sorted { ($0.0.y, $0.0.x) < ($1.0.y, $1.0.x) }.map { Layout.read($0.0, $0.1, o) }, runways: ways)
                DispatchQueue.main.async { guard let self, self.sites[id] != nil else { return }
                    self.sites[id]!.busy = false; if failed { self.sites[id]!.retry = self.globe.now + 20; self.sites[id]!.count = -1; if self.sites[id]!.layout != nil { return } }
                    let list = made.props.map(\.at) + made.lamps + made.masts + made.pools
                    self.sites[id]!.layout = made; self.sites[id]!.spots = list.map { Spot(at: $0, pos: nil) }; self.sites[id]!.cursor = 0; self.sites[id]!.known = list.isEmpty; self.sites[id]!.beacon = nil; self.version += 1 }
            }
        } }
    }
    private static func world(_ o: V2, _ p: V2) -> V2 { V2(o.x + p.x / (111_195 * cos(o.y * rad)), o.y + p.y / 111_195) }
    /// Sets everything on the ground, a little at a time, and again as better heights arrive.
    private func settle(_ id: String, _ now: Double, _ height: (V2) -> Double?) {
        guard var s = sites[id] else { return }; sites[id] = nil; defer { sites[id] = s }
        if s.layout == nil || s.cursor % 40 == 0 { let ll = Self.world(s.origin, s.layout?.beacon ?? V2(0, 0)); if s.layout?.beacon != nil, let h = height(ll) { s.beacon = Earth.ecef(lon: ll.x, lat: ll.y, h: h) } }
        guard !s.spots.isEmpty else { return }
        for _ in 0..<min(s.known ? 24 : 400, s.spots.count) {
            let i = s.cursor, ll = Self.world(s.origin, s.spots[i].at); if let h = height(ll) { s.spots[i].pos = Earth.ecef(lon: ll.x, lat: ll.y, h: h) }
            s.cursor += 1; if s.cursor >= s.spots.count { s.cursor = 0; if !s.known { s.known = true; version += 1 }; break }
        }
    }

    /// The things to draw around this eye.
    func gather(_ eye: D3, night: Bool, dull: Bool) {
        parked = []; pools = []; towers = []
        for s in sites.values {
            if let b = s.beacon, length(b - eye) < 12_000 { let l = Local(b); towers.append(Parked(kind: .tug, pos: b, f: l.north, u: l.up, seed: 0)) }
            guard let y = s.layout, s.known, let first = s.spots.first?.pos, length(first - eye) < 14_000 else { continue }
            let l = Local(first)
            for (i, p) in y.props.enumerated() { guard let at = s.spots[i].pos, length(at - eye) < (p.kind.plane ? p.kind == .light ? 3000 : 9000 : 2200) else { continue }
                parked.append(Parked(kind: p.kind, pos: at, f: l.east * p.dir.x + l.north * p.dir.y, u: l.up, seed: p.seed)) }
            if night { let from = s.spots.count - y.pools.count; for i in from..<s.spots.count { if let at = s.spots[i].pos, length(at - eye) < 14_000 { pools.append(at) } } }
        }
    }
    func lamps(_ eye: D3, night: Bool, dull: Bool, time: Double) -> [Lamp] {
        guard night || dull else { return [] }
        var out: [Lamp] = []
        for s in sites.values {
            if let b = s.beacon, s.major { // seen from very far
                let l = Local(b), top = b + l.up * 21, to = eye - top, far = length(to)
                if far < 60_000 { let g = Self.beacon(atan2(dot(to, l.east), dot(to, l.north)) / rad, time); if g.light > 0.02 { out.append(Lamp(pos: top, size: 0.9, color: F4(simd_min((g.green ? Self.green : RunwayLights.cold) * Self.brightest * Float(g.light), F3(repeating: Self.brightest)), 3.4))) } }
            }
            guard let y = s.layout, s.known else { continue }
            let a = y.props.count, b = a + y.lamps.count
            for i in a..<b { guard let at = s.spots[i].pos else { continue }
                let far = length(eye - at); if far > 7000 || far > 2200 && i % 2 == 1 || far > 4500 && i % 4 == 2 { continue }
                let up = normalize(at); out.append(Lamp(pos: at + up * 0.25, size: 0.14, color: F4(Self.green * (Self.soft * Float(1 / (1 + far / 2500))), 1.1))) }
            if night { for i in b..<b + y.masts.count { guard let at = s.spots[i].pos else { continue }; let far = length(eye - at); if far < 16_000 { out.append(Lamp(pos: at + normalize(at) * 19, size: 0.7, color: F4(Self.amber * (Self.soft * 1.6 * Float(1 / (1 + far / 9000))), 1.5))) } } }
        }
        return out
    }
    /// Whether an aircraft part here is inside something parked.
    func hits(_ p: D3) -> Bool {
        parked.contains { c in let d = p - c.pos; guard dot(d, d) < 1600 else { return false }
            let up = dot(d, c.u), z = dot(d, c.f), x = abs(dot(d, cross(c.f, c.u))), k = c.kind
            if !k.plane { return up < 2.6 && x < k.span / 2 && abs(z) < k.nose }
            let big = k == .light ? 0.25 : k == .wide ? 1.4 : 1.0
            return z < k.nose && z > -k.back && up < 6.2 * big && x < 2.0 * big || z < -k.back * 0.72 && z > -k.back && up < 11.5 * big && x < 6 * big || up > 1.5 * big && up < 5 * big && x < k.span / 2 && abs(z + x * 0.45 - 3 * big) < 3 * big }
    }

    // MARK: shapes. x is left, y up from the ground, z forward.

    static func shapes(_ device: MTLDevice) -> [[Model.Part]] { Layout.Kind.allCases.map { finish(sketch($0), device) } }
    static func tower(_ device: MTLDevice) -> [Model.Part] {
        var k = Kit(); k.paint(0.55, 0.20, 0.10, rough: 0.6)
        for (x, z) in [(1.0, 1.0), (1, -1), (-1, 1), (-1, -1)] as [(Float, Float)] { k.beam(F3(x * 1.7, 0, z * 1.7), F3(x * 0.7, 18, z * 0.7), 0.22, 0.22, solid: false) }
        k.paint(0.66, 0.66, 0.64, rough: 0.6)
        for i in 0..<5 { let y = Float(i) * 4 + 1.5, r = 1.7 - y / 18, q = 1.7 - (y + 3) / 18; for (a, b) in [(F3(-r, y, r), F3(q, y + 3, q)), (F3(r, y, r), F3(q, y + 3, -q)), (F3(r, y, -r), F3(-q, y + 3, -q)), (F3(-r, y, -r), F3(-q, y + 3, q))] { k.beam(a, b, 0.10, 0.10, solid: false) } }
        k.beam(F3(0, 18, 0), F3(0, 18.4, 0), 2.6, 2.6, solid: false); k.paint(0.12, 0.13, 0.14, rough: 0.4); k.beam(F3(0, 18.4, 0), F3(0, 20.4, 0), 0.5, 0.5, solid: false); k.beam(F3(0, 21, -0.7), F3(0, 21, 0.7), 1.0, 1.1, solid: false)
        return finish(k, device)
    }
    private static func finish(_ k: Kit, _ device: MTLDevice) -> [Model.Part] {
        k.meshes.enumerated().compactMap { j, m in
            guard !m.i.isEmpty, let v = device.makeBuffer(bytes: m.v, length: m.v.count * 4, options: .storageModeShared), let x = device.makeBuffer(bytes: m.i, length: m.i.count * 4, options: .storageModeShared) else { return nil }
            return Model.Part(vertices: v, indices: x, count: m.i.count, type: .uint32, color: m.color, metal: 0, rough: m.rough, node: m.floors ? "hull" : "") }
    }
    /// Triangles in one of each, for the tests.
    static func triangles(_ kind: Layout.Kind) -> Int { sketch(kind).meshes.reduce(0) { $0 + $1.i.count / 3 } }

    @inline(never) private static func sketch(_ kind: Layout.Kind) -> Kit {
        var k = Kit()
        /// A round body through these rings: how far forward, half its width, half its height, and the height of its middle.
        func round(_ rings: [(Float, Float, Float, Float)], x: Float = 0, sides: Int = 12) {
            let m = k.meshes.count - 1, base = UInt32(k.meshes[m].v.count / 6), n = UInt32(sides)
            for (i, r) in rings.enumerated() { let a = rings[max(i - 1, 0)], b = rings[min(i + 1, rings.count - 1)], slope = (a.1 - b.1) / max(abs(b.0 - a.0), 0.01) * (b.0 > a.0 ? 1 : -1)
                for j in 0..<sides { let t = Float(j) / Float(sides) * 2 * .pi, c = cos(t), s = sin(t), nrm = normalize(F3(c, s, slope)); k.meshes[m].v += [x + c * r.1, r.3 + s * r.2, r.0, nrm.x, nrm.y, nrm.z] } }
            for i in 0..<UInt32(rings.count - 1) { for j in 0..<n { let a = base + i * n + j, b = base + i * n + (j + 1) % n; k.meshes[m].i += [a, b, a + n, b, b + n, a + n] } }
        }
        /// A flat surface with a little thickness between two edges, each given as its front, its back and its height.
        func blade(_ a: (x: Float, z: Float, chord: Float, y: Float), _ b: (x: Float, z: Float, chord: Float, y: Float), upright: Bool = false) {
            let t: Float = 0.055
            func p(_ e: (x: Float, z: Float, chord: Float, y: Float), _ f: Float, _ s: Float) -> F3 { let th = e.chord * t * s; return upright ? F3(e.x + th, e.y, e.z - e.chord * f) : F3(e.x, e.y + th, e.z - e.chord * f) }
            for s in [Float(1), -1] { k.face([p(a, 0, 0), p(a, 0.35, s), p(b, 0.35, s), p(b, 0, 0)]); k.face([p(a, 0.35, s), p(a, 1, 0), p(b, 1, 0), p(b, 0.35, s)]) }
        }
        func box(_ x: Float, _ y0: Float, _ y1: Float, _ z0: Float, _ z1: Float, _ w: Float, end: Float = 1) { k.beam(F3(x, (y0 + y1) / 2, z0), F3(x, (y0 + y1) / 2, z1), w, y1 - y0, end: end, solid: false) }
        func wheels(_ list: [(Float, Float, Float)], _ w: Float) { for (x, z, r) in list { box(x, 0, r * 2, z - r * 0.8, z + r * 0.8, w) } }
        /// An airliner. deck: the height of its middle over the ground.
        func liner(_ R: Float, nose: Float, back: Float, deck H: Float, root: (Float, Float, Float), kink: (Float, Float, Float), tip: (Float, Float, Float), engine: (Float, Float, Float, Float, Float), tail: Float, fin: Float, color: F3) {
            k.paint(0.80, 0.81, 0.82, rough: 0.35)
            round([(nose, 0.04, 0.04, H - R * 0.3), (nose - R * 0.4, R * 0.42, R * 0.40, H - R * 0.26), (nose - R * 1.1, R * 0.78, R * 0.76, H - R * 0.12), (nose - R * 2.4, R, R, H), (-back * 0.36, R, R, H), (-back * 0.68, R * 0.72, R * 0.74, H + R * 0.24), (-back * 0.95, R * 0.16, R * 0.2, H + R * 0.66), (-back, 0.03, 0.03, H + R * 0.68)])
            k.paint(0.42, 0.45, 0.48, rough: 0.45)
            for s in [Float(1), -1] {
                let y = H - R * 0.6
                blade((root.0 * s, nose - root.1, root.2, y), (kink.0 * s, nose - kink.1, kink.2, y + R * 0.2)); blade((kink.0 * s, nose - kink.1, kink.2, y + R * 0.2), (tip.0 * s, nose - tip.1, tip.2, y + R * 0.75))
                blade((tip.0 * s, nose - tip.1, tip.2, y + R * 0.75), ((tip.0 + 0.45) * s, nose - tip.1 - 1.4, tip.2 * 0.45, y + R * 0.75 + 2.1), upright: true)
                blade((0.3 * s, -back * 0.72, R * 2.1, H + R * 0.42), (tail * s, -back * 0.90, R * 0.75, H + R * 0.72))
            }
            k.paint(0.60, 0.62, 0.64, rough: 0.35); for s in [Float(1), -1] { let e = engine; round([(nose - e.2, e.3 * 0.86, e.3 * 0.86, H + e.1), (nose - e.2 - e.4 * 0.2, e.3, e.3, H + e.1), (nose - e.2 - e.4 * 0.75, e.3 * 0.92, e.3 * 0.92, H + e.1), (nose - e.2 - e.4 * 1.05, e.3 * 0.66, e.3 * 0.66, H + e.1)], x: e.0 * s, sides: 10); box(e.0 * s, H + e.1 + e.3 * 0.7, H - R * 0.45, nose - e.2 - e.4 * 1.5, nose - e.2 - e.4 * 0.4, 0.3) }
            k.paint(0.02, 0.022, 0.025, rough: 0.3)
            for s in [Float(1), -1] { let e = engine; k.face((0..<10).map { let t = Float($0) / 10 * 2 * Float.pi; return F3(e.0 * s + cos(t) * e.3 * 0.82, H + e.1 + sin(t) * e.3 * 0.82, nose - e.2 - 0.12) }) // the dark of the intake
                for x in stride(from: nose - R * 3.2, to: -back * 0.55, by: -1.9) { k.face([F3(s * R * 1.004, H + R * 0.10, x), F3(s * R * 1.004, H + R * 0.10, x - 1.15), F3(s * R * 0.965, H + R * 0.29, x - 1.15), F3(s * R * 0.965, H + R * 0.29, x)]) } }
            k.face([F3(-R * 0.52, H + R * 0.22, nose - R * 0.98), F3(R * 0.52, H + R * 0.22, nose - R * 0.98), F3(R * 0.46, H + R * 0.62, nose - R * 1.62), F3(-R * 0.46, H + R * 0.62, nose - R * 1.62)])
            let r = R * 0.28; wheels([(0.3, nose - R * 2.5, r * 0.7), (-0.3, nose - R * 2.5, r * 0.7), (R * 1.6, -r * 2, r), (-R * 1.6, -r * 2, r)], R * 0.36)
            k.paint(0.55, 0.56, 0.57, rough: 0.4); for (x, z) in [(Float(0), nose - R * 2.5), (R * 1.6, -r * 2), (-R * 1.6, -r * 2)] { box(x, r, H - R * 0.6, z - 0.12, z + 0.12, 0.24) }
            k.paint(color.x, color.y, color.z, rough: 0.35, floors: false); blade((0, -back * 0.50, R * 3.6, H + R * 0.72), (0, -back * 0.86, R * 1.05, H + R + fin), upright: true)
        }
        func livery(_ hex: Int) -> F3 { F3(pow(Float(hex >> 16 & 255) / 255, 2.2), pow(Float(hex >> 8 & 255) / 255, 2.2), pow(Float(hex & 255) / 255, 2.2)) }
        switch kind {
        case .narrow: liner(1.98, nose: 17.1, back: 20.4, deck: 3.80, root: (1.4, 11.6, 6.6), kink: (6.4, 14.2, 3.8), tip: (17.3, 19.9, 1.5), engine: (5.75, -1.98, 10.9, 1.17, 3.35), tail: 6.2, fin: 5.8, color: livery(0x1b5fae))
        case .twin: liner(1.90, nose: 19.1, back: 20.4, deck: 3.35, root: (1.4, 13.1, 7.9), kink: (5.8, 16.5, 4.5), tip: (17.3, 22.6, 1.5), engine: (4.83, -1.90, 12.75, 1.05, 3.45), tail: 7.1, fin: 7.2, color: livery(0xb3202a))
        case .wide: liner(2.90, nose: 31, back: 31.8, deck: 5.3, root: (2.2, 20.4, 12.4), kink: (9.8, 25.8, 7.0), tip: (29.4, 40.6, 1.2), engine: (9.75, -2.6, 19.6, 1.72, 5.4), tail: 9.8, fin: 8.8, color: livery(0x0f6f78))
        case .light:
            k.paint(0.78, 0.79, 0.80, rough: 0.35, floors: false); round([(2.3, 0.10, 0.10, 1.25), (2.15, 0.42, 0.36, 1.25), (1.2, 0.54, 0.46, 1.30), (0.2, 0.58, 0.62, 1.42), (-1.4, 0.48, 0.52, 1.42), (-5.4, 0.10, 0.14, 1.45)], sides: 10)
            for s in [Float(1), -1] { blade((0.2 * s, 0.75, 1.6, 2.08), (3 * s, 0.75, 1.6, 2.12)); blade((3 * s, 0.75, 1.6, 2.12), (5.5 * s, 0.6, 1.15, 2.2)); blade((0.05 * s, -4.3, 1.25, 1.5), (1.7 * s, -4.6, 0.8, 1.5)); k.beam(F3(0.5 * s, 0.95, 0.1), F3(2.4 * s, 2.05, 0.2), 0.07, 0.12, solid: false) }
            k.paint(0.02, 0.03, 0.035, rough: 0.12); round([(1.02, 0.40, 0.05, 1.72), (0.45, 0.52, 0.30, 1.78), (-0.9, 0.48, 0.28, 1.76), (-1.7, 0.2, 0.08, 1.8)], sides: 10); wheels([(0, 1.6, 0.19), (1.25, -0.4, 0.22), (-1.25, -0.4, 0.22)], 0.16); box(0, 0.40, 2.15, 2.30, 2.34, 0.14)
            k.paint(0.62, 0.10, 0.08, rough: 0.4, floors: true); blade((0, -3.9, 1.9, 1.5), (0, -4.9, 0.9, 2.75), upright: true)
        case .tug:
            k.paint(0.72, 0.55, 0.06, rough: 0.5, floors: true); box(0, 0.35, 1.15, -2.6, 2.6, 2.4); k.paint(0.70, 0.71, 0.72, rough: 0.5); box(0, 1.15, 2.15, 0.7, 2.3, 1.9, end: 0.9)
            k.paint(0.02, 0.025, 0.03, rough: 0.2); box(0, 1.35, 1.95, 0.66, 2.36, 1.94, end: 0.92); wheels([(1, 1.7, 0.5), (-1, 1.7, 0.5), (1, -1.7, 0.5), (-1, -1.7, 0.5)], 0.45); k.paint(0.6, 0.6, 0.6); k.beam(F3(0, 0.5, -2.6), F3(0, 0.5, -5), 0.14, 0.14, solid: false)
        case .train:
            k.paint(0.68, 0.69, 0.70, rough: 0.55, floors: true); box(0, 0.4, 1.0, 3.6, 6, 1.4); box(0, 1.0, 1.9, 3.8, 4.7, 1.3); k.paint(0.30, 0.33, 0.36, rough: 0.6); for z in [Float(0.2), -3, -6.0] { box(0, 0.45, 0.6, z, z + 2.6, 1.7) }
            k.paint(0.16, 0.22, 0.34, rough: 0.8); box(0.1, 0.6, 1.35, 0.4, 1.6, 1.3); box(-0.1, 0.6, 1.15, -2.8, -1.4, 1.4); k.paint(0.30, 0.08, 0.06, rough: 0.8); box(-0.1, 0.6, 1.2, 1.6, 2.6, 1.4); box(0, 0.6, 1.4, -5.8, -4.2, 1.3)
            k.paint(0.02, 0.02, 0.025); wheels([(0.6, 5.3, 0.3), (-0.6, 5.3, 0.3), (0.6, 4.1, 0.3), (-0.6, 4.1, 0.3)] + [Float(1.5), -1.7, -4.7].flatMap { [(Float(0.7), $0, Float(0.22)), (Float(-0.7), $0, Float(0.22))] }, 0.25)
        case .fuel:
            k.paint(0.74, 0.75, 0.76, rough: 0.3); round([(1.8, 0.6, 0.5, 1.9), (1.7, 1.15, 0.85, 1.9), (-4.0, 1.15, 0.85, 1.9), (-4.1, 0.6, 0.5, 1.9)], sides: 10); k.paint(0.10, 0.24, 0.42, rough: 0.45, floors: true); box(0, 0.6, 2.7, 2.2, 4.4, 2.4, end: 0.92); k.paint(0.10, 0.10, 0.11); box(0, 0.6, 1.0, -4.2, 2.2, 2.0)
            k.paint(0.02, 0.025, 0.03, rough: 0.15); box(0, 1.7, 2.45, 3.0, 4.42, 2.44, end: 0.93); wheels([(1, 3.3, 0.5), (-1, 3.3, 0.5), (1, -2, 0.5), (-1, -2, 0.5), (1, -3.2, 0.5), (-1, -3.2, 0.5)], 0.35)
        case .van:
            k.paint(0.76, 0.77, 0.78, rough: 0.5, floors: true); box(0, 0.7, 3.2, -3, 1.2, 2.4); k.paint(0.70, 0.71, 0.72, rough: 0.4); box(0, 0.6, 2.3, 1.3, 3, 2.2, end: 0.9); k.paint(0.02, 0.025, 0.03, rough: 0.15); box(0, 1.45, 2.05, 1.9, 3.03, 2.24, end: 0.92); wheels([(0.95, 2, 0.42), (-0.95, 2, 0.42), (0.95, -1.8, 0.42), (-0.95, -1.8, 0.42)], 0.3)
        }
        return k
    }
    /// What colour the painted part is on this one.
    static func paint(_ c: Parked) -> F4? {
        let list: [F3]
        switch c.kind {
        case .light: list = [F3(0.50, 0.05, 0.04), F3(0.03, 0.09, 0.32), F3(0.72, 0.42, 0.03), F3(0.05, 0.22, 0.12), F3(0.12, 0.13, 0.15)]
        case .tug: list = [F3(0.72, 0.52, 0.05), F3(0.74, 0.74, 0.73), F3(0.62, 0.20, 0.04)]
        case .train, .van: list = [F3(0.70, 0.71, 0.72), F3(0.10, 0.22, 0.42), F3(0.66, 0.48, 0.06)]
        case .fuel: list = [F3(0.10, 0.24, 0.42), F3(0.50, 0.06, 0.05), F3(0.70, 0.71, 0.72)]
        default: return nil
        }
        return F4(list[min(list.count - 1, Int(c.seed * Double(list.count)))], 1)
    }
}
