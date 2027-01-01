// Other aircraft: airliners passing high above, small planes nearby, pairs of fighters, and airliners using the big airports around.
import Foundation
import simd

final class Traffic {
    enum Kind { case high, low, fast, landing, leaving, friend }
    struct Craft {
        var kind: Kind, type: String, pos: D3, f: D3, u: D3, speed: Double, gear = 1.0, onGround = false, path: Approach? = nil, end = 0.0, out = 0.0, climb = 0.0, still = 0.0, aside = 0.0, name = ""
    }
    private(set) var craft: [Craft] = []
    private var due: [Kind: Double] = [:], clock = 0.0, turn = false
    static let big = ["airliner", "a320", "b738", "a320", "b738", "b789", "b744", "b77w", "a388"], small = ["prop", "sr22", "c172", "c172", "extra"], fighters = ["f18", "f22", "f16", "f15"]
    private static let decks = Dictionary(uniqueKeysWithValues: Spec.every.map { ($0.key, $0.gearHeight) })
    /// Another arrival or departure may use this runway: arrivals keep about a minute apart, and nobody is on it.
    private func free(_ s: Strip, landing: Bool) -> Bool {
        craft.allSatisfy { c in
            guard let p = c.path, p.strip == s else { return true }
            if c.kind == .landing { return c.onGround ? c.still > 5 || landing : landing ? c.out < 2500 : c.out > 4500 }
            return !c.onGround || landing && c.speed > 40
        }
    }

    func clear() { craft = []; due = [:]; clock = 0 }

