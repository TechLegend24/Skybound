// What fills a cabin out: trim, pockets, handles, wiring, placards and the things pilots leave lying about.
import CoreGraphics
import simd

extension Builder {
    /// A place on a side wall made by `tub`, facing inwards. q: -1 for the left wall, 1 for the right.
    func wall(_ edge: Float, _ q: Float, _ y: Float, _ z: Float, sill: Float, bulge: Float = 0.05, _ off: Float = 0.004) -> Face {
        let v = clamp((sill - y) / (0.98 + sill), 0, 1), f = Face(F3(edge + q * bulge * sin(v * .pi * 0.8), y, z), x: F3(0, 0, -q), y: F3(0, 1, 0)); return f.moved(0, 0, off)
    }
    private func words(_ f: Face, _ w: Float, _ h: Float, _ lines: [String], ink: Int, back: Int, edge: Int? = nil) {
        plate(f, w, h, thick: 0.0012, corner: 0.002, fine: 3, side: Stuff(back)) { i, W, H in
            i.fill(CGRect(x: -W, y: -H, width: W * 2, height: H * 2), Ink.hex(back)); if let edge { i.box(-W / 2 + 1.2, -H / 2 + 1.2, W - 2.4, H - 2.4, Ink.hex(edge), 0.7, round: 1.5) }
            let row = (H - 4) / CGFloat(lines.count), size = min(row * 0.62, W * 1.02 / CGFloat(lines.map(\.count).max() ?? 1)); for (n, t) in lines.enumerated() { i.text(t, 0, H / 2 - 2 - (CGFloat(n) + 0.5) * row, size, Ink.hex(ink), font: "HelveticaNeue-Bold") }
        }
    }
    /// Yellow and black stripes round something that must not be pulled by mistake.
    private func hazard(_ f: Face, _ w: Float, _ h: Float) {
        plate(f, w, h, thick: 0.002, fine: 2.4, side: .black) { i, W, H in i.fill(CGRect(x: -W, y: -H, width: W * 2, height: H * 2), Ink.hex(0xd9a514)); var x = -W; while x < W { i.shape([CGPoint(x: x, y: -H), CGPoint(x: x + 5, y: -H), CGPoint(x: x + 5 + H * 2, y: H), CGPoint(x: x + H * 2, y: H)], Ink.hex(0x141414)); x += 11 } }
    }
    private func grille(_ f: Face, _ R: Float) { k.turned(.black, f, [(R * 1.12, 0), (R * 1.12, 0.004), (R, 0.0055), (R * 0.98, 0.003), (0, 0.003)], sides: 32); for r in 1...3 { let n = r * 7; for j in 0..<n { let a = Float(j) / Float(n) * 2 * .pi, d = R * 0.29 * Float(r); k.turned(Stuff(0x050506), f.moved(cos(a) * d, sin(a) * d, 0.0032), [(0.0022, 0), (0, 0.0002)], sides: 6) } } }
    /// A pouch with charts standing in it.
    private func pocket(_ f: Face, _ w: Float, _ h: Float, _ s: Stuff) {
        for (n, c) in [0xd8d4c4, 0x9fb4c4, 0xe4e2da].enumerated() { let q = Float(n); k.pad(Stuff(c, rough: 0.85), f.moved(-w * 0.18 + q * w * 0.17, h * (0.26 + q * 0.05), 0.006 + q * 0.004), w * 0.52, h * 0.95, 0.0025, corner: 0.002) }
        k.cushion(s, f.moved(0, -h * 0.10, 0.014), w, h * 0.80, 0.016); k.tube(.rubber, [f.at(-w / 2, h * 0.30, 0.026), f.at(0, h * 0.28, 0.032), f.at(w / 2, h * 0.30, 0.026)], 0.004)
    }
    private func handle(_ f: Face, _ w: Float, _ s: Stuff, out: Float = 0.045) { k.tube(s, [f.at(-w / 2, 0), f.at(-w / 2 + 0.012, 0, out), f.at(0, 0, out * 1.1), f.at(w / 2 - 0.012, 0, out), f.at(w / 2, 0)], 0.009, flat: 1.3, up: f.y, sides: 12); for q in [-1, 1] as [Float] { k.turned(.dark, f.moved(q * w / 2, 0), [(0.016, 0), (0.016, 0.004), (0, 0.005)]) } }
    /// Cables in a bundle, held by clips.
    private func loom(_ line: [F3], _ r: Float = 0.006, _ n: Int = 3) {
        for j in 0..<n { let d = F3(0, Float(j) * r * 1.7, 0); k.tube([Stuff(0x1a1a1a, rough: 0.8), Stuff(0xb8b4a4, rough: 0.8), Stuff(0x5a2a1c, rough: 0.8)][j % 3], line.map { $0 + d }, r * 0.85, sides: 8) }
        for p in line.dropFirst().dropLast() { k.pad(.alloy, Face(p + F3(0, Float(n - 1) * r * 0.85, 0), x: F3(0, 0, p.x < 0 ? 1 : -1), y: F3(0, 1, 0)), 0.012, Float(n) * r * 2 + 0.006, r * 1.2, corner: 0.002) }
    }
    /// A mask and hose, coiled from the console to the seat.
    private func hose(_ a: F3, _ b: F3, _ s: Stuff, _ r: Float = 0.013) { let n = 44; k.tube(s, (0...n).map { let t = Float($0) / Float(n); return a + (b - a) * t + F3(0, -0.11 * sin(t * .pi), 0) }, r, sides: 12, grow: { 1 + 0.13 * sin($0 * 210) }); k.turned(.alloy, Face(a, x: F3(1, 0, 0), y: F3(0, 0, 1)), [(r * 1.7, -0.01), (r * 1.7, 0.012), (0, 0.012)]) }
    private func bottle(_ p: F3, _ s: Stuff) { k.turned(s, Face(p, x: F3(1, 0, 0), y: F3(0, 0, 1)), [(0.036, 0), (0.040, 0.006), (0.040, 0.19), (0.030, 0.215), (0.013, 0.225), (0.013, 0.24), (0, 0.24)], sides: 24); k.pad(.black, Face(p + F3(0, 0.245, 0.015), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.022, 0.075, 0.016, corner: 0.005); k.turned(.steel, Face(p + F3(0, 0.10, 0), x: F3(1, 0, 0), y: F3(0, 0, 1)), [(0.0415, 0), (0.0415, 0.016)], sides: 24) }
    private func cup(_ p: F3) { let f = Face(p, x: F3(1, 0, 0), y: F3(0, 0, 1)); k.turned(Stuff(0xe8e4da, rough: 0.6), f, [(0.027, 0), (0.036, 0.088), (0.038, 0.090), (0.036, 0.093)], sides: 26); k.turned(Stuff(0x8a5a34, rough: 0.8), f, [(0.0325, 0.028), (0.0355, 0.066)], sides: 26); k.turned(.black, f, [(0.039, 0.090), (0.039, 0.096), (0.033, 0.101), (0, 0.101)], sides: 26) }
    private func headset(_ p: F3, _ turn: Float = 0.4) { // lying on its side
        func at(_ a: Float, _ r: Float, _ h: Float) -> F3 { p + F3(cos(a + turn) * r, h, sin(a + turn) * r) }
        k.tube(.dark, (0...16).map { at(Float($0) / 16 * .pi, 0.082, 0.032) }, 0.008, flat: 0.5, up: F3(0, 1, 0), sides: 10)
        for a in [0, Float.pi] { let c = at(a, 0.082, 0.032), way = normalize(F3(cos(a + turn), 0, sin(a + turn))); let f = Face(c - way * 0.012, x: F3(0, 1, 0), y: normalize(cross(way, F3(0, 1, 0)))); k.turned(.rubber, f, [(0.034, -0.012), (0.036, 0), (0.034, 0.014), (0, 0.016)], sides: 22); k.turned(.dark, f, [(0.030, -0.030), (0.034, -0.012)], sides: 22) }
        k.tube(.black, [at(0, 0.09, 0.03), at(-0.5, 0.10, 0.02), at(-1.0, 0.09, 0.012)], 0.003); k.turned(.rubber, Face(at(-1.0, 0.09, 0.012)), [(0.009, -0.008), (0.009, 0.008), (0, 0.010)])
    }
    /// A compass in fluid, hung from the top of the windscreen.
    private func compass(_ p: F3) {
        k.pad(.black, Face(p), 0.062, 0.052, 0.040, corner: 0.012, bevel: 0.004)
        plate(Face(p + F3(0, 0, -0.022)), 0.048, 0.024, thick: 0.002, corner: 0.004, fine: 3.4) { i, W, H in
            i.fill(CGRect(x: -W, y: -H, width: W * 2, height: H * 2), Ink.hex(0x0c0d0e)); for (n, t) in ["24", "W", "30"].enumerated() { i.text(t, CGFloat(n - 1) * 15, 2, 6, Ink.hex(0xf0ece0)) }; for n in -6...6 { i.line(CGFloat(n) * 3.7, -9, CGFloat(n) * 3.7, n % 2 == 0 ? -4.5 : -6.5, Ink.hex(0xf0ece0), 0.5) }; i.line(0, -11, 0, 11, Ink.hex(0xd04020), 0.7)
        }
    }
    /// Knobs for lights and air along the bottom of the panel.
    private func dimmers(_ x: Float, _ y: Float, _ names: [String], tone: Int, step: Float = 0.052) {
        let w = Float(names.count) * step + 0.012, f = on(x, y, 0.0005), c = letters
        plate(f, w, 0.056, thick: 0.002, fine: 2.4, side: Stuff(tone)) { i, W, H in i.fill(CGRect(x: -W, y: -H, width: W * 2, height: H * 2), Ink.hex(tone)); i.box(-W / 2 + 2, -H / 2 + 2, W - 4, H - 4, Ink.hex(0xc8cac4, 0.45), 0.45, round: 2)
            for (n, t) in names.enumerated() { let cx = (CGFloat(n) - CGFloat(names.count - 1) / 2) * CGFloat(step) * 1000; i.text(t, cx, 19, min(3.4, CGFloat(step) * 1500 / CGFloat(max(t.count, 1))), c); for a in stride(from: CGFloat(-130), through: 130, by: 26) { let p = Ink.polar(cx, -5, 13.5, a), q = Ink.polar(cx, -5, 15.5, a); i.line([p, q], c, 0.5) } } }
        for n in names.indices { k.knob(.dark, f.moved((Float(n) - Float(names.count - 1) / 2) * step, -0.005, 0.002), 0.0105, 0.014, turn: Float(n * 53 % 200) - 100) }
    }
    /// The two big caution lights on the front of the cover, where they cannot be missed.
    private func cautions(_ x: Float, _ q: Float) { let f = Face(F3(x, top + 0.013, ahead - 0.078), y: F3(0, 1, 0.10)); words(f.moved(-0.021 * q, 0), 0.036, 0.018, ["MASTER", "WARNING"], ink: 0xff8a70, back: 0x3a0d0a, edge: 0x111111); words(f.moved(0.021 * q, 0), 0.036, 0.018, ["MASTER", "CAUTION"], ink: 0xffc060, back: 0x3a2608, edge: 0x111111) }

    // ---- the kinds of cabin ----
    /// A small aircraft: soft panels with stitching, arm rests, pockets.
    func dress(small l: Float, _ r: Float, sill y: Float, _ skin: Stuff, _ soft: Stuff, front: Float, stitched: Int) {
        for (x, q) in [(l, Float(-1)), (r, 1)] {
            func w(_ h: Float, _ z: Float, _ off: Float = 0.004) -> Face { wall(x, q, h, z, sill: y, off) }
            k.cushion(soft, w(y - 0.115, 0.16), 0.86, 0.13, 0.020); let c = Stuff(stitched, rough: 0.9); for j in 0..<62 { let f = w(y - 0.170, -0.26 + Float(j) * 0.0135, 0.016); k.pad(c, f, 0.0075, 0.0016, 0.001) }
            pocket(w(-0.60, 0.34), 0.30, 0.17, soft); grille(w(-0.56, 0.02), 0.052)
            k.pad(soft, Face(F3(x - q * 0.022, -0.415, 0.06), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.075, 0.42, 0.045, corner: 0.030, bevel: 0.014)
            handle(w(y - 0.10, 0.42, 0.022), 0.15, .alloy); k.pad(.alloy, w(-0.80, 0.18), 1.1, 0.012, 0.003, corner: 0.002)
        }
        bottle(F3(l + 0.10, -0.96, -0.42), Stuff(0xb01a14, rough: 0.35)); headset(F3(r - 0.13, -0.965, 0.30))
    }
    /// A fighter: ribs, bundles of cable, latches and warnings.
    func dress(jet half: Float, sill y: Float, _ metal: Stuff, mirrors: Bool, tone: Int, stripes: Bool = true) {
        for q in [-1, 1] as [Float] {
            func w(_ h: Float, _ z: Float, _ off: Float = 0.002) -> Face { wall(q * half, q, h, z, sill: y, off) }
            for z in [-0.22, 0.10, 0.42, 0.70] as [Float] { k.tube(metal, stride(from: Float(0.02), through: 0.30, by: 0.04).map { w(y - $0, z, 0.004).o }, 0.011, flat: 0.55, up: F3(0, 0, 1), sides: 10); for h in [0.05, 0.13, 0.21] as [Float] { k.screw(w(y - h, z + 0.022, 0.001), 0.0036) } }
            loom([w(y - 0.085, 0.76, 0.010).o, w(y - 0.090, 0.56, 0.012).o, w(y - 0.100, 0.26, 0.012).o, w(y - 0.090, -0.06, 0.012).o, w(y - 0.120, -0.50, 0.010).o]); loom([w(y - 0.200, 0.74, 0.010).o, w(y - 0.205, 0.30, 0.010).o, w(y - 0.215, -0.50, 0.010).o], 0.004, 2)
            for z in [-0.06, 0.26, 0.58] as [Float] { k.pad(.alloy, Face(F3(q * (half - 0.012), y + 0.012, z), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.022, 0.052, 0.014, corner: 0.004) } // the canopy's latches
            // A small lamp on a bent arm.
            let a = w(y - 0.03, 0.50, 0.012).o; k.tube(.dark, [a, a + F3(-q * 0.03, 0.02, -0.015), a + F3(-q * 0.045, 0.005, -0.05)], 0.0045); k.turned(.dark, Face(a + F3(-q * 0.045, 0.004, -0.055), x: F3(1, 0, 0), y: F3(0, 0.6, 1)), [(0.012, -0.018), (0.014, 0.012), (0.010, 0.012)], sides: 16)
            if mirrors { let c = F3(q * half * 0.80, 0.175, 0.72); k.pad(.dark, Face(c, x: normalize(F3(1, 0, q * 0.35))), 0.105, 0.050, 0.014, corner: 0.014, bevel: 0.004); k.pad(Stuff(0.75, 0.78, 0.82, rough: 0.05, metal: 1), Face(c + F3(-q * 0.002, 0, -0.009), x: normalize(F3(1, 0, q * 0.35))), 0.092, 0.038, 0.002, corner: 0.010) }
        }
        let g = wall(-half, -1, y - 0.055, 0.34, sill: y, 0.012); hazard(g, 0.150, 0.046); handle(g.moved(0, 0, 0.002), 0.10, Stuff(0xe0b018, rough: 0.45), out: 0.034); words(g.moved(0, -0.036), 0.12, 0.014, ["CANOPY JETTISON"], ink: 0xf0f0ea, back: tone)
        if stripes { words(wall(half, 1, y - 0.055, 0.34, sill: y, 0.012), 0.140, 0.044, ["WARNING", "SEAT ARMED IN FLIGHT", "PULL HANDLE TO EJECT"], ink: 0xf4f0e4, back: 0x8c1812, edge: 0xf4f0e4) }
        hose(F3(half - 0.075, -0.465, -0.20), F3(0.13, -0.42, -0.16), Stuff(0x3c4238, rough: 0.85)); words(on(-half * 0.62, -0.545), 0.09, 0.030, ["MAX 7.5 G", "NO SPINS"], ink: 0xf0f0ea, back: 0x2a1010, edge: 0xc04030); words(on(half * 0.62, -0.545), 0.09, 0.030, ["CHECK FUEL", "BEFORE FLIGHT"], ink: 0x202020, back: 0xc8a028)
        dimmers(-half * 0.56, -0.420, ["INST", "FLOOD"], tone: tone); dimmers(half * 0.56, -0.420, ["CABIN", "DEFOG"], tone: tone)
    }
    /// Ours from the future: soft light and smooth covers.
    func dress(future half: Float, sill y: Float, _ line: Stuff, _ trim: Stuff, _ soft: Stuff) {
        for q in [-1, 1] as [Float] {
            func w(_ h: Float, _ z: Float, _ off: Float = 0.004) -> Face { wall(q * half, q, h, z, sill: y, bulge: 0.09, off) }
            k.cushion(soft, w(y - 0.17, 0.10), 1.00, 0.15, 0.024); k.tube(line, stride(from: Float(-0.42), through: 0.62, by: 0.08).map { w(y - 0.262, $0, 0.010).o }, 0.0028); for j in 0..<5 { k.pad(trim, w(-0.62, 0.42 - Float(j) * 0.17), 0.13, 0.10, 0.006, corner: 0.02, bevel: 0.003); k.tube(line, [w(-0.62, 0.38 - Float(j) * 0.17, 0.012).o, w(-0.62, 0.46 - Float(j) * 0.17, 0.012).o], 0.0016) }
            grille(Face(F3(q * (half - 0.08), -0.488, 0.60), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.030)
        }
        for q in [-1, 1] as [Float] { k.tube(line, [F3(q * 0.16, -0.955, 0.75), F3(q * 0.16, -0.955, -0.4)], 0.0035) }
    }
    /// An airliner's flight deck. mid: the middle of the cabin.
    func dress(deck mid: Float, tone: Int, dark: Int, print: Int, sideSticks: Bool) {
        let l = mid - 1.13, r = mid + 1.13, body = Stuff(tone, rough: 0.7), deep = Stuff(dark, rough: 0.6), names = ["PANEL", "FLOOD", "MAP", "SHOULDER", "FOOT AIR"]
        for (x, q) in [(Float(0), Float(1)), (mid * 2, -1)] {
            dimmers(x - q * 0.02, -0.455, q > 0 ? names : names.reversed(), tone: dark); words(on(x + q * 0.165, -0.452), 0.080, 0.050, ["N \(["a320": "320", "b738": "737", "b744": "747", "b789": "787", "conc": "204"][s.key] ?? "100") SB", "SELCAL AB-CD"], ink: 0x18191a, back: 0xd8d4c6, edge: 0x4a4a46); k.pad(deep, on(x, -0.555), 0.50, 0.075, 0.012, corner: 0.02, bevel: 0.005); cautions(x + q * 0.060, q) // the padded edge by the knees
            // On the ledge by the window: a mask in its box, a lamp for reading, somewhere for a cup.
            let e = q > 0 ? l : r, side = F3(e + q * 0.11, -0.498, 0), top = Face(side, x: F3(1, 0, 0), y: F3(0, 0, 1))
            k.pad(deep, top.moved(0, 0.56), 0.17, 0.24, 0.020, corner: 0.012, bevel: 0.004); words(top.moved(0, 0.60, 0.020), 0.13, 0.055, ["OXYGEN MASK", "PRESS TO TEST"], ink: 0xf4f0e8, back: 0x9a1c14, edge: 0xf4f0e8); k.button(Stuff(0xb02018, rough: 0.4), top.moved(-0.03, 0.515, 0.020), 0.030, 0.024, 0.008); k.button(.dark, top.moved(0.03, 0.515, 0.020), 0.030, 0.024, 0.008)
            k.turned(.black, top.moved(q * 0.030, 0.36), [(0.050, 0), (0.050, 0.006), (0.040, 0.008), (0.038, -0.030)], sides: 28); if q > 0 { cup(F3(side.x + q * 0.030, -0.515, 0.36)) } else { k.pad(Stuff(0x20242a, rough: 0.35), top.moved(0, 0.20, 0.002), 0.17, 0.25, 0.010, corner: 0.012); k.pad(Stuff(0x0a1018, rough: 0.08), top.moved(0, 0.20, 0.012), 0.150, 0.215, 0.0015, corner: 0.004) }
            switches(top.moved(0, sideSticks ? 0.02 : 0.10), 0.16, 0.16, rows: 2, across: 3, seed: q > 0 ? 3 : 8, tone: dark, names: ["WIPER", "WINDOW HEAT"])
            // Below the sill: a panel with its handle, a pocket with charts, and a grille.
            func w(_ h: Float, _ z: Float, _ off: Float = 0.004) -> Face { wall(e, -q, h, z, sill: -0.21, off) }
            k.pad(deep, w(-0.33, 0.24), 0.80, 0.115, 0.010, corner: 0.03, bevel: 0.004); pocket(w(-0.345, 0.30, 0.012), 0.26, 0.10, deep); grille(w(-0.335, 0.04, 0.014), 0.040); handle(w(-0.300, 0.55, 0.006), 0.13, .alloy)
            // The crank that slides the window, the grip on the post, and the shade rolled up above.
            let c = F3(e + q * 0.055, -0.175, 0.20); k.turned(.dark, Face(c, x: F3(0, 0, q), y: F3(0, 1, 0)), [(0.024, -0.006), (0.024, 0.012), (0.014, 0.018), (0, 0.018)]); k.tube(.alloy, [c + F3(q * 0.016, 0, 0), c + F3(q * 0.022, 0.012, -0.075)], 0.007); k.turned(.black, Face(c + F3(q * 0.022, 0.012, -0.075), x: F3(0, 0, q), y: F3(0, 1, 0)), [(0.012, 0), (0.014, 0.03), (0, 0.036)])
            k.tube(.black, [F3(e + q * 0.105, 0.05, 0.505), F3(e + q * 0.150, 0.07, 0.470), F3(e + q * 0.170, 0.19, 0.440), F3(e + q * 0.140, 0.22, 0.455)], 0.011, sides: 12)
            k.tube(Stuff(0x2c2e30, rough: 0.9, kind: .cloth), [F3(e + q * 0.165, 0.375, 0.36), F3(e + q * 0.165, 0.375, -0.04)], 0.020, sides: 16); k.tube(.alloy, [F3(e + q * 0.165, 0.350, 0.37), F3(e + q * 0.165, 0.350, -0.05)], 0.004)
            k.pad(body, Face(F3(x, 0.385, 0.66), x: F3(1, 0, 0), y: F3(0, 0.35, -1)), 0.36, 0.13, 0.010, corner: 0.03, bevel: 0.004) // sun visor
            let v = F3(e + q * 0.36, 0.415, 0.30), n = Face(v, x: F3(1, 0, 0), y: F3(0, 0, -1)); k.turned(.dark, n, [(0.030, 0), (0.030, 0.012), (0.022, 0.026), (0.016, 0.026)], sides: 24); k.turned(.black, n.moved(0, 0.16), [(0.028, 0), (0.028, 0.006), (0.018, 0.012), (0, 0.004)], sides: 24)
        }
        compass(F3(mid, 0.335, 0.835)); headset(F3(l + 0.115, -0.500, -0.20)); headset(F3(mid + 0.10, -0.495, -0.20), 1.2)
        // A sleeve round the levers, with marks beside them, and the speedbrake on the captain's side.
        let q = Face(F3(mid, -0.498, 0.36), x: F3(1, 0, 0), y: F3(0, 0, 1)); plate(q, 0.40, 0.22, thick: 0.0015, fine: 2.2, side: deep) { i, W, H in
            let k = Ink.hex(print); i.fill(CGRect(x: -W, y: -H, width: W * 2, height: H * 2), Ink.hex(dark)); i.box(-W / 2 + 3, -H / 2 + 3, W - 6, H - 6, Ink.hex(print, 0.5), 0.6, round: 4)
            for (n, t) in ["UP", "1", "5", "15", "30", "40"].enumerated() { let y = 82 - CGFloat(n) * 32; i.text(t, 174, y, 6, k); i.line(160, y, 166, y, k, 0.8) }; i.text("FLAP", 150, 98, 5, k); for (n, t) in ["DOWN", "ARMED", "FLIGHT", "UP"].enumerated() { let y = 74 - CGFloat(n) * 48; i.text(t, -174, y, 4.6, k); i.line(-160, y, -154, y, k, 0.8) }; i.text("SPEED BRAKE", -146, 98, 4.6, k); i.text("IDLE", 0, -98, 5, k); i.text("TAKE-OFF", 0, 99, 5, k)
        }
        k.pad(.rubber, q.moved(-0.140, 0, 0.0015), 0.012, 0.18, 0.002); k.tube(.alloy, [F3(mid - 0.140, -0.53, 0.42), F3(mid - 0.140, -0.425, 0.425)], 0.006); k.pad(Stuff(0xd8d4c8, rough: 0.4), Face(F3(mid - 0.140, -0.42, 0.41)), 0.040, 0.018, 0.026, corner: 0.007)
        // The wall behind, with its door, fuses and a folded seat.
        let b = Face(F3(mid, -0.20, -0.835), x: F3(-1, 0, 0), y: F3(0, 1, 0)); k.rim(deep, b, 0.62, 1.40, wide: 0.05, 0.02, corner: 0.05); k.pad(body, b, 0.60, 1.38, 0.012, corner: 0.04); k.turned(.steel, b.moved(0.24, -0.04, 0.012), [(0.022, 0), (0.020, 0.03), (0.026, 0.045), (0, 0.055)]); for s in [-1, 1] as [Float] { switches(b.moved(s * 0.62, 0.14, 0.01), 0.40, 0.55, rows: 6, across: 9, seed: s > 0 ? 2 : 6, tone: dark, names: Builder.lineNames, dense: 1.0) }
    }
}
