// Reads vector map tiles, and turns building outlines into walls and roofs.
// No graphics or network code here, so the checks in Tests can use it directly.
import Foundation
import simd

typealias P2 = SIMD2<Float>

/// One building, or one part of a tall one. Points are 0...4096 across the tile, y down.
struct Outline { var rings: [[SIMD2<Double>]], height, low: Double, color: UInt16? }

enum MapTile {
    /// Minimal protobuf reader over raw bytes.
    private struct Reader {
        let p: UnsafePointer<UInt8>; var i: Int, end: Int
        mutating func varint() -> UInt64 {
            var r: UInt64 = 0, s: UInt64 = 0
            while i < end && s < 64 { let c = p[i]; i += 1; r |= UInt64(c & 127) << s; if c < 128 { break }; s += 7 }
            return r
        }
        mutating func next() -> (field: Int, wire: Int)? { if i >= end { return nil }; let k = varint(); return (Int(truncatingIfNeeded: k >> 3), Int(k & 7)) }
        mutating func bytes() -> Reader { let n = Int(clamping: varint()), s = i; i = min(end, n > end - s ? end : s + n); return Reader(p: p, i: s, end: i) }
        mutating func skip(_ w: Int) { switch w { case 0: _ = varint(); case 1: i += 8; case 2: _ = bytes(); case 5: i += 4; default: i = end } }
        var text: String { String(decoding: UnsafeBufferPointer(start: p + i, count: max(0, end - i)), as: UTF8.self) }
    }
    enum Value { case number(Double), text(String), flag(Bool)
        var text: String { if case .text(let s) = self { return s }; return "" }
        var number: Double? { if case .number(let x) = self { return x }; return nil }
        var flag: Bool { if case .flag(let b) = self { return b }; return false }
    }
    /// One shape from the map. kind: 1 points, 2 lines, 3 areas. Points are 0...4096 across the tile, y down.
    struct Feature { let layer: String, kind: Int, tags: [String: Value], paths: [[SIMD2<Double>]] }

    static func buildings(_ data: Data) -> [Outline] {
        var out: [Outline] = []
        read(data, ["building"]) { f in
            let height = f.tags["render_height"]?.number ?? 5, low = f.tags["render_min_height"]?.number ?? 0
            // hide_3d marks a footprint whose detailed parts are listed separately.
            guard f.kind == 3, f.tags["hide_3d"]?.flag != true, height.isFinite, low.isFinite, height > low, height < 1200 else { return }
            let color = f.tags["colour"].flatMap { parse($0.text) }
            var group: [[SIMD2<Double>]] = []
            func flush() { if !group.isEmpty { out.append(Outline(rings: group, height: height, low: max(0, low), color: color)) }; group = [] }
            for ring in f.paths { if area(ring) > 0 { flush(); group = [ring] } else if !group.isEmpty { group.append(ring) } }
            flush()
        }
        return out
    }

