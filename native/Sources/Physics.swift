// Flight model, ported from web/physics.js. Controls are fly-by-wire: the stick asks
// for a g-load and roll rate, and with it centred the aircraft holds its climb angle.
import Foundation
import simd

struct Spec {
    let id: String, name: String
    var type = "" // which real aircraft, or empty for one of our own. id is then the one of ours it is built like
    var key: String { type.isEmpty ? id : type }
    let vs, vmax, thrust, thrustFade, roll, gMax, gMin, spool: Double
    var gearHeight: Double
    var gearFixed = false
    let cruise: Double
    var length: Double
    let maxSink, ceiling: Double
    var climb = 0.75 // how thrust falls with thinner air. A small number means it gets much faster high up, as a ramjet does
    var shape: String? // a FlightGear aircraft drawn instead of ours
    var look: String { shape ?? key }
    var tail = 0.0, wheel = 0.0 // a tail wheel: how far the nose points up when parked, in degrees, and how far ahead of the middle the main wheels are
    var eye = D3(0, 0.88, 0.15), pipes: [D3] = [] // where the pilot's eyes are and where the flames leave, in its own axes: x left, y up, z forward, in metres, as in Tools/planes.swift
    var mach = 0.0 // where the air starts to hold it back hard, or 0
    var quick = 1.0 // how fast it answers the controls. Heavy aircraft take their time
    // Fuel. range: how far a full tank goes, in km, at its usual height and speed. share: how much of the full weight is fuel.
    var range = 0.0, level = 3000.0, pace = 80.0, share = 0.0
    /// The part of full thrust that steady flight takes.
    var needed: Double {
        let rho = exp(-level / 8800), kd = thrust * (1 - thrustFade) / (vmax * vmax), n = rho * (pace / vs) * (pace / vs)
        return clamp((kd * rho * pace * pace + 0.075 * 9.81 / max(n, 0.4)) / (thrust * max(0.1, 1 - thrustFade * pace / vmax) * pow(rho, climb)), 0.1, 1)
    }
    static func flow(_ power: Double, _ boost: Double, _ rho: Double, _ climb: Double) -> Double { (0.06 + 0.94 * power + 2 * boost) * pow(rho, climb) }
    /// Seconds a full tank lasts at full power near the sea.
    var tank: Double { range * 1000 / pace * Self.flow(needed, 0, exp(-level / 8800), climb) }
    /// Built like a fighter: one pilot under glass, afterburners, quick on the controls.
    var fast: Bool { id == "jet" || long }
    /// The big dart shape, and what comes with it: two wide engines and long runways.
    var long: Bool { id == "hyper" || endless }
    /// The fastest of all, called Infinity.
    var endless: Bool { id == "endless" }

