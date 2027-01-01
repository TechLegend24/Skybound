// The kit that cockpits are built with: rounded shapes with soft edges, and printed panels.
// Places are given as the pilot sees them: right, up and ahead of the eyes, in metres.
import CoreGraphics
import CoreText
import Foundation
import Metal
import simd

/// What a surface is made of.
struct Stuff: Hashable {
    enum Kind: Float { case plain = 0, print, screen, leather, lamp, cloth } // print: from the printed sheet. screen: from the live screens
    var r, g, b: Float, rough: Float = 0.7, metal: Float = 0, kind = Kind.plain
    init(_ r: Float, _ g: Float, _ b: Float, rough: Float = 0.7, metal: Float = 0, kind: Kind = .plain) { self.r = r; self.g = g; self.b = b; self.rough = rough; self.metal = metal; self.kind = kind }
    init(_ hex: Int, rough: Float = 0.7, metal: Float = 0, kind: Kind = .plain) { // a colour as it looks on a screen
        func part(_ s: Int) -> Float { powf(Float((hex >> s) & 255) / 255, 2.2) }
        self.init(part(16), part(8), part(0), rough: rough, metal: metal, kind: kind)
    }
    static let print = Stuff(1, 1, 1, rough: 0.55, kind: .print), screen = Stuff(1, 1, 1, rough: 0.10, kind: .screen)
    static let black = Stuff(0x17181a, rough: 0.55), dark = Stuff(0x232528, rough: 0.6), rubber = Stuff(0x101112, rough: 0.9), steel = Stuff(0.55, 0.56, 0.58, rough: 0.28, metal: 1), alloy = Stuff(0.42, 0.43, 0.44, rough: 0.45, metal: 1)
}
/// A flat place to build on: its middle, which way is right and up on it. `z` points out of it.
struct Face {
    var o, x, y: F3
    var z: F3 { -cross(x, y) }
    init(_ o: F3, x: F3 = F3(1, 0, 0), y: F3 = F3(0, 1, 0)) { self.o = o; self.x = normalize(x); self.y = normalize(y) }
    func at(_ a: Float, _ b: Float, _ c: Float = 0) -> F3 { o + x * a + y * b + z * c }
    func moved(_ a: Float, _ b: Float, _ c: Float = 0) -> Face { var f = self; f.o = at(a, b, c); return f }
    func turned(_ deg: Float) -> Face { let a = deg * .pi / 180; return Face(o, x: x * cos(a) - y * sin(a), y: y * cos(a) + x * sin(a)) } // clockwise
    /// Places something drawn around the origin of a plain face here. In the drawing's axes, where x points left.
    func matrix(_ size: Float = 1) -> float4x4 { func m(_ v: F3) -> F4 { F4(-v.x, v.y, v.z, 0) }; return float4x4(m(x) * -size, m(y) * size, m(z) * -size, F4(-o.x, o.y, o.z, 1)) }
}

struct Shell {
    struct Batch { var v: [Float] = [], i: [UInt32] = [] }
    private(set) var batches: [Stuff: Batch] = [:]
    var triangles: Int { batches.values.reduce(0) { $0 + $1.i.count / 3 } }

