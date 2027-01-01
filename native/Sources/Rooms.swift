// The cockpit of each aircraft. Real ones follow the layout of the real thing, simplified; ours have layouts of their own.
import CoreGraphics
import Foundation
import simd

extension Builder {
    static let fightNames = ["FUEL", "LIGHTS", "ECM", "OXYGEN", "RADAR", "ANTI ICE", "SENSORS", "GEN"], lineNames = ["HYD", "ELEC", "FUEL", "AIR COND", "ANTI ICE", "FIRE", "SIGNS", "ENG START"], smallNames = ["LIGHTS", "FUEL PUMP", "AVIONICS", "PITOT HEAT"]

    static func room(_ s: Spec) -> Builder {
        let b = Builder(s)
        switch s.key {
        case "prop": b.sport()
        case "extra": b.extra()
        case "sr22": b.cirrus()
        case "jet": b.fighter(); b.dress(jet: 0.45, sill: -0.185, Stuff(0x43484c, rough: 0.55), mirrors: true, tone: 0x25282b); return b
        case "f18", "f15": b.hornet()
        case "f22": b.raptor()
        case "a320", "a388": b.airbus()
        case "b738": b.boeing()
        case "b789", "b77w": b.dreamliner()
        case "airliner": b.liner()
        case "sr71": b.blackbird()
        case "c172": b.skyhawk(); return b
        case "spit", "p51": b.spitfire(); return b
        case "f16": b.falcon(); return b
        case "b744": b.jumbo(); return b
        case "conc": b.concorde(); return b
        case "endless": b.infinity()
        case "hyper": b.hypersonic()
        default: if s.id == "prop" { b.sport() } else if s.id == "airliner" { b.liner() } else if s.long { b.hypersonic() } else { b.fighter() }
        }
        switch s.key { // and what fills it out
        case "prop": b.dress(small: -0.44, 0.44, sill: -0.175, Stuff(0x3f4446, rough: 0.7), Stuff(0x4a2c1a, rough: 0.55, kind: .leather), front: 0.7, stitched: 0xc8a878)
        case "sr22": b.dress(small: 0.29 - 0.62, 0.29 + 0.62, sill: -0.20, Stuff(0xc9c3b6, rough: 0.75, kind: .cloth), Stuff(0x5a4a3a, rough: 0.55, kind: .leather), front: 0.7, stitched: 0xe0d4bc)
        case "f15": b.dress(jet: 0.47, sill: -0.185, Stuff(0x566064, rough: 0.55), mirrors: true, tone: 0x343a3d)
        case "f18": b.dress(jet: 0.45, sill: -0.185, Stuff(0x5c6365, rough: 0.55), mirrors: true, tone: 0x3a3f41)
        case "f22": b.dress(jet: 0.47, sill: -0.185, Stuff(0x484d50, rough: 0.55), mirrors: false, tone: 0x2a2d30)
        case "sr71": b.dress(jet: 0.41, sill: -0.185, Stuff(0x3d4244, rough: 0.55), mirrors: false, tone: 0x24272a)
        case "a388": b.dress(deck: 0.55, tone: 0x74838f, dark: 0x4c5a66, print: 0xf0f0ea, sideSticks: true)
        case "a320": b.dress(deck: 0.53, tone: 0x74838f, dark: 0x4c5a66, print: 0xf0f0ea, sideSticks: true)
        case "b738": b.dress(deck: 0.53, tone: 0x8d8575, dark: 0x574f44, print: 0xf4f0e4, sideSticks: false)
        case "b77w": b.dress(deck: 0.55, tone: 0x8a8478, dark: 0x504a40, print: 0xf4f0e4, sideSticks: false)
        case "b789": b.dress(deck: 0.55, tone: 0x6d7072, dark: 0x3a3d40, print: 0xf0f0ea, sideSticks: false)
        case "airliner": b.dress(deck: 0.53, tone: 0x8c9294, dark: 0x4a5054, print: 0xf0f0ea, sideSticks: false)
        case "extra": break // its steel frame is the whole point
        case "endless": b.dress(future: 0.47, sill: -0.185, Stuff(0.45, 0.22, 1.0, kind: .lamp), Stuff(0xb8bcc0, rough: 0.3), Stuff(0xd8d2c6, rough: 0.55, kind: .leather))
        case "hyper": b.dress(future: 0.47, sill: -0.185, Stuff(0.10, 0.75, 0.95, kind: .lamp), Stuff(0x3a4046, rough: 0.35), Stuff(0x24272b, rough: 0.6, kind: .leather))
        default: if s.id == "prop" { b.dress(small: -0.44, 0.44, sill: -0.175, Stuff(0x3f4446, rough: 0.7), Stuff(0x4a2c1a, rough: 0.55, kind: .leather), front: 0.7, stitched: 0xc8a878) } else if s.id == "airliner" { b.dress(deck: 0.53, tone: 0x8c9294, dark: 0x4a5054, print: 0xf0f0ea, sideSticks: false) } else if !s.long { b.dress(jet: 0.45, sill: -0.185, Stuff(0x43484c, rough: 0.55), mirrors: true, tone: 0x25282b) }
        }
        return b
    }
    /// Lines pressed into a panel, with screws at their corners, in millimetres.
    static func seams(_ i: Ink, _ boxes: [CGRect], _ k: CGColor = Ink.hex(0x000000, 0.45), light: CGColor = Ink.hex(0xffffff, 0.10)) {
        for r in boxes {
            i.box(r.minX, r.minY, r.width, r.height, k, 0.8, round: 3); i.box(r.minX + 0.7, r.minY - 0.7, r.width, r.height, light, 0.4, round: 3)
            for (x, y) in [(r.minX + 5, r.minY + 5), (r.maxX - 5, r.minY + 5), (r.minX + 5, r.maxY - 5), (r.maxX - 5, r.maxY - 5)] { i.disc(x, y, 2.1, Ink.hex(0x8a8c8c)); i.line(x - 1.3, y - 0.6, x + 1.3, y + 0.6, Ink.hex(0x202224), 0.6) }
        }
    }
    static func carbon(_ i: Ink, _ r: CGRect) { // woven cloth under varnish
        var y = r.minY, row = 0; while y < r.maxY { var x = r.minX + CGFloat(row % 4) * 1.6; while x < r.maxX { i.fill(CGRect(x: x, y: y, width: 3.2, height: 1.5), Ink.hex(0x34373b)); x += 6.4 }; y += 1.6; row += 1 }
    }
    /// A pair of rudder pedals.
    func pedals(_ x: Float = 0, _ s: Stuff = .alloy) { for q in [-1, 1] as [Float] { k.pad(s, Face(F3(x + q * 0.12, -0.74, ahead + 0.02), y: F3(0, 1, 0.35)), 0.10, 0.16, 0.014, corner: 0.012); for j in 0..<4 { k.pad(.rubber, Face(F3(x + q * 0.12, -0.79 + Float(j) * 0.032, ahead - 0.015 + Float(j) * 0.011), y: F3(0, 1, 0.35)), 0.086, 0.010, 0.006) } } }
    /// Handles to climb in by, on the arch of a canopy.
    func grabs(_ w: Float, _ y: Float, _ z: Float) { for q in [-1, 1] as [Float] { k.tube(.dark, [F3(q * w, y - 0.05, z), F3(q * (w - 0.025), y - 0.035, z - 0.02), F3(q * (w - 0.032), y + 0.035, z - 0.02), F3(q * (w - 0.012), y + 0.05, z)], 0.007) } }