    static let all = [
        Spec(id: "prop", name: "Prop plane", vs: 26, vmax: 100, thrust: 5.2, thrustFade: 0.45, roll: 130, gMax: 6, gMin: -3, spool: 1.6, gearHeight: 1.45, gearFixed: true, cruise: 75, length: 7.6, maxSink: 5, ceiling: 7600, tail: 11.3, wheel: 1.4, range: 1500, level: 2400, pace: 82, share: 0.12),
        Spec(id: "jet", name: "Fighter jet", vs: 62, vmax: 400, thrust: 11.5, thrustFade: 0, roll: 220, gMax: 8.5, gMin: -3, spool: 0.6, gearHeight: 2.15, cruise: 210, length: 15.5, maxSink: 6.5, ceiling: 17000, eye: D3(0, 0.88, 4.0), pipes: [D3(0.5, 0, -7.3), D3(-0.5, 0, -7.3)], range: 3500, level: 11_000, pace: 270, share: 0.25),
        Spec(id: "airliner", name: "Airliner", vs: 66, vmax: 265, thrust: 3.3, thrustFade: 0.25, roll: 34, gMax: 2.5, gMin: 0, spool: 0.28, gearHeight: 3.7, cruise: 170, length: 38, maxSink: 5.5, ceiling: 13000, eye: D3(0.53, 0.80, 16.2), mach: 0.88, quick: 0.7, range: 9000, level: 10_000, pace: 235, share: 0.25),
        Spec(id: "hyper", name: "Hypersonic", vs: 70, vmax: 720, thrust: 19, thrustFade: 0, roll: 150, gMax: 8, gMin: -3, spool: 0.45, gearHeight: 2.4, cruise: 320, length: 28, maxSink: 6.5, ceiling: 34000, climb: 0.22, eye: D3(0, 0.88, 9.2), pipes: [D3(4.2, 0, -10.4), D3(-4.2, 0, -10.4)], range: 9000, level: 21_000, pace: 950, share: 0.3),
        Spec(id: "endless", name: "Infinity", vs: 72, vmax: 820, thrust: 22, thrustFade: 0, roll: 140, gMax: 7.5, gMin: -3, spool: 0.45, gearHeight: 2.4, cruise: 320, length: 28, maxSink: 6.5, ceiling: .infinity, climb: 0.22, eye: D3(0, 0.88, 9.2), pipes: [D3(4.2, 0, -10.4), D3(-4.2, 0, -10.4)]),
    ]
    /// Real aircraft, with figures from their makers and published handbooks, rounded. Speeds in metres a second, thrust as push for its weight.
    static let real = [
        Spec(id: "prop", name: "Extra 300", type: "extra", vs: 28, vmax: 90, thrust: 5.6, thrustFade: 0.45, roll: 260, gMax: 8, gMin: -6, spool: 1.6, gearHeight: 1.35, gearFixed: true, cruise: 78, length: 6.95, maxSink: 5, ceiling: 4900, tail: 11.5, wheel: 0.88, eye: D3(0, 0.76, -1.05), range: 940, level: 2400, pace: 85, share: 0.14),
        Spec(id: "prop", name: "Cirrus SR22", type: "sr22", vs: 33, vmax: 94, thrust: 3.4, thrustFade: 0.45, roll: 85, gMax: 3.8, gMin: -1.9, spool: 1.4, gearHeight: 1.28, gearFixed: true, cruise: 80, length: 7.92, maxSink: 5, ceiling: 5300, eye: D3(0.29, 0.63, -0.25), quick: 0.85, range: 1900, level: 2400, pace: 90, share: 0.15),
        Spec(id: "jet", name: "F/A-18 Hornet", type: "f18", vs: 60, vmax: 365, thrust: 10, thrustFade: 0, roll: 220, gMax: 7.5, gMin: -3, spool: 0.6, gearHeight: 2.11, cruise: 205, length: 17.1, maxSink: 7.5, ceiling: 15_200, climb: 0.38, eye: D3(0, 0.95, 5.0), pipes: [D3(0.49, 0, -6.6), D3(-0.49, 0, -6.6)], mach: 1.8, range: 2000, level: 11_000, pace: 255, share: 0.28),
        Spec(id: "jet", name: "F-22 Raptor", type: "f22", vs: 58, vmax: 420, thrust: 12, thrustFade: 0, roll: 200, gMax: 9, gMin: -3, spool: 0.6, gearHeight: 2.05, cruise: 215, length: 18.9, maxSink: 6.5, ceiling: 19_800, climb: 0.3, eye: D3(0, 0.85, 5.8), pipes: [D3(0.61, 0, -6.8), D3(-0.61, 0, -6.8)], mach: 2.25, range: 2960, level: 12_000, pace: 270, share: 0.28),
        Spec(id: "airliner", name: "Airbus A320", type: "a320", vs: 62, vmax: 205, thrust: 3.3, thrustFade: 0.25, roll: 28, gMax: 2.5, gMin: 0, spool: 0.25, gearHeight: 3.8, cruise: 150, length: 37.6, maxSink: 5.5, ceiling: 12_100, climb: 0.3, eye: D3(0.53, 0.95, 14.35), mach: 0.82, quick: 0.65, range: 6100, level: 10_600, pace: 230, share: 0.24),
        Spec(id: "airliner", name: "Boeing 737-800", type: "b738", vs: 63, vmax: 205, thrust: 3.4, thrustFade: 0.25, roll: 28, gMax: 2.5, gMin: 0, spool: 0.25, gearHeight: 3.345, cruise: 150, length: 39.5, maxSink: 5.5, ceiling: 12_500, climb: 0.3, eye: D3(0.53, 0.90, 16.15), mach: 0.82, quick: 0.65, range: 5400, level: 10_600, pace: 230, share: 0.26),
        Spec(id: "airliner", name: "Boeing 787-9", type: "b789", vs: 65, vmax: 215, thrust: 3.4, thrustFade: 0.25, roll: 24, gMax: 2.5, gMin: 0, spool: 0.22, gearHeight: 5.0, cruise: 155, length: 62.8, maxSink: 5.5, ceiling: 13_100, climb: 0.25, eye: D3(0.55, 1.10, 27.0), mach: 0.89, quick: 0.5, range: 14_000, level: 11_500, pace: 250, share: 0.4),
        Spec(id: "hyper", name: "SR-71 Blackbird", type: "sr71", vs: 72, vmax: 340, thrust: 7, thrustFade: 0, roll: 90, gMax: 3, gMin: -1, spool: 0.4, gearHeight: 2.35, cruise: 230, length: 32.7, maxSink: 5.5, ceiling: 26_000, climb: 0.08, eye: D3(0, 0.98, 14.25), pipes: [D3(4.55, 0.02, -10.0), D3(-4.55, 0.02, -10.0)], mach: 3.3, quick: 0.7, range: 5400, level: 20_500, pace: 940, share: 0.45),
        Spec(id: "prop", name: "Cessna 172", type: "c172", vs: 25, vmax: 76, thrust: 2.8, thrustFade: 0.45, roll: 70, gMax: 3.8, gMin: -1.5, spool: 1.5, gearHeight: 1.26, gearFixed: true, cruise: 60, length: 8.28, maxSink: 5, ceiling: 4300, eye: D3(0.27, 0.62, -0.25), quick: 0.8, range: 1180, level: 2400, pace: 63, share: 0.13),
        Spec(id: "prop", name: "Spitfire Mk IX", type: "spit", vs: 38, vmax: 158, thrust: 6, thrustFade: 0.40, roll: 140, gMax: 8, gMin: -3, spool: 1.4, gearHeight: 1.80, cruise: 110, length: 9.47, maxSink: 5, ceiling: 13_000, climb: 0.45, tail: 13.0, wheel: 0.62, eye: D3(0, 0.80, -1.42), range: 700, level: 6000, pace: 145, share: 0.11),
        Spec(id: "jet", name: "F-16 Falcon", type: "f16", vs: 61, vmax: 400, thrust: 11, thrustFade: 0, roll: 270, gMax: 9, gMin: -3, spool: 0.65, gearHeight: 1.95, cruise: 210, length: 15.06, maxSink: 6, ceiling: 15_200, climb: 0.36, eye: D3(0, 0.90, 4.25), pipes: [D3(0, 0, -6.4)], mach: 2.0, range: 2100, level: 11_000, pace: 260, share: 0.26),
        Spec(id: "airliner", name: "Boeing 747-400", type: "b744", vs: 68, vmax: 215, thrust: 3.5, thrustFade: 0.25, roll: 20, gMax: 2.5, gMin: 0, spool: 0.2, gearHeight: 5.4, cruise: 160, length: 70.7, maxSink: 5.5, ceiling: 13_700, climb: 0.25, eye: D3(0.53, 2.62, 26.9), mach: 0.90, quick: 0.42, range: 13_400, level: 10_700, pace: 253, share: 0.41),
        Spec(id: "airliner", name: "Concorde", type: "conc", vs: 74, vmax: 275, thrust: 5.4, thrustFade: 0, roll: 40, gMax: 2.5, gMin: 0, spool: 0.3, gearHeight: 5.05, cruise: 190, length: 61.7, maxSink: 5.5, ceiling: 18_900, climb: 0.03, eye: D3(0.42, 0.72, 27.6), pipes: [D3(4.56, -1.92, -18.5), D3(5.94, -1.92, -18.5), D3(-4.56, -1.92, -18.5), D3(-5.94, -1.92, -18.5)], mach: 2.04, quick: 0.6, range: 7200, level: 15_000, pace: 545, share: 0.5),
        Spec(id: "airliner", name: "Airbus A380", type: "a388", vs: 66, vmax: 215, thrust: 3.3, thrustFade: 0.25, roll: 18, gMax: 2.5, gMin: 0, spool: 0.18, gearHeight: 5.92, cruise: 160, length: 72.7, maxSink: 5.5, ceiling: 13_100, climb: 0.25, eye: D3(0.55, 1.45, 29.6), mach: 0.89, quick: 0.38, range: 15_000, level: 11_500, pace: 252, share: 0.44),
        Spec(id: "airliner", name: "Boeing 777-300ER", type: "b77w", vs: 66, vmax: 215, thrust: 3.5, thrustFade: 0.25, roll: 22, gMax: 2.5, gMin: 0, spool: 0.2, gearHeight: 4.99, cruise: 160, length: 73.9, maxSink: 5.5, ceiling: 13_100, climb: 0.25, eye: D3(0.55, 1.18, 29.5), mach: 0.89, quick: 0.45, range: 13_600, level: 11_000, pace: 252, share: 0.43),
        Spec(id: "jet", name: "F-15 Eagle", type: "f15", vs: 60, vmax: 440, thrust: 11.5, thrustFade: 0, roll: 210, gMax: 9, gMin: -3, spool: 0.6, gearHeight: 2.10, cruise: 220, length: 19.4, maxSink: 6.5, ceiling: 19_800, climb: 0.3, eye: D3(0, 1.08, 3.95), pipes: [D3(0.72, -0.04, -9.3), D3(-0.72, -0.04, -9.3)], mach: 2.5, range: 2800, level: 12_000, pace: 270, share: 0.28),
        Spec(id: "prop", name: "P-51 Mustang", type: "p51", vs: 45, vmax: 196, thrust: 5.4, thrustFade: 0.40, roll: 130, gMax: 8, gMin: -3, spool: 1.4, gearHeight: 1.90, cruise: 115, length: 9.83, maxSink: 5, ceiling: 12_800, climb: 0.45, tail: 12.0, wheel: 0.62, eye: D3(0, 0.82, -1.45), range: 2700, level: 7600, pace: 162, share: 0.17),
    ]
    static let every = all + real
    static func named(_ key: String) -> Spec { every.first { $0.key == key } ?? all[0] }
    /// The one of ours it is built like, for everything that goes by the kind of aircraft.
    static func kind(_ key: String) -> String { named(key).id }
}

