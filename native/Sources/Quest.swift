// Sets up a mission, follows it in flight and gives the stars.
import Foundation
import simd

struct Plan { var lon, lat, hdg, alt: Double; var runway: Runway?, guide: Approach? }

extension Game {
    var earned: Int { Mission.all.reduce(0) { $0 + Int(best[$1.starKey] ?? 0) } }

    /// Where the autopilot should head while there is no runway to guide it.
    var wanted: Double? {
        guard let m = mission, let to = m.goal ?? (quest.next < m.stops.count ? m.stops[quest.next] : nil) else { return nil }
        if m.kind == .tour { // past the sight rather than at it, on the side of the turn that comes next
            let hdg = Route.bearing(here, to.at), after = quest.next + 1 < m.stops.count ? Route.bearing(to.at, m.stops[quest.next + 1].at) : hdg + 1, side = Airport.off(after, hdg) < 0 ? -1.0 : 1
            return hdg + side * min(55, atan2(to.near * 0.5, Route.metres(here, to.at)) / rad)
        }
        return Route.steer(here, (m.kind == .route ? m.stops[quest.next] : to).at)
    }
    private var here: SIMD2<Double> { SIMD2(local.lon, local.lat) }
    /// Metres still to fly on a route, through the places on the way.
    var remaining: Double {
        guard let m = mission, m.kind != .tour else { return 0 }
        var p = here, d = 0.0; for s in m.stops[quest.next...] { d += Route.metres(p, s.at); p = s.at }
        return d
    }
    /// How high to be on a route with this much left: up to cruise, then steadily down to a little above the airport.
    func profile(_ left: Double) -> Double {
        guard let m = mission else { return 0 }
        let low = quest.ground + 900; return max(low, min(max(Route.cruise(m.aircraft, m.length).alt, low), low + max(0, left - 25_000) * 0.052))
    }
    /// How fast time may run. High up, much faster: on a route until near its end, and in free flight while holding a course
    /// or with no airport to fly to. Near the ground and near an airport, 4 times at most.
    var most: Int {
        let height = env.alt - (env.ground ?? 0)
        guard plane?.onGround == false, height > 1200 else { return 4 }
        if let m = mission { guard m.kind == .route, remaining > 90_000 else { return 4 } } else { guard holding != nil || guide == nil else { return 4 } }
        return height > 9000 ? 256 : 16
    }
    var rush: Int { auto ? min(haste, most) : 1 }

    static func span(_ t: Double) -> String { let m = Int((t / 60).rounded()); return m < 60 ? "\(max(1, m)) min" : "\(m / 60) h \(m % 60) min" }
    func distance(_ d: Double) -> String { let k = opts.units == "metric" ? d / 1000 : d / 1852; return (k < 20 ? String(format: "%.1f", k) : Int(k.rounded()).formatted(.number.locale(Locale(identifier: "en_US")))) + (opts.units == "metric" ? " km" : " nm") }
    func height(_ h: Double) -> String { opts.units == "metric" ? "\((Int(h / 100) * 100).formatted(.number.locale(Locale(identifier: "en_US")))) m" : "\((Int((h * 3.28084 / 500).rounded()) * 500).formatted(.number.locale(Locale(identifier: "en_US")))) ft" }

    func flyRoute() {
        guard let m = planner.mission(pick) else { return }
        let now = planner.saved; planner.recent.removeAll { $0.stops == now.stops }; planner.recent.insert(now, at: 0); planner.recent = Array(planner.recent.prefix(6)); keepRoutes()
        start(m)
    }

    func opening(_ m: Mission) -> String {
        switch m.kind {
        case .tour: return "Fly past \(m.stops[0].name) first. The clock is running"
        case .delivery: return "Take the \(m.load.name == "Comfort" ? "passengers" : m.load.name.lowercased()) to \(m.goal!.name). \(takeOffHint)"
        case .route: return "\(m.name). \(takeOffHint). Then \(control("P turns", "both bumpers turn")) on the autopilot"
        case .glide: return "No engine. Glide to \(m.goal!.name), and keep your speed up"
        }
    }