    static func same(_ a: Strip, _ b: Strip) -> Bool { a == b || min(Strip.metres(a.a, b.a) + Strip.metres(a.b, b.b), Strip.metres(a.a, b.b) + Strip.metres(a.b, b.a)) < 120 }
    static func crosses(_ s: Strip, _ t: Strip) -> Bool {
        let a = SIMD2<Double>.zero, b = Strip.offset(s.a, s.b), c = Strip.offset(s.a, t.a), d = Strip.offset(s.a, t.b)
        func side(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>) -> Double { (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) }
        return side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0
    }
    /// The runways that belong to the player: the one under or just behind them, the one they are led to, those where a mission ends, and any that cross these.
    static func kept(_ strips: [Strip], here p: SIMD2<Double>, agl: Double, guide: Strip?, goal: SIMD2<Double>?) -> [Strip] {
        var out: [Strip] = strips.filter { s in
            if let guide { if same(s, guide) { return true } } else if let goal, Strip.metres((s.a + s.b) / 2, goal) < 3500 { return true }
            guard agl < 700, abs(s.a.y - p.y) < 0.1 else { return false }
            let q = Approach(strip: s, fromB: false).place(p), past = agl < 5 ? 150.0 : 4000
            return abs(q.right) < 130 + (agl < 5 ? 0 : 200) && q.out < past && q.out > -s.length - past
        }
        if let guide, !out.contains(where: { same($0, guide) }) { out.append(guide) }
        return out + strips.filter { s in !out.contains { same($0, s) } && out.contains { crosses($0, s) } }
    }
    /// eye: the camera. keep: the player's runways, which nobody else starts from or comes in to.
    func update(_ dt: Double, here: Local, pos: D3, eye: Camera, strips: [Strip], keep: [Strip], height: (SIMD2<Double>) -> Double?) {
        clock += dt
        let me = SIMD2(here.lon, here.lat)
        func unseen(_ p: D3) -> Bool { dot(normalize(p - eye.pos), eye.dir) < 0.2 }
        for i in craft.indices { move(&craft[i], dt, keep: keep, pos: pos, height) }
        craft.removeAll { c in
            let d = length(c.pos - pos)
            if c.onGround, c.aside < 60, d < 6000, let s = c.path?.strip, keep.contains(where: { Self.same($0, s) }) { // still on the player's runway: it goes, unless it is in plain view, close, and leaving the same way
                if dot(c.f, eye.dir) < 0 || d > 1200 || unseen(c.pos) || c.speed < 1 { return true }
            }
            if c.kind == .low, c.climb < -90 { return true } // lost the ground below
            return d > (c.kind == .high ? 32_000 : c.kind == .fast ? 24_000 : 17_000) || c.still > 20 && (d > 3000 || unseen(c.pos)) && d > 400
        }
        func count(_ k: Kind) -> Int { craft.filter { $0.kind == k }.count }
        func ready(_ k: Kind, _ gap: Double) -> Bool { if clock < due[k] ?? 0 { return false }; due[k] = clock + gap; return true }
        if count(.high) < 5, ready(.high, 5) {
            let from = Double.random(in: 0..<360), l = Local(pos + here.direction(from) * Double.random(in: 7000...22_000)), alt = max(here.alt + 1800, .random(in: 8800...11_200)), p = Earth.ecef(lon: l.lon, lat: l.lat, h: alt), on = Local(p)
            craft.append(Craft(kind: .high, type: Self.big.randomElement()!, pos: p, f: on.direction(from + 180 + .random(in: -60...60)), u: on.up, speed: 235, gear: 0))
        }
        if count(.fast) < 1, here.alt < 14_000, ready(.fast, 45) { // two together, one behind and to the side
            let from = Double.random(in: 0..<360), l = Local(pos + here.direction(from) * Double.random(in: 7000...12_000)), alt = max(here.alt + .random(in: -300...1200), (height(SIMD2(l.lon, l.lat)) ?? here.alt) + 1500)
            let p = Earth.ecef(lon: l.lon, lat: l.lat, h: alt), on = Local(p), f = on.direction(from + 180 + .random(in: 8...30) * (Bool.random() ? 1 : -1)), type = Self.fighters.randomElement()!
            for k in 0..<2 { craft.append(Craft(kind: .fast, type: type, pos: p + (cross(f, on.up) * 28 - f * 34) * Double(k), f: f, u: on.up, speed: 240, gear: 0)) }
        }
        if count(.low) < 3, here.alt < 6000, ready(.low, 6) {
            let from = Double.random(in: 0..<360), l = Local(pos + here.direction(from) * Double.random(in: 2500...7000))
            if let g = height(SIMD2(l.lon, l.lat)) {
                let p = Earth.ecef(lon: l.lon, lat: l.lat, h: g + 420), on = Local(p)
                craft.append(Craft(kind: .low, type: Self.small.randomElement()!, pos: p, f: on.direction(from + 180 + .random(in: 25...60) * (Bool.random() ? 1 : -1)), u: on.up, speed: 62))
            }
        }
        if count(.landing) + count(.leaving) < 4, ready(.landing, 14) {
            let going = turn; let near = strips.filter { s in s.length > 2300 && !keep.contains { Self.same($0, s) } && Strip.metres((s.a + s.b) / 2, me) < 13_000 && free(s, landing: !going) }.randomElement()
            if let s = near { for fromB in [Bool.random(), true, false] {
                if let c = craft.first(where: { $0.path?.strip == s }), c.path!.heading != Approach(strip: s, fromB: fromB).heading { continue } // all the same way
                let a = Approach(strip: s, fromB: fromB); guard let end = height(a.at) else { continue }
                guard [2500.0, 4500, 6500].allSatisfy({ (height(a.point(out: $0)) ?? 0) + 60 < end + a.height(out: $0) }) else { continue }
                turn.toggle()
                var c = Craft(kind: turn ? .landing : .leaving, type: Self.big.randomElement()!, pos: .zero, f: .zero, u: .zero, speed: turn ? 74 : 0, path: a, end: end, out: turn ? 6500 : -80)
                if !turn { c.onGround = true }
                move(&c, 0, keep: [], pos: pos, height)
                // Never appear in front of the player.
                if length(c.pos - pos) > 2500 || unseen(c.pos) && length(c.pos - pos) > 500 { craft.append(c) }
                break
            } }
        }
    }