struct Stick { var pitch = 0.0, roll = 0.0, yaw = 0.0, brake = false, turbo = false, back = false } // back: pushed backwards while parked
struct Surroundings { var up: D3, alt: Double, ground: Double?, slope = 0.0, wind = D3.zero, grip = 1.0 } // grip: how well tyres hold, 1 on a dry runway

/// How well a landing went, out of 100.
struct Landing {
    static let gentle = 1.53 // 300 feet a minute, what airline pilots call a normal landing
    var tailStrike = false
    var sink = 0.0, along = 0.0, right = 0.0, off = 0.0, bounces = 0, runway = "", cross = 0.0 /* wind across the runway, more than 0 from the left */, strict = false // strict: marked as in the harder landing challenges. metres a second, metres past the runway's end, metres off its centre, degrees off its direction
    var parts: [(String, Int, Int)] {
        func part(_ most: Double, _ error: Double, _ free: Double, _ worst: Double) -> Int { Int((most * clamp(1 - (error - free) / (worst - free), 0, 1)).rounded()) }
        let on = !runway.isEmpty
        return [("Softness", max(0, (strict ? part(40, sink, 1.0, 2.8) - 14 * bounces : part(40, sink, Landing.gentle, 5) - 8 * bounces)), 40), ("Centreline", on ? part(25, abs(right), 1.5, strict ? 8 : 16) : 0, 25),
                ("Touchdown spot", on ? part(25, abs(along - Approach.touch), strict ? 30 : 60, strict ? 180 : 500) : 0, 25), ("Straightness", on ? part(10, abs(off), 2, strict ? 8 : 14) : 0, 10)]
    }
    var total: Int { max(0, parts.reduce(0) { $0 + $1.1 } - (tailStrike ? 20 : 0)) } // a tail strike costs 20
}