    /// Finds the runway or the point in the air to begin at.
    func prepare(_ m: Mission, _ spec: Spec) async -> Plan? {
        if m.kind == .tour {
            let o = m.opening, to = m.stops[0].at, far = Strip.metres(o.at, to)
            let h = await globe.sample((0...20).map { let p = Earth.move(o.at.x, o.at.y, heading: o.hdg, by: far * Double($0) / 20); return (p.0, p.1) }, level: 11)
            return Plan(lon: o.at.x, lat: o.at.y, hdg: o.hdg, alt: h.max()! + (Spec.kind(m.aircraft) == "prop" ? 380 : 900))
        }
        let port = m.from ?? m.stops[0], c = port.at, to = m.stops[0].at, leaving = m.from != nil
        if let g = m.goal { let h = await globe.sample([(g.lon, g.lat)], level: 10)[0]; await MainActor.run { self.step { $0.ground = h } } }
        for _ in 0..<100 { // wait for the map of airfields
            let ready = await MainActor.run { () -> Bool in self.airfields.update(lon: c.x, lat: c.y, heading: Route.bearing(c, to)); return self.airfields.settled && !self.airfields.strips.isEmpty }
            if ready { break }; try? await Task.sleep(nanoseconds: 150_000_000)
        }
        let strips = await MainActor.run { self.airfields.strips }.filter { Strip.metres(($0.a + $0.b) / 2, c) < port.near }
        guard let long = strips.map(\.length).max() else { return nil }
        let least = min(long, ["jet": 1500, "airliner": 1800, "hyper": 1800, "endless": 1800][spec.id] ?? 550), ends = strips.filter { $0.length >= least }.flatMap { [Approach(strip: $0, fromB: false), Approach(strip: $0, fromB: true)] }
        var best: (cost: Double, a: Approach)?
        for a in ends { // rising ground after takeoff matters most, or before the runway when landing
            let steps = stride(from: 400.0, through: 5000, by: 460).map { $0 }, pts = [a.at] + steps.map { leaving ? a.point(out: -a.strip.length - $0) : a.point(out: $0) }
            let h = await globe.sample(pts.map { ($0.x, $0.y) }, level: 12), slope = zip(steps, h.dropFirst()).map { ($1 + 30 - h[0]) / $0 }.max()!
            let cost = max(0, slope - 0.03) * 300 + (leaving ? abs(Airport.off(Route.bearing(c, to), a.heading)) / 40 : 0) - a.strip.length / 2000
            if cost < best?.cost ?? .infinity { best = (cost, a) }
        }
        guard let a = best?.a else { return nil }
        if leaving { return Plan(lon: a.at.x, lat: a.at.y, hdg: a.heading, alt: 0, runway: Runway(name: port.name, lon: a.at.x, lat: a.at.y, hdg: a.heading)) }
        // An engine failure: back along the runway's line and off to whichever side has the lower ground.
        let end = await globe.sample([(a.at.x, a.at.y)], level: 12)[0]; var spots: [(low: Double, p: SIMD2<Double>)] = []
        for side in [-1.0, 1] {
            let q = Earth.move(a.at.x, a.at.y, heading: a.heading + 180 + side * m.aside, by: m.gap), p = SIMD2(q.0, q.1), hdg = Strip.bearing(p, a.at)
            let h = await globe.sample((0...12).map { let x = Earth.move(p.x, p.y, heading: hdg, by: m.gap * Double($0) / 12); return (x.0, x.1) }, level: 11)
            spots.append((h.max()!, p))
        }
        let p = spots.min { $0.low < $1.low }!.p
        return Plan(lon: p.x, lat: p.y, hdg: Strip.bearing(p, a.at), alt: end + m.height, guide: a)
    }

    /// Starts a mission from the list.
    func start(_ m: Mission) {
        openMenu(); begin(m); startFlight()
    }

    /// One step of a mission: the clock, the load and the next sight.
    func follow(_ dt: Double) {
        guard let m = mission, let p = plane, p.crashed == nil else { return }
        step { $0.time += dt }
        if m.kind == .delivery {
            step { $0.pull += ((p.onGround || p.airTime < 1 ? 1 : p.g) - $0.pull) * min(1, dt * 4) }
            let hurt = m.harm(quest.pull) * dt + (p.touchdown.map(Mission.knock) ?? 0)
            if hurt > 0 {
                step { $0.condition = max(0, $0.condition - hurt) }
                if !quest.told { step { $0.told = true }; say(m.load.name == "Comfort" ? "The passengers felt that. Fly gently" : "Careful with the \(m.load.name.lowercased())", 3) }
                if quest.condition == 0 { finish(m, 0, m.load.name == "Comfort" ? "The passengers have had enough" : "\(m.load.name) ruined", "Gentle turns and a soft landing keep it safe.") }
            }
        }
        if m.kind == .route, quest.next < m.stops.count - 1 { // passed when close, or once it lies behind
            let s = m.stops[quest.next], d = Route.metres(here, s.at)
            let turn = length(p.vel) * length(p.vel) / 4.6 // a very fast aircraft cannot turn tightly enough to come back for a place it has gone by
            if d < s.near || p.airTime > 59 && d < max(30_000, turn) && dot(p.vel, local.direction(Route.bearing(here, s.at))) < 0 { step { $0.next += 1 }; sound.chime([780, 1170]); say("\(s.name). Next: \(m.stops[quest.next].name)", 4) }
        }
        guard m.kind == .tour, quest.next < m.stops.count else { return }
        if auto && !quest.helped { step { $0.helped = true } }
        let s = m.stops[quest.next]
        guard Strip.metres(SIMD2(local.lon, local.lat), s.at) < s.near else { return }
        step { $0.next += 1 }
        if quest.next < m.stops.count { sound.chime([780, 1170]); say("\(s.name). Next: \(m.stops[quest.next].name)", 3.5); return }
        let t = quest.time, n = quest.helped ? 1 : m.stars(time: t), old = best[m.key], record = !quest.helped && (old == nil || t < old!)
        if record { note(m.key, t) }
        finish(m, n, formatTime(t), quest.helped ? "The autopilot helped, so this earns one star. Fly it by hand for the rest." : (record ? old.map { "New best. You beat \(formatTime($0))." } ?? "First time round." : "Your best is \(formatTime(old!)).") + (n < 3 ? "\nThree stars need \(formatTime(m.par))." : ""))
    }

