// Puts a cockpit together out of ready-made pieces: panel, coaming, dials, screens, consoles, seats, sticks and window frames.
import CoreGraphics
import Foundation
import simd

/// Something that moves with the controls.
struct Moving {
    enum Way { case stick(foot: Float), yoke(F3), lever(F3), gear(F3), flaps(F3) } // each with the point it turns about
    var shape = Shell()
    var way: Way
    init(way: Way) { self.way = way }
}

final class Builder {
    typealias Draw = (Ink, CGFloat, CGFloat) -> Void
    let s: Spec, press = Press()
    var k = Shell(), moving: [Moving] = [], slots: [Screens.Slot] = [], hands: [(what: Int, face: Face, r: Float)] = [], lamps: [(what: Int, face: Face, w: Float, h: Float)] = []
    var open: Float = 1 // how much sky gets in: 1 under a bubble, less in a cabin
    // The main panel: how far ahead its top is, how high, and how much it leans.
    var ahead: Float = 0.80, top: Float = -0.200, lean: Float = 0.13
    private var faces: [Int: CGRect] = [:], narrow = (taper: Float(0), far: Float(1)) // narrow: how the sides come together ahead of the panel
    var sharp: CGFloat = 2.3 // points a millimetre on the panel
    var paint = 0x34383c, letters = Ink.hex(0xe6e8e4)
    init(_ s: Spec) { self.s = s }

    /// A place on the main panel.
    func on(_ right: Float, _ up: Float, _ off: Float = 0) -> Face { let f = Face(F3(right, up, ahead + (up - top) * lean), y: F3(0, 1, lean)); return f.moved(0, 0, off) }
    /// The panel itself, printed. The drawing's middle is right 0 at the panel's top, in millimetres.
    func panel(_ l: Float, _ r: Float, _ low: Float, _ draw: @escaping (Ink) -> Void) {
        let n = Int(((r - l) / 0.75).rounded(.up)), w = (r - l) / Float(n), h = top - low, back = Ink.hex(paint)
        for j in 0..<n {
            let cx = l + (Float(j) + 0.5) * w, cy = (top + low) / 2, a = CGFloat(cx * 1000), b = CGFloat((cy - top) * 1000)
            let uv = press.place(CGFloat(w * 1000), CGFloat(h * 1000), fine: sharp) { i, W, H in i.fill(CGRect(x: -W / 2 - 2, y: -H / 2 - 2, width: W + 4, height: H + 4), back); i.c.translateBy(x: -a, y: -b); draw(i) }
            k.picture(.print, on(cx, cy), w, h * sqrt(1 + lean * lean), uv)
        }
    }
    /// A printed plate.
    func plate(_ f: Face, _ w: Float, _ h: Float, thick: Float = 0.003, corner: Float = 0.003, fine: CGFloat = 1.7, side: Stuff = .black, _ draw: @escaping Draw) {
        let uv = press.place(CGFloat(w * 1000), CGFloat(h * 1000), fine: fine, draw); k.pad(side, f, w, h, thick, corner: corner, bevel: 0.001, uv: uv)
    }
    func label(_ s: String, _ f: Face, _ size: CGFloat = 2.6, back: Int? = nil) {
        let w = CGFloat(s.count) * size * 0.95 + 3, h = size * 1.9, b = Ink.hex(back ?? paint), c = letters; k.picture(.print, f.moved(0, 0, 0.0006), Float(w) / 1000, Float(h) / 1000, press.place(w, h, fine: 3.4) { i, W, H in i.fill(CGRect(x: -W, y: -H, width: 2 * W, height: 2 * H), b); i.text(s, 0, 0, size, c) })
    }
    /// The padded cover above the panel. `brow` lifts it in the middle, `far` is where it meets the windscreen, `taper` narrows it there.
    func coaming(_ l: Float, _ r: Float, far: Float, _ stuff: Stuff, drop: Float = 0.02, lip: Float = 0.075, taper: Float = 0, stitch: Int? = 0x55585c, brow: @escaping (Float) -> Float = { _ in 0 }) {
        let a = ahead, t = top, mid = (l + r) / 2; narrow = (taper, far)
        let line: [P2] = [P2(a + 0.01, t - 0.001), P2(a - lip * 0.55, t + 0.002), P2(a - lip * 0.93, t + 0.004), P2(a - lip, t + 0.012), P2(a - lip * 0.86, t + 0.022), P2(a - lip * 0.5, t + 0.026), P2(a + 0.02, t + 0.026), P2((a + far) / 2, t + 0.022 - drop * 0.4), P2(far, t + 0.02 - drop)]
        func along(_ v: Float) -> P2 { let q = v * Float(line.count - 1), i = min(Int(q), line.count - 2), f = q - Float(i), p0 = line[max(i - 1, 0)], p1 = line[i], p2 = line[i + 1], p3 = line[min(i + 2, line.count - 1)]; let c = p2 - p0, d = p0 * 2 - p1 * 5 + p2 * 4 - p3, e = p1 * 3 - p0 - p2 * 3 + p3; return (p1 * 2 + c * f + d * (f * f) + e * (f * f * f)) * 0.5 }
        func at(_ u: Float, _ v: Float) -> F3 { let p = along(v), x = l + (r - l) * u, squeeze = 1 - taper * clamp((p.x - a) / (far - a), 0, 1); return F3(mid + (x - mid) * squeeze, p.y + brow(x) * clamp(v * 5, 0, 1), p.x) }
        k.sheet(stuff, 40, 48, at)
        if let stitch { let c = Stuff(stitch, rough: 0.9); for j in 0..<Int((r - l) / 0.011) { let u = (Float(j) + 0.2) * 0.011 / (r - l), w = 0.0065 / (r - l), v: Float = 0.575, e: Float = 0.0028, up = F3(0, 0.0011, 0); if u + w < 1 { k.flat(c, [at(u, v) + up, at(u + w, v) + up, at(u + w, v + e) + up, at(u, v + e) + up]) } } }
    }