extension Spec {
    /// How far the nose may point up with the wheels on the ground before the tail touches it, in degrees. None for tail-wheel aircraft, which sit on theirs.
    var tailClearance: Double? {
        guard tail == 0 else { return nil }
        if let a = ["a320": 11.7, "b738": 11, "b789": 10, "b744": 12.5, "a388": 13.5, "b77w": 9, "conc": 15][type] { return a }
        return id == "airliner" ? 11.5 : 15.5
    }
}

struct Aircraft {
    static let g0 = 9.81, stallAngle = 15 * rad
    let spec: Spec
    var pos, f, u, vel: D3
    var throttle, power: Double
    var flaps = 0.0, flapPos = 0.0, gear: Bool, gearPos: Double
    var airbrake = false, onGround: Bool
    var p = 0.0, q = 0.0, r = 0.0
    var g = 1.0, alpha = 0.0, beta = 0.0, stall = false, ias: Double, airTime = 0.0
    var hold: Double? = 0, holdDelay = 0.0
    var stick = D3.zero // where the controls are: pitch, roll and yaw, each from -1 to 1
    var crashed: String?
    var hopped = false // in the air because the ground fell away or threw it up, for the first seconds
    var touchdown: Double?
    var tailStrike = false, tailDown = false // tailStrike: set the moment the tail first touches. tailDown: still touching, so it is told once
    /// Airliners whose engine sleeves slide back after landing. reverse: how far open they are now. It only shows, and does not change how the aircraft slows.
    static let reversers: Set<String> = ["b738", "a320", "b789", "b744", "a388", "b77w"]
    var reverse = 0.0, slowing = false
    // Turbo: up to 80% more thrust while held. It lasts 8 seconds and takes 24 to fill up again.
    var boost = 0.0, charge = 1.0, spent = false
    var tame = false // flown by the autopilot: Infinity then obeys the air like the rest
    var fuel = 1.0, endless = false // how full the tank is, and whether it stays that way
    var burn: Double { spec.range > 0 && !endless ? Spec.flow(power, boost, thinness, spec.climb) / spec.tank : 0 } // part of a tank a second
    private var thinness = 1.0
    /// Its weight against a full tank's. A light aircraft climbs better and can fly slower.
    var weight: Double { 1 - spec.share * (1 - fuel) }
    /// On the ground the lowest third of the throttle sets a steady speed, up to 15 metres a second, instead of pushing harder and harder.
    static let taxiThrottle = 0.3, taxiSpeed = 15.0, backwards = 2.5
    func taxis(_ s: Stick) -> Bool { onGround && !s.turbo && throttle <= Self.taxiThrottle + 1e-9 && length(vel) < 25 }
    static func sound(_ alt: Double) -> Double { max(295, 340.3 - 0.0041 * alt) }
    /// How hard the engines look and sound, a little over 1 on turbo.
    var glow: Double { max(power, boost * 0.95) + boost * 0.12 }