    mutating func add(_ s: Stuff, _ p: [F3], _ n: [F3], _ uv: [P2] = [], _ i: [Int]) {
        var b = batches.removeValue(forKey: s) ?? Batch(); let k = UInt32(b.v.count / 8); b.v.reserveCapacity(b.v.count + p.count * 8)
        for j in p.indices { let t = uv.isEmpty ? P2(0, 0) : uv[j], q = p[j], m = n[j]; b.v.append(-q.x); b.v.append(q.y); b.v.append(q.z); b.v.append(-m.x); b.v.append(m.y); b.v.append(m.z); b.v.append(t.x); b.v.append(t.y) }
        for j in i { b.i.append(k + UInt32(j)) }
        batches[s] = b
    }
    /// Straight-sided flat shape.
    mutating func flat(_ s: Stuff, _ p: [F3], _ uv: [P2] = []) {
        let n = normalize(cross(p[1] - p[0], p[2] - p[0])); var i: [Int] = []; for j in 1..<p.count - 1 { i += [0, j, j + 1] }
        add(s, p, p.map { _ in n }, uv, i)
    }
    /// A curved surface given by a function of two numbers from 0 to 1.
    mutating func sheet(_ s: Stuff, _ nu: Int, _ nv: Int, _ f: (Float, Float) -> F3) {
        var p: [F3] = [], n: [F3] = [], uv: [P2] = [], i: [Int] = []; let e: Float = 0.004
        for b in 0...nv { for a in 0...nu {
            let u = Float(a) / Float(nu), v = Float(b) / Float(nv), q = f(u, v), du = f(min(u + e, 1), v) - f(max(u - e, 0), v), dv = f(u, min(v + e, 1)) - f(u, max(v - e, 0)), c = cross(du, dv)
            p.append(q); n.append(length(c) > 1e-12 ? normalize(c) : F3(0, 1, 0)); uv.append(P2(u, v))
            if a < nu, b < nv { let k = b * (nu + 1) + a; i += [k, k + 1, k + nu + 2, k, k + nu + 2, k + nu + 1] }
        } }
        add(s, p, n, uv, i)
    }
    /// The outline of a rectangle with round corners, and which way is out.
    private static func outline(_ w: Float, _ h: Float, _ r: Float, _ steps: Int = 4) -> [(p: P2, n: P2)] {
        let r = max(min(r, min(w, h) / 2), 0.00001); var out: [(p: P2, n: P2)] = []
        for (k, c) in [P2(w / 2 - r, h / 2 - r), P2(-w / 2 + r, h / 2 - r), P2(-w / 2 + r, -h / 2 + r), P2(w / 2 - r, -h / 2 + r)].enumerated() {
            for j in 0...steps { let a = (Float(k) + Float(j) / Float(steps)) * .pi / 2, d = P2(cos(a), sin(a)); out.append((c + d * r, d)) }
        }
        return out
    }
    private mutating func rings(_ s: Stuff, _ f: Face, _ r: [(line: [(p: P2, n: P2)], z: Float, tilt: Float)]) { // tilt: 0 faces sideways, 1 faces out of the surface
        var p: [F3] = [], n: [F3] = [], i: [Int] = []; let m = r[0].line.count
        for q in r { for a in q.line { p.append(f.at(a.p.x, a.p.y, q.z)); let side = f.x * a.n.x + f.y * a.n.y; n.append(normalize(side * (1 - abs(q.tilt)) + f.z * q.tilt)) } }
        for k in 0..<r.count - 1 { for a in 0..<m { let b = (a + 1) % m, o = k * m, q = o + m; i += [o + a, o + b, q + b, o + a, q + b, q + a] } }
        add(s, p, n, [], i)
    }
    /// A block with round corners and softened edges, standing `d` out of the surface. `uv`: the part of the printed sheet on top of it.
    mutating func pad(_ s: Stuff, _ f: Face, _ w: Float, _ h: Float, _ d: Float, corner: Float = 0.004, bevel: Float = 0.0015, top: Stuff? = nil, uv: CGRect? = nil) {
        let b = min(bevel, min(w, h) / 2.2, d * 0.95), a = Self.outline(w, h, corner), c = Self.outline(w - 2 * b, h - 2 * b, max(corner - b, 0))
        rings(s, f, [(a, 0, 0), (a, d - b, 0.1), (c, d, 0.75)])
        let p = c.map { f.at($0.p.x, $0.p.y, d) }; var i: [Int] = []; for j in 1..<p.count - 1 { i += [0, j, j + 1] }
        let t = uv.map { r in c.map { P2(Float(r.minX) + ($0.p.x / w + 0.5) * Float(r.width), Float(r.minY) + (0.5 - $0.p.y / h) * Float(r.height)) } } ?? []
        add(uv != nil ? top ?? .print : top ?? s, p, p.map { _ in f.z }, t, i)
    }
    /// A raised rim around an opening of w by h. `deep`: how far below its top the opening goes.
    mutating func rim(_ s: Stuff, _ f: Face, _ w: Float, _ h: Float, wide: Float, _ d: Float, corner: Float = 0.008, deep: Float = 0.004, bevel: Float = 0.002) {
        let W = w + 2 * wide, H = h + 2 * wide, b = min(bevel, wide * 0.4)
        rings(s, f, [(Self.outline(W, H, corner + wide), 0, 0), (Self.outline(W, H, corner + wide), d - b, 0.1), (Self.outline(W - 2 * b, H - 2 * b, corner + wide - b), d, 0.8), (Self.outline(w + b, h + b, corner + b / 2), d, 1), (Self.outline(w, h, corner), d - b, 0.6), (Self.outline(w, h, corner), d - deep, 0.02)])
    }
    /// A flat picture from the printed sheet or a live screen.
    mutating func picture(_ s: Stuff, _ f: Face, _ w: Float, _ h: Float, _ r: CGRect) {
        let a = Float(r.minX), b = Float(r.minY), c = Float(r.maxX), d = Float(r.maxY)
        add(s, [f.at(-w / 2, h / 2), f.at(w / 2, h / 2), f.at(w / 2, -h / 2), f.at(-w / 2, -h / 2)], [f.z, f.z, f.z, f.z], [P2(a, b), P2(c, b), P2(c, d), P2(a, d)], [0, 1, 2, 0, 2, 3])
    }
    /// A round bar through some points. `flat` squeezes it towards `up`.
    mutating func tube(_ s: Stuff, _ line: [F3], _ r: Float, flat k: Float = 1, up: F3 = F3(0, 1, 0), sides: Int = 10, closed: Bool = false, ends: Bool = true, grow: ((Float) -> Float)? = nil) {
        var p: [F3] = [], n: [F3] = [], i: [Int] = []; let c = line.count
        for j in 0..<c {
            let a = line[closed ? (j + c - 1) % c : max(j - 1, 0)], b = line[closed ? (j + 1) % c : min(j + 1, c - 1)], d = normalize(b - a)
            var x = cross(d, up); if length(x) < 0.05 { x = cross(d, F3(0, 0, 1)) }; if length(x) < 0.05 { x = cross(d, F3(1, 0, 0)) }; x = normalize(x); let y = cross(x, d), R = r * (grow?(Float(j) / Float(max(c - 1, 1))) ?? 1)
            for m in 0..<sides { let t = Float(m) / Float(sides) * 2 * .pi, u = x * cos(t), v = y * sin(t); p.append(line[j] + u * R + v * R * k); n.append(normalize(u * k + v)) }
        }
        for j in 0..<(closed ? c : c - 1) { for m in 0..<sides { let a = j * sides, b = (j + 1) % c * sides, q = (m + 1) % sides; i += [a + m, a + q, b + q, a + m, b + q, b + m] } }
        add(s, p, n, [], i)
        if ends && !closed { for (j, d) in [(0, line[0] - line[1]), (c - 1, line[c - 1] - line[c - 2])] { let q = Array(p[j * sides..<(j + 1) * sides]); var k: [Int] = []; for m in 1..<sides - 1 { k += [0, m, m + 1] }; add(s, q, q.map { _ in normalize(d) }, [], k) } }
    }
    /// Turned on a lathe: pairs of radius and height above the surface.
    mutating func turned(_ s: Stuff, _ f: Face, _ shape: [(r: Float, z: Float)], sides: Int = 18, flutes: Float = 0) {
        var p: [F3] = [], n: [F3] = [], i: [Int] = []
        for k in 0..<shape.count - 1 { // every band has edges of its own, so that they stay crisp
            let a = shape[k], b = shape[k + 1], e = P2(b.r - a.r, b.z - a.z), out = length(e) > 0 ? normalize(P2(e.y, -e.x)) : P2(1, 0), o = p.count
            for q in [a, b] { for m in 0...sides { let t = Float(m) / Float(sides) * 2 * .pi, d = f.x * cos(t) + f.y * sin(t), R = q.r * (1 + (m % 2 == 0 ? flutes : -flutes)); p.append(f.o + d * R + f.z * q.z); n.append(normalize(d * out.x + f.z * out.y)) } }
            for m in 0..<sides { let u = o + m, v = o + sides + 1 + m; i += [u, u + 1, v + 1, u, v + 1, v] }
        }
        add(s, p, n, [], i)
    }
    // Ready-made parts.
    mutating func knob(_ s: Stuff, _ f: Face, _ r: Float, _ h: Float, mark: Bool = true, turn: Float = 0) {
        turned(.rubber, f, [(r * 1.22, 0), (r * 1.22, h * 0.12), (r, h * 0.16)]); turned(s, f, [(r, h * 0.1), (r * 0.94, h * 0.86), (r * 0.80, h), (0, h)], sides: 24, flutes: 0.025)
        if mark { let g = f.turned(turn); flat(Stuff(0xe8e8e2), [g.at(-0.0006, r * 0.2, h + 0.0002), g.at(0.0006, r * 0.2, h + 0.0002), g.at(0.0006, r * 0.8, h + 0.0002), g.at(-0.0006, r * 0.8, h + 0.0002)]) }
    }
    mutating func toggle(_ f: Face, up: Bool = true, size: Float = 1, tip: Stuff = .steel) {
        turned(.alloy, f, [(0.0052 * size, 0), (0.0052 * size, 0.0025 * size), (0.0032 * size, 0.004 * size)], sides: 6)
        let d = normalize(f.z + f.y * (up ? 0.42 : -0.42)), a = f.at(0, 0, 0.002 * size); tube(tip, [a, a + d * 0.007 * size, a + d * 0.015 * size, a + d * 0.0165 * size], 0.0022 * size, up: f.x, sides: 8, grow: { [0.6, 0.85, 1.15, 0.8][Int(($0 * 3).rounded())] })
    }
    mutating func screw(_ f: Face, _ r: Float = 0.0032) { turned(.alloy, f, [(r, 0), (r, 0.0006), (r * 0.8, 0.0011), (r * 0.25, 0.0007), (0, 0.0007)], sides: 12) }
    mutating func button(_ s: Stuff, _ f: Face, _ w: Float, _ h: Float, _ d: Float = 0.004, uv: CGRect? = nil) { pad(s, f, w, h, d, corner: 0.0016, bevel: 0.0008, uv: uv) }
    /// A padded cushion.
    mutating func cushion(_ s: Stuff, _ f: Face, _ w: Float, _ h: Float, _ d: Float, seams: Int = 0) {
        let n = 20; sheet(s, n, n) { u, v in
            let a = u * 2 - 1, b = v * 2 - 1, e: Float = 5, k = powf(max(0, 1 - powf(abs(a), e)), 1 / 2.4) * powf(max(0, 1 - powf(abs(b), e)), 1 / 2.4)
            let groove: Float = seams > 0 ? 1 - 0.16 * powf(abs(cos(a * .pi / 2 * Float(seams))), 24) : 1
            return f.at(a * w / 2, b * h / 2, d * k * groove)
        }
    }