    // ---- one pilot, a propeller ----
    @_optimize(none) func sport() {
        paint = 0x4a4f52; ahead = 0.80; top = -0.160
        let trim = Stuff(0x7a1f1a, rough: 0.45), leather = Stuff(0x4a2c1a, rough: 0.55, kind: .leather)
        panel(-0.43, 0.43, -0.56) { i in Builder.seams(i, [CGRect(x: -146, y: -204, width: 292, height: 196), CGRect(x: 154, y: -204, width: 122, height: 196), CGRect(x: -276, y: -204, width: 122, height: 196)]); i.text("SKYBOUND", 0, -212, 5, Ink.hex(0xc8c4b4), font: "HelveticaNeue-Bold") }
        for (n, w) in [0, 1, 2, 9, 3, 4].enumerated() { dial(w == 9 ? 7 : w, on(-0.096 + Float(n % 3) * 0.096, n < 3 ? -0.214 : -0.310), 0.039) }
        for (n, w) in [5, 6, 8, 9].enumerated() { dial(w, on(-0.247 + Float(n % 2) * 0.064, n < 2 ? -0.204 : -0.274), 0.0255) }; label("ENGINE", on(-0.215, -0.319), 3)
        radio(on(0.215, -0.196), 0.112, 0.042, "COM", window: "118.70"); radio(on(0.215, -0.243), 0.112, 0.042, "NAV", window: "112.30"); radio(on(0.215, -0.290), 0.112, 0.042, "XPDR", window: "1200", keys: 8, knobs: 1)
        for (n, w) in [3, 4, 5].enumerated() { lamp(w, on(0.18 + Float(n) * 0.034, -0.327), 0.024, 0.009) }
        for n in 0..<7 { k.toggle(on(-0.09 + Float(n) * 0.03, -0.405), up: n % 3 != 1) }; for (n, t) in ["BAT", "ALT", "PUMP", "NAV", "STRB", "LDG", "PITOT"].enumerated() { label(t, on(-0.09 + Float(n) * 0.03, -0.382), 2.3) }
        fuses(0, -0.480, 16); vent(-0.36, -0.225); vent(0.36, -0.225)
        coaming(-0.45, 0.45, far: 1.22, .init(0x232021, rough: 0.8, kind: .leather), taper: 0.12, stitch: 0xa08a60) { -0.10 * $0 * $0 }
        tub(-0.44, 0.44, sill: -0.175, Stuff(0x3f4446, rough: 0.7)); for q in [-1, 1] as [Float] { sill(q * 0.44, -0.172, trim) }
        console(-0.375, 0.115, top: -0.46, from: -0.1, to: 0.55, Stuff(0x34383a), seed: 1, tone: 0x2c3032, names: Builder.smallNames, rows: 4, across: 2); throttle([-0.375], y: -0.457, z: 0.27, high: 0.105, .black)
        seat(0, leather); stick(); pedals(); arch(0.455, 0.46, base: -0.17, z: 0.86, lean: 0.22, trim, 0.017)
    }
    @_optimize(none) func extra() {
        paint = 0x232528; ahead = 0.78; top = -0.165; let grey = Stuff(0xb9bcbe, rough: 0.35), red = Stuff(0xb01a18, rough: 0.35)
        panel(-0.33, 0.33, -0.50) { i in Builder.carbon(i, CGRect(x: -330, y: -340, width: 660, height: 340)); i.box(-318, -200, 636, 192, Ink.hex(0xb01a18), 1.4, round: 14); i.text("EXTRA 300", 0, -188, 5.4, Ink.hex(0xe8e8e4), font: "HelveticaNeue-BoldItalic") }
        dial(0, on(-0.105, -0.235), 0.043); dial(2, on(0.105, -0.235), 0.043); dial(7, on(0, -0.222), 0.036); dial(3, on(0, -0.308), 0.026)
        screen(.engines, on(0.232, -0.245), 0.110, 0.125, .garmin, keys: (0, 4)); radio(on(-0.232, -0.215), 0.108, 0.042, "COM", window: "123.45"); radio(on(-0.232, -0.262), 0.108, 0.042, "XPDR", window: "7000", keys: 8, knobs: 1)
        for (n, w) in [3, 4, 5].enumerated() { lamp(w, on(-0.266 + Float(n) * 0.034, -0.302), 0.024, 0.009) }; for n in 0..<5 { k.toggle(on(-0.06 + Float(n) * 0.03, -0.365)) }; for (n, t) in ["BAT", "ALT", "PUMP", "SMOKE", "IGN"].enumerated() { label(t, on(-0.06 + Float(n) * 0.03, -0.345), 2.3) }
        coaming(-0.35, 0.35, far: 1.35, Stuff(0x141517, rough: 0.85, kind: .cloth), taper: 0.2, stitch: nil) { -0.28 * $0 * $0 }
        tub(-0.355, 0.355, sill: -0.195, Stuff(0x2a2c2f, rough: 0.5)); for q in [-1, 1] as [Float] { sill(q * 0.355, -0.19, grey); k.tube(red, [F3(q * 0.33, -0.50, -0.2), F3(q * 0.33, -0.50, 0.75)], 0.011); k.tube(red, [F3(q * 0.33, -0.21, 0.72), F3(q * 0.33, -0.50, 0.25), F3(q * 0.33, -0.90, 0.6)], 0.011) } // the steel frame shows
        throttle([-0.285], y: -0.42, z: 0.32, high: 0.075, red, wide: 0.034); seat(0, Stuff(0x1f2123, rough: 0.9, kind: .cloth), wide: 0.42, belts: Stuff(0xa01818, rough: 0.9, kind: .cloth)); stick(); pedals()
        arch(0.365, 0.50, base: -0.19, z: 0.84, lean: 0.30, grey, 0.0115)
        // The sighting frame on the left wing, for flying exact lines.
        let o = F3(-1.9, -0.32, 0.7); k.tube(red, [o + F3(0, 0, 0.35), o + F3(0, 0.42, 0), o + F3(0, 0, -0.35), o + F3(0, 0, 0.35)], 0.006); k.tube(red, [o, o + F3(0, 0.42, 0)], 0.005)
    }
    @_optimize(none) func cirrus() {
        paint = 0x1f2022; ahead = 0.86; top = -0.165; open = 0.75; let mid: Float = 0.29, skin = Stuff(0xb8a88e, rough: 0.6, kind: .leather), light = Stuff(0xc9c3b6, rough: 0.75, kind: .cloth), wood = Stuff(0x26282b, rough: 0.3)
        panel(mid - 0.63, mid + 0.63, -0.52) { i in Builder.seams(i, [CGRect(x: -166, y: -186, width: 332, height: 178), CGRect(x: 196, y: -186, width: 332, height: 178)]); i.text("CIRRUS", 640, -120, 9, Ink.hex(0xc0c2c4), font: "HelveticaNeue-Light"); i.text("SR22", 640, -138, 7, Ink.hex(0x9a9c9e), font: "HelveticaNeue-Light") }
        screen(.flight, on(0, -0.252), 0.270, 0.150, .garmin, wide: 0.020, keys: (0, 10)); screen(.map, on(0.362, -0.252), 0.270, 0.150, .garmin, wide: 0.020, keys: (0, 10))
        for x in [-0.146, 0.146, 0.216, 0.508] as [Float] { for y in [-0.215, -0.29] as [Float] { k.knob(.dark, on(x, y, 0.006), 0.0075, 0.013, mark: false) } }
        for (n, w) in [3, 4, 5, 6].enumerated() { lamp(w, on(0.181, -0.205 - Float(n) * 0.022), 0.020, 0.010) }
        for n in 0..<9 { k.button(Stuff(0x36393d, rough: 0.4), on(-0.15 + Float(n) * 0.030, -0.372), 0.024, 0.014) }; for (n, t) in ["BAT 1", "BAT 2", "ALT 1", "ALT 2", "AVION", "NAV", "STROBE", "LAND", "PITOT"].enumerated() { label(t, on(-0.15 + Float(n) * 0.030, -0.391), 2.1) }
        fuses(mid + 0.32, -0.430, 10); vent(mid + 0.54, -0.420); vent(-0.255, -0.250)
        coaming(mid - 0.65, mid + 0.65, far: 1.78, Stuff(0x1b1b1c, rough: 0.8, kind: .leather), drop: 0.05, stitch: 0x8a7a60) { let q = $0 - mid; return -0.05 * q * q }
        tub(mid - 0.62, mid + 0.62, sill: -0.20, skin, floor: Stuff(0x3a3630, rough: 0.95, kind: .cloth), front: 1.75, behind: 0.40)
        k.pad(wood, Face(F3(mid, -0.96, 0.33), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.20, 0.95, 0.47, corner: 0.03, bevel: 0.015) // the middle console, leaning up to the panel
        let c = Face(F3(mid, -0.44, 0.665), y: F3(0, 0.75, 1)); radio(c.moved(0, 0.075, 0.006), 0.165, 0.062, "FMS", window: "KSFO   118.70", keys: 9); radio(c.moved(0, 0.004, 0.006), 0.165, 0.052, "AUTOPILOT", window: "", keys: 8); radio(c.moved(0, -0.062, 0.006), 0.165, 0.052, "AUDIO", keys: 9, knobs: 1)
        throttle([mid - 0.02], y: -0.485, z: 0.42, high: 0.075, .black, wide: 0.05); throttle([mid + 0.055], y: -0.485, z: 0.42, high: 0.05, Stuff(0xa01a16, rough: 0.4), wide: 0.026)
        for x in [0, mid * 2] { seat(x, skin, light, wide: 0.44, arms: true, belts: .black); pedals(x) }
        for (x, q) in [(Float(-0.20), Float(1)), (mid * 2 + 0.20, -1)] { var m = Moving(way: .yoke(F3(x, -0.38, 0.55))); m.shape.tube(.steel, [F3(x, -0.38, 0.88), F3(x, -0.38, 0.56)], 0.011); m.shape.tube(.rubber, [F3(x, -0.40, 0.55), F3(x, -0.36, 0.545), F3(x + q * 0.004, -0.32, 0.55), F3(x + q * 0.010, -0.285, 0.565)], 0.020, flat: 1.2, up: F3(1, 0, 0), sides: 16); m.shape.button(Stuff(0xb02018, rough: 0.4), Face(F3(x + q * 0.012, -0.283, 0.548)), 0.011, 0.011, 0.005); moving.append(m) }
        let a = mid - 0.60, b = mid + 0.60; for (x, q) in [(a, Float(1)), (b, -1)] {
            post([F3(x, -0.20, 1.12), F3(x + q * 0.05, 0.0, 0.92), F3(x + q * 0.12, 0.20, 0.68), F3(x + q * 0.17, 0.29, 0.52)], light, 0.030); post([F3(x + q * 0.17, 0.29, 0.52), F3(x + q * 0.17, 0.315, 0.1), F3(x + q * 0.17, 0.32, -0.85)], light, 0.032, flat: 0.8, up: F3(1, 0, 0)); post([F3(x, -0.20, -0.30), F3(x + q * 0.06, 0.05, -0.27), F3(x + q * 0.17, 0.31, -0.22)], light, 0.040); sill(x, -0.195, skin, wide: 0.07, front: 1.3) }
        k.sheet(light, 12, 14) { u, v in F3(a + 0.17 + (b - a - 0.34) * u, 0.30 + 0.05 * sin(u * .pi) + 0.02 * v, 0.50 - 1.35 * v) }; post([F3(a + 0.17, 0.295, 0.51), F3(mid, 0.345, 0.55), F3(b - 0.17, 0.295, 0.51)], light, 0.026, up: F3(0, 1, 0))
        k.pad(.black, Face(F3(mid, 0.325, 0.30), x: F3(1, 0, 0), y: F3(0, 0, -1)), 0.12, 0.16, 0.03, corner: 0.02); k.turned(Stuff(0xa82018, rough: 0.4), Face(F3(mid, 0.295, 0.33), x: F3(1, 0, 0), y: F3(0, 0, -1)), [(0.022, 0), (0.022, 0.018), (0.012, 0.024), (0, 0.024)]) // the handle of its parachute
        for x in [-0.02, mid * 2 + 0.02] as [Float] { k.pad(light, Face(F3(x, 0.315, 0.44), x: F3(1, 0, 0), y: F3(0, 0.1, -1)), 0.30, 0.13, 0.012, corner: 0.03) } // sun visors
    }

    // ---- one pilot, jets ----
    /// What every fighter has: walls, consoles, seat, throttle, canopy.
    private func jetRoom(_ half: Float, _ wall: Int, tone: Int, seed: Int, frame: Stuff?, side: Bool = false, twin: Bool = true, sills: Stuff = Stuff(0x2a2d30, rough: 0.5), hood: Stuff = Stuff(0x141516, rough: 0.95, kind: .cloth), shield: @escaping (Float) -> Float) {
        let w = Stuff(wall, rough: 0.65); coaming(-half, half, far: 1.30, hood, drop: 0.05, taper: 0.30, stitch: nil, brow: shield); tub(-half, half, sill: -0.185, w); for q in [-1, 1] as [Float] { sill(q * half, -0.180, sills, wide: 0.055) }
        console(-half + 0.075, 0.15, from: -0.30, to: 0.62, w, seed: seed, tone: tone, names: Builder.fightNames, rows: 8, across: 3); console(half - 0.075, 0.15, from: -0.30, to: 0.62, w, seed: seed + 3, tone: tone, names: Builder.fightNames, rows: 8, across: 3)
        throttle(twin ? [-half + 0.050, -half + 0.092] : [-half + 0.07], y: -0.467, z: 0.30, high: 0.085, .rubber, grip: true)
        seat(0, Stuff(0x3a4034, rough: 0.92, kind: .cloth), Stuff(0x26292b, rough: 0.6), wide: 0.42, high: 0.10, ejects: true); pedals()
        if side { sideStick(half - 0.075, -0.385, 0.36, rest: .rubber) } else { stick(style: 1) }
        if let frame { arch(half + 0.02, 0.45, base: -0.18, z: 0.86, lean: 0.24, frame, 0.019); grabs(half - 0.04, 0.10, 0.76) }
    }
    @_optimize(none) func fighter() {
        paint = 0x2b2f33; ahead = 0.82; top = -0.165
        panel(-0.44, 0.44, -0.58) { i in Builder.seams(i, [CGRect(x: -282, y: -204, width: 180, height: 194), CGRect(x: 102, y: -204, width: 180, height: 194), CGRect(x: -96, y: -204, width: 192, height: 194)]) }
        screen(.flight, on(-0.192, -0.260), 0.146, 0.146, .airbus, wide: 0.015, keys: (5, 5)); screen(.radar, on(0.192, -0.260), 0.146, 0.146, .fighter, wide: 0.015, keys: (5, 5)); screen(.navigation, on(0, -0.300), 0.128, 0.120, .boeing, wide: 0.013, keys: (4, 4))
        radio(on(0, -0.201), 0.170, 0.054, "UP FRONT CONTROL", window: "SKY 01  251.0", keys: 8); wheels(on(-0.325, -0.225)); dial(5, on(0.325, -0.215), 0.026); dial(6, on(0.325, -0.285), 0.026); for (n, w) in [3, 4, 5].enumerated() { lamp(w, on(-0.325, -0.330 - Float(n) * 0.016), 0.026, 0.010) }
        fuses(0, -0.480, 12); vent(-0.24, -0.450); vent(0.24, -0.450)
        jetRoom(0.45, 0x35393d, tone: 0x25282b, seed: 0, frame: Stuff(0x33373a, rough: 0.5)) { -0.18 * $0 * $0 }; thrower()
    }
    @_optimize(none) func hornet() {
        paint = 0x4c5254; ahead = 0.82; top = -0.160; letters = Ink.hex(0xf0f0ea); let grey = Stuff(0x2a2d2f, rough: 0.5)
        panel(-0.44, 0.44, -0.58) { i in Builder.seams(i, [CGRect(x: -274, y: -198, width: 176, height: 190), CGRect(x: 98, y: -198, width: 176, height: 190), CGRect(x: -360, y: -198, width: 80, height: 190), CGRect(x: 280, y: -198, width: 80, height: 190)]) }
        screen(.systems, on(-0.186, -0.256), 0.127, 0.127, .fighter, frame: grey, wide: 0.022, deep: 0.012, keys: (5, 5)); screen(.radar, on(0.186, -0.256), 0.127, 0.127, .fighter, frame: grey, wide: 0.022, deep: 0.012, keys: (5, 5)); screen(.navigation, on(0, -0.355), 0.130, 0.130, .boeing, frame: grey, wide: 0.020, deep: 0.012, keys: (5, 5))
        // The keypad below the head-up glass.
        let f = on(0, -0.223, 0.012); k.pad(.dark, on(0, -0.223), 0.165, 0.098, 0.012, corner: 0.006); for r in 0..<4 { for c in 0..<3 { let t = r == 3 ? ["CLR", "0", "ENT"][c] : String(r * 3 + c + 1); k.button(Stuff(0x5a5f62, rough: 0.5), f.moved(-0.052 + Float(c) * 0.021, 0.030 - Float(r) * 0.021), 0.017, 0.017, 0.004, uv: press.place(17, 17, fine: 3) { i, _, _ in i.fill(CGRect(x: -9, y: -9, width: 18, height: 18), Ink.hex(0x4a4f52)); i.text(t, 0, 0, t.count > 1 ? 4 : 7) }) } }
        for (n, t) in ["ILS  ON", "TCN  42", "A/P  HDG", "251.000"].enumerated() { let uv = press.place(56, 14, fine: 3) { i, _, _ in i.fill(CGRect(x: -29, y: -8, width: 58, height: 16), Ink.hex(0x050805)); i.text(t, -24, 0, 6, Ink.hex(0x52e070), .left, font: "Menlo-Bold") }; k.picture(.print, f.moved(0.043, 0.032 - Float(n) * 0.021, 0.0008), 0.056, 0.014, uv) }
        for q in [-1, 1] as [Float] { for (n, w) in (q < 0 ? [3, 4, 5] : [5, 4, 3] as [Int]).enumerated() { lamp(w, on(q * 0.130 + Float(n - 1) * 0.026, -0.171), 0.020, 0.008) } }
        dial(1, on(0.320, -0.218), 0.030); dial(0, on(0.320, -0.290), 0.026); dial(2, on(0.320, -0.352), 0.026); wheels(on(-0.320, -0.214)); dial(6, on(-0.320, -0.345), 0.026)
        fuses(0, -0.500, 12); vent(-0.22, -0.470); vent(0.22, -0.470)
        jetRoom(0.45, 0x4f5557, tone: 0x3a3f41, seed: 2, frame: Stuff(0x3a3f42, rough: 0.5)) { -0.18 * $0 * $0 }; thrower(w: 0.16, high: 0.07)
    }
    @_optimize(none) func raptor() {
        paint = 0x35393c; ahead = 0.83; top = -0.165; let rim = Stuff(0x1c1e20, rough: 0.45)
        panel(-0.46, 0.46, -0.58) { i in Builder.seams(i, [CGRect(x: -330, y: -212, width: 660, height: 204)]) }
        screen(.navigation, on(0, -0.305), 0.200, 0.150, .boeing, frame: rim, wide: 0.018, keys: (5, 6)); screen(.flight, on(-0.215, -0.262), 0.156, 0.156, .airbus, frame: rim, wide: 0.016, keys: (5, 5)); screen(.radar, on(0.215, -0.262), 0.156, 0.156, .fighter, frame: rim, wide: 0.016, keys: (5, 5))
        radio(on(0, -0.193), 0.200, 0.040, "INTEGRATED CONTROL PANEL", window: "COM 251.0   IFF 3", keys: 9)
        wheels(on(-0.350, -0.222)); for (n, w) in [3, 4, 5].enumerated() { lamp(w, on(0.350, -0.205 - Float(n) * 0.020), 0.030, 0.012) }; dial(1, on(0.350, -0.300), 0.028)
        fuses(-0.12, -0.480, 9); fuses(0.12, -0.480, 9)
        jetRoom(0.47, 0x3c4144, tone: 0x2a2d30, seed: 5, frame: nil, side: true) { -0.16 * $0 * $0 }; thrower(w: 0.19, high: 0.08) // its canopy is one piece, with no frame ahead
    }
    @_optimize(none) func blackbird() {
        paint = 0x3a3c3a; ahead = 0.80; top = -0.150; letters = Ink.hex(0xe8e4d4); let black = Stuff(0x1c1d1f, rough: 0.5)
        panel(-0.40, 0.40, -0.60) { i in Builder.seams(i, [CGRect(x: -168, y: -222, width: 336, height: 214), CGRect(x: -322, y: -222, width: 148, height: 214), CGRect(x: 174, y: -222, width: 148, height: 214)]); i.text("TRIPLE DISPLAY", 114, -100, 3, Ink.hex(0xe8e4d4)); i.text("INLET SPIKES", -248, -216, 3, Ink.hex(0xe8e4d4)); i.text("NOZZLES", 248, -216, 3, Ink.hex(0xe8e4d4)) }
        dial(1, on(0, -0.216), 0.050); dial(3, on(0, -0.328), 0.044); dial(0, on(-0.112, -0.208), 0.038); dial(2, on(0.112, -0.200), 0.036); dial(4, on(-0.112, -0.300), 0.034); dial(7, on(0.112, -0.312), 0.032)
        for q in [-1, 1] as [Float] { for r in 0..<3 { for c in 0..<2 { let w = q > 0 ? [[5, 5], [8, 8], [9, 9]][r][c] : [[6, 7], [9, 8], [5, 5]][r][c]; dial(w, on(q * (0.214 + Float(c) * 0.066), -0.196 - Float(r) * 0.066), 0.0255) } } }
        for (n, w) in [3, 4, 5, 6].enumerated() { lamp(w, on(-0.045 + Float(n) * 0.030, -0.157), 0.022, 0.007) }; wheels(on(-0.112, -0.372), lever: false)
        fuses(0, -0.450, 26, 3); vent(-0.20, -0.530); vent(0.20, -0.530)
        jetRoom(0.41, 0x33383a, tone: 0x24272a, seed: 4, frame: nil, hood: Stuff(0x101011, rough: 0.95)) { -0.12 * $0 * $0 }
        // Two flat panes meeting in a V, in heavy black frames.
        post([F3(0, -0.13, 1.18), F3(0, 0.10, 0.94), F3(0, 0.30, 0.66)], black, 0.020); for q in [-1, 1] as [Float] { post([F3(q * 0.40, -0.17, 0.62), F3(q * 0.34, 0.08, 0.56), F3(q * 0.17, 0.29, 0.54), F3(0, 0.31, 0.62)], black, 0.030); post([F3(q * 0.40, -0.17, 0.62), F3(q * 0.20, -0.14, 0.92), F3(0, -0.13, 1.18)], black, 0.020, up: F3(0, 1, 0)); post([F3(q * 0.17, 0.29, 0.54), F3(q * 0.18, 0.30, 0.1), F3(q * 0.18, 0.28, -0.7)], black, 0.034, up: F3(1, 0, 0)); post([F3(q * 0.42, -0.17, -0.25), F3(q * 0.36, 0.08, -0.22), F3(q * 0.18, 0.29, -0.2)], black, 0.030) }
        k.sheet(black, 6, 10) { u, v in F3(-0.18 + 0.36 * u, 0.30 + 0.02 * sin(u * .pi), 0.55 - 1.3 * v) }; k.turned(.black, Face(F3(0, 0.215, 0.60)), [(0.026, 0), (0.026, 0.022), (0, 0.022)])
    }
    private func future(_ half: Float, _ trim: Stuff, _ wall: Int, _ line: Stuff, seats: Stuff) {
        let w = Stuff(wall, rough: 0.45); coaming(-half, half, far: 1.35, Stuff(0x101214, rough: 0.8, kind: .leather), drop: 0.05, taper: 0.25, stitch: nil) { -0.20 * $0 * $0 }; tub(-half, half, sill: -0.185, w, bulge: 0.09)
        for q in [-1, 1] as [Float] { sill(q * half, -0.180, trim, wide: 0.06, thick: 0.45); k.tube(line, [F3(q * (half + 0.015), -0.235, -0.8), F3(q * (half + 0.015), -0.235, 0.80)], 0.0035); k.pad(w, Face(F3(q * (half - 0.08), -0.96, 0.12), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.16, 0.95, 0.47, corner: 0.05, bevel: 0.03)
            for j in 0..<6 { let f = Face(F3(q * (half - 0.08), -0.489, 0.52 - Float(j) * 0.045), x: F3(1, 0, 0), y: F3(0, 0, 1)); for c in 0..<2 where q > 0 || j < 3 { k.button(Stuff(0x2a2f36, rough: 0.25), f.moved(-0.022 + Float(c) * 0.044, 0), 0.036, 0.034, 0.004) } } }
        throttle([-half + 0.08], y: -0.487, z: 0.25, high: 0.085, trim, grip: true); sideStick(half - 0.08, -0.40, 0.30, rest: seats); seat(0, seats, Stuff(0x1c2024, rough: 0.35), wide: 0.46, high: 0.08, arms: false, belts: .black); pedals()
    }
    @_optimize(none) func hypersonic() {
        paint = 0x1c1f23; ahead = 0.84; top = -0.165; let trim = Stuff(0x8a9096, rough: 0.3, metal: 0.8), cyan = Stuff(0.10, 0.75, 0.95, kind: .lamp)
        panel(-0.46, 0.46, -0.56) { i in Builder.carbon(i, CGRect(x: -460, y: -400, width: 920, height: 400)) }
        screen(.wide, on(0, -0.258), 0.600, 0.160, .future, frame: Stuff(0x0c0d0f, rough: 0.25), wide: 0.012, deep: 0.008, corner: 0.016); k.tube(cyan, [on(-0.31, -0.352, 0.002).o, on(0.31, -0.352, 0.002).o], 0.0022)
        wheels(on(-0.375, -0.215)); for (n, w) in [3, 4, 5, 6].enumerated() { lamp(w, on(0.370, -0.205 - Float(n) * 0.022), 0.034, 0.012) }; for n in 0..<8 { k.button(Stuff(0x30353b, rough: 0.3), on(-0.21 + Float(n) * 0.06, -0.385), 0.044, 0.022) }
        future(0.47, trim, 0x2a2e33, cyan, seats: Stuff(0x24272b, rough: 0.6, kind: .leather)); thrower(w: 0.18, high: 0.07); arch(0.49, 0.46, base: -0.18, z: 0.92, lean: 0.34, Stuff(0x2a2d31, rough: 0.35), 0.016, power: 2.4)
    }
    @_optimize(none) func infinity() {
        paint = 0xb4b8bc; ahead = 0.84; top = -0.165; let gold = Stuff(0.95, 0.66, 0.26, rough: 0.22, metal: 1), violet = Stuff(0.45, 0.22, 1.0, kind: .lamp), white = Stuff(0xc4c8cc, rough: 0.3)
        panel(-0.46, 0.46, -0.56) { i in i.fill(CGRect(x: -330, y: -190, width: 660, height: 190), Ink.hex(0x101114), round: 26) }
        screen(.wide, on(0, -0.250), 0.440, 0.150, .future, frame: gold, wide: 0.006, deep: 0.007, corner: 0.030); screen(.navigation, on(-0.292, -0.258), 0.112, 0.130, .boeing, frame: gold, wide: 0.004, deep: 0.006, corner: 0.02); screen(.engines, on(0.292, -0.258), 0.112, 0.130, .future, frame: gold, wide: 0.004, deep: 0.006, corner: 0.02)
        k.tube(violet, (0...24).map { let u = Float($0) / 24 * 2 - 1; return on(u * 0.40, -0.352 - 0.018 * (1 - u * u), 0.003).o }, 0.003); for (n, w) in [0, 1, 2, 3, 4, 5].enumerated() { lamp(w, on(-0.085 + Float(n) * 0.034, -0.400), 0.024, 0.009) }
        future(0.47, white, 0xa4a9ae, violet, seats: Stuff(0xd8d2c6, rough: 0.55, kind: .leather)); arch(0.49, 0.47, base: -0.18, z: 0.95, lean: 0.38, gold, 0.010, power: 2.4)
        k.turned(gold, Face(F3(0, -0.128, 0.80), x: F3(1, 0, 0), y: F3(0, 0, 1)), [(0.030, 0), (0.030, 0.006), (0.022, 0.012), (0, 0.012)], sides: 30); k.turned(violet, Face(F3(0, -0.116, 0.80), x: F3(1, 0, 0), y: F3(0, 0, 1)), [(0.018, 0), (0.014, 0.004), (0, 0.006)], sides: 30)
    }

    // ---- two pilots ----
    /// What every airliner has. mid: the middle of the cabin, right of the captain.
    func deck(_ tone: Int, dark: Int, seats: Stuff, mid: Float, yokes: Stuff?, levers: Stuff, posts: Bool = true, seed: Int, engines: Int = 2) {
        open = 0.55; let wall = Stuff(tone, rough: 0.75), l = mid - 1.13, r = mid + 1.13, lining = Stuff(tone, rough: 0.85, kind: .cloth)
        tub(l, r, sill: -0.21, wall, front: 1.40, behind: 0.55); for x in [l, r] { sill(x, -0.20, wall, wide: 0.10, front: 1.4) }
        for (x, q) in [(l, Float(1)), (r, -1)] { // the wall behind the side windows, a ledge and a lamp
            k.flat(wall, [F3(x, -0.22, -0.10), F3(x, -0.22, -0.85), F3(x + q * 0.12, 0.46, -0.85), F3(x + q * 0.12, 0.42, -0.10)]); k.pad(wall, Face(F3(x + q * 0.11, -0.96, 0.20), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.22, 1.1, 0.46, corner: 0.03, bevel: 0.015)
            post([F3(x + q * 0.02, -0.21, 0.62), F3(x + q * 0.07, 0.10, 0.52), F3(x + q * 0.14, 0.40, 0.42)], wall, posts ? 0.042 : 0.030); post([F3(x + q * 0.02, -0.21, -0.08), F3(x + q * 0.07, 0.10, -0.08), F3(x + q * 0.13, 0.42, -0.08)], wall, 0.050)
            post([F3(x + q * 0.34, -0.17, 1.24), F3(x + q * 0.37, 0.10, 1.04), F3(x + q * 0.42, 0.40, 0.80)], wall, posts ? 0.040 : 0.026)
            k.sheet(wall, 8, 8) { u, v in let z = 1.40 - 0.78 * u; return F3(x + q * 0.36 * max(0, 1 - u * 1.25), -0.17 - 0.10 * v - 0.04 * u, z - 0.05) }
        }
        post([F3(mid, -0.165, 1.30), F3(mid, 0.10, 1.08), F3(mid, 0.41, 0.82)], wall, 0.030)
        let front: [F3] = [F3(l + 0.13, 0.41, -0.08), F3(l + 0.14, 0.40, 0.42), F3(l + 0.42, 0.405, 0.80), F3(mid, 0.415, 0.84), F3(r - 0.42, 0.405, 0.80), F3(r - 0.14, 0.40, 0.42), F3(r - 0.13, 0.41, -0.08)]; post(front, wall, 0.045, up: F3(0, 1, 0))
        k.sheet(lining, 24, 12) { u, v in let x = l + 0.12 + (r - l - 0.24) * u, q = abs(u * 2 - 1), edge: Float = q > 0.72 ? 0.80 - (q - 0.72) / 0.28 * 0.80 : 0.82; return F3(x, 0.41 + 0.10 * sin(u * .pi) * min(1, v * 3), edge - (edge + 0.85) * v) }
        let o = Face(F3(mid, 0.435, 0.34), x: F3(1, 0, 0), y: normalize(F3(0, 0.10, -1))); k.pad(Stuff(dark, rough: 0.6), o.moved(0, 0, -0.03), 0.58, 0.86, 0.045, corner: 0.02, bevel: 0.008); switches(o.moved(-0.135, 0, 0.015), 0.25, 0.80, rows: 8, across: 4, seed: seed, tone: dark, names: Builder.lineNames, guarded: true); switches(o.moved(0.135, 0, 0.015), 0.25, 0.80, rows: 8, across: 4, seed: seed + 5, tone: dark, names: Array(Builder.lineNames.reversed()), guarded: true)
        // The middle console, with the levers and the flight computers.
        k.pad(wall, Face(F3(mid, -0.96, 0.28), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.44, 1.16, 0.46, corner: 0.03, bevel: 0.012); let c = Face(F3(mid, -0.498, 0.28), x: F3(1, 0, 0), y: F3(0, 0, 1))
        for q in [-1, 1] as [Float] { radio(c.moved(q * 0.115, 0.43), 0.150, 0.200, "FLIGHT COMPUTER", window: "KSFO/28R", keys: 0, knobs: 0) }
        for q in [-1, 1] as [Float] { for r in 0..<4 { for n in 0..<7 { k.button(Stuff(0x5a5d60, rough: 0.5), c.moved(q * 0.115 - 0.057 + Float(n) * 0.019, 0.425 - Float(r) * 0.018, 0.006), 0.014, 0.013, 0.003) } } }
        switches(c.moved(0, -0.34), 0.40, 0.40, rows: 5, across: 6, seed: seed + 2, tone: dark, names: ["RADIO 1", "RADIO 2", "AUDIO", "TRIM", "DOOR"]); throttle(engines == 4 ? [mid - 0.054, mid - 0.018, mid + 0.018, mid + 0.054] : [mid - 0.035, mid + 0.035], y: -0.495, z: 0.36, high: 0.13, levers, wide: engines == 4 ? 0.031 : 0.050)
        var f = Moving(way: .flaps(F3(mid + 0.150, -0.495, 0.36))); f.shape.tube(.alloy, [F3(mid + 0.150, -0.53, 0.40), F3(mid + 0.150, -0.415, 0.40)], 0.006); f.shape.pad(Stuff(0xe4e4de, rough: 0.4), Face(F3(mid + 0.150, -0.41, 0.385)), 0.045, 0.022, 0.03, corner: 0.008); moving.append(f); k.pad(.rubber, Face(F3(mid + 0.150, -0.496, 0.36), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.012, 0.18, 0.003)
        for (x, q) in [(Float(0), Float(-1)), (mid * 2, 1)] { paper(x + q * 0.335, -0.300, q < 0 ? "BEFORE LANDING" : "BEFORE TAKEOFF"); vent(x + q * 0.450, -0.250); vent(x + q * 0.450, -0.330) }
        for x in [0, mid * 2] { seat(x, seats, Stuff(0x3a3d40, rough: 0.6), wide: 0.48, high: 0.05, arms: true, belts: Stuff(0x30343a, rough: 0.9, kind: .cloth)); pedals(x); if let yokes { yoke(x, -0.395, 0.52, yokes) } }
    }
    /// The autopilot's panel, on the front of the cover above the screens.
    func modes(_ mid: Float, _ w: Float, _ tone: Int, _ glow: Int, _ windows: [(String, String)]) {
        let W = CGFloat(w * 1000), f = Face(F3(mid, top + 0.026, ahead - 0.080), y: F3(0, 1, 0.10)), n = windows.count
        k.pad(Stuff(tone, rough: 0.55), Face(F3(mid, top + 0.026, ahead + 0.03), y: F3(0, 1, 0)), w + 0.012, 0.062, 0.105, corner: 0.005)
        plate(f, w, 0.056, thick: 0.004, fine: 2.4, side: Stuff(tone)) { i, _, _ in
            i.fill(CGRect(x: -W / 2, y: -28, width: W, height: 56), Ink.hex(tone)); for (j, q) in windows.enumerated() { let x = (CGFloat(j) + 0.5) / CGFloat(n) * W - W / 2; i.text(q.0, x, 22, 3.4, Ink.hex(0xf0f0ea)); i.fill(CGRect(x: x - 19, y: 4, width: 38, height: 13), Ink.hex(0x060606), round: 1.5); i.text(q.1, x, 10.5, 8, Ink.hex(glow), font: "Menlo-Bold") }
        }
        for j in 0..<n { let x = (Float(j) + 0.5) / Float(n) * w - w / 2; k.knob(.dark, f.moved(x, -0.011, 0.004), 0.0085, 0.015); for q in [-1, 1] as [Float] { k.button(Stuff(0x5a5d60, rough: 0.45), f.moved(x + q * w / Float(n) * 0.33, -0.013, 0.004), 0.013, 0.010) } }
    }
    @_optimize(none) func airbus() {
        sharp = 1.7; paint = 0x6f7f8c; ahead = 0.90; top = -0.195; let mid: Float = 0.53, blue = Stuff(0x5c6b78, rough: 0.7), rim = Stuff(0x2c3238, rough: 0.5)
        panel(mid - 1.10, mid + 1.10, -0.60) { i in for x in [0, 1060] as [CGFloat] { Builder.seams(i, [CGRect(x: x - 236, y: -206, width: 446, height: 198)]) }; Builder.seams(i, [CGRect(x: 226, y: -206, width: 608, height: 198)]) }
        for x in [0, mid * 2] { let q: Float = x == 0 ? 1 : -1; screen(.flight, on(x - q * 0.118, -0.300), 0.168, 0.168, .airbus, frame: rim, wide: 0.012); screen(.navigation, on(x + q * 0.092, -0.300), 0.168, 0.168, .airbus, frame: rim, wide: 0.012); for (n, w) in [3, 4].enumerated() { lamp(w, on(x + q * (0.198 + 0.0), -0.225 - Float(n) * 0.018), 0.018, 0.012) } }
        screen(.engines, on(mid, -0.300), 0.168, 0.168, .airbus, frame: rim, wide: 0.012); screen(.systems, on(mid, -0.485), 0.168, 0.150, .airbus, frame: rim, wide: 0.012); wheels(on(mid + 0.185, -0.250)); dial(1, on(mid - 0.185, -0.240), 0.028); lamp(5, on(mid - 0.185, -0.300), 0.034, 0.012); lamp(6, on(mid - 0.185, -0.325), 0.034, 0.012)
        coaming(mid - 1.12, mid + 1.12, far: 1.36, Stuff(0x2c3236, rough: 0.85, kind: .leather), drop: 0.0, stitch: nil); modes(mid, 0.62, 0x4a5660, 0xffa040, [("SPD", "250"), ("HDG", "280"), ("LAT / LON", "NAV"), ("ALT", "11000"), ("V/S", "+1500")])
        deck(0x74838f, dark: 0x55636f, seats: Stuff(0x2d4258, rough: 0.92, kind: .cloth), mid: mid, yokes: nil, levers: Stuff(0xd8dadc, rough: 0.4), seed: 1)
        sideStick(-0.45, -0.395, 0.40, .dark, rest: blue); sideStick(mid * 2 + 0.45, -0.395, 0.40, .dark, rest: blue); for x in [0, mid * 2] { k.pad(blue, Face(F3(x, -0.44, 0.74), x: F3(1, 0, 0), y: F3(0, 0.12, 1)), 0.38, 0.20, 0.012, corner: 0.012) } // a table where others have a wheel
    }
    @_optimize(none) func boeing() {
        sharp = 1.7; paint = 0x857c6c; ahead = 0.90; top = -0.195; let mid: Float = 0.53, rim = Stuff(0x34322e, rough: 0.5), brown = Stuff(0x4a443a, rough: 0.55)
        panel(mid - 1.10, mid + 1.10, -0.60) { i in for x in [0, 1060] as [CGFloat] { Builder.seams(i, [CGRect(x: x - 236, y: -206, width: 446, height: 198)]) }; Builder.seams(i, [CGRect(x: 226, y: -206, width: 608, height: 198)]); i.text("AUTO BRAKE", 352, -90, 3.2, Ink.hex(0xf4f0e4)) }
        for x in [0, mid * 2] { let q: Float = x == 0 ? 1 : -1; screen(.flight, on(x - q * 0.118, -0.300), 0.172, 0.172, .boeing, frame: rim, wide: 0.010); screen(.navigation, on(x + q * 0.092, -0.300), 0.172, 0.172, .boeing, frame: rim, wide: 0.010); for (n, w) in [3, 4].enumerated() { lamp(w, on(x + q * 0.200, -0.222 - Float(n) * 0.016), 0.016, 0.011) } }
        screen(.engines, on(mid, -0.300), 0.172, 0.172, .boeing, frame: rim, wide: 0.010); dial(1, on(mid - 0.178, -0.238), 0.030); k.knob(.dark, on(mid - 0.178, -0.308), 0.012, 0.016); wheels(on(mid + 0.185, -0.245)); lamp(5, on(mid - 0.178, -0.345), 0.034, 0.012); lamp(6, on(mid - 0.178, -0.368), 0.034, 0.012); screen(.engines, on(mid, -0.490), 0.160, 0.140, .boeing, frame: rim, wide: 0.010)
        coaming(mid - 1.12, mid + 1.12, far: 1.36, Stuff(0x2e2b27, rough: 0.85, kind: .leather), drop: 0.0, stitch: nil); modes(mid, 0.70, 0x6e6659, 0xffffff, [("COURSE", "284"), ("IAS / MACH", "250"), ("HEADING", "280"), ("ALTITUDE", "11000"), ("VERT SPEED", "+1500"), ("COURSE", "284")])
        deck(0x8d8575, dark: 0x5f584c, seats: Stuff(0x5a5145, rough: 0.92, kind: .cloth), mid: mid, yokes: brown, levers: Stuff(0xe6e2d6, rough: 0.4), seed: 4)
        for q in [-1, 1] as [Float] { let f = Face(F3(mid + q * 0.226, -0.53, 0.40), x: F3(0, 0, 1), y: F3(0, 1, 0)); k.turned(.black, Face(f.o, x: F3(0, 0, q), y: F3(0, 1, 0)), [(0.105, -0.012), (0.110, -0.004), (0.110, 0.008), (0.100, 0.014), (0.030, 0.010), (0, 0.010)], sides: 36); k.tube(Stuff(0xe8e8e0, rough: 0.5), [F3(mid + q * 0.242, -0.53, 0.40), F3(mid + q * 0.242, -0.43, 0.40)], 0.004) } // the trim wheels
    }
    /// Two pages side by side in one large screen.
    private func large(_ a: Screens.Page, _ wa: Float, _ b: Screens.Page, _ wb: Float, _ x: Float, _ y: Float, _ h: Float, _ rim: Stuff, _ style: Screens.Style) {
        let w = wa + wb, f = on(x, y); for (p, u, c) in [(a, wa, -w / 2 + wa / 2), (b, wb, w / 2 - wb / 2)] as [(Screens.Page, Float, Float)] { let px = min(640 / CGFloat(u), 512 / CGFloat(h)), n = slot(p, CGFloat(u) * px, CGFloat(h) * px, style); k.picture(.screen, f.moved(c, 0, 0.0012), u - 0.002, h, Screens.place(n, slots[n])) }
        k.rim(rim, f, w, h, wide: 0.011, 0.006, corner: 0.005, deep: 0.005)
    }
    @_optimize(none) func dreamliner() {
        sharp = 1.7; paint = 0x4a4d50; ahead = 0.92; top = -0.195; let mid: Float = 0.55, rim = Stuff(0x141517, rough: 0.4), dark = Stuff(0x2b2d30, rough: 0.5)
        panel(mid - 1.10, mid + 1.10, -0.62) { i in Builder.seams(i, [CGRect(x: -270, y: -218, width: 1640, height: 210)]) }
        large(.flight, 0.185, .navigation, 0.150, -0.020, -0.305, 0.178, rim, .boeing); large(.engines, 0.150, .navigation, 0.185, 0.372, -0.305, 0.178, rim, .boeing); large(.navigation, 0.185, .systems, 0.150, mid * 2 - 0.372, -0.305, 0.178, rim, .boeing); large(.navigation, 0.150, .flight, 0.185, mid * 2 + 0.020, -0.305, 0.178, rim, .boeing)
        screen(.engines, on(mid, -0.505), 0.270, 0.170, .boeing, frame: rim); for (n, w) in [3, 4, 5, 6].enumerated() { lamp(w, on(-0.225, -0.232 - Float(n) * 0.020), 0.024, 0.012) }; wheels(on(mid, -0.232 + 0.0), lever: false)
        coaming(mid - 1.12, mid + 1.12, far: 1.38, Stuff(0x232528, rough: 0.85, kind: .leather), drop: 0.0, stitch: nil); modes(mid, 0.66, 0x3c3f42, 0xffffff, [("IAS", "250"), ("HDG / TRK", "280"), ("VS / FPA", "+1500"), ("ALTITUDE", "35000"), ("BARO", "29.92")])
        deck(0x6d7072, dark: 0x3a3d40, seats: Stuff(0x2a2c30, rough: 0.6, kind: .leather), mid: mid, yokes: dark, levers: Stuff(0x3c4044, rough: 0.4), posts: false, seed: 7)
        for x in [0, mid * 2] { k.pad(dark, Face(F3(x, 0.36, 0.52), x: F3(1, 0, 0), y: F3(0, 0.1, -1)), 0.17, 0.22, 0.05, corner: 0.03, bevel: 0.015); for q in [-1, 1] as [Float] { k.tube(dark, [F3(x + q * 0.085, 0.32, 0.46), F3(x + q * 0.095, 0.13, 0.43), F3(x + q * 0.095, 0.085, 0.42)], 0.0045) } } // both pilots have a glass for figures, folded up
    }
    @_optimize(none) func liner() {
        sharp = 1.7; paint = 0x7a7f80; ahead = 0.90; top = -0.195; let mid: Float = 0.53, rim = Stuff(0x26292c, rough: 0.5), navy = Stuff(0x2a3440, rough: 0.5)
        panel(mid - 1.10, mid + 1.10, -0.60) { i in Builder.seams(i, [CGRect(x: -230, y: -206, width: 440, height: 198), CGRect(x: 226, y: -206, width: 608, height: 198), CGRect(x: 850, y: -206, width: 440, height: 198)]); i.text("SKYBOUND AIR", 530, -198, 5, Ink.hex(0xf0f0ec), font: "HelveticaNeue-Bold") }
        for x in [0, mid * 2] { let q: Float = x == 0 ? 1 : -1; screen(.flight, on(x - q * 0.116, -0.298), 0.170, 0.160, .boeing, frame: rim, wide: 0.014); screen(.navigation, on(x + q * 0.088, -0.298), 0.170, 0.160, .boeing, frame: rim, wide: 0.014) }
        screen(.engines, on(mid - 0.090, -0.298), 0.150, 0.160, .boeing, frame: rim, wide: 0.012); screen(.systems, on(mid + 0.090, -0.298), 0.150, 0.160, .boeing, frame: rim, wide: 0.012); wheels(on(mid + 0.225, -0.250)); for (n, w) in [3, 4, 5, 6].enumerated() { lamp(w, on(mid - 0.225, -0.235 - Float(n) * 0.022), 0.034, 0.012) }
        coaming(mid - 1.12, mid + 1.12, far: 1.36, Stuff(0x24282c, rough: 0.85, kind: .leather), drop: 0.0, stitch: 0x4a5058); modes(mid, 0.60, 0x565c60, 0x60e0ff, [("SPEED", "250"), ("HEADING", "280"), ("ALTITUDE", "11000"), ("CLIMB", "+1500")])
        deck(0x8c9294, dark: 0x4a5054, seats: Stuff(0x2a3a4c, rough: 0.6, kind: .leather), mid: mid, yokes: navy, levers: Stuff(0xd8dadc, rough: 0.4), seed: 2)
    }
}