    private func move(_ c: inout Craft, _ dt: Double, keep: [Strip], pos: D3, _ height: (SIMD2<Double>) -> Double?) {
        guard let path = c.path else { // straight ahead, following the curve of the Earth
            c.pos += c.f * (c.speed * dt); var l = Local(c.pos)
            if c.kind == .low {
                let ahead = [0.0, 900, 1800, 2700].compactMap { d -> Double? in let q = Local(c.pos + c.f * d); return height(SIMD2(q.lon, q.lat)) }
                guard ahead.count == 4 else { c.climb = -99; return }
                let want = ahead.max()! + 380, before = c.climb; c.climb += clamp(clamp((want - l.alt) * 0.08, -4, 9) - before, -2 * dt, 3 * dt)
                c.pos += l.up * (c.climb * dt); l = Local(c.pos)
                if l.alt < ahead[0] + 40 { c.climb = -99; return }
            }
            let flat = normalize(reject(c.f, l.up)); c.f = flat; c.u = l.up; return
        }
        let theirs = !keep.isEmpty && length(c.pos - pos) < 6000 && keep.contains { Self.same($0, path.strip) }; var slip = 0.0 // the player's runway: give way
        if theirs {
            if c.kind == .landing, !c.onGround { c.kind = .leaving; c.climb = 0 }
            if !c.onGround, c.aside < 900 { slip = 22 } else if c.onGround, c.kind == .landing, c.speed < 16, c.aside < 90 { slip = 7 } // off to the side in the air, and off the runway on the ground
        }
        c.aside += slip * dt
        c.out -= c.speed * dt; let deck = Self.decks[c.type] ?? 3.7
        let q = path.point(out: c.out, right: c.aside), ground = height(q) ?? c.end, floor = ground + deck
        var alt = Local(c.pos).alt, pitch = 0.0
        if c.kind == .landing {
            let line = c.end + path.height(out: c.out) + deck
            if c.onGround { alt = floor; c.speed = max(c.out < -path.strip.length + 250 ? 0 : 9, c.speed - 2.3 * dt); if c.speed == 0 { c.still += dt } } else {
                alt = max(line, floor + max(0, (c.out + Approach.touch) * 0.012)); pitch = c.out < 150 ? 4 : 1.5
                c.speed = max(66, c.speed - (c.out < 0 ? 1.2 : 0) * dt)
                if alt <= floor + 0.4 || c.out < -700 { c.onGround = true; alt = floor }
            }
        } else if c.onGround {
            alt = floor; c.speed += 2.4 * dt; if c.speed > 80 { c.onGround = false }
            if c.speed > 70 { pitch = (c.speed - 70) * 0.7 }
        } else {
            c.climb = min(9, c.climb + 2.2 * dt); alt += c.climb * dt; pitch = 9; c.speed = min(125, c.speed + 1.5 * dt); c.gear = max(0, c.gear - (c.climb > 6 ? dt / 6 : 0))
            if alt < ground + 40 && c.out < -path.strip.length - 300 { alt = ground + 40 }
        }
        c.pos = Earth.ecef(lon: q.x, lat: q.y, h: alt); let l = Local(c.pos), d = l.direction(path.heading + atan2(slip, max(c.speed, 1)) / rad)
        c.f = normalize(d + l.up * tan(pitch * rad)); c.u = normalize(l.up - d * tan(pitch * rad))
    }

    /// A long white line behind each high airliner: points further back are wider and fainter.
    func trails(_ glow: Float) -> [(pos: D3, size: Float, color: F4)] {
        craft.filter { $0.kind == .high }.flatMap { c -> [(pos: D3, size: Float, color: F4)] in
            let r = cross(c.f, c.u)
            return (0..<150).flatMap { i -> [(pos: D3, size: Float, color: F4)] in
                let back = 45 + Double(i) * (14 + Double(i) * 0.12), t = Float(i) / 150
                return [-1.0, 1].map { s in (c.pos - c.f * back + r * (s * 9), 5 + t * 26, F4(glow, glow, glow, 0.36 * (1 - t))) }
            }
        }
    }
    static func lamps(_ craft: [Craft], night: Bool, time: Double, wings: (String) -> F3?) -> [Lamp] {
        craft.enumerated().flatMap { n, c -> [Lamp] in
            guard let w = wings(c.type) else { return [] }
            let r = cross(c.f, c.u), airliner = Spec.kind(c.type) == "airliner", size = airliner ? 1.0 : 0.25, k: Float = night ? 6 : 4
            func tip(_ s: Double) -> D3 { c.pos + r * (Double(w.x) * s) + c.u * Double(w.y) + c.f * Double(w.z) }
            var out: [Lamp] = night ? [Lamp(pos: tip(-1), size: Float(0.15 * size), color: F4(RunwayLights.red * k, 1.6)), Lamp(pos: tip(1), size: Float(0.15 * size), color: F4(RunwayLights.green * k, 1.6))] : []
            if (time + Double(n) * 0.37).truncatingRemainder(dividingBy: 1.2) < 0.08 { for s in [-1.0, 1] { out.append(Lamp(pos: tip(s), size: Float(0.3 * size), color: F4(RunwayLights.cold * (night ? 22 : 14), 2.4))) } }
            if c.gear > 0.5, airliner, c.kind != .high { out.append(Lamp(pos: c.pos + c.f * (Spec.named(c.type).length * 0.37) - c.u * (Spec.named(c.type).gearHeight * 0.4), size: 0.6, color: F4(RunwayLights.cold * (night ? 26 : 16), 3))) }
            return out
        }
    }
}