    func parts(_ device: MTLDevice, art: MTLTexture? = nil) -> [Model.Part] {
        batches.compactMap { s, b in
            guard !b.i.isEmpty, let v = device.makeBuffer(bytes: b.v, length: b.v.count * 4, options: .storageModeShared), let i = device.makeBuffer(bytes: b.i, length: b.i.count * 4, options: .storageModeShared) else { return nil }
            var p = Model.Part(vertices: v, indices: i, count: b.i.count, type: .uint32, color: F4(s.r, s.g, s.b, 1), metal: s.metal, rough: s.rough, node: ""); p.kind = s.kind.rawValue; p.skin = true; p.texture = s.kind == .print ? art : nil; return p
        }
    }
}

/// Draws lines and lettering. y goes up.
final class Ink {
    enum Side { case left, centre, right }
    let c: CGContext
    private var fonts: [String: CTFont] = [:], lines: [String: (CTLine, CGFloat)] = [:]
    static let paper = CGColor(red: 0.93, green: 0.94, blue: 0.92, alpha: 1)
    init(_ c: CGContext) { self.c = c; c.setAllowsFontSmoothing(false); c.setShouldAntialias(true) }
    static func hex(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
    func fill(_ r: CGRect, _ k: CGColor, round: CGFloat = 0) { c.setFillColor(k); if round > 0 { c.addPath(CGPath(roundedRect: r, cornerWidth: min(round, r.width / 2, r.height / 2), cornerHeight: min(round, r.width / 2, r.height / 2), transform: nil)); c.fillPath() } else { c.fill(r) } }
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ k: CGColor, _ t: CGFloat, round: CGFloat = 0) { c.setStrokeColor(k); c.setLineWidth(t); let r = CGRect(x: x, y: y, width: w, height: h); if round > 0 { c.addPath(CGPath(roundedRect: r, cornerWidth: round, cornerHeight: round, transform: nil)); c.strokePath() } else { c.stroke(r) } }
    func line(_ p: [CGPoint], _ k: CGColor, _ t: CGFloat, closed: Bool = false) { guard p.count > 1 else { return }; c.setStrokeColor(k); c.setLineWidth(t); c.beginPath(); c.addLines(between: p); if closed { c.closePath() }; c.strokePath() }
    func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ k: CGColor, _ t: CGFloat) { line([CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y1)], k, t) }
    func shape(_ p: [CGPoint], _ k: CGColor) { c.setFillColor(k); c.beginPath(); c.addLines(between: p); c.closePath(); c.fillPath() }
    func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ k: CGColor) { c.setFillColor(k); c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
    func ring(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ k: CGColor, _ t: CGFloat) { c.setStrokeColor(k); c.setLineWidth(t); c.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
    /// Part of a circle, by degrees clockwise from the top.
    func arc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ from: CGFloat, _ to: CGFloat, _ k: CGColor, _ t: CGFloat) { c.setStrokeColor(k); c.setLineWidth(t); c.beginPath(); c.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: (90 - from) * .pi / 180, endAngle: (90 - to) * .pi / 180, clockwise: to > from); c.strokePath() }
    static func polar(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ deg: CGFloat) -> CGPoint { let a = deg * .pi / 180; return CGPoint(x: x + sin(a) * r, y: y + cos(a) * r) }
    /// Lettering, `size` high in capitals, by the middle of its height.
    func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ k: CGColor = Ink.paper, _ side: Side = .centre, font name: String = "HelveticaNeue-Medium") {
        if s.isEmpty { return }
        let fk = "\(name)|\(size)", key = "\(s)|\(fk)|\(k.components ?? [])"
        let f = fonts[fk] ?? CTFontCreateWithName(name as CFString, size / 0.714, nil); fonts[fk] = f
        let l: (CTLine, CGFloat); if let q = lines[key] { l = q } else {
            let m = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, [kCTFontAttributeName: f, kCTForegroundColorAttributeName: k] as CFDictionary)!); l = (m, CGFloat(CTLineGetTypographicBounds(m, nil, nil, nil))); if lines.count > 1500 { lines.removeAll() }; lines[key] = l
        }
        c.textPosition = CGPoint(x: side == .left ? x : side == .right ? x - l.1 : x - l.1 / 2, y: y - size / 2); CTLineDraw(l.0, c)
    }
}