    // Instruments.
    func rim(_ f: Face, _ R: Float, _ s: Stuff = .black) { k.turned(s, f, [(R * 1.17, 0), (R * 1.17, 0.004), (R * 1.12, 0.0062), (R * 1.03, 0.0062), (R * 0.985, 0.0008)], sides: 40); for a in [45, 135, 225, 315] as [Float] { let q = a * .pi / 180; k.screw(f.moved(cos(q) * R * 1.20, sin(q) * R * 1.20), 0.0022) } }
    private func disc(_ m: Stuff, _ f: Face, _ R: Float, _ uv: CGRect) {
        var p = [f.o], t = [P2(Float(uv.midX), Float(uv.midY))], i: [Int] = []; let n = 40
        for j in 0...n { let a = Float(j) / Float(n) * 2 * .pi; p.append(f.at(cos(a) * R, sin(a) * R)); t.append(P2(Float(uv.midX) + cos(a) * Float(uv.width) / 2, Float(uv.midY) - sin(a) * Float(uv.height) / 2)); if j > 0 { i += [0, j, j + 1] } }
        k.add(m, p, p.map { _ in f.z }, t, i)
    }
    /// A round gauge. what: 0 speed, 1 horizon, 2 height, 3 heading, 4 climb, 5 power, 6 fuel, 7 load, 8 engine heat, 9 oil.
    func dial(_ what: Int, _ f: Face, _ R: Float, rim ringed: Stuff = .black) {
        let g = f.moved(0, 0, 0.0008); rim(f, R, ringed)
        if what == 1 || what == 3 { let n = slot(what == 1 ? .ball : .compass, 320, 320, .boeing); disc(.screen, g, R, Screens.place(n, slots[n])); return }
        let s = self.s, uv = faces[what] ?? press.place(100, 100, fine: 2.4) { i, _, _ in Builder.face(i, what, s) }; faces[what] = uv; disc(.print, g, R, uv); hands.append((what, f, R))
    }
    /// Where a hand points, in degrees clockwise from the top, for each kind of gauge.
    static func scale(_ s: Spec) -> (top: Double, step: Double) { let kt = s.vmax * 1.08 * 1.94384; return (kt, kt > 1600 ? 400 : kt > 700 ? 200 : kt > 330 ? 100 : kt > 150 ? 40 : 20) }
    @_optimize(none) static func face(_ i: Ink, _ what: Int, _ s: Spec) { // drawn 100 mm across, whatever its size
        let w = Ink.hex(0xeeeee8), g = Ink.hex(0x2fae4c), y = Ink.hex(0xf0c020), r = Ink.hex(0xe23828); i.fill(CGRect(x: -51, y: -51, width: 102, height: 102), Ink.hex(0x0b0c0d))
        func tick(_ a: Double, _ from: CGFloat, _ t: CGFloat, _ k: CGColor) { i.line([Ink.polar(0, 0, from, CGFloat(a)), Ink.polar(0, 0, 46, CGFloat(a))], k, t) }
        func figure(_ t: String, _ a: Double, _ R: CGFloat, _ size: CGFloat) { let p = Ink.polar(0, 0, R, CGFloat(a)); i.text(t, p.x, p.y, size, w) }
        func name(_ t: String, _ u: String = "", _ at: CGFloat = 16) { i.text(t, 0, at, 5.2, w); i.text(u, 0, at - 8, 4.2, Ink.hex(0xa8aaa6)) }
        func even(_ n: Int, _ label: (Int) -> String?) { for t in 0...n { let a = -135 + 270 * Double(t) / Double(n), l = label(t); tick(a, l == nil ? 40 : 37, l == nil ? 1 : 1.9, w); if let l { figure(l, a, 28, 8.4) } } }
        switch what {
        case 0:
            let (most, step) = scale(s); func deg(_ v: Double) -> Double { -135 + 270 * v / most }; let vs = s.vs * 1.94384, vm = s.vmax * 1.94384
            i.arc(0, 0, 44, CGFloat(deg(vs)), CGFloat(deg(vm * 0.82)), g, 3.4); i.arc(0, 0, 44, CGFloat(deg(vm * 0.82)), CGFloat(deg(vm)), y, 3.4); i.arc(0, 0, 48, CGFloat(deg(vs * 0.88)), CGFloat(deg(vs * 1.9)), w, 2.4)
            for n in 0...Int(most / step * 2) { let v = Double(n) * step / 2, big = n % 2 == 0; tick(deg(v), big ? 35 : 39, big ? 1.8 : 1, w); if big, deg(v) < 128 { figure(String(Int(v)), deg(v), 25, most > 1000 ? 6.2 : 7.6) } }
            tick(deg(vm), 33, 2.6, r); name("AIRSPEED", "KNOTS", -28)
        case 2:
            for t in 0..<50 { tick(Double(t) * 7.2, t % 5 == 0 ? 37 : 41, t % 5 == 0 ? 2 : 1, w) }; for t in 0..<10 { figure(String(t), Double(t) * 36, 28, 10) }; name("ALT", "100 FEET", 12)
        case 4:
            for t in -4...4 { let a = -90 + Double(t) * 35; tick(a, t % 2 == 0 ? 35 : 39, t == 0 ? 2.8 : 1.6, w); if t % 2 == 0 { figure(String(abs(t) * (s.id == "prop" ? 2 : 6) / 4), a, 27, 9.4) } }; i.text("UP", -30, 15, 4.6, w); i.text("DN", -30, -15, 4.6, w); i.text("CLIMB", 26, 3, 5, w); i.text("1000 FT / MIN", 25, -4, 3, Ink.hex(0xa8aaa6))
        case 5: even(10) { $0 % 2 == 0 ? String(s.id == "prop" ? $0 * 3 : $0 * 10) : nil }; i.arc(0, 0, 44, -27, 108, g, 3); tick(130, 34, 2.6, r); name(s.id == "prop" ? "RPM" : "THRUST", s.id == "prop" ? "x 100" : "PER CENT", -14)
        case 6: even(8) { [0: "E", 2: "¼", 4: "½", 6: "¾", 8: "F"][$0] }; i.arc(0, 0, 44, -135, -108, r, 3.6); name("FUEL", "", -16)
        case 7: even(12) { $0 % 3 == 0 ? String($0 - 3) : nil }; i.arc(0, 0, 44, -67, 70, g, 3); tick(125, 34, 2.6, r); name("G", "UNITS", -14)
        case 8: even(8) { $0 % 2 == 0 ? String($0) : nil }; i.arc(0, 0, 44, -60, 85, g, 3); tick(110, 34, 2.6, r); name("EGT", "°C x 100", -14)
        default: even(6) { $0 % 2 == 0 ? String($0 * 20) : nil }; i.arc(0, 0, 44, -45, 60, g, 3); tick(110, 34, 2.4, r); name("OIL", "PSI", -14)
        }
    }
    /// Reserves a live screen, or finds the one already showing the same.
    func slot(_ p: Screens.Page, _ w: CGFloat, _ h: CGFloat, _ style: Screens.Style) -> Int {
        if let n = slots.firstIndex(where: { $0.page == p }) { return n }; if slots.count < Screens.W / Screens.each { slots.append(Screens.Slot(page: p, w: min(w, 640), h: min(h, 512), style: style)); return slots.count - 1 }; return 0
    }
    /// A screen in its frame. keys: how many buttons along the left and right, top and bottom.
    func screen(_ p: Screens.Page, _ f: Face, _ w: Float, _ h: Float, _ style: Screens.Style, frame: Stuff = .black, wide: Float = 0.010, deep: Float = 0.006, corner: Float = 0.004, keys: (Int, Int) = (0, 0), key: Stuff = Stuff(0x3c4045, rough: 0.5)) {
        let px = min(640 / CGFloat(w), 512 / CGFloat(h)), n = slot(p, CGFloat(w) * px, CGFloat(h) * px, style); k.picture(.screen, f.moved(0, 0, 0.0012), w, h, Screens.place(n, slots[n])); k.rim(frame, f, w, h, wide: wide, deep, corner: corner, deep: deep - 0.001)
        let d = min(wide * 0.62, 0.0095), e = wide / 2
        for j in 0..<keys.0 { let y = (Float(j) + 0.5) / Float(keys.0) * h * 0.86 - h * 0.43; for q in [-1, 1] as [Float] { k.button(key, f.moved(q * (w / 2 + e), y, deep), d, min(d, h / Float(keys.0) * 0.6), 0.003) } }
        for j in 0..<keys.1 { let x = (Float(j) + 0.5) / Float(keys.1) * w * 0.86 - w * 0.43; for q in [-1, 1] as [Float] { k.button(key, f.moved(x, q * (h / 2 + e), deep), min(d, w / Float(keys.1) * 0.6), d, 0.003) } }
    }
    /// A small unit with a dark window and buttons, such as a radio.
    func radio(_ f: Face, _ w: Float, _ h: Float, _ name: String, window: String = "", keys: Int = 6, knobs: Int = 2, tone: Int = 0x1a1b1d) {
        let W = CGFloat(w * 1000), H = CGFloat(h * 1000), c = letters
        plate(f, w, h, thick: 0.006, fine: 2.6) { i, _, _ in
            i.fill(CGRect(x: -W / 2, y: -H / 2, width: W, height: H), Ink.hex(tone)); i.box(-W / 2 + 1, -H / 2 + 1, W - 2, H - 2, Ink.hex(0x3a3c40), 0.5); i.text(name, -W / 2 + 4, H / 2 - 4, 2.1, c, .left)
            if !window.isEmpty { i.fill(CGRect(x: -W * 0.28, y: -H * 0.02, width: W * 0.56, height: H * 0.34), Ink.hex(0x050607), round: 1); i.text(window, 0, H * 0.15, min(H * 0.16, W * 0.50 / (CGFloat(window.count) * 0.86)), Ink.hex(0xff9a30), font: "Menlo-Bold") }
        }
        let g = f.moved(0, 0, 0.006); for j in 0..<keys { k.button(Stuff(0x4a4d52, rough: 0.5), g.moved((Float(j) - Float(keys - 1) / 2) * w * 0.56 / Float(max(keys, 1)), -h * 0.27), w * 0.40 / Float(max(keys, 1)), h * 0.17, 0.0025) }
        if knobs > 0 { for q in knobs == 1 ? [Float(1)] : [-1, 1] { k.knob(.dark, g.moved(q * w * 0.39, -h * 0.08), min(h * 0.2, 0.0085), 0.013) } }
    }
    func lamp(_ what: Int, _ f: Face, _ w: Float = 0.016, _ h: Float = 0.007) { k.rim(.black, f, w, h, wide: 0.0016, 0.0022, corner: 0.001, deep: 0.0012); lamps.append((what, f.moved(0, 0, 0.0012), w, h)) } // 0 to 2 wheels, 3 stall, 4 fuel, 5 turbo, 6 autopilot
    /// Rows of round fuses, low on the panel.
    func fuses(_ x: Float, _ y: Float, _ across: Int, _ rows: Int = 2) {
        let w = Float(across) * 0.022 + 0.01, h = Float(rows) * 0.026 + 0.008, c = letters, f = on(x, y); plate(f, w, h, thick: 0.002, fine: 2.4) { i, W, H in i.fill(CGRect(x: -W / 2, y: -H / 2, width: W, height: H), Ink.hex(0x1c1e20)); for r in 0..<rows { for n in 0..<across { i.text(["FUEL", "NAV", "COM", "TRIM", "FLAP", "GEAR", "IGN", "LTS"][(n + r * 3) % 8], (CGFloat(n) - CGFloat(across - 1) / 2) * 22, H / 2 - 5 - CGFloat(r) * 26, 2.5, c) } } }
        for r in 0..<rows { for n in 0..<across { let g = f.moved((Float(n) - Float(across - 1) / 2) * 0.022, h / 2 - 0.018 - Float(r) * 0.026, 0.002); k.turned(.alloy, g, [(0.0060, 0), (0.0060, 0.002), (0.0048, 0.0026)], sides: 12); k.turned(.black, g, [(0.0042, 0), (0.0042, 0.006), (0, 0.006)], sides: 12) } }
    }
    /// A round nozzle for fresh air.
    func vent(_ x: Float, _ y: Float, _ R: Float = 0.026) { let f = on(x, y); k.turned(.black, f, [(R * 1.25, 0), (R * 1.25, 0.004), (R, 0.007), (R * 0.9, 0.001)], sides: 28); for n in -2...2 { let a = Float(n) * R * 0.34, h = sqrt(max(0, R * R * 0.8 - a * a)); k.tube(.dark, [f.at(-h, a, 0.004), f.at(h, a, 0.004)], 0.0022, sides: 6) } }
    /// A sheet of paper in a clip.
    func paper(_ x: Float, _ y: Float, _ title: String) {
        plate(on(x, y), 0.105, 0.150, thick: 0.002, fine: 2.6, side: Stuff(0xd8d6cc)) { i, _, _ in
            let k = Ink.hex(0x2a2c30); i.fill(CGRect(x: -53, y: -76, width: 106, height: 152), Ink.hex(0xcfcdc2)); i.text(title, 0, 60, 5, k, font: "HelveticaNeue-Bold"); i.line(-46, 54, 46, 54, k, 0.7)
            for (n, q) in [("FLAPS", "SET"), ("FUEL", "CHECKED"), ("TRIM", "SET"), ("CONTROLS", "FREE"), ("LIGHTS", "ON"), ("ALTIMETERS", "SET"), ("GEAR", "DOWN"), ("BRAKES", "CHECKED"), ("CABIN", "READY")].enumerated() { let y = 45 - CGFloat(n) * 12.5; i.text(q.0, -45, y, 3.6, k, .left); i.text(q.1, 45, y, 3.6, k, .right); var a = CGFloat(-10); while a < 14 { i.disc(a, y - 1.4, 0.4, k); a += 3 } }
        }
        k.pad(.steel, on(x, y + 0.074, 0.002), 0.036, 0.010, 0.004, corner: 0.002)
    }
    /// Three lamps for the wheels, and the lever beside them.
    func wheels(_ f: Face, lever: Bool = true) {
        for (j, q) in [(-0.013, 0), (0, 0.011), (0.013, 0)].enumerated() { lamp(j, f.moved(Float(q.0), Float(q.1)), 0.009, 0.007) }
        if lever, !s.gearFixed { let g = f.moved(0, -0.042); k.rim(.black, g, 0.008, 0.046, wide: 0.004, 0.003); var m = Moving(way: .gear(g.o)); m.shape.tube(.steel, [g.at(0, 0, 0.002), g.at(0, 0, 0.026)], 0.0028); let a = g.at(-0.007, 0, 0.032), b = g.at(0.007, 0, 0.032); m.shape.tube(Stuff(0xe8e8e2, rough: 0.35), [a, b], 0.012, sides: 18); moving.append(m) }
    }
    /// Rows of switches and knobs on a printed plate.
    func switches(_ f: Face, _ w: Float, _ l: Float, rows: Int, across: Int, seed: Int, tone: Int, names: [String], guarded: Bool = false, dense: CGFloat = 1.5) {
        if rows > 3 { // in two halves, which fit on the printed sheet better
            let n = (rows + 1) / 2, u = l * Float(n) / Float(rows), d = l - u
            switches(f.moved(0, l / 2 - u / 2), w, u, rows: n, across: across, seed: seed, tone: tone, names: names, guarded: guarded, dense: dense); switches(f.moved(0, d / 2 - l / 2), w, d, rows: rows - n, across: across, seed: seed + n, tone: tone, names: names, guarded: guarded, dense: dense); return
        }
        let W = CGFloat(w * 1000), L = CGFloat(l * 1000), c = letters, row = L / CGFloat(rows), col = W / CGFloat(across)
        plate(f, w, l, fine: dense, side: Stuff(tone)) { i, _, _ in
            i.fill(CGRect(x: -W / 2, y: -L / 2, width: W, height: L), Ink.hex(tone))
            for r in 0..<rows { let y = L / 2 - CGFloat(r) * row; i.box(-W / 2 + 2, y - row + 1.5, W - 4, row - 3, Ink.hex(0xc8cac4, 0.55), 0.45, round: 2); i.text(names[(r + seed) % names.count], 0, y - 5.5, min(3, row * 0.10), c); for n in 0..<across { i.text(["ON", "AUTO", "TEST", "NORM", "ARM", "HI"][(r * 3 + n * 5 + seed) % 6], -W / 2 + (CGFloat(n) + 0.5) * col, y - row * 0.30, min(2.2, row * 0.07), c); i.text("OFF", -W / 2 + (CGFloat(n) + 0.5) * col, y - row * 0.88, min(2.2, row * 0.07), c) } }
        }
        let g = f.moved(0, 0, 0.003); for r in 0..<rows { for n in 0..<across {
            let q = g.moved(-w / 2 + (Float(n) + 0.5) * w / Float(across), l / 2 - (Float(r) + 0.60) * l / Float(rows)), pick = (r * 7 + n * 3 + seed) % 9
            switch pick { case 0, 5: k.knob(.dark, q, min(0.0095, w / Float(across) * 0.32), 0.014, turn: Float(pick * 37 + n * 50)); case 7 where guarded: k.toggle(q, up: false); k.pad(Stuff(0xb01c14, rough: 0.4), q.moved(0, 0.004, 0.002), 0.012, 0.022, 0.012, corner: 0.002)
            case 3: k.button(Stuff(0x55585c), q, 0.012, 0.010); default: k.toggle(q, up: (pick + n) % 3 != 0) }
        } }
    }

