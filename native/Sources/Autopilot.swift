// Flies the aircraft between airports. Taking off and landing are the player's: it only works in the air, and near the airport it lines up,
// says so, and goes round and round until someone takes over. `test` also takes off and lands, for the checks in Bench.swift.
import Foundation
import simd

enum Autopilot {
    static func fly(_ g: Game) -> Stick { gently(g, g.holding.map { hold(g, $0) } ?? land(g, wait: true)) }
    /// A whole flight without a player, used by the checks only.
    static func test(_ g: Game) -> Stick { gently(g, steer(g)) }
    private static func gently(_ g: Game, _ stick: Stick) -> Stick {
        var st = stick
        if let m = g.mission, m.from != nil, let s = g.plane, !s.onGround { // gently, for what is on board
            st.pitch = clamp(st.pitch, -0.55 / (1 - s.spec.gMin), max(0.12, (min(m.load.most, 2.5) - 1.1) / (s.spec.gMax - 1)))
        }
        return st
    }
    private static func steer(_ g: Game) -> Stick {
        guard let s = g.plane else { return Stick() }
        if s.onGround && !g.autoLanding { return takeOff(g) }
        let height = g.env.alt - s.spec.gearHeight - (g.env.ground ?? 0)
        if !g.autoLanding {
            if height > 120 || s.airTime > 25 { g.autoLanding = true }
            if height > 15 && !s.spec.gearFixed { g.plane!.gear = false }
            if height > 60 { g.plane!.flaps = 0 }
            let at = s.attitude(g.local), climb = angle(s, g.local)
            g.plane!.throttle = 1
            return Stick(pitch: clamp((max(8, clear(g)) - climb) * 0.06, -0.4, 0.6), roll: clamp(-at.bank * 0.03, -1, 1))
        }
        if let h = g.holding { return hold(g, h) }
        return land(g)
    }
    /// Straight on at a steady height and speed, over or round any mountains.
    private static func hold(_ g: Game, _ h: (hdg: Double, alt: Double, ias: Double)) -> Stick {
        let s = g.plane!, l = g.local, at = s.attitude(l), v = max(length(s.vel), 20), climb = angle(s, l), flat = reject(s.vel, l.up), track = atan2(dot(flat, l.east), dot(flat, l.north)) / rad
        let way = g.env.alt < 9300 ? course(g, h.hdg, track) : (hdg: h.hdg, climb: -90.0), floor = g.env.alt < 9300 ? max(clear(g), way.climb) : -90
        let want = clamp(max(clamp((h.alt - g.env.alt) / (v * 8) / rad, -5, 7), min(floor, 14)), -5, 14)
        if !s.spec.gearFixed { g.plane!.gear = false }; g.plane!.flaps = 0
        g.plane!.throttle = clamp(0.5 + (h.ias - s.ias) * 0.05 + max(0, want) * 0.07, 0, 1); if s.ias > h.ias * 1.2 { g.plane!.airbrake = true }
        let off = clamp(wrap(way.hdg - track) * 1.3, -28, 28) - at.bank; var roll = clamp(off * 0.05, -1, 1); if abs(off) > 0.3, abs(roll) < 0.055 { roll = off < 0 ? -0.055 : 0.055 }
        return Stick(pitch: clamp((want - climb) * 0.07 + abs(at.bank) * 0.002, -0.4, 0.6), roll: roll)
    }
    private static func angle(_ s: Aircraft, _ l: Local) -> Double { asin(clamp(dot(normalize(s.vel + s.f * 0.01), l.up), -1, 1)) / rad }
    private static func wrap(_ a: Double) -> Double { (a + 900).truncatingRemainder(dividingBy: 360) - 180 }

    private static func takeOff(_ g: Game) -> Stick {
        let s = g.plane!, at = s.attitude(g.local)
        if g.autoHeading == nil { g.autoHeading = at.heading }
        g.plane!.throttle = 1; if !s.spec.gearFixed || s.spec.id == "prop" { g.plane!.flaps = 0.5 }
        return Stick(pitch: s.ias > s.spec.vs * 1.12 ? 1 : 0, yaw: clamp(wrap(g.autoHeading! - at.heading) * 0.1, -1, 1))
    }
    /// The climb angle needed to pass over the ground ahead.
    private static func clear(_ g: Game) -> Double {
        let s = g.plane!, v = max(length(s.vel), 20)
        return [4.0, 8, 14, 22, 32].compactMap { t -> Double? in
            let q = Earth.geodetic(s.pos + reject(s.vel, g.local.up) * t); guard let h = g.globe.ground(lon: q.lon, lat: q.lat) else { return nil }
            return atan2(max(h, g.city.roof(lon: q.lon, lat: q.lat) ?? h) + 130 - g.env.alt, v * t) / rad
        }.max() ?? -90
    }