    static func read(_ data: Data, _ layers: Set<String>, _ each: (Feature) -> Void) {
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var tile = Reader(p: base, i: 0, end: raw.count)
            while let (f, w) = tile.next() { if f == 3 && w == 2 { layer(tile.bytes(), layers, each) } else { tile.skip(w) } }
        }
    }

    private static func layer(_ whole: Reader, _ layers: Set<String>, _ each: (Feature) -> Void) {
        var r = whole, name = "", keys: [String] = [], values: [Value] = [], features: [Reader] = [], extent = 4096.0
        while let (f, w) = r.next() {
            switch (f, w) {
            case (1, 2): name = r.bytes().text; if !layers.contains(name) { return }
            case (2, 2): features.append(r.bytes())
            case (3, 2): keys.append(r.bytes().text)
            case (4, 2):
                var v = r.bytes(), got = Value.flag(false)
                while let (f, w) = v.next() {
                    switch (f, w) {
                    case (1, 2): got = .text(v.bytes().text)
                    case (2, 5): got = v.i + 4 <= v.end ? .number(Double(UnsafeRawPointer(v.p + v.i).loadUnaligned(as: Float.self))) : got; v.i += 4
                    case (3, 1): got = v.i + 8 <= v.end ? .number(UnsafeRawPointer(v.p + v.i).loadUnaligned(as: Double.self)) : got; v.i += 8
                    case (4, 0), (5, 0): got = .number(Double(v.varint()))
                    case (6, 0): let z = v.varint(); got = .number(Double(Int64(bitPattern: z >> 1) ^ -Int64(z & 1)))
                    case (7, 0): got = .flag(v.varint() != 0)
                    default: v.skip(w)
                    }
                }
                values.append(got)
            case (5, 0): extent = max(1, Double(r.varint()))
            default: r.skip(w)
            }
        }
        guard layers.contains(name) else { return }
        for feature in features {
            var f = feature, tags: [String: Value] = [:], shape: Reader?, kind = 0
            while let (n, w) = f.next() {
                switch (n, w) {
                case (2, 2):
                    var t = f.bytes()
                    while t.i < t.end { let k = Int(clamping: t.varint()), v = Int(clamping: t.varint()); if k < keys.count && v < values.count { tags[keys[k]] = values[v] } }
                case (3, 0): kind = Int(clamping: f.varint())
                case (4, 2): shape = f.bytes()
                default: f.skip(w)
                }
            }
            if let shape { each(Feature(layer: name, kind: kind, tags: tags, paths: kind == 3 ? rings(shape, 4096 / extent) : lines(shape, 4096 / extent, least: kind == 1 ? 1 : 2))) }
        }
    }

    private static func lines(_ whole: Reader, _ scale: Double, least: Int) -> [[SIMD2<Double>]] {
        var r = whole, x: Int64 = 0, y: Int64 = 0, line: [SIMD2<Double>] = [], out: [[SIMD2<Double>]] = []
        func zig(_ v: UInt64) -> Int64 { Int64(bitPattern: v >> 1) ^ -Int64(v & 1) }
        while r.i < r.end {
            let c = r.varint(), op = c & 7
            if op == 7 { continue }
            for _ in 0..<(c >> 3) where r.i < r.end {
                x &+= zig(r.varint()); y &+= zig(r.varint())
                if op == 1 { if line.count >= least { out.append(line) }; line = [] }
                line.append(SIMD2(Double(x), Double(y)) * scale)
            }
        }
        if line.count >= least { out.append(line) }
        return out
    }
    /// The parts of a line inside the tile.
    static func clipLine(_ line: [SIMD2<Double>]) -> [[SIMD2<Double>]] {
        var out: [[SIMD2<Double>]] = [], now: [SIMD2<Double>] = []
        for (a, b) in zip(line, line.dropFirst()) {
            var t0 = 0.0, t1 = 1.0, ok = true
            for k in 0..<2 {
                let d = b[k] - a[k]
                if d == 0 { if a[k] < 0 || a[k] > 4096 { ok = false }; continue }
                let p = (0 - a[k]) / d, q = (4096 - a[k]) / d
                t0 = max(t0, min(p, q)); t1 = min(t1, max(p, q))
            }
            guard ok, t0 < t1 else { if now.count > 1 { out.append(now) }; now = []; continue }
            if now.isEmpty || t0 > 0 { if now.count > 1 { out.append(now) }; now = [a + (b - a) * t0] }
            now.append(a + (b - a) * t1)
            if t1 < 1 { out.append(now); now = [] }
        }
        if now.count > 1 { out.append(now) }
        return out
    }

    private static func rings(_ whole: Reader, _ scale: Double) -> [[SIMD2<Double>]] {
        var r = whole, x: Int64 = 0, y: Int64 = 0, ring: [SIMD2<Double>] = [], out: [[SIMD2<Double>]] = []
        func zig(_ v: UInt64) -> Int64 { Int64(bitPattern: v >> 1) ^ -Int64(v & 1) }
        while r.i < r.end {
            let c = r.varint(), op = c & 7
            if op == 7 { if ring.count > 2 { out.append(ring) }; ring = []; continue }
            for _ in 0..<(c >> 3) where r.i < r.end {
                x &+= zig(r.varint()); y &+= zig(r.varint())
                if op == 1 { ring = [] }
                ring.append(SIMD2(Double(x), Double(y)) * scale)
            }
        }
        return out
    }

    /// Positive for outer rings (tile y points down), negative for holes.
    static func area(_ r: [SIMD2<Double>]) -> Double {
        var a = 0.0, p = r.last ?? .zero
        for q in r { a += p.x * q.y - q.x * p.y; p = q }
        return a / 2
    }

    static func parse(_ s: String) -> UInt16? {
        let named = ["white": 0xf0f0f0, "black": 0x202020, "grey": 0x808080, "gray": 0x808080, "red": 0xa03020, "brown": 0x7a4a2a, "beige": 0xe8dcc0, "yellow": 0xe0c060, "blue": 0x4060a0, "green": 0x507050, "silver": 0xc0c0c0, "tan": 0xd2b48c]
        var h = s.lowercased(); if h.hasPrefix("#") { h.removeFirst() }
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard let v = named[h] ?? (h.count == 6 ? Int(h, radix: 16) : nil) else { return nil }
        let r = (v >> 19) & 31, g = (v >> 10) & 63, b = (v >> 3) & 31
        return UInt16(r * 2048 + g * 32 + b)
    }

    /// Cuts a ring at the tile's edge, so buildings on a border are not drawn twice.
    static func clip(_ ring: [SIMD2<Double>]) -> [SIMD2<Double>] {
        var r = ring
        for side in 0..<4 {
            let axis = side & 1, limit = side < 2 ? 0.0 : 4096.0, sign = side < 2 ? 1.0 : -1.0
            func inside(_ p: SIMD2<Double>) -> Bool { (p[axis] - limit) * sign >= 0 }
            if r.allSatisfy(inside) { continue }
            var out: [SIMD2<Double>] = []
            guard var a = r.last else { return [] }
            for b in r {
                if inside(a) != inside(b) { var m = a + (b - a) * ((limit - a[axis]) / (b[axis] - a[axis])); m[axis] = limit; out.append(m) }
                if inside(b) { out.append(b) }
                a = b
            }
            r = out
        }
        return r
    }
    /// Drops repeated points and points in the middle of a straight wall.
    static func tidy(_ ring: [SIMD2<Double>], _ tolerance: Double) -> [SIMD2<Double>] {
        var out: [SIMD2<Double>] = []
        for (i, p) in ring.enumerated() {
            let a = out.last ?? ring[ring.count - 1], b = ring[(i + 1) % ring.count], d = b - a, n = simd_length(d)
            if p == a { continue }
            if n > 0 && abs((p.x - a.x) * d.y - (p.y - a.y) * d.x) / n < tolerance && dot(p - a, d) > 0 && dot(b - p, d) > 0 { continue }
            out.append(p)
        }
        return out.count > 2 ? out : []
    }
}