    // Around the pilot.
    /// Side walls bulging outwards, the floor and the wall behind. l and r: where the sills are.
    func tub(_ l: Float, _ r: Float, sill: Float, _ wall: Stuff, floor: Stuff = Stuff(0x1c1d1f, rough: 0.95, kind: .cloth), back: Float = -0.85, front: Float = 1.25, bulge: Float = 0.05, behind: Float? = nil) {
        for (x, q) in [(l, Float(-1)), (r, 1)] { k.sheet(wall, 24, 12) { u, v in let z = back + (front - back) * u, n = 1 - self.narrow.taper * clamp((z - self.ahead) / (self.narrow.far - self.ahead), 0, 1); return F3((x + q * bulge * sin(v * .pi * 0.8)) * n, sill + (-0.98 - sill) * v, z) } }
        k.flat(floor, [F3(l - 0.03, -0.97, back), F3(r + 0.03, -0.97, back), F3(r + 0.03, -0.97, front), F3(l - 0.03, -0.97, front)]); k.flat(wall, [F3(l - 0.05, -0.98, back), F3(r + 0.05, -0.98, back), F3(r + 0.05, behind ?? sill, back), F3(l - 0.05, behind ?? sill, back)])
        k.flat(.black, [F3(l, -0.98, ahead + 0.12), F3(r, -0.98, ahead + 0.12), F3(r, top - 0.07, ahead + 0.12), F3(l, top - 0.07, ahead + 0.12)]) // nothing to see behind the panel
    }
    func sill(_ x: Float, _ y: Float, _ s: Stuff, wide: Float = 0.045, front: Float = 1.2, back: Float = -0.85, thick: Float = 0.6) { k.tube(s, stride(from: back, through: front, by: 0.07).map { let q = clamp(($0 - ahead) / (narrow.far - ahead), 0, 1); return F3(x * (1 - narrow.taper * q), y - 0.02 * q, $0) }, wide / 2, flat: thick, sides: 14) }
    /// A console beside the seat with switches on top.
    func console(_ x: Float, _ w: Float, top y: Float = -0.47, from a: Float = -0.35, to b: Float = 0.62, _ side: Stuff, seed: Int, tone: Int, names: [String], rows: Int = 8, across: Int = 4) {
        k.pad(side, Face(F3(x, -0.96, (a + b) / 2), x: F3(1, 0, 0), y: F3(0, 0, 1)), w, b - a, y + 0.96, corner: 0.012, bevel: 0.006); switches(Face(F3(x, y, (a + b) / 2), x: F3(1, 0, 0), y: F3(0, 0, 1)), w - 0.02, b - a - 0.02, rows: rows, across: across, seed: seed, tone: tone, names: names)
    }
    /// A seat with its cushions, side pads, belts and headrest.
    func seat(_ x: Float, _ s: Stuff, _ shell: Stuff = .dark, wide: Float = 0.46, back: Float = 0.16, high: Float = 0.06, arms: Bool = false, belts: Stuff = Stuff(0x5a5f52, rough: 0.95, kind: .cloth), ejects: Bool = false) {
        let b = Face(F3(x, -0.66, 0.03), x: F3(1, 0, 0), y: F3(0, 0.10, 1)); k.pad(shell, b.moved(0, 0, -0.16), wide + 0.04, 0.50, 0.14, corner: 0.05, bevel: 0.02); k.cushion(s, b.moved(0, 0, -0.03), wide, 0.50, 0.085, seams: 3)
        let t = Face(F3(x, -0.36, -0.29 - back * 0.3), x: F3(1, 0, 0), y: normalize(F3(0, 1, -0.20))); k.pad(shell, t.moved(0, 0.02, -0.10), wide + 0.03, 0.74, 0.09, corner: 0.07, bevel: 0.03); k.cushion(s, t.moved(0, 0, -0.02), wide * 0.94, 0.62, 0.075, seams: 3); k.cushion(s, t.moved(0, 0.36 + high, -0.02), wide * 0.55, 0.17, 0.07)
        for q in [-1, 1] as [Float] { // belts over the seat, with buckles
            let p = [b.at(q * wide * 0.44, -0.14, 0.03), b.at(q * wide * 0.36, -0.10, 0.062), b.at(q * 0.07, 0.02, 0.062), b.at(q * 0.02, 0.05, 0.060)]; k.tube(belts, p, 0.022, flat: 0.10, up: F3(0, 1, 0)); k.tube(belts, [t.at(q * 0.09, 0.32, 0.03), t.at(q * 0.085, 0.1, 0.066), t.at(q * 0.07, -0.16, 0.066)], 0.021, flat: 0.12, up: F3(0, 0, 1))
            if arms { let a = F3(x + q * (wide / 2 + 0.035), -0.44, -0.02); k.pad(s, Face(a, x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.055, 0.32, 0.035, corner: 0.022, bevel: 0.012) }
        }
        k.turned(.steel, b.moved(0, 0.05, 0.058), [(0.027, 0), (0.027, 0.010), (0.021, 0.014), (0, 0.014)], sides: 20)
        if ejects { let c = b.moved(0, 0.235, 0.05), y = Stuff(0xe8b010, rough: 0.5), n = 16; k.tube(y, (0...n).map { let a = Float($0) / Float(n) * .pi; return c.at(cos(a) * 0.045, 0.02, sin(a) * 0.055) }, 0.007) } // the handle nobody wants to need
    }
    /// A stick between the knees. style 0: plain, 1: a fighter's grip with buttons.
    func stick(_ x: Float = 0, style: Int = 0, at z: Float = 0.40, high: Float = -0.36, boot: Stuff = Stuff(0x1b1c1e, rough: 0.9, kind: .leather)) {
        var m = Moving(way: .stick(foot: -0.92)); let y = high; m.shape.tube(style == 0 ? .steel : .dark, [F3(x, -0.93, z + 0.02), F3(x, y - 0.26, z), F3(x, y - 0.12, z - 0.012)], style == 0 ? 0.011 : 0.016, sides: 14)
        let g = [F3(x, y - 0.13, z - 0.012), F3(x, y - 0.09, z - 0.016), F3(x, y - 0.045, z - 0.012), F3(x, y, z - 0.002), F3(x, y + 0.014, z + 0.004)]
        m.shape.tube(.rubber, g, style == 0 ? 0.017 : 0.021, flat: 1.25, up: F3(1, 0, 0), sides: 16, grow: { [1.12, 1, 1.06, 1.14, 0.7][Int(($0 * 4).rounded())] })
        if style == 1 { let h = Face(F3(x, y + 0.006, z - 0.004), x: F3(1, 0, 0), y: normalize(F3(0, 0.35, 1))); m.shape.pad(.rubber, h.moved(0, 0, -0.022), 0.050, 0.052, 0.030, corner: 0.014, bevel: 0.007); m.shape.button(Stuff(0xc02418, rough: 0.4), h.moved(-0.012, 0.012, 0.008), 0.011, 0.011, 0.006); m.shape.turned(.dark, h.moved(0.011, 0.011, 0.008), [(0.0075, 0), (0.0055, 0.006), (0.0075, 0.010), (0, 0.012)]); m.shape.turned(.dark, h.moved(0.0, -0.010, 0.008), [(0.007, 0), (0.005, 0.005), (0.0068, 0.009), (0, 0.010)]); m.shape.tube(.steel, [F3(x, y - 0.02, z + 0.020), F3(x, y - 0.040, z + 0.026), F3(x, y - 0.056, z + 0.018)], 0.005) }
        else { m.shape.button(Stuff(0xc02418, rough: 0.4), Face(F3(x, y + 0.014, z + 0.004), x: F3(1, 0, 0), y: F3(0, 0.2, 1)), 0.012, 0.012, 0.004) }
        moving.append(m); k.turned(boot, Face(F3(x, -0.96, z + 0.02), x: F3(1, 0, 0), y: F3(0, 0, 1)), [(0.075, 0), (0.070, 0.01), (0.055, 0.03), (0.050, 0.035), (0.036, 0.055), (0.032, 0.06), (0.017, 0.09)], sides: 24)
    }
    /// A small stick at the side, on an arm rest.
    func sideStick(_ x: Float, _ y: Float = -0.42, _ z: Float = 0.34, _ grip: Stuff = .rubber, rest: Stuff) {
        k.turned(.rubber, Face(F3(x, y - 0.075, z), x: F3(1, 0, 0), y: F3(0, 0, 1)), [(0.045, 0), (0.040, 0.012), (0.030, 0.016), (0.026, 0.028), (0.014, 0.034)], sides: 24); var m = Moving(way: .stick(foot: y - 0.06))
        m.shape.tube(grip, [F3(x, y - 0.055, z), F3(x, y - 0.02, z - 0.006), F3(x, y + 0.025, z - 0.004), F3(x, y + 0.055, z + 0.008), F3(x, y + 0.066, z + 0.014)], 0.019, flat: 1.2, up: F3(1, 0, 0), sides: 16, grow: { [0.8, 1.05, 1, 1.15, 0.8][Int(($0 * 4).rounded())] }); m.shape.button(Stuff(0xc02418, rough: 0.4), Face(F3(x - 0.008, y + 0.064, z + 0.008), x: F3(1, 0, 0), y: F3(0, 0.35, 1)), 0.011, 0.011, 0.006); moving.append(m)
        k.pad(rest, Face(F3(x, y - 0.075, z - 0.27), x: F3(1, 0, 0), y: F3(0, 0.04, 1)), 0.085, 0.28, 0.035, corner: 0.03, bevel: 0.014)
    }
    /// A control wheel on a column.
    func yoke(_ x: Float, _ y: Float = -0.385, _ z: Float = 0.52, _ tone: Stuff, column: Bool = true) {
        let hub = F3(x, y, z); var m = Moving(way: .yoke(hub)); m.shape.pad(tone, Face(F3(x, y, z + 0.012), y: F3(0, 1, 0.12)), 0.115, 0.066, 0.040, corner: 0.022, bevel: 0.010)
        for q in [-1, 1] as [Float] {
            let p = [F3(x + q * 0.045, y - 0.012, z), F3(x + q * 0.105, y - 0.022, z - 0.004), F3(x + q * 0.140, y + 0.004, z - 0.010), F3(x + q * 0.148, y + 0.050, z - 0.018), F3(x + q * 0.138, y + 0.098, z - 0.024), F3(x + q * 0.126, y + 0.112, z - 0.024)]
            m.shape.tube(tone, p, 0.0165, flat: 0.86, up: F3(0, 0, 1), sides: 14, grow: { [0.8, 0.85, 1, 1.12, 1.08, 0.7][Int(($0 * 5).rounded())] }); m.shape.button(q < 0 ? Stuff(0xb02018, rough: 0.4) : .dark, Face(F3(x + q * 0.130, y + 0.108, z - 0.042)), 0.013, 0.013, 0.005)
        }
        m.shape.pad(Stuff(0xd8d8d0, rough: 0.8), Face(F3(x, y + 0.004, z - 0.029), y: F3(0, 1, 0.12)), 0.066, 0.040, 0.002) // the card holder
        moving.append(m); if column { k.tube(tone, [F3(x, y - 0.02, z + 0.04), F3(x, -0.62, z + 0.05), F3(x, -0.96, z + 0.02)], 0.030, sides: 16, grow: { $0 < 0.3 ? 0.8 : 1 }) } else { k.tube(.steel, [F3(x, y, z + 0.02), F3(x, y, ahead + 0.05)], 0.011) }
    }
    /// Levers on a middle or side console. xs: where each stands.
    func throttle(_ xs: [Float], y: Float, z: Float, high: Float, _ knob: Stuff, wide: Float = 0.045, grip: Bool = false) {
        var m = Moving(way: .lever(F3(xs[0], y - 0.10, z)))
        for x in xs { m.shape.tube(.alloy, [F3(x, y - 0.10, z), F3(x, y + high, z)], 0.0085, flat: 0.45, up: F3(1, 0, 0)); if grip { m.shape.tube(knob, [F3(x, y + high - 0.02, z - 0.045), F3(x, y + high + 0.012, z - 0.012), F3(x, y + high + 0.012, z + 0.035), F3(x, y + high - 0.006, z + 0.06)], 0.021, flat: 1.1, sides: 16, grow: { [0.8, 1.05, 1.1, 0.7][Int(($0 * 3).rounded())] }) } else { m.shape.tube(knob, [F3(x - wide / 2, y + high, z), F3(x - wide / 2 + 0.006, y + high, z), F3(x + wide / 2 - 0.006, y + high, z), F3(x + wide / 2, y + high, z)], 0.0145, sides: 18, grow: { $0 < 0.1 || $0 > 0.9 ? 0.8 : 1 }) } }
        moving.append(m); for x in xs { k.pad(.rubber, Face(F3(x, y, z), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.014, 0.17, 0.0025) }
    }
    /// A bar along the edge of a window, with its black seal.
    func post(_ line: [F3], _ s: Stuff, _ r: Float, flat: Float = 0.6, up: F3 = F3(0, 0, 1), closed: Bool = false) { k.tube(s, line, r, flat: flat, up: up, sides: 14, closed: closed); k.tube(.rubber, line.map { $0 + F3(0, 0, r * 0.35) }, r * 1.10, flat: flat * 0.7, up: up, sides: 14, closed: closed) }
    func arch(_ w: Float, _ h: Float, base: Float, z: Float, lean: Float, _ s: Stuff, _ r: Float, mid: Float = 0, power: Float = 2) { let n = 32; post((0...n).map { let a = Float($0) / Float(n) * .pi, c = cos(a), q = sin(a); return F3(mid + (c < 0 ? -1 : 1) * powf(abs(c), 2 / power) * w, base + powf(q, 2 / power) * h, z - q * lean) }, s, r) }
    /// The glass that figures are thrown onto, and the box below it.
    func thrower(_ x: Float = 0, w: Float = 0.15, z: Float = 0.80, high: Float = 0.05, _ s: Stuff = .black) {
        let y = top + 0.02; k.pad(s, Face(F3(x, y, z + 0.06), x: F3(1, 0, 0), y: F3(0, 0, 1)), w * 1.12, 0.17, 0.028, corner: 0.012, bevel: 0.006); k.turned(Stuff(0x0a1420, rough: 0.06), Face(F3(x, y + 0.028, z + 0.05), x: F3(1, 0, 0), y: F3(0, 0, 1)), [(w * 0.42, 0.001), (w * 0.36, 0.005), (0, 0.007)], sides: 30)
        for q in [-1, 1] as [Float] { k.tube(s, [F3(x + q * w * 0.54, y + 0.018, z + 0.01), F3(x + q * w * 0.53, y + 0.10, z + 0.04), F3(x + q * w * 0.48, high, z + 0.09)], 0.0042, flat: 1.8, up: F3(1, 0, 0)) }; k.tube(s, [F3(x - w * 0.48, high, z + 0.09), F3(x + w * 0.48, high, z + 0.09)], 0.0024)
    }
}