    /// The course nearest to the wanted one that this aircraft can fly without meeting high ground, and the climb it needs.
    /// Tries turning to many headings, each followed for about a minute while climbing as well as it can.
    private static func course(_ g: Game, _ wanted: Double, _ track: Double, to goal: SIMD2<Double>? = nil) -> (hdg: Double, climb: Double) {
        if let d = g.detour, g.scene.time < d.until, g.scene.time > d.until - 1 { return (d.hdg, d.climb) }
        let s = g.plane!, l = g.local, v = max(length(s.vel), 40), able: Double = s.spec.fast ? 14 : s.spec.id == "airliner" ? 5 : 6
        let rate = 9.81 * tan(min(35, s.spec.roll) * rad) / v / rad, step = max(2, 280 / v), steps = Int(clamp(11_000 / (v * step), 20, 40))
        let climbing = sin(able * rad)
        var best = (cost: Double.infinity, hdg: wanted, climb: -90.0)
        for off in stride(from: -180.0, to: 180, by: 15) {
            let hdg = wanted + off, turn = wrap(hdg - track)
            var here = SIMD2(l.lon, l.lat), at = track, short = -Double.infinity, need = -90.0
            for k in 1...steps {
                let left = wrap(track + turn - at), t = Double(k) * step
                at += abs(turn) > 150 && k == 1 ? (turn < 0 ? -1 : 1) * rate * step : clamp(left, -rate * step, rate * step)
                let go: Double = v * step / 111_195
                here.x += sin(at * rad) * go / cos(here.y * rad); here.y += cos(at * rad) * go
                if let goal, Strip.metres(here, goal) < max(900, v * step * 0.8) { break } // what lies past it does not matter
                guard let h = g.globe.ground(lon: here.x, lat: here.y) else { continue }
                let roof: Double = t < 25 ? (g.city.roof(lon: here.x, lat: here.y) ?? h) : h
                let above: Double = max(h, roof) + min(170, 90 + t * 4) - g.env.alt, along: Double = v * max(1, t - 2)
                short = max(short, above - climbing * along); need = max(need, atan2(above, along) / rad)
            }
            let kept = g.detour.map { abs(wrap($0.hdg - hdg)) < 12 } ?? false
            let cost = abs(off) + abs(turn) * 0.15 - (kept ? (g.nearing || g.mission?.kind == .route ? 10 : 25) : 0) + (short > 0 ? 1000 + short * 3 : 0)
            if cost < best.cost { best = (cost, hdg, need) }
        }
        g.detour = (best.hdg, best.climb, g.scene.time + 0.7); return (best.hdg, best.climb)
    }