    init(spec: Spec, pos: D3, f: D3, u: D3, speed: Double, throttle: Double = 0.6, onGround: Bool = false) {
        self.spec = spec; self.pos = pos
        self.f = normalize(f); self.u = normalize(reject(u, normalize(f)))
        vel = normalize(f) * speed
        self.throttle = throttle; power = throttle; self.onGround = onGround; ias = speed
        gear = onGround || spec.gearFixed; gearPos = gear ? 1 : 0
    }
    var right: D3 { cross(f, u) }

/// How close the wings are to letting go, from 0 to 1. The air starts to shake them well before they do.
    var edge: Double { onGround || spec.endless ? 0 : clamp((abs(alpha) / Self.stallAngle - 0.70) / 0.23, 0, 1) * clamp(ias / (spec.vs * 0.5), 0, 1) }
        mutating func step(_ input: Stick, _ dt: Double, _ env: inout Surroundings, assist: Bool) {
        if crashed != nil { return }
        let up = env.up, G = Self.g0
        power = approach(power, fuel > 0 ? throttle : 0, spec.spool * dt)
        fuel = max(0, fuel - burn * dt)
        // Run dry, it has to be let go of before it starts again, or it would stutter.
        if !input.turbo { spent = false } else if charge <= 0 { spent = true }
        let burning = input.turbo && !spent && fuel > 0
        charge = clamp(charge + (burning ? -dt / 8 : dt / 24), 0, 1); boost = approach(boost, burning ? 1 : 0, 3 * dt)
        flapPos = approach(flapPos, flaps, 0.5 * dt)
        if slowing, !onGround || length(vel) < 30 || throttle > 0.5 { slowing = false }
        reverse = approach(reverse, slowing ? 1 : 0, (slowing ? 0.8 : 0.5) * dt)
        gearPos = approach(gearPos, gear ? 1 : 0, 0.45 * dt)
        stick = D3(approach(stick.x, clamp(input.pitch, -1, 1), 5 * dt), approach(stick.y, clamp(input.roll, -1, 1), 5 * dt), approach(stick.z, clamp(input.yaw, -1, 1), 5 * dt))

        // With the gear down and fast enough to fly, it flies like any other, so that it can be landed on a runway.
        if spec.endless && !onGround && !tame && !(gear && length(vel) > spec.vs && length(vel) < spec.vmax) { defy(input, dt, &env, assist: assist); return }

        let air = vel - env.wind // the wings only feel the air going past
        var V = max(length(air), 0.01)
        let vh = V > 1 ? air / V : f
        var rt = right
        alpha = V > 1 ? atan2(-dot(air, u), dot(air, f)) : 0
        beta = V > 1 ? asin(clamp(dot(air, rt) / V, -1, 1)) : 0

        let rho = exp(-min(max(env.alt, -400), spec.endless ? 30_000 : .infinity) / 8800), m = weight, vs = spec.vs * (1 - 0.13 * flapPos) * m.squareRoot()
        thinness = rho
        // For Infinity the air never gets thinner than at 30 km, so it flies and steers the same however high it goes.
        let nAvail = rho * (V / vs) * (V / vs)
        ias = V * sqrt(rho)
        let eff = clamp(ias / vs, 0, 1)

        // Forces
        let L = normalize(cross(rt, vh)), x = alpha / Self.stallAngle, ax = abs(x)
        let lift = (x < 0 ? -1.0 : 1.0) * (ax <= 1 ? ax : max(0.35, 1 - (ax - 1) * 1.4))
        // Close to the ground the air cushions the wings. Only a fast sink is pushed back on, so that it never floats along the runway.
        let gap = onGround ? 1 : clamp((env.alt - spec.gearHeight - (env.ground ?? -1e4)) / (spec.length * 0.9), 0, 1), cushion = (1 - gap) * (1 - gap)
        let n = clamp(nAvail * lift + cushion * clamp((-dot(vel, up) - 1) * 0.06, 0, 0.2) * clamp(nAvail, 0, 1), -12, 12)
        g = n
        stall = !onGround && (ax > 0.93 || nAvail < 1.02)
        let thin = env.alt > spec.ceiling * 0.8 ? clamp(1 - (env.alt / spec.ceiling - 0.8) * 3, 0.05, 1) : 1
        let taxi = taxis(input), thrust = taxi ? 0 : spec.thrust / m * (power + 0.8 * boost) * max(0.1, 1 - spec.thrustFade * clamp(V / spec.vmax, 0, 1.4)) * pow(rho, spec.climb) * thin
        let kd = spec.thrust / m * (1 - spec.thrustFade) / (spec.vmax * spec.vmax)
        let over = spec.mach > 0 ? max(0, V / Self.sound(env.alt) - spec.mach * 0.97) : 0, wall = 1 + 150 * over * over // shock waves near its top speed
        let dirty = 1 + (spec.gearFixed ? 0 : 1.6 * gearPos) + 1.8 * flapPos + (airbrake ? 4 : 0)
        // Within a wing's reach of the ground the air cannot curl round the wingtips, so holding the aircraft up costs less.
        let drag = kd * rho * V * V * (dirty * wall) + 0.075 * (1 - 0.45 * cushion) * G * n * n / max(nAvail, 0.4) + (ax > 1 ? 2.5 * eff : 0)
        var a = up * -G
        a += L * (n * G)
        a += f * thrust
        a -= vh * drag
        a -= rt * (beta * nAvail * G * 0.6)

        // Attitude
        let sinG = dot(vh, up), cosG = sqrt(max(0, 1 - sinG * sinG))
        let upPerp = cosG > 0.02 ? normalize(reject(up, vh)) : L
        let cosBank = dot(L, upPerp), bank = atan2(-dot(rt, up), dot(u, up))
        if !onGround {
            var n0 = cosBank > 0 ? cosG / max(cosBank, 0.42) : cosG * cosBank
            let gamma = asin(clamp(sinG, -1, 1))
            if abs(input.pitch) > 0.03 || nAvail < 1.1 || cosBank < 0.2 { hold = nil; holdDelay = 0.3 } else {
                holdDelay -= dt
                if holdDelay <= 0 {
                    if hold == nil { hold = assist && abs(gamma) < 2.5 * rad ? 0 : gamma }
                    n0 += clamp((hold! - gamma) * V * 0.8 / G, -0.5, 0.5)
                }
            }
            let s = input.pitch, nCmd = s >= 0 ? n0 + s * (spec.gMax - n0) : n0 - s * (spec.gMin - n0)
            let xCmd = clamp(nCmd / max(nAvail, 0.05), -0.8, assist ? 0.9 : 1.25)
            let pathRate = (n - cosG * cosBank) * G / max(V, 15)
            let qCmd = clamp((xCmd * Self.stallAngle - alpha) * 4.5, -1.3, 1.3) + clamp(pathRate, -1.5, 1.5)
            var pCmd = input.roll * spec.roll * rad * eff
            if assist && abs(s) < 0.7 && cosG > 0.35 {
                let most = min(60, spec.roll * 1.2) * rad
                if abs(bank) > most + 0.1 { pCmd = (bank > 0 ? -1 : 1) * min(1.6, spec.roll * rad) * eff }
                else if abs(input.roll) < 0.05 { pCmd = clamp(-bank * 0.9, -0.45, 0.45) * eff }
                else if input.roll * bank > 0 { pCmd *= clamp((most - abs(bank)) * 5, 0, 1) }
            }
            if !assist && stall && nAvail > 0.3 { pCmd += sin(airTime * 2.3) * 1.8 * clamp(ax - 0.9, 0, 0.5) }
            let rCmd = (beta + input.yaw * 14 * rad) * 3 * eff
            p += (pCmd - p) * min(1, dt * 7 * spec.quick)
            q += (qCmd - q) * min(1, dt * 9 * spec.quick)
            r += (rCmd - r) * min(1, dt * 5 * spec.quick)
            airTime += dt
        } else {
            let pitchNow = asin(clamp(dot(f, up), -1, 1)), canRotate = clamp((V / vs - 0.8) * 4, 0, 1)
            q = clamp((atan(env.slope) + max(0, input.pitch) * canRotate * 12 * rad - pitchNow) * 3, -0.35, 0.22)
            p = -bank * 5
            r = clamp(input.yaw + input.roll, -1, 1) * 0.55 * clamp(length(vel) / 6, 0.4, 1) / (1 + V * V / 900) // it can also turn on the spot
        }
        func turn(_ axis: D3, _ t: Double, _ me: inout Aircraft) { me.f = rotate(me.f, axis, t); me.u = rotate(me.u, axis, t) }
        turn(rt, q * dt, &self); turn(f, p * dt, &self); turn(u, -r * dt, &self)
        f = normalize(f); u = normalize(reject(u, f))

        // Motion
        vel += a * dt
        if onGround {
            rt = right
            vel -= rt * (dot(vel, rt) * min(1, dt * 8 * env.grip * env.grip))
            if taxi {
                let now = dot(vel, f), want = input.back ? -Self.backwards : fuel > 0 ? throttle / Self.taxiThrottle * Self.taxiSpeed : 0
                vel += f * (approach(now, want, 1.8 * dt) - now)
            }
            V = length(vel)
            let brake = ((taxi ? 0 : 0.25) + (input.brake ? 5.5 * env.grip : 0)) * dt
            vel = V > brake ? vel * (1 - brake / V) : .zero
        }
        pos += vel * dt
        env.alt += dot(vel, up) * dt

        // Ground
        guard let ground = env.ground else { return }
        let wheels = ground + spec.gearHeight * (gearPos > 0.95 || onGround ? 1 : 0.45)
        let tipped = asin(clamp(dot(f, up), -1, 1)) - atan(env.slope)
        if let limit = spec.tailClearance, gearPos > 0.95, env.alt < wheels + 0.6 {
            if tipped > limit * rad { if !tailDown { tailStrike = true; tailDown = true } } else if tipped < (limit - 2) * rad { tailDown = false }
        } else if env.alt > wheels + 3 { tailDown = false }
        let climb = dot(vel, up), slope = env.slope, vHoriz = length(reject(vel, up)), rolling = ias < spec.vs * 0.8 // too slow for the wings to carry it
        func soaked(_ v: Double) -> Double { rolling ? min(v, 1.5) : v } // at taxi speed the wheels soak up a bump rather than throw the aircraft off it
        if onGround {
            let rise = soaked(slope * vHoriz)
            if slope > 0.45 && V > 12 { // a bank or a bump slows a rolling aircraft down. Only a fast one is wrecked
                if V > max(30, spec.vs * 0.8) { crashed = "You ran into a slope"; return }
                vel *= max(0, 1 - 6 * dt)
            }
            if env.alt > wheels + (rolling ? 3 : 0.4) && climb > rise + 0.15 { onGround = false; airTime = 0; hopped = true; return }
            if rolling || climb <= rise + 0.15 || env.alt < wheels {
                if rolling || climb < rise { vel += up * (rise - climb) }
                pos += up * (wheels - env.alt); env.alt = wheels
            }
            return
        }
        if env.alt > wheels { return }
        let closing = slope * vHoriz - climb, pitch = asin(clamp(dot(f, up), -1, 1))
        if airTime < 1 && closing < 3 && abs(slope) < 0.3 && gearPos > 0.95 { onGround = true }
        else if hopped && airTime < 4 && V < spec.vs * 1.05 && -climb < spec.maxSink * 1.5 { onGround = true } // thrown up by a bump while rolling, not flying
        else if abs(slope) > 0.35 { crashed = "You flew into terrain" }
        else if gearPos < 0.95 { crashed = closing > 12 ? "You flew into the ground" : "You landed with the gear up" }
        else if closing > spec.maxSink { crashed = closing > 15 ? "You flew into the ground" : "You came down too fast" }
        else if abs(bank) > 18 * rad { crashed = "A wing hit the ground" }
        else if pitch < -8 * rad { crashed = "You landed nose first" }
        else { onGround = true; touchdown = max(0, closing); slowing = Self.reversers.contains(spec.type) }
        if onGround {
            vel += up * (soaked(slope * vHoriz) - climb)
            pos += up * (wheels - env.alt); env.alt = wheels
        }
    }