    /// Standing still after a landing. True when that settles the mission.
    func arrived(_ l: Landing, again: Bool = false) -> Bool {
        guard let m = mission, let to = m.goal else { return false }
        let there = Strip.metres(SIMD2(local.lon, local.lat), to.at) < to.near
        // Where it stops counts as much as where it touched down: a touch short of the runway still finishes once it has rolled onto it.
        if m.from != nil, !there || l.runway.isEmpty && !airfields.onRunway(SIMD2(local.lon, local.lat)) {
            if auto { stopAuto() }
            if !again { say(there ? m.kind == .route ? "Welcome to \(to.name). Stop on the runway to finish" : "Stop on the runway to hand it over" : "This is not \(to.name). Take off again", 4) }
            return true
        }
        if auto { stopAuto() }
        let key = "landed/" + m.key; landed = LandingCard(l, metric: opts.units == "metric", old: best[key].map { Int($0) }); if landed!.record { note(key, Double(l.total)) }
        if m.kind == .route {
            present(.finished, "Welcome to \(to.name)", "\(distance(m.length)) in \(Self.span(quest.time)). Your landing: \(l.total) of 100."); sound.chime([660, 880, 1320]); return true
        }
        let parts = m.parts(l, condition: quest.condition, time: quest.time), points = parts.reduce(0) { $0 + $1.1 }, old = best[m.key], record = old == nil || Double(points) > old!
        if record { note(m.key, Double(points)) }
        let safe = m.kind == .glide && l.runway.isEmpty
        finish(m, safe ? 1 : m.stars(points: points), "\(points) of 100", (safe ? "Not on the runway, but everyone walked away." : record ? old.map { "New best. The old one was \(Int($0))." } ?? "First time." : "Your best is \(Int(old!)).")
               + "\n\n" + parts.map { "\($0.0): \($0.1) of \($0.2)" }.joined(separator: "\n"))
        return true
    }

    /// What the display shows about a mission.
    func quest(_ m: Mission, _ d: inout HudData) {
        var q = HudData.Quest(time: quest.time)
        func clock(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
        func point(_ s: Mission.Stop) { let g = globe.ground(lon: s.lon, lat: s.lat) ?? env.ground ?? 0; q.target = aimed(Earth.ecef(lon: s.lon, lat: s.lat, h: g + (m.kind == .tour ? 80 : 0))) }
        switch m.kind {
        case .tour:
            let i = min(quest.next, m.stops.count - 1); q.timed = true; q.title = "\(i + 1) of \(m.stops.count): \(m.stops[i].name)"
            q.lines = ["Three stars: \(clock(m.par))", best[m.key].map { "Best \(formatTime($0))" } ?? "No best time yet"]; point(m.stops[i])
            d.rings = m.stops.map { Ring(pos: .zero, dir: .zero, up: .zero, radius: 0, lon: $0.lon, lat: $0.lat) }; d.nextRing = quest.next
        case .delivery:
            q.title = "\(m.load.name == "Comfort" ? "Passengers" : m.load.name) to \(m.goal!.name)"
            q.lines = ["\(m.load.name == "Comfort" ? "Comfort" : "Condition") \(Int(quest.condition.rounded(.up)))%", "Time \(clock(quest.time)), due \(clock(m.par))"]
            if guide == nil { point(m.goal!) }
        case .route:
            let left = remaining, next = m.stops[quest.next], d = Route.metres(here, next.at)
            q.title = "To \(m.goal!.name)"; q.lines = ["\(distance(left)) to go, \(Self.span(left / max(length(plane!.vel), Route.cruise(m.aircraft, m.length).speed * 0.7)))"]
            if quest.next < m.stops.count - 1 { q.lines.append("Next: \(next.name), \(distance(d))") }
            let aim = profile(left); if left > 60_000, abs(env.alt - aim) > 400 { q.lines.append("\(env.alt < aim ? "Climb" : "Descend") to \(height(aim))") }
            if guide == nil { let p = d > 40_000 ? Route.move(here, Route.steer(here, next.at), 40_000) : next.at; q.target = aimed(Earth.ecef(lon: p.x, lat: p.y, h: d > 40_000 ? env.alt : (globe.ground(lon: p.x, lat: p.y) ?? 0))); q.target!.dist = d }
        case .glide:
            q.title = "No engine"; q.lines = ["Best glide speed \(d.metric ? "\(Int(plane!.spec.vs * 1.6 * 3.6)) km/h" : "\(Int(plane!.spec.vs * 1.6 * 1.944)) kt")", "Gear, flaps and airbrake all cost height"]
            if guide == nil { point(m.goal!) }
        }
        d.quest = q
    }
}