    /// To the guided airport. wait: line up, stay up and leave the landing to the player.
    static func land(_ g: Game, wait: Bool = false) -> Stick {
        let s = g.plane!, l = g.local, at = s.attitude(l), v = length(s.vel), climb = angle(s, l)
        if s.onGround { g.plane!.throttle = 0; var st = Stick(brake: true); if let h = g.guide?.heading ?? g.autoHeading { st.yaw = clamp(wrap(h - at.heading) * 0.1, -1, 1) }; return st }
        guard let a = g.guide else { // nowhere to land yet: fly on, level and clear of the ground
            g.nearing = false; g.yours = false
            if !s.spec.gearFixed { g.plane!.gear = false }; g.plane!.flaps = 0
            if g.mission?.kind == .route { return cruise(g) }
            let flat = reject(s.vel, l.up), track = atan2(dot(flat, l.east), dot(flat, l.north)) / rad, way = course(g, g.wanted ?? g.autoHeading ?? track, track)
            if g.autoHeading == nil { g.autoHeading = track }
            var up = clamp(max(clear(g), way.climb, 0), 0, 14)
            if g.wanted != nil, up == 0, g.env.alt - (g.env.ground ?? 0) > 700 { up = max(-4, max(clear(g), way.climb)) } // come back down for a better look
 g.plane!.throttle = clamp(0.65 + up * 0.06, 0, 1)
            return Stick(pitch: clamp((up - climb) * 0.07 + abs(at.bank) * 0.002, -0.4, 0.6), roll: clamp((clamp(wrap(way.hdg - track) * 1.5, -35, 35) - at.bank) * 0.05, -1, 1))
        }
        if g.mission?.kind == .route, g.remaining > 22_000, g.around.count == 0 { return cruise(g) } // still a long way out
        g.autoHeading = a.heading
        // Steer by the way it moves over the ground, not where the nose points, so that wind does not carry it off.
        let flat = reject(s.vel, l.up), track = atan2(dot(flat, l.east), dot(flat, l.north)) / rad
        let here = SIMD2(l.lon, l.lat), q = a.place(here), above = g.env.alt - s.spec.gearHeight - g.guideEnd, ahead = max(0, -dot(g.env.wind, l.direction(a.heading)))
        // Not lined up, too fast or too high close to the runway: climb away and come back for another try.
        if !wait, !g.around.now, g.around.count < 2, q.out > 250, q.out < 1500, abs(q.right) < 1500, abs(wrap(a.heading - track)) < 60,
           abs(q.right) > 30 + q.out * 0.05 || s.ias > s.spec.vs * 1.24 * 1.3 + ahead || above - a.height(out: q.out) > 25 + q.out * 0.05 {
            g.around = (true, g.around.count + 1); g.detour = nil; g.say("Autopilot: going round again", 3)
        }
        let back = a.point(out: 14_000, right: (q.right < 0 ? -2 : 2) * min(g.turnRadius, 4000)) // out to one side, leaving room to turn onto the line
        if g.around.now, wait ? q.out > 12_500 || Strip.metres(here, back) < 2500 : q.out > 7000 || q.out > 4500 && abs(q.right) < q.out * 0.08 && abs(wrap(a.heading - track)) < 30 { g.around.now = false }
        if let c = g.spiral { return down(g, a, over: c, above) }
        if a.tooHigh(here, height: above) { g.backing = true } else if above < (q.out + Approach.touch) * max(0.12, min(a.slope * 1.1, 0.15)) || q.out > 13_500 { g.backing = false } // far enough out to get down in one go
        let aim = g.around.now ? wait ? back : a.point(out: 9000) : g.backing ? a.point(out: 14_000) : a.aim(here, turn: g.turnRadius, height: above); var turn = wrap(Strip.bearing(here, aim) - track)
        if wait, !g.around.now, !g.backing, q.out > 4500, abs(q.right) < 2500, abs(wrap(a.heading - track)) < 90 { // straight onto the runway's line, to leave the player plenty of time
            turn = wrap(a.heading - track) + clamp(-q.right / (9 * max(v, 25)) / rad, -32, 32)
        }
        let final = !g.around.now && !g.backing && abs(q.right) < 500 && q.out < 10_000 && abs(turn) < 40 && !a.tooHigh(here, height: above)
        if final && q.out < a.reach || Strip.metres(here, a.at) > 16_000 { g.circling = g.scene.time } else if g.circling == 0 { g.circling = g.scene.time }
        if wait {
            if !g.nearing, Strip.metres(here, a.at) < 16_000 {
                g.nearing = true; g.around.now = q.out < 9000 || abs(q.right) > q.out * 0.25 // far enough out to line up in good time
                g.say("Autopilot: lining up with \(a.name). You land it", 3.5)
            }
            let straight = final && abs(q.right) < 100 && abs(wrap(a.heading - track)) < 8
            if !final { g.yours = false } else if q.out < (g.yours ? 4500 : 6000) { g.around.now = true; g.yours = false; g.detour = nil; g.say("Autopilot: going round until you take over", 3.5) }
            else if straight, !g.yours { g.yours = true; g.call("Lined up with \(a.name), \(g.distance(q.out)) out. Take over to land") }
            if g.scene.time - g.circling > 420 { g.circling = g.scene.time - 360; g.say("The autopilot cannot line up here. Take over and land", 6) }
        } else if g.scene.time - g.circling > 420, let c = bowl(g, a) { // hills all round: circle down over the lowest place by the runway
            g.spiral = c; g.circling = g.scene.time; g.detour = nil; g.around = (false, 0); g.say("Autopilot: circling down between the hills", 3)
        } else if g.scene.time - g.circling > 420, g.barred != nil || g.mission?.landing != nil { g.circling = g.scene.time - 360; g.say("The autopilot cannot get down here. Take over and land by hand", 6) }
        else if g.scene.time - g.circling > 420 { // try the other end
            g.barred = a.at; g.circling = g.scene.time; g.backing = false; g.detour = nil; g.around = (false, 0); g.say("Autopilot: trying the other end of the runway", 3)
        }
        let over = g.env.alt - s.spec.gearHeight - (g.env.ground ?? 0), height = final && q.out > 0 ? min(over, g.env.alt - s.spec.gearHeight - g.guideEnd) : over // the ground may drop away just before the runway
        let level = a.height(out: 7500), stay = wait && final && above < level + 60 && a.height(out: q.out) < level // no lower than this without the player
        let high = stay ? above - level : above - a.height(out: final ? q.out - (s.spec.id == "prop" ? 80 : 120) * clamp((3000 - q.out) / 2500, 0, 1) : wait ? 7500 : 6000) // a little short, as levelling off carries it further
        var want = clamp(-high / max(v * 4, 1) / rad, -9, 9) - (final && !stay ? atan(a.slope) / rad : 0)
        if !final {
            let way = course(g, track + turn, track, to: aim); turn = wrap(way.hdg - track)
            want = max(want, min(max(clear(g), way.climb), 14)); if height < 150 { want = max(want, 4) }
        } else {
            g.detour = nil
            if wait || q.out > a.reach { want = max(want, min(clear(g), 14)) } // the path is only known to clear the hills from there on
            if abs(q.right) < 300 { turn = wrap(a.heading - track) + clamp(-q.right / (9 * max(v, 25)) / rad, -20, 20) } // ease onto the centreline and stay there
        }
        // Level off for the runway as it really lies: one that climbs comes up to meet the wheels.
        let big = s.spec.id != "prop", rise = final && q.out < 1500 ? rising(g, a, from: q.out, over: v * 2) * v : 0, sink = rise - dot(s.vel, l.up)
        let flare = !wait && final && q.out < 400 && height < max(big ? 9 : 5, sink * (big ? 2.6 : 2.4))
        if flare { want = atan2(rise - (big ? 0.7 + height * 0.45 : 0.55 + height * 0.4), v) / rad }
        let air = s.ias / max(sqrt(exp(-max(g.env.alt, 0) / 8800)), 0.3) * 0.5 + s.ias * 0.5, gap = Strip.metres(here, a.at), near = gap < 16_000
        let pace = final ? s.spec.vs * (q.out > 4500 ? 1.5 : 1.24) + ahead * 0.5 : near ? s.spec.vs * 1.6 : gap > 26_000 ? s.spec.cruise : s.spec.vs * 2.2 // slower near the airport, for tighter turns
        if final { g.plane!.flaps = wait || q.out > 4500 ? 0.5 : 1; if !wait { g.plane!.gear = true } } else if !s.spec.gearFixed && !near { g.plane!.gear = false; g.plane!.flaps = 0 } else if near { g.plane!.flaps = 0.5 }
        if near, !flare, height > 25, air > pace * 1.12 { g.plane!.airbrake = true }
        g.plane!.throttle = flare ? 0 : clamp(0.35 + (pace - air) * 0.06 + max(0, want) * 0.05, 0, 1)
        let most = height < 20 ? 7.0 : 40, off = clamp(turn * (final ? 2.5 : 1.5), -most, most) - at.bank; var roll = clamp(off * 0.05, -1, 1)
        if final, abs(off) > 0.3, abs(roll) < 0.055 { roll = off < 0 ? -0.055 : 0.055 } // anything smaller is taken as a centred stick, which levels the wings
        let yaw = flare && height < 5 ? clamp(wrap(a.heading - at.heading) / 14, -0.7, 0.7) : 0 // nose straight before the wheels touch
        return Stick(pitch: clamp((want - climb) * (flare && big ? 0.2 : 0.07) + abs(at.bank) * 0.002, -0.4, 0.6), roll: roll, yaw: yaw)
    }
    /// The lowest open place to circle over, a few kilometres before the runway and near its line.
    private static func bowl(_ g: Game, _ a: Approach) -> SIMD2<Double>? {
        guard g.plane!.spec.id == "prop", let end = g.surface(lon: a.at.x, lat: a.at.y) else { return nil }
        var best: (peak: Double, at: SIMD2<Double>)?
        for out in stride(from: 1800.0, through: 5400, by: 300) { for right in stride(from: -1500.0, through: 1500, by: 300) {
            let c = a.point(out: out, right: right); var peak = 0.0
            for r in [0.0, 450, 800] { for k in 0..<(r == 0 ? 1 : 10) { let q = Earth.move(c.x, c.y, heading: Double(k) * 36, by: r); peak = max(peak, g.globe.ground(lon: q.0, lat: q.1) ?? 9e3) } }
            peak += abs(right) * 0.05; if peak < best?.peak ?? .infinity { best = (peak, c) }
        } }
        return best.flatMap { $0.peak < end + 260 ? $0.at : nil }
    }
    /// Circles down over a place until low enough to turn in for the runway.
    private static func down(_ g: Game, _ a: Approach, over c: SIMD2<Double>, _ above: Double) -> Stick {
        let s = g.plane!, l = g.local, at = s.attitude(l), v = max(length(s.vel), 20), climb = angle(s, l), here = SIMD2(l.lon, l.lat), gap = Strip.metres(here, c), q = a.place(here)
        let flat = reject(s.vel, l.up), track = atan2(dot(flat, l.east), dot(flat, l.north)) / rad, pace = s.spec.vs * 1.45, agl = g.env.alt - (g.env.ground ?? 0)
        var hdg: Double, want: Double
        let turnIn = a.point(out: 1000), far = Strip.metres(here, turnIn), level = a.height(out: 1000) + far * 0.08 // a short final, inside the hills
        if g.joining {
            hdg = Strip.bearing(here, turnIn); want = clamp((level - above) / (v * 4) / rad, -9, 3)
            if far < 330 { g.spiral = nil; g.joining = false; g.backing = false; g.detour = nil; g.circling = g.scene.time; g.around = (false, 2) }
        } else if gap > 1100 { let way = course(g, Strip.bearing(here, c), track, to: c); hdg = way.hdg; want = max(clamp((max(clear(g), way.climb)), -3, 14), agl < 200 ? 3 : -3) }
        else { // round it, 480 m out, in the direction that comes round towards the runway
            let way = a.place(c).right > 0 ? -1.0 : 1
            hdg = Strip.bearing(c, here) + way * (90 + clamp((gap - 480) * 0.12, -50, 50)); want = agl < 180 ? 1 : -7
            if above < level + 40 { want = max(want, 0); if q.out > 1000 + 300, abs(wrap(Strip.bearing(here, turnIn) - track)) < 25, abs(wrap(a.heading - track)) < 80 { g.joining = true } }
        }
        g.plane!.flaps = 0.5; g.plane!.throttle = clamp(0.35 + (pace - s.ias) * 0.06 + max(0, want) * 0.05, 0, 1); if s.ias > pace * 1.12 { g.plane!.airbrake = true }
        let bank = clamp(wrap(hdg - track) * 1.6, -38, 38)
        return Stick(pitch: clamp((want - climb) * 0.07 + abs(at.bank) * 0.002, -0.4, 0.6), roll: clamp((bank - at.bank) * 0.05, -1, 1))
    }
    /// Along a planned route: up to cruising height, on towards the next place, and down again in time for the airport.
    private static func cruise(_ g: Game) -> Stick {
        let s = g.plane!, l = g.local, at = s.attitude(l), v = max(length(s.vel), 20), climb = angle(s, l), left = g.remaining, plan = Route.cruise(s.spec.key, g.mission!.length)
        let flat = reject(s.vel, l.up), track = atan2(dot(flat, l.east), dot(flat, l.north)) / rad, thin = max(sqrt(exp(-max(g.env.alt, 0) / 8800)), 0.3), able: Double = s.spec.fast ? 9 : 4.5
        let pace = min(plan.speed * thin, s.spec.id == "prop" ? 78 : s.spec.long && left > 150_000 ? 300 : s.spec.fast ? 210 : 150)
        var hdg = g.wanted ?? track, want = clamp((g.profile(left) - g.env.alt) / (v * 14) / rad, -4, able)
        if g.env.alt < 9300 { let way = course(g, hdg, track); hdg = way.hdg; want = max(want, min(max(clear(g), way.climb), 14)) } // above that there is nothing to run into
        if s.ias < s.spec.vs * 1.5, g.env.alt - (g.env.ground ?? 0) > 400 { want = min(want, max(0, (s.ias / s.spec.vs - 1.25) * 12)) } // speed first
        g.plane!.throttle = clamp(0.55 + (pace - s.ias) * 0.05 + max(0, want) * 0.12, 0, 1); if s.ias > pace * 1.18 { g.plane!.airbrake = true }
        g.autoHeading = track
        let off = clamp(wrap(hdg - track) * 1.3, -25, 25) - at.bank; var roll = clamp(off * 0.05, -1, 1); if abs(off) > 0.3, abs(roll) < 0.055 { roll = off < 0 ? -0.055 : 0.055 }
        return Stick(pitch: clamp((want - climb) * 0.07 + abs(at.bank) * 0.002, -0.4, 0.6), roll: roll)
    }
    /// How steeply the runway climbs over the next stretch, in metres per metre.
    private static func rising(_ g: Game, _ a: Approach, from out: Double, over: Double) -> Double {
        let p = min(out, -30), q = max(p - over, -a.strip.length + 30); guard p - q > 40 else { return 0 }
        func h(_ out: Double) -> Double? { let p = a.point(out: out); return g.surface(lon: p.x, lat: p.y) }
        guard let x = h(p), let y = h(q) else { return 0 }; return clamp((y - x) / (p - q), -0.12, 0.12)
    }
}