    /// Infinity flown by hand takes no notice of physics. It goes exactly where the nose points, at whatever speed the
    /// throttle asks for. It can stop dead and hang in the air, turbo never runs out, and hitting the ground only bounces it.
    static let defyTop = 3500.0, defyTurbo = 4.0
    private mutating func defy(_ input: Stick, _ dt: Double, _ env: inout Surroundings, assist: Bool) {
        let up = env.up
        boost = approach(boost, input.turbo ? 1 : 0, 6 * dt); charge = 1; spent = false
        func turn(_ axis: D3, _ t: Double) { f = rotate(f, axis, t); u = rotate(u, axis, t) }
        let bank = atan2(-dot(right, up), dot(u, up))
        turn(right, stick.x * 110 * rad * dt); turn(f, stick.y * 300 * rad * dt); turn(u, -stick.z * 90 * rad * dt)
        turn(up, -sin(bank) * 70 * rad * dt) // banking turns it on the spot, at any speed
        if assist && abs(input.roll) < 0.05 && abs(input.pitch) < 0.3 { turn(f, -bank * min(1, 2.5 * dt)) }
        let gamma = asin(clamp(dot(f, up), -1, 1)), level = cross(f, up)
        if abs(input.pitch) > 0.03 || length(level) < 0.15 { hold = nil } else {
            if hold == nil { hold = assist && abs(gamma) < 2.5 * rad ? 0 : gamma }
            turn(normalize(level), hold! - gamma) // keeps its climb as the Earth curves away underneath
        }
        f = normalize(f); u = normalize(reject(u, f))

        let stopping = input.brake || airbrake, now = max(0, dot(vel, f)) // only the speed along the nose, so that the sinking below does not add to it
        let want = stopping ? 0 : power * power * power * Self.defyTop * (1 + (Self.defyTurbo - 1) * boost)
        let V = now + (want - now) * min(1, dt * (stopping ? 8 : 2.5))
        vel = f * V
        if gear && V <= spec.vs { vel -= up * 3 } // gear down and slow, it lets itself down: it can land straight down
        pos += vel * dt; env.alt += dot(vel, up) * dt
        let rho = exp(-min(max(env.alt, -400), 30_000) / 8800)
        thinness = rho; ias = V * sqrt(rho); g = 1; alpha = 0; beta = 0; stall = false; p = 0; q = 0; r = 0; airTime += dt

        guard let ground = env.ground else { return }
        let wheels = ground + spec.gearHeight * (gearPos > 0.95 ? 1 : 0.45)
        if env.alt > wheels { return }
        let climb = dot(vel, up)
        pos += up * (wheels - env.alt); env.alt = wheels
        if gearPos > 0.95 && V < 150 && -climb < spec.maxSink && abs(env.slope) < 0.35 && abs(bank) < 18 * rad && gamma > -8 * rad {
            onGround = true; touchdown = max(0, -climb); vel -= up * climb
        } else if climb <= 0 { // bounce off, nose up
            let along = cross(f, up)
            if length(along) > 0.01 { turn(normalize(along), max(6 * rad, -gamma) - asin(clamp(dot(f, up), -1, 1))) } else { f = up; u = normalize(reject(u, up)) }
            hold = nil; vel = f * V
        }
    }

    func attitude(_ l: Local) -> (heading: Double, pitch: Double, bank: Double) {
        let h = atan2(dot(f, l.east), dot(f, l.north)) / rad
        return ((h + 360).truncatingRemainder(dividingBy: 360), asin(clamp(dot(f, l.up), -1, 1)) / rad, atan2(-dot(right, l.up), dot(u, l.up)) / rad)
    }
}