/// Collects everything printed in one cockpit on one sheet: panels, dial faces, labels. Sizes are in millimetres.
final class Press {
    static let wide = 4096, tall = 2560, fine: CGFloat = 2.6 // points a millimetre
    private var jobs: [(CGRect, CGFloat, (Ink, CGFloat, CGFloat) -> Void)] = [], shelves: [(y: CGFloat, h: CGFloat, x: CGFloat)] = [], next: CGFloat = 2
    private(set) var full = false
    /// Makes room for w by h and remembers how to draw it, from its middle. The answer is where it is on the sheet, from 0 to 1.
    func place(_ w: CGFloat, _ h: CGFloat, fine k: CGFloat = Press.fine, _ draw: @escaping (Ink, CGFloat, CGFloat) -> Void) -> CGRect {
        let W = (w * k).rounded(.up), H = (h * k).rounded(.up), wide = CGFloat(Self.wide), tall = CGFloat(Self.tall)
        // Shelves of about the right height, or a new one.
        var at = shelves.indices.filter { shelves[$0].h >= H && shelves[$0].h <= H * 1.25 + 6 && shelves[$0].x + W + 2 <= wide }.min { shelves[$0].h < shelves[$1].h }
        if at == nil, next + H + 2 <= tall { shelves.append((next, H, 2)); next += H + 4; at = shelves.count - 1 }
        if at == nil { at = shelves.indices.filter { shelves[$0].h >= H && shelves[$0].x + W + 2 <= wide }.min { shelves[$0].h < shelves[$1].h } }
        guard let at else { full = true; return CGRect(x: 0, y: 0, width: 0.001, height: 0.001) }
        let r = CGRect(x: shelves[at].x, y: shelves[at].y, width: W, height: H); shelves[at].x += W + 4; jobs.append((r, k, draw))
        return CGRect(x: r.minX / wide, y: r.minY / tall, width: r.width / wide, height: r.height / tall)
    }
    func print(_ device: MTLDevice, _ queue: MTLCommandQueue) -> MTLTexture? {
        guard let c = CGContext(data: nil, width: Self.wide, height: Self.tall, bitsPerComponent: 8, bytesPerRow: Self.wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(Ink.hex(0x202224)); c.fill(CGRect(x: 0, y: 0, width: Self.wide, height: Self.tall)); let ink = Ink(c)
        for (r, k, draw) in jobs { c.saveGState(); c.clip(to: CGRect(x: r.minX - 1, y: CGFloat(Self.tall) - r.maxY - 1, width: r.width + 2, height: r.height + 2)); c.translateBy(x: r.midX, y: CGFloat(Self.tall) - r.midY); c.scaleBy(x: k, y: k); draw(ink, r.width / k, r.height / k); c.restoreGState() }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: Self.wide, height: Self.tall, mipmapped: true); d.usage = [.shaderRead]
        guard let t = device.makeTexture(descriptor: d), let data = c.data else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, Self.wide, Self.tall), mipmapLevel: 0, withBytes: data, bytesPerRow: Self.wide * 4)
        if let b = queue.makeCommandBuffer(), let e = b.makeBlitCommandEncoder() { e.generateMipmaps(for: t); e.endEncoding(); b.commit() }
        return t
    }
}
