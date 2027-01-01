// Cockpits of the aircraft that joined later: Cessna 172, Spitfire, F-16, 747-400 and Concorde.
import CoreGraphics
import Foundation
import simd

extension Builder {
    /// A shelf of small round dials.
    private func bank(_ which: [Int], _ x: Float, _ y: Float, across: Int, step: Float, _ R: Float) { for (n, w) in which.enumerated() { dial(w, on(x + (Float(n % across) - Float(across - 1) / 2) * step, y - Float(n / across) * step), R) } }

    @_optimize(none) func skyhawk() {
        paint = 0x54575a; ahead = 0.78; top = -0.165; open = 0.75; let mid: Float = 0.27, l = mid - 0.55, r = mid + 0.55, skin = Stuff(0x9a948a, rough: 0.7), light = Stuff(0xcfcabd, rough: 0.8, kind: .cloth), seats = Stuff(0x5c4a3c, rough: 0.6, kind: .leather)
        panel(l, r, -0.52) { i in Builder.seams(i, [CGRect(x: -160, y: -222, width: 320, height: 214), CGRect(x: 170, y: -298, width: 172, height: 290), CGRect(x: 352, y: -222, width: 190, height: 214)]); i.text("CESSNA", 446, -26, 9, Ink.hex(0xd8d8d2), font: "HelveticaNeue-Light"); i.text("172S SKYHAWK", 446, -42, 6, Ink.hex(0xa8a8a2), font: "HelveticaNeue-Light"); i.text("N172SB", -90, -232, 6, Ink.hex(0xd8d8d2), font: "HelveticaNeue-Bold") }
        bank([0, 1, 2, 9, 3, 4], 0, -0.066 + top, across: 3, step: 0.098, 0.040)
        for (n, t) in [("COM 1", "118.70"), ("NAV 1", "112.30"), ("COM 2", "121.50"), ("ADF", "362"), ("XPDR", "1200")].enumerated() { radio(on(0.256, top - 0.040 - Float(n) * 0.050), 0.160, 0.046, t.0, window: t.1, keys: n == 4 ? 8 : 5) }
        bank([5, 6, 8, 5], 0.447, top - 0.100, across: 2, step: 0.074, 0.028); for (n, w) in [3, 4, 5, 6].enumerated() { lamp(w, on(-0.115 + Float(n) * 0.032, top - 0.006), 0.026, 0.008) }
        for n in 0..<8 { let q = on(-0.175 + Float(n) * 0.027, -0.440); k.pad(Stuff(n < 2 ? 0xa82018 : 0xe4e2da, rough: 0.4), q, 0.019, 0.034, 0.006, corner: 0.003, bevel: 0.002) }; for (n, t) in ["BAT", "ALT", "PUMP", "BCN", "LAND", "TAXI", "NAV", "STRB"].enumerated() { label(t, on(-0.175 + Float(n) * 0.027, -0.468), 2.1) }
        fuses(0.45, -0.455, 9, 2); vent(l + 0.045, -0.215, 0.022); vent(r - 0.045, -0.215, 0.022)
        // Push rods for the throttle and the mixture, straight out of the panel
        for (x, t, h) in [(Float(0.225), "THROTTLE", 0x141414), (0.290, "MIXTURE", 0xb01c14)] { let f = on(x, -0.470); k.turned(.alloy, f, [(0.014, 0), (0.014, 0.004), (0.007, 0.006)], sides: 20); let gas = h == 0x141414; var m = Moving(way: gas ? .lever(f.o - F3(0, 0.075, 0)) : .flaps(f.o)); var rod = Shell(); rod.tube(.steel, [f.at(0, 0, gas ? -0.035 : 0), f.at(0, 0, 0.060)], 0.0045); rod.turned(Stuff(h, rough: 0.4), f.moved(0, 0, 0.056), [(0.010, 0), (0.019, 0.008), (0.019, 0.022), (0.012, 0.027), (0, 0.027)], sides: 24)
            if gas { m.shape = rod; moving.append(m) } else { k.turned(Stuff(h, rough: 0.4), f.moved(0, 0, 0.030), [(0.010, 0), (0.019, 0.008), (0.019, 0.022), (0.012, 0.027), (0, 0.027)], sides: 24); k.tube(.steel, [f.o, f.at(0, 0, 0.032)], 0.0045) }; label(t, on(x, -0.500), 2.2) }
        do { let f = on(0.370, -0.400), n = Stuff(0xe4e2da, rough: 0.5); k.rim(.black, f, 0.010, 0.070, wide: 0.004, 0.003); var m = Moving(way: .flaps(f.o)); m.shape.tube(.alloy, [f.at(0, 0, 0), f.at(0, 0, 0.026)], 0.003); m.shape.pad(n, f.moved(0, 0, 0.024), 0.026, 0.010, 0.012, corner: 0.003); moving.append(m); label("FLAPS", on(0.370, -0.352), 2.4) }
        coaming(l, r, far: 1.30, Stuff(0x232324, rough: 0.85, kind: .leather), taper: 0.10, stitch: nil) { let q = $0 - mid; return -0.06 * q * q }
        tub(l, r, sill: -0.215, skin, floor: Stuff(0x3a3733, rough: 0.95, kind: .cloth), front: 1.30, behind: 0.30)
        k.pad(Stuff(0x2d2f31, rough: 0.6), Face(F3(mid, -0.96, 0.62), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.13, 0.24, 0.44, corner: 0.02, bevel: 0.01); k.turned(.black, Face(F3(mid - 0.066, -0.62, 0.62), x: F3(0, 0, -1), y: F3(0, 1, 0)), [(0.060, -0.004), (0.064, 0.004), (0.058, 0.012), (0, 0.012)], sides: 30) // trim wheel
        for x in [0, mid * 2] { yoke(x, -0.375, 0.50, .black, column: false); seat(x, seats, Stuff(0x4a4640, rough: 0.7), wide: 0.42, belts: .black); pedals(x) }
        for (x, q) in [(l, Float(1)), (r, -1)] { // the posts, the edge of the roof, and the frame of the door
            sill(x, -0.210, skin, wide: 0.07, front: 1.05); post([F3(x + q * 0.02, -0.21, 0.98), F3(x + q * 0.05, 0.02, 0.76), F3(x + q * 0.09, 0.27, 0.52)], light, 0.026); post([F3(x + q * 0.09, 0.27, 0.52), F3(x + q * 0.08, 0.275, 0.1), F3(x + q * 0.08, 0.27, -0.85)], light, 0.028, up: F3(1, 0, 0)); post([F3(x + q * 0.01, -0.21, -0.32), F3(x + q * 0.04, 0.05, -0.32), F3(x + q * 0.08, 0.27, -0.32)], light, 0.032)
            k.pad(light, Face(F3(x + q * 0.27, 0.262, 0.44), x: F3(1, 0, 0), y: F3(0, 0.1, -1)), 0.28, 0.12, 0.010, corner: 0.025) }
        k.sheet(light, 12, 14) { u, v in F3(l + 0.08 + (r - l - 0.16) * u, 0.270 + 0.025 * sin(u * .pi), 0.52 - 1.38 * v) }; post([F3(l + 0.09, 0.265, 0.53), F3(mid, 0.295, 0.56), F3(r - 0.09, 0.265, 0.53)], light, 0.022, up: F3(0, 1, 0))
        dress(small: l, r, sill: -0.215, light, seats, front: 0.7, stitched: 0xd8c4a4)
    }

    @_optimize(none) func spitfire() {
        paint = 0x1d1f1f; ahead = 0.76; top = -0.150; letters = Ink.hex(0xe8e4d0); let green = Stuff(0x5f7a5c, rough: 0.65), dark = Stuff(0x3f5440, rough: 0.6), hide = Stuff(0x4a2e1c, rough: 0.6, kind: .leather), brass = Stuff(0.62, 0.48, 0.22, rough: 0.35, metal: 1)
        panel(-0.36, 0.36, -0.52) { i in Builder.seams(i, [CGRect(x: -150, y: -224, width: 300, height: 214)]); i.box(-346, -340, 692, 332, Ink.hex(0x3a3d3c), 1.2, round: 40); i.text("BOOST", 252, -140, 4, Ink.hex(0xe8e4d0)); i.text("OXYGEN", -252, -140, 4, Ink.hex(0xe8e4d0)); i.text("FUEL COCK", -230, -322, 3.4, Ink.hex(0xe8e4d0)) }
        k.pad(Stuff(0x26292a, rough: 0.5), on(0, -0.262, -0.001), 0.306, 0.218, 0.006, corner: 0.012) // the panel for flying blind, on its rubber feet
        for (n, w) in [0, 1, 4, 2, 3, 9].enumerated() { dial(w, on(-0.098 + Float(n % 3) * 0.098, n < 3 ? -0.212 : -0.312, 0.006), 0.040) }
        for (x, y, w, R) in [(-0.215, -0.196, 7, 0.030), (-0.285, -0.225, 8, 0.024), (-0.215, -0.270, 8, 0.024), (-0.285, -0.300, 9, 0.024), (0.215, -0.196, 5, 0.032), (0.290, -0.220, 9, 0.026), (0.215, -0.275, 6, 0.026), (0.288, -0.292, 8, 0.024)] as [(Float, Float, Int, Float)] { dial(w, on(x, y), R) }
        for (n, w) in [3, 4, 5].enumerated() { lamp(w, on(0.200 + Float(n) * 0.034, -0.345), 0.024, 0.009) }; wheels(on(-0.215, -0.335), lever: false); for n in 0..<6 { k.toggle(on(-0.075 + Float(n) * 0.030, -0.400), up: n % 2 == 0, tip: brass) }; for q in [-1, 1] as [Float] { k.turned(brass, on(q * 0.30, -0.390), [(0.022, 0), (0.022, 0.006), (0.016, 0.020), (0.018, 0.028), (0, 0.030)], sides: 8) }
        dial(3, on(0, -0.448, 0.02), 0.050) // the big compass, low between the knees
        coaming(-0.37, 0.37, far: 1.05, Stuff(0x1a1b1b, rough: 0.9, kind: .leather), taper: 0.25, stitch: nil) { -0.45 * $0 * $0 }
        tub(-0.375, 0.375, sill: -0.170, green, floor: dark, front: 1.05, bulge: 0.07); for q in [-1, 1] as [Float] { sill(q * 0.375, -0.165, dark, wide: 0.045)
            func w(_ h: Float, _ z: Float, _ o: Float = 0.002) -> Face { wall(q * 0.375, q, h, z, sill: -0.170, bulge: 0.07, o) }
            for z in stride(from: Float(-0.55), through: 0.70, by: 0.21) { k.tube(green, stride(from: Float(0.02), through: 0.62, by: 0.06).map { w(-0.170 - $0, z, 0.006).o }, 0.012, flat: 0.5, up: F3(0, 0, 1)); for j in 0..<8 { k.turned(green, w(-0.215 - Float(j) * 0.055, z + 0.022, 0.001), [(0.0034, 0), (0.0026, 0.0016), (0, 0.0020)], sides: 8) } }
            for (h, c) in [(Float(-0.255), brass), (-0.272, Stuff.alloy), (-0.430, brass)] { k.tube(c, stride(from: Float(-0.6), through: 0.72, by: 0.12).map { w(h, $0, 0.016).o }, 0.0045) } }
        // On the left the throttle in its quadrant and the trim wheel, on the right the lever for the wheels
        k.pad(.black, Face(F3(-0.352, -0.350, 0.30), x: F3(0, 0, -1), y: F3(0, 1, 0)), 0.24, 0.115, 0.045, corner: 0.03); throttle([-0.300], y: -0.340, z: 0.30, high: 0.080, .black, wide: 0.040); throttle([-0.270], y: -0.340, z: 0.33, high: 0.045, brass, wide: 0.022)
        k.turned(dark, Face(F3(-0.335, -0.520, 0.16), x: F3(0, 0, -1), y: F3(0, 1, 0)), [(0.085, -0.008), (0.092, 0), (0.085, 0.010), (0.070, 0.006), (0, 0.006)], sides: 30, flutes: 0.04)
        let g = F3(0.330, -0.360, 0.34); k.pad(dark, Face(g + F3(0.014, 0, 0), x: F3(0, 0, 1), y: F3(0, 1, 0)), 0.20, 0.14, 0.022, corner: 0.02); k.tube(.steel, [g, g + F3(-0.035, 0.045, 0.020), g + F3(-0.045, 0.085, 0.020)], 0.008); k.turned(Stuff(0xb02018, rough: 0.4), Face(g + F3(-0.045, 0.085, 0.020), x: F3(1, 0, 0), y: F3(0, 0, 1)), [(0.012, 0), (0.017, 0.012), (0.012, 0.026), (0, 0.029)], sides: 18)
        seat(0, hide, dark, wide: 0.40, back: 0.12, belts: Stuff(0x8a7a58, rough: 0.95, kind: .cloth)); pedals()
        // A ring to hold instead of a grip, hinged halfway up
        var m = Moving(way: .stick(foot: -0.92)); let c = F3(0, -0.375, 0.36), n = 26; m.shape.tube(dark, [F3(0, -0.93, 0.40), F3(0, -0.64, 0.385), F3(0, -0.445, 0.365)], 0.016, sides: 14); m.shape.tube(.black, (0..<n).map { let a = Float($0) / Float(n) * 2 * .pi; return c + F3(sin(a) * 0.068, cos(a) * 0.072, 0) }, 0.0125, sides: 14, closed: true); m.shape.tube(.dark, [c + F3(-0.062, -0.014, 0), c + F3(0.062, -0.014, 0)], 0.008); m.shape.pad(brass, Face(c + F3(-0.032, 0.052, -0.012)), 0.040, 0.018, 0.010, corner: 0.005); m.shape.button(Stuff(0xb02018, rough: 0.4), Face(c + F3(-0.032, 0.052, -0.022)), 0.014, 0.011, 0.005); moving.append(m)
        arch(0.375, 0.395, base: -0.165, z: 0.72, lean: 0.26, dark, 0.014, power: 2.2); for q in [-1, 1] as [Float] { post([F3(q * 0.150, -0.150, 0.93), F3(q * 0.160, 0.04, 0.74), F3(q * 0.150, 0.210, 0.485)], dark, 0.011) }; post([F3(-0.150, -0.140, 0.92), F3(0, -0.128, 0.93), F3(0.150, -0.140, 0.92)], dark, 0.011, up: F3(0, 1, 0)) // the flat armoured pane between its bars
        k.pad(.black, Face(F3(0, -0.118, 0.70), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.075, 0.13, 0.040, corner: 0.012); k.turned(.black, Face(F3(0, -0.080, 0.70), x: F3(1, 0, 0), y: F3(0, 0, 1)), [(0.030, 0), (0.030, 0.014), (0.024, 0.014)], sides: 26); let glass = F3(0, -0.020, 0.70); k.tube(.black, [glass + F3(-0.036, -0.045, 0.03), glass + F3(-0.036, 0.035, -0.02), glass + F3(0.036, 0.035, -0.02), glass + F3(0.036, -0.045, 0.03)], 0.0022) // gunsight
        k.pad(.dark, Face(F3(0, 0.262, 0.52)), 0.13, 0.042, 0.020, corner: 0.018); k.pad(Stuff(0.75, 0.78, 0.82, rough: 0.05, metal: 1), Face(F3(0, 0.262, 0.499)), 0.118, 0.032, 0.002, corner: 0.014) // the mirror on top
    }

    @_optimize(none) func falcon() {
        paint = 0x3e4448; ahead = 0.80; top = -0.150; letters = Ink.hex(0xf0f0ea); let grey = Stuff(0x26292b, rough: 0.5), wall = Stuff(0x474d51, rough: 0.6)
        panel(-0.40, 0.40, -0.58) { i in Builder.seams(i, [CGRect(x: -290, y: -196, width: 184, height: 186), CGRect(x: 106, y: -196, width: 184, height: 186), CGRect(x: -96, y: -330, width: 192, height: 320)]) }
        screen(.systems, on(-0.198, -0.250), 0.124, 0.124, .fighter, frame: grey, wide: 0.022, deep: 0.012, keys: (5, 5)); screen(.radar, on(0.198, -0.250), 0.124, 0.124, .fighter, frame: grey, wide: 0.022, deep: 0.012, keys: (5, 5)); radio(on(0, -0.182), 0.180, 0.052, "DATA ENTRY", window: "UHF 251.0  STPT 3", keys: 9)
        dial(1, on(0, -0.262), 0.044); dial(0, on(-0.058, -0.355), 0.028); dial(2, on(0.058, -0.355), 0.028); dial(3, on(0, -0.420), 0.040); dial(5, on(0.318, -0.200), 0.024); dial(8, on(0.318, -0.262), 0.024); dial(6, on(0.318, -0.324), 0.024); dial(4, on(-0.318, -0.330), 0.024); wheels(on(-0.322, -0.212))
        for q in [-1, 1] as [Float] { for (n, w) in (q < 0 ? [3, 4] : [5, 6] as [Int]).enumerated() { lamp(w, on(q * (0.128 + Float(n) * 0.030), -0.166), 0.022, 0.008) } }; fuses(0, -0.520, 8)
        coaming(-0.41, 0.41, far: 1.20, Stuff(0x141516, rough: 0.95, kind: .cloth), drop: 0.07, taper: 0.35, stitch: nil) { -0.30 * $0 * $0 }; tub(-0.41, 0.41, sill: -0.200, wall); for q in [-1, 1] as [Float] { sill(q * 0.41, -0.196, grey, wide: 0.050) }
        console(-0.335, 0.15, from: -0.30, to: 0.62, wall, seed: 1, tone: 0x33383b, names: Builder.fightNames, rows: 8, across: 3); console(0.335, 0.15, from: -0.30, to: 0.20, wall, seed: 6, tone: 0x33383b, names: Builder.fightNames, rows: 4, across: 3); k.pad(wall, Face(F3(0.335, -0.96, 0.42), x: F3(1, 0, 0), y: F3(0, 0, 1)), 0.15, 0.40, 0.49, corner: 0.012, bevel: 0.006)
        throttle([-0.345], y: -0.467, z: 0.30, high: 0.090, .rubber, grip: true); sideStick(0.335, -0.375, 0.38, .rubber, rest: grey); pedals()
        seat(0, Stuff(0x3d4236, rough: 0.92, kind: .cloth), Stuff(0x26292b, rough: 0.6), wide: 0.42, back: 0.40, high: 0.08, ejects: true); thrower(w: 0.17, high: 0.09) // leaning well back, under a bubble with no frame ahead
        dress(jet: 0.41, sill: -0.200, Stuff(0x565c60, rough: 0.55), mirrors: false, tone: 0x33383b)
    }

    @_optimize(none) func jumbo() {
        sharp = 1.7; paint = 0x8a7d68; ahead = 0.90; top = -0.195; let mid: Float = 0.53, rim = Stuff(0x2e2c28, rough: 0.5), brown = Stuff(0x3e382f, rough: 0.55)
        panel(mid - 1.10, mid + 1.10, -0.60) { i in for x in [0, 1060] as [CGFloat] { Builder.seams(i, [CGRect(x: x - 246, y: -224, width: 470, height: 216)]) }; Builder.seams(i, [CGRect(x: 236, y: -224, width: 588, height: 216)]); i.text("747-400", 530, -14, 5, Ink.hex(0xf4f0e4), font: "HelveticaNeue-Bold") }
        for x in [0, mid * 2] { let q: Float = x == 0 ? 1 : -1; screen(.flight, on(x - q * 0.120, -0.306), 0.180, 0.180, .boeing, frame: rim, wide: 0.012); screen(.navigation, on(x + q * 0.092, -0.306), 0.180, 0.180, .boeing, frame: rim, wide: 0.012) }
        screen(.engines, on(mid, -0.306), 0.180, 0.180, .boeing, frame: rim, wide: 0.012); screen(.systems, on(mid, -0.500), 0.170, 0.150, .boeing, frame: rim, wide: 0.012); dial(1, on(mid - 0.190, -0.240), 0.028); dial(0, on(mid - 0.190, -0.310), 0.028); dial(2, on(mid - 0.190, -0.380), 0.028); wheels(on(mid + 0.190, -0.245)); for (n, w) in [3, 4, 5, 6].enumerated() { lamp(w, on(mid + 0.190, -0.345 - Float(n) * 0.018), 0.036, 0.011) }
        coaming(mid - 1.12, mid + 1.12, far: 1.36, Stuff(0x2a2724, rough: 0.85, kind: .leather), drop: 0.0, stitch: nil); modes(mid, 0.74, 0x6a6050, 0xffffff, [("IAS / MACH", "290"), ("HEADING", "280"), ("VERT SPEED", "+1200"), ("ALTITUDE", "35000"), ("A/P ENGAGE", "CMD")])
        deck(0x94886f, dark: 0x5a5140, seats: Stuff(0x6a5a44, rough: 0.92, kind: .cloth), mid: mid, yokes: brown, levers: Stuff(0xe6e2d6, rough: 0.4), seed: 6, engines: 4)
        dress(deck: mid, tone: 0x94886f, dark: 0x544a3a, print: 0xf4f0e4, sideSticks: false)
    }

    @_optimize(none) func concorde() {
        sharp = 1.7; paint = 0x5c6668; ahead = 0.86; top = -0.180; letters = Ink.hex(0xf0ede0); let mid: Float = 0.42, black = Stuff(0x1e2021, rough: 0.5)
        panel(mid - 1.10, mid + 1.10, -0.60) { i in for x in [0, 840] as [CGFloat] { Builder.seams(i, [CGRect(x: x - 176, y: -330, width: 352, height: 322)]) }; Builder.seams(i, [CGRect(x: 186, y: -330, width: 468, height: 322)]); for n in 0..<4 { i.text("ENGINE \(n + 1)", 234 + CGFloat(n) * 74, -20, 3.6, Ink.hex(0xf0ede0)) }; i.text("MACH 2.04 MAX", -120, -318, 3.4, Ink.hex(0xffc060)) }
        for x in [0, mid * 2] { dial(1, on(x, -0.246), 0.056); dial(3, on(x, -0.372), 0.052); dial(0, on(x - 0.122, -0.236), 0.044); dial(2, on(x + 0.122, -0.236), 0.044); dial(9, on(x - 0.116, -0.342), 0.034); dial(4, on(x + 0.116, -0.342), 0.034) }
        for n in 0..<4 { let x = 0.234 + Float(n) * 0.074; for (r, w) in [5, 6, 8, 5].enumerated() { dial(w, on(x, -0.240 - Float(r) * 0.066), 0.0265) } } // a column for each engine
        screen(.engines, on(0.575, -0.252), 0.110, 0.100, .fighter, frame: black, wide: 0.008); wheels(on(0.575, -0.345)); for (n, w) in [3, 4, 5, 6].enumerated() { lamp(w, on(0.560 + Float(n % 2) * 0.034, -0.446 - Float(n / 2) * 0.018), 0.028, 0.011) }
        // The lever that lowers the nose
        let v = on(0.625, -0.300); label("VISOR / NOSE", v.moved(0, 0.036), 2.4); k.rim(.black, v, 0.008, 0.046, wide: 0.004, 0.003); k.tube(.steel, [v.at(0, 0.012), v.at(0, 0.012, 0.028)], 0.003); k.pad(Stuff(0xe4e2da, rough: 0.4), v.moved(0, 0.012, 0.026), 0.024, 0.010, 0.010, corner: 0.003)
        coaming(mid - 1.12, mid + 1.12, far: 1.36, Stuff(0x1f2122, rough: 0.88, kind: .leather), drop: 0.0, stitch: nil); modes(mid, 0.62, 0x50595b, 0xffb040, [("SPEED", "M 2.00"), ("TRACK", "288"), ("DATUM", "ATT"), ("ALTITUDE", "55000"), ("AUTOLAND", "ARM")])
        deck(0x76807f, dark: 0x434c4d, seats: Stuff(0x7a4a34, rough: 0.9, kind: .cloth), mid: mid, yokes: nil, levers: Stuff(0xe2e0d8, rough: 0.4), seed: 9, engines: 4)
        // Control wheels shaped like a ram's horns
        for x in [0, mid * 2] { let hub = F3(x, -0.395, 0.52); var m = Moving(way: .yoke(hub)); m.shape.pad(black, Face(hub + F3(0, 0, 0.012), y: F3(0, 1, 0.12)), 0.090, 0.056, 0.040, corner: 0.020, bevel: 0.010)
            for q in [-1, 1] as [Float] { m.shape.tube(black, [hub + F3(q * 0.035, 0, 0), hub + F3(q * 0.085, 0.030, -0.004), hub + F3(q * 0.135, 0.028, -0.010), hub + F3(q * 0.158, -0.010, -0.016), hub + F3(q * 0.140, -0.052, -0.020), hub + F3(q * 0.115, -0.070, -0.022)], 0.0165, flat: 0.9, up: F3(0, 0, 1), sides: 14, grow: { [0.8, 0.85, 1, 1.1, 1.1, 0.7][Int(($0 * 5).rounded())] }); m.shape.button(q < 0 ? Stuff(0xb02018, rough: 0.4) : .dark, Face(hub + F3(q * 0.140, 0.024, -0.030)), 0.013, 0.013, 0.005) }
            moving.append(m); k.tube(black, [hub + F3(0, -0.02, 0.04), F3(x, -0.62, 0.58), F3(x, -0.96, 0.54)], 0.028, sides: 16) }
        dress(deck: mid, tone: 0x76807f, dark: 0x3e4748, print: 0xf0ede0, sideSticks: false)
    }
}