/// Splits a polygon with holes into triangles by clipping ears. The outer ring runs anticlockwise, holes clockwise.
func triangulate(_ rings: [[P2]]) -> [Int] {
    var pts: [P2] = [], loops: [[Int]] = []
    for r in rings { loops.append(Array(pts.count..<pts.count + r.count)); pts += r }
    guard var poly = loops.first, poly.count > 2 else { return [] }
    func turn(_ a: P2, _ b: P2, _ c: P2) -> Float { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
    // Join each hole to the outline with a bridge, rightmost hole first.
    for hole in loops.dropFirst().filter({ $0.count > 2 }).sorted(by: { a, b in a.map { pts[$0].x }.max()! > b.map { pts[$0].x }.max()! }) {
        let s = hole.indices.max { pts[hole[$0]].x < pts[hole[$1]].x }!, m = pts[hole[s]]
        var best = -1, bx = Float.infinity
        for i in poly.indices {
            let a = pts[poly[i]], j = (i + 1) % poly.count, b = pts[poly[j]]
            guard (a.y <= m.y) != (b.y <= m.y) || a.y == m.y else { continue }
            let x = a.y == b.y ? min(a.x, b.x) : a.x + (m.y - a.y) / (b.y - a.y) * (b.x - a.x)
            if x >= m.x && x < bx { bx = x; best = a.x > b.x ? i : j }
        }
        guard best >= 0 else { continue }
        // Any corner inside the triangle between the hole, the wall it faces and the chosen corner would block the bridge.
        let hit = P2(bx, m.y), far = pts[poly[best]], flip: Float = turn(m, hit, far) < 0 ? -1 : 1
        var steep = Float.infinity
        for i in poly.indices {
            let q = pts[poly[i]]
            guard q.x >= m.x, q != far, turn(m, hit, q) * flip >= 0, turn(hit, far, q) * flip >= 0, turn(far, m, q) * flip >= 0 else { continue }
            let t = abs(q.y - m.y) / max(q.x - m.x, 1e-6); if t < steep { steep = t; best = i }
        }
        poly.insert(contentsOf: hole[s...] + hole[...s] + [poly[best]], at: best + 1)
    }
    var out: [Int] = []; out.reserveCapacity(poly.count * 3)
    var i = 0, stuck = 0
    while poly.count > 3 {
        let n = poly.count; i %= n
        let ia = poly[(i + n - 1) % n], ib = poly[i], ic = poly[(i + 1) % n], a = pts[ia], b = pts[ib], c = pts[ic], t = turn(a, b, c)
        var ear = t > 0
        if ear {
            let lo = simd_min(a, simd_min(b, c)), hi = simd_max(a, simd_max(b, c))
            for k in poly {
                let q = pts[k]
                if q.x < lo.x || q.x > hi.x || q.y < lo.y || q.y > hi.y || q == a || q == b || q == c { continue }
                if turn(a, b, q) >= 0 && turn(b, c, q) >= 0 && turn(c, a, q) >= 0 { ear = false; break }
            }
        }
        if ear || t == 0 || stuck > n {
            if t > 0 { out += [ia, ib, ic] }
            poly.remove(at: i); stuck = 0
            if i > 0 { i -= 1 }
        } else { i += 1; stuck += 1 }
    }
    if turn(pts[poly[0]], pts[poly[1]], pts[poly[2]]) > 0 { out += poly }
    return out
}

/// Which building stands at a point. Positions are metres east and north of the tile's centre.
struct Footprints {
    struct Item { var lo, hi: P2, base, top: Float, rings: [[P2]] }
    private(set) var items: [Item] = []
    private var cells: [[Int32]] = Array(repeating: [], count: 1024)
    let half: Float
    init(half: Float) { self.half = half }
    private func cell(_ v: Float) -> Int { clamp(Int((v / half + 1) * 16), 0, 31) }
    mutating func add(_ rings: [[P2]], base: Float, top: Float) {
        guard var lo = rings.first?.first else { return }
        var hi = lo
        for p in rings[0] { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        let k = Int32(items.count)
        items.append(Item(lo: lo, hi: hi, base: base, top: top, rings: rings))
        for y in cell(lo.y)...cell(hi.y) { for x in cell(lo.x)...cell(hi.x) { cells[y * 32 + x].append(k) } }
    }
    static func contains(_ rings: [[P2]], _ p: P2) -> Bool {
        var inside = false
        for r in rings { var a = r[r.count - 1]; for b in r { if (a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }; a = b } }
        return inside
    }
    /// Calls back with the bottom and top of each building part at this point.
    func at(_ p: P2, _ found: (Float, Float) -> Void) {
        for k in cells[cell(p.y) * 32 + cell(p.x)] {
            let i = items[Int(k)]
            if p.x >= i.lo.x && p.x <= i.hi.x && p.y >= i.lo.y && p.y <= i.hi.y && Self.contains(i.rings, p) { found(i.base, i.top) }
        }
    }
}
