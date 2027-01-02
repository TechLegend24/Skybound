// Checks for missions, routes, moving parts and the FlightGear reader. Give it the folder that holds the sample aircraft.
#if canImport(Skybound)
@testable import Skybound // on Linux and Windows the game is built as a library
#endif
import Foundation
import Metal
import simd
var count = 0, failed = 0
func check(_ n: String, _ ok: Bool, _ got: Any = "") { count += 1; if !ok { failed += 1; print("FAILED \(n): \(got)") } }
func near(_ a: Double, _ b: Double, _ e: Double) -> Bool { abs(a - b) <= e }

// Routes
let heathrow = SIMD2(-0.4543, 51.4700), kennedy = SIMD2(-73.7781, 40.6413), sydney = SIMD2(151.1772, -33.9461), auckland = SIMD2(174.7850, -37.0082), suva = SIMD2(178.5591, -18.0433), honolulu = SIMD2(-157.9224, 21.3187)
check("London to New York", near(Route.metres(heathrow, kennedy) / 1852, 2991, 12), Route.metres(heathrow, kennedy) / 1852); check("leaves London to the north west", near(Route.bearing(heathrow, kennedy), 288, 2), Route.bearing(heathrow, kennedy))
let pacific = Route.line([suva, honolulu]); check("Fiji to Hawaii crosses the date line the short way", near(Route.total(pacific) / 1852, Route.metres(suva, honolulu) / 1852, 5) && pacific.contains { $0.x < -170 }, Route.total(pacific) / 1852)
check("no step jumps", zip(pacific, pacific.dropFirst()).allSatisfy { Route.metres($0, $1) < 125_000 }); let polar = Route.line([SIMD2(-150, 61), SIMD2(25, 60)]); check("goes round the pole on the map's edge", polar.allSatisfy { abs($0.y) < 79.5 } && Route.metres(polar.last!, SIMD2(25, 60)) < 1, polar.map(\.y).max()!)
let there = Route.move(sydney, Route.bearing(sydney, auckland), Route.metres(sydney, auckland)); check("moving the whole way arrives", Route.metres(there, auckland) < 50, there)
for a in ["prop", "jet", "airliner"] { let s = Route.cruise(a, 20_000), l = Route.cruise(a, 5_000_000); check("\(a) cruises higher on longer trips", l.alt > s.alt && l.alt < Spec.named(a).ceiling && s.speed < Spec.named(a).vmax) }

// Missions
let all = Mission.all; check("19 missions, no two alike", all.count == 19 && Set(all.map(\.id)).count == 19, all.count)
for m in all {
    check("\(m.id) is complete", !m.stops.isEmpty && !m.brief.isEmpty && Spec.all.contains { $0.id == m.aircraft } && m.stops.allSatisfy { abs($0.lat) < 78 && abs($0.lon) <= 180 && $0.near > 0 }); check("\(m.id) has a fair time", m.par > 60 && m.par < 3000, m.par)
    if m.kind == .delivery { check("\(m.id) goes somewhere", m.from != nil && (15_000...400_000).contains(Route.metres(m.from!.at, m.goal!.at)), m.from.map { Route.metres($0.at, m.goal!.at) } ?? 0) }
}
let d = all.first { $0.kind == .delivery }!; var soft = Landing(); soft.sink = 0.5; soft.along = Approach.touch; soft.runway = "09"
func points(_ c: Double, _ t: Double) -> Int { d.parts(soft, condition: c, time: t).reduce(0) { $0 + $1.1 } }
check("a perfect delivery earns 100", points(100, 60) == 100, points(100, 60)); check("broken cargo costs 25", points(0, 60) == 75); check("late costs 15", points(100, d.par * 3) == 85)
check("stars", [d.stars(points: 90), d.stars(points: 65), d.stars(points: 10)] == [3, 2, 1] && [d.stars(time: d.par), d.stars(time: d.par * 1.2), d.stars(time: d.par * 2)] == [3, 2, 1]); check("gentle flying harms nothing", d.harm(1) == 0 && d.harm(d.load.most + 1) > 20)

// Replay, logbook and saved flights
do {
    var tape = Tape(); let spec = Spec.named("jet"), at = Earth.ecef(lon: 151, lat: -34, h: 1000), l = Local(at)
    var a = Aircraft(spec: spec, pos: at, f: l.direction(90), u: l.up, speed: 100, throttle: 0.5, onGround: false)
    for _ in 0..<Int(10 * 120) { tape.record(a, 1.0 / 120); a.pos += a.f * (100.0 / 120) }
    check("ten seconds make about two hundred records", (190...202).contains(tape.frames.count) && near(tape.length, 10, 0.1), (tape.frames.count, tape.length))
    let mid = tape.at(tape.start + 5)!; check("half way is half way", near(length(mid.pos - at), 500, 6), length(mid.pos - at))
    check("before and after stay at the ends", tape.at(-5)!.pos == tape.frames.first!.a.pos && tape.at(1e9)!.pos == tape.frames.last!.a.pos)
    for _ in 0..<Int(400 * 20) { tape.record(a, 0.05) }
    check("only the last few minutes are kept", tape.frames.count <= Tape.most + 200 && tape.length >= Tape.step * Double(Tape.most - 2), (tape.frames.count, tape.length))
    tape.clear(); check("cleared", tape.frames.isEmpty && tape.at(0) == nil)

    var leg = Leg("Airliner", from: "Sydney", at: SIMD2(151.18, -33.95)); let way = Route.line([SIMD2(151.18, -33.95), SIMD2(174.79, -37.01)])
    for i in 1...2000 { let k = Double(i) / 2000 * Double(way.count - 1), j = min(Int(k), way.count - 2), p = way[j] + (way[j + 1] - way[j]) * (k - Double(j)); leg.fly(p, 5) }
    check("a flight adds up its time and way", near(leg.trip.seconds, 10_000, 1) && near(leg.trip.metres / 1000, Route.total(way) / 1000, 60), (leg.trip.seconds, leg.trip.metres))
    check("and keeps a short list of points", leg.trip.path.count <= 200 && leg.trip.path.count > 50 && near(leg.trip.path.last![0], 174.79, 0.1), leg.trip.path.count)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skybound-test-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: dir) }
    var t = leg.trip; t.landings = 2; t.score = 91; t.ports = ["Sydney", "Auckland"]
    do { var night = Trip(); night.style = Style(); for _ in 0..<1500 { night.style!.add(Style.Now(night: true, height: 12_000, agl: 12_000, mach: 3, hand: false), 1) }
        let got = Set(Badge.all([night]).filter(\.earned).map(\.id)); check("badges follow how it was flown", got == ["night", "high", "auto", "fast"], got)
        check("nothing is earned before flying", Badge.all([]).allSatisfy { $0.done == 0 })
        var short = Trip(); short.style = Style(all: 60, night: 60); check("one short night flight is not a habit", !Badge.all([short]).first { $0.id == "night" }!.earned)
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","date":0,"aircraft":"a","from":"b","to":"","ending":"air","seconds":40,"metres":1,"landings":0,"path":[],"ports":[]}"#
        check("flights written before badges still open", (try? JSONDecoder().decode(Trip.self, from: Data(old.utf8))) != nil) }
    Logbook.write([t, t], dir); let back = Logbook.read(dir), sum = Logbook.totals(back)
    check("the logbook is kept", back.count == 2 && back[0].path == t.path && back[0].score == 91, back.count)
    check("and totalled", sum.flights == 2 && sum.landings == 4 && sum.airports == 2 && sum.best == 91, (sum.flights, sum.landings, sum.airports))
#if canImport(SwiftUI)
    check("the near side of the globe shows", BallView.project(SIMD2(10, 0), SIMD2(10, 0)).map { length($0) < 1e-9 } == true && BallView.project(SIMD2(190, 0), SIMD2(10, 0)) == nil)
#endif

    var s = SavedFlight(near: "Sydney", pick: Pick(), pos: [1, 2, 3], f: [1, 0, 0], u: [0, 1, 0], vel: [4, 5, 6]); s.fuel = 0.4
    s.route = .init(id: "route", name: "A to B", brief: "", aircraft: "jet", light: "midday", sky: "clear", wind: "calm", stops: [.init(name: "B", lon: 1, lat: 2, near: 4000)], from: nil, length: 1000, next: 0, time: 60, helped: false)
    check("a saved flight comes back as it was", s.write(dir) && SavedFlight.read(dir) == s)
    var bad = s; bad.pos = [1, 2]; _ = bad.write(dir); check("a damaged one is left alone", SavedFlight.read(dir) == nil)
    SavedFlight.discard(dir); check("and it can be thrown away", SavedFlight.read(dir) == nil && Logbook.read(dir).count == 2)
    var hand = s; hand.byHand = true
    check("quitting leaves a flight saved by hand alone", !SavedFlight.mayReplace(hand, carried: false) && SavedFlight.mayReplace(hand, carried: true) && SavedFlight.mayReplace(s, carried: false) && SavedFlight.mayReplace(nil, carried: false))
    try? Data("not a logbook".utf8).write(to: dir.appendingPathComponent("logbook.json")); Logbook.write([t], dir)
    let kept = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.first { $0.hasPrefix("logbook-unreadable-") }
    check("an unreadable logbook is set aside, not written over", kept.map { (try? String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8)) == "not a logbook" } == true && Logbook.read(dir).count == 1)
}

// Water
let shore: (SIMD2<Double>) -> UInt8? = { $0.x > 151 ? 255 : 0 }
check("out on the sea is water", Game.afloat(SIMD2(151.01, -34), shore)); check("a river or lake is water", Game.afloat(SIMD2(10, 50)) { _ in 128 })
check("land, the water's edge, dry lakes and unmapped places are not", !Game.afloat(SIMD2(150.99, -34), shore) && !Game.afloat(SIMD2(151.00002, -34), shore) && !Game.afloat(SIMD2(10, 50)) { _ in dryLake } && !Game.afloat(SIMD2(10, 50)) { _ in nil })

// Landing advice
var k = Coach(out: 3000, right: 0, high: 0, over: 173, length: 2000); k.speed = 35; k.ias = 34; k.sink = 1.83; k.lined = true; k.flaps = 1; func says(_ f: (inout Coach) -> Void) -> String { var c = k; f(&c); return c.cue.text }
check("on the path", k.cue.good && says { _ in }.hasPrefix("On the path"), k.cue)
check("right of the line, turn left", says { $0.right = 250 }.contains("left"), says { $0.right = 250 }); check("left of the line, turn right", says { $0.right = -250 }.contains("right"))
check("already turning back is enough", !says { $0.right = 100; $0.track = -18 }.hasPrefix("Turn"), says { $0.right = 100; $0.track = -18 })
check("too high", says { $0.high = 80 }.contains("too high"), says { $0.high = 80 }); check("high but coming down", says { $0.high = 80; $0.sink = 4 }.contains("coming down")); check("low", says { $0.high = -50 }.contains("level off"), says { $0.high = -50 }); check("very low", says { $0.high = -100 } == "Too low, climb")
check("too slow comes first", says { $0.ias = 27; $0.high = 80; $0.right = 900 }.hasPrefix("Too slow")); check("too fast", says { $0.ias = 60 }.hasPrefix("Too fast")); check("wheels", says { $0.gear = false } == "Put the wheels down (G)" && says { $0.gear = false; $0.pad = true } == "Put the wheels down (Y)")
check("flaps", says { $0.flaps = 0 }.hasPrefix("Put the flaps")); check("flare", says { $0.out = 50; $0.over = 6 }.contains("ease the nose up")); check("too far along", says { $0.out = -1200; $0.over = 20 }.contains("go round"))
check("not lined up", says { $0.lined = false; $0.turn = 60 } == "Turn 60° right to line up" && says { $0.lined = false; $0.steep = true }.hasPrefix("Too high")); check("no engine, never asks for power", !says { $0.engine = false; $0.ias = 27 }.contains("power") && !says { $0.engine = false; $0.high = -100 }.contains("climb"))
check("metres", says { $0.high = 80; $0.metric = true }.hasPrefix("80 m")); check("fits the panel", [says { $0.lined = false; $0.steep = true }, says { $0.high = 80; $0.sink = 4 }].allSatisfy { $0.count < 52 })

// FlightGear
do { // what an aircraft flies like, from what its files say about its engines
    func like(_ w: String, _ long: Double, _ span: Double, _ p: Bool = false) -> String { FlightGear.fliesLike(w.lowercased(), long: long, span: span, propeller: p) }
    let engine = "<engine file=\"x\"> <property>propulsion/x</property> propellant "
    check("a rocket plane is hypersonic", like(engine + "<rocket_engine name=\"XLR99\">", 15, 7) == "hyper"); check("a fighter is a jet", like(engine + engine + "<turbine_engine> <augmented> 1 </augmented>", 19, 13) == "jet"); check("a big fast twin is hypersonic", like(engine + engine + "<turbine_engine> <augmented> 1 </augmented>", 32.6, 17) == "hyper")
    check("four engines and big is an airliner", like(String(repeating: engine, count: 4) + "<turbine_engine> <augmented> 1 </augmented>", 62, 26) == "airliner"); check("a big twin is an airliner", like(engine + engine + "<turbine_engine> <augmented> 0 </augmented>", 40, 35) == "airliner")
    check("a piston engine is a prop", like(engine + "<piston_engine> <propeller>", 8, 11) == "prop"); check("a small jet", like("<jet x=\"1\">", 9, 8) == "jet"); check("a turboprop is a prop", like(engine + "<turboprop_engine>", 14, 16) == "prop"); check("only a shape, with a propeller", like("", 8, 10, true) == "prop")
    var c = FlightGear.Craft(path: "", name: "", base: "airliner", length: 32, height: 1.3); c.fly(like: "jet"); check("wheel height follows the kind", abs(c.height - 1.3 * 0.45 / 0.31) < 1e-9, c.height)
}
let sample = URL(fileURLWithPath: CommandLine.arguments[1]), found = FlightGear.find(sample); check("finds the aircraft", found.count == 1, found)
do {
    let (c, m) = try FlightGear.aircraft(found[0], apart: true); check("name, from the main file", c.name == "Tester 200", c.name); check("flies as a prop, from its engine", c.base == "prop", c.base); check("length", near(c.length, 8.29, 0.005), c.length); check("counts what is missing", m.missing == 1, m.missing)
    let stand = FlightGear.stand(m, c); func values(_ s: [(Drive, Float)]) -> [Float] { var v = [Float](repeating: 0, count: Drive.allCases.count); v[0] = 1; v[Drive.gear.rawValue] = 1; for (d, x) in s { v[d.rawValue] = x }; return v }
    /// The box round one named part, in our axes: x left, y up, z forward.
    func box(_ n: String, _ s: [(Drive, Float)] = []) -> (F3, F3)? {
        let v = values(s); var lo = F3(repeating: 1e9), hi = -lo
        for p in m.pieces where p.name == n { guard let t = Model.Part.place(stand + p.moves, v) else { return nil }; for i in stride(from: 0, to: p.v.count, by: 8) { let q = t * F4(p.v[i], p.v[i + 1], p.v[i + 2], 1); lo = simd_min(lo, F3(q.x, q.y, q.z)); hi = simd_max(hi, F3(q.x, q.y, q.z)) } }
        return lo.x < 1e8 ? (lo, hi) : nil
    }
    for n in ["hull", "wing", "fin", "LegL", "LegR", "LeftAileron", "RightAileron", "Elevator", "Pilot", "lamp"] { check("has \(n)", box(n) != nil, m.pieces.map(\.name)) }
    let hull = box("hull")!, wing = box("wing")!, fin = box("fin")!, leg = box("LegL")!; check("nose forward, fin at the back", hull.1.z > 3 && fin.0.z < -2, (hull.1.z, fin.0.z)); check("fin up", fin.1.y > hull.1.y); check("wheels on the ground", near(Double(leg.0.y), -c.height, 0.001), leg.0.y); check("wings either side", near(Double(wing.0.x), -5, 0.01) && near(Double(wing.1.x), 5, 0.01))
    check("left leg is on the left", leg.0.x > 1); check("aileron on the left", box("LeftAileron")!.0.x > 2)
    let rest = box("LeftAileron")!, roll: [(Drive, Float)] = [(.aileron, 1)]; check("rolling right lowers the left aileron", box("LeftAileron", roll)!.0.y < rest.0.y - 0.05, box("LeftAileron", roll)!); check("and raises the right one", box("RightAileron", roll)!.1.y > rest.1.y + 0.05, box("RightAileron", roll)!); check("pulling back raises the elevator", box("Elevator", [(.elevator, 1)])!.1.y > box("Elevator")!.1.y + 0.05)
    let half = box("LegL", [(.gear, 0.5)])!; check("wheels swing up about their hinge", half.0.y > leg.0.y + 0.28 && near(Double(half.1.y), Double(leg.1.y), 0.2), half); check("and hide when away", box("LegL", [(.gear, 0)]) == nil)
    check("spinning propeller is a disc", box("Blade") == nil && box("Disc") != nil); check("far-away version left out", box("FarAway") == nil && box("Hidden") == nil); check("pilot placed by the offsets", near(Double(box("Pilot")!.0.y - hull.0.y), 1.7 - 0.78, 0.05), box("Pilot")!)
    check("grouped object is moved", near(Double(hull.1.z - box("lamp")!.1.z), 0.9, 0.01), hull.1.z - box("lamp")!.1.z); check("concave fin keeps its shape", m.pieces.first { $0.name == "fin" }!.v.count == 3 * 3 * 8)
    let pic = m.pieces.compactMap(\.texture).first!, p = SGIPicture.read(try Data(contentsOf: pic))!; check("SGI picture", p.w == 64 && p.h == 32 && Array(p.rgba[0..<4]) == [255, 120, 20, 255] && Array(p.rgba[(31 * 64) * 4..<(31 * 64) * 4 + 3]) == [20, 40, 160], Array(p.rgba[0..<4]))
} catch { check("reads the sample", false, error) }
// Damaged files must give an error, never a crash.
let ac = try! Data(contentsOf: sample.appendingPathComponent("Models/tester.ac")), rgb = try! Data(contentsOf: sample.appendingPathComponent("Models/skin.rgb")); var rng = SystemRandomNumberGenerator(), lived = 0
for i in 0..<300 { var b = Data(ac.prefix(Int.random(in: 0...ac.count, using: &rng))); for _ in 0..<(i % 12) where !b.isEmpty { b[Int.random(in: 0..<b.count, using: &rng)] = UInt8.random(in: 9...126, using: &rng) }; _ = try? AC3D(b); lived += 1 }
for _ in 0..<300 { var b = Data(rgb.prefix(Int.random(in: 0...rgb.count, using: &rng))); for _ in 0..<6 where !b.isEmpty { b[Int.random(in: 0..<b.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng) }; _ = SGIPicture.read(b); lived += 1 }
check("600 damaged files survived", lived == 600)

// The planner: what counts as a route, codes, and keeping choices when the aircraft changes.
func hits(_ j: String) -> [Finder.Hit] { try! JSONDecoder().decode([Finder.Hit].self, from: Data(j.utf8)) }
let lookedUpHits = hits(#"[{"lat":"25","lon":"-107","display_name":"Sinaloa, Mexico","category":"boundary","type":"administrative","namedetails":null},{"lat":"1.36","lon":"103.99","display_name":"Changi, Singapore","category":"aeroway","type":"aerodrome","namedetails":{"iata":"SIN","icao":"WSSS"}}]"#)
check("a code finds its airport", Finder.choose(lookedUpHits, "sin")!.display_name.hasPrefix("Changi") && Finder.choose(lookedUpHits, "Sinaloa")!.display_name.hasPrefix("Sinaloa")); check("codes", Finder.code(" mdw") == "MDW" && Finder.code("London") == nil && Finder.code("st louis") == nil && Finder.code("São") == nil)
func strip(_ lon: Double, _ lat: Double, _ m: Double, _ name: String) -> Strip { let q = Earth.move(lon, lat, heading: 90, by: m); return Strip(a: SIMD2(lon, lat), b: SIMD2(q.0, q.1), ref: "09/27", airport: name) }
func end(_ q: String, _ lon: Double, _ lat: Double, _ s: [Strip], airport: Bool = false) -> Planner.Leg { var l = Planner.Leg(query: q, asked: q, spot: Finder.Spot(name: q, region: "", lon: lon, lat: lat, airport: airport)); l.strips = s; return l }
let plan = Planner(), small = strip(-87.75, 41.78, 1650, "Small"), large = strip(-87.9, 41.97, 3900, "Large"), other = strip(-94.7, 39.3, 3000, "Other")
check("an empty route says what to do", plan.trouble!.hasPrefix("Type where"))
plan.legs = [end("Small", -87.75, 41.78, [small, large], airport: true), end("Other", -94.7, 39.3, [other])]; plan.fit("jet")
check("asked for airport comes first", plan.ready && plan.legs[0].port?.name == "Small" && plan.legs[0].note.isEmpty, plan.trouble ?? "")
plan.fit("hyper"); check("says when it is too short", plan.legs[0].port?.name == "Large" && plan.legs[0].note.contains("too short"), plan.legs[0].note); plan.fit("prop"); check("and goes back", plan.legs[0].port?.name == "Small" && plan.legs[0].note.isEmpty)
plan.choose(plan.legs[0].id, 1); plan.fit("jet"); check("a choice is kept for another aircraft", plan.legs[0].port?.name == "Large"); check("and saved", plan.saved.picks?[0].count == 2 && plan.saved.picks?[1].isEmpty == true)
let direct = Route.total(plan.line); plan.add(); check("an empty place to pass is no trouble", plan.ready && plan.used.count == 2 && plan.mission(Pick())?.stops.count == 1)
plan.legs[1] = Planner.Leg(query: "Other", asked: "Other", spot: Finder.Spot(name: "Other", region: "", lon: -94.71, lat: 39.31)); check("passing the airport before landing there is left out", plan.used.count == 2 && abs(Route.total(plan.line) - direct) < 1)
plan.legs[1] = Planner.Leg(query: "St Louis", asked: "St Louis", spot: Finder.Spot(name: "St Louis", region: "", lon: -90.19, lat: 38.63)); check("a real one counts", plan.mission(Pick())?.stops.count == 2 && plan.saved.title == "Small to Other past St Louis", plan.saved.title)
plan.legs[1].query = "Memphis"; check("typed but not looked up", plan.trouble!.contains("Memphis")); plan.legs[1].query = "St Louis"; plan.swap(); check("swap", plan.legs[0].port?.name == "Other" && plan.ready)
plan.legs[2] = plan.legs[0]; check("the same airport twice", plan.trouble!.contains("same airport"))
check("old saved routes still open", (try? JSONDecoder().decode([Planner.Saved].self, from: Data(#"[{"stops":["mdw","mci"]}]"#.utf8)))?.first?.title == "mdw to mci")
// Infinity: flown by hand it ignores physics.
func fastest(_ id: String, _ alt: Double, _ secs: Int, throttle: Double = 1) -> (v: Double, alt: Double, fine: Bool) {
    let s0 = Local(Earth.ecef(lon: 10, lat: 45, h: alt)); var a = Aircraft(spec: .named(id), pos: Earth.ecef(lon: 10, lat: 45, h: alt), f: s0.north, u: s0.up, speed: 1500, throttle: throttle), e = Surroundings(up: s0.up, alt: alt, ground: 0)
    a.airbrake = throttle == 0; for _ in 0..<(secs * 120) { let l = Local(a.pos); e.up = l.up; e.alt = l.alt; a.step(Stick(), 1.0 / 120, &e, assist: true) }
    return (length(a.vel), Local(a.pos).alt, a.crashed == nil && a.pos.x.isFinite)
}
let quick = fastest("endless", 30_000, 900), older = fastest("hyper", 25_000, 900); check("Infinity is the fastest, about Mach 10 without turbo", quick.fine && quick.v > older.v * 1.15 && quick.v < 3600, (quick, older))
check("and an hour of full power changes nothing", fastest("endless", 30_000, 3600).v < 3600); let slowed = fastest("endless", 25_000, 100, throttle: 0); check("it slows down with the power off", slowed.fine && slowed.v < 700, slowed)
// It flies at any height, high or low, and is pushed neither up nor down.
for h in [60.0, 1000, 12_000, 60_000, 150_000, 400_000] { let s0 = Local(Earth.ecef(lon: 10, lat: 45, h: h)); var a = Aircraft(spec: .named("endless"), pos: Earth.ecef(lon: 10, lat: 45, h: h), f: s0.north, u: s0.up, speed: 700, throttle: 1), e = Surroundings(up: s0.up, alt: h, ground: 0), low = h, high = h
    func go(_ secs: Int, _ st: Stick) { for _ in 0..<(secs * 120) { let l = Local(a.pos); e.up = l.up; e.alt = l.alt; low = min(low, l.alt); high = max(high, l.alt); a.step(st, 1.0 / 120, &e, assist: true) } }
    go(300, Stick()); let v = length(a.vel); check("Infinity stays at \(Int(h)) m", a.crashed == nil && !a.stall && low > h - max(25, h * 0.01) && high < h + max(60, h * 0.01) && v > 700 && v < 3600, (low, high, v))
    let before = a.attitude(Local(a.pos)).heading; go(8, Stick(roll: 0.5)); check("and turns there", a.crashed != nil || abs(Airport.off(a.attitude(Local(a.pos)).heading, before)) > 1 || abs(a.attitude(Local(a.pos)).bank) > 30, a.attitude(Local(a.pos))) }
do { let s0 = Local(Earth.ecef(lon: 10, lat: 45, h: 3000)); var a = Aircraft(spec: .named("endless"), pos: Earth.ecef(lon: 10, lat: 45, h: 3000), f: s0.north, u: s0.up, speed: 500, throttle: 0), e = Surroundings(up: s0.up, alt: 3000, ground: 0)
    func go(_ secs: Double, _ st: Stick) { for _ in 0..<Int(secs * 120) { let l = Local(a.pos); e.up = l.up; e.alt = l.alt; a.step(st, 1.0 / 120, &e, assist: true) } }
    go(5, Stick()); let y = Local(a.pos).alt; go(20, Stick()); check("Infinity can hang still in the air", length(a.vel) < 1 && abs(Local(a.pos).alt - y) < 1 && !a.stall, length(a.vel))
    a.throttle = 1; go(20, Stick(turbo: true)); check("turbo goes past Mach 30 and never runs out", length(a.vel) > 10_000 && a.charge == 1, length(a.vel))
    go(3, Stick(brake: true)); check("and it stops dead", length(a.vel) < 5, length(a.vel))
    var b = Aircraft(spec: .named("endless"), pos: Earth.ecef(lon: 10, lat: 45, h: 40), f: s0.north, u: s0.up, speed: 0, throttle: 0), f = Surroundings(up: s0.up, alt: 40, ground: 0); b.gear = true; b.gearPos = 1
    for _ in 0..<(30 * 120) { let l = Local(b.pos); f.up = l.up; f.alt = l.alt; b.step(Stick(), 1.0 / 120, &f, assist: true) }
    check("with the gear down it can land straight down", b.crashed == nil && b.onGround && length(b.vel) < 1, (b.onGround, length(b.vel)))
    go(1, Stick(pitch: -1)); go(30, Stick(turbo: true)); check("flying into the ground only bounces it", a.crashed == nil && Local(a.pos).alt >= 0, (a.crashed ?? "", Local(a.pos).alt)) }
// Runways to start from: the closest airport's, longest first, both ends, each pointing along the runway.
do { let near = [Strip(a: SIMD2(10, 45), b: SIMD2(10.02, 45), ref: "09/27", airport: "Here"), Strip(a: SIMD2(10.005, 44.99), b: SIMD2(10.005, 45.02), ref: "18/36", airport: "Here")], other = Strip(a: SIMD2(10.3, 45), b: SIMD2(10.36, 45), ref: "09/27", airport: "There")
    let e = Airfields.ends(near + [other], near: SIMD2(10.01, 45), within: 6000); check("the runways of the airport asked for", e.count == 4 && e.allSatisfy { $0.name.hasPrefix("Here runway ") } && e[0].length > e[2].length, e)
    check("each end points down the runway", e.allSatisfy { r in near.contains { s in let far = Strip.metres(s.a, SIMD2(r.lon, r.lat)) < 1 ? s.b : s.a; return abs(Airport.off(Strip.bearing(SIMD2(r.lon, r.lat), far), r.hdg)) < 1 } } && Set(e.map(\.name)).count == 4, e)
    check("none when too far away", Airfields.ends([other], near: SIMD2(10, 45), within: 6000).isEmpty) }
// The sun: noon, dusk six hours on, dark at midnight, and back after a day.
let spot0 = Local(Earth.ecef(lon: 20, lat: 1, h: 0)), noon = Renderer.sun(.midday, spot0); func height(_ hours: Double) -> Double { dot(Renderer.turned(noon, hours * 3600), spot0.up) }
check("the sun goes down and comes back", height(0) > 0.8 && height(3) < height(0) && height(5) < 0.2 && height(11) < -0.8 && abs(height(24) - height(0)) < 1e-6 && height(-1.2) >= height(0) - 0.01, [0, 3, 5, 11, 24].map(height)); let east0 = Local(Earth.ecef(lon: 100, lat: 1, h: 0)); check("later in the east", dot(noon, east0.up) < 0.2)
// Live weather, and where the sun really is.
let calmDay = Weather.read(Data(#"{"current":{"wind_speed_10m":1.61,"wind_direction_10m":66,"wind_gusts_10m":4.90,"cloud_cover":100,"cloud_cover_low":18,"visibility":13100.0}}"#.utf8))!
check("live weather is read", calmDay.from == 66 && calmDay.sky == "clouds" && calmDay.haze > 5 && calmDay.haze < 30 && calmDay.gust <= 0.4, calmDay); check("a broken answer is no weather", Weather.read(Data("{}".utf8)) == nil && Weather.read(Data()) == nil)
let gale = Weather.read(Data(#"{"current":{"wind_speed_10m":38,"wind_direction_10m":350,"wind_gusts_10m":60}}"#.utf8))!; check("storms are held to what can be flown", gale.speed == 15 && gale.sky == "clear"); let mid = Weather(from: 350, speed: 4).towards(Weather(from: 30, speed: 8), 0.5); check("wind turns the short way", abs(mid.from - 10) < 1e-9 && mid.speed == 6, mid)
// Rain, snow and storms: real answers from the service, and the skies in the menu.
func sky(_ now: String, _ high: Double) -> Weather { Weather.read(Data("{\"elevation\":\(high),\"current\":{\"interval\":900,\"wind_speed_10m\":3,\"wind_direction_10m\":90,\(now)}}".utf8))! }
let borneo = sky(#""precipitation":0.95,"snowfall":0.0,"snow_depth":0.0,"weather_code":81,"temperature_2m":24.6,"visibility":2000,"cloud_cover":100"#, 14), quebec = sky(#""precipitation":0.2,"snowfall":0.14,"snow_depth":0.13,"weather_code":73,"temperature_2m":-0.3,"visibility":2300,"cloud_cover":100"#, 0)
check("a downpour in Borneo", borneo.rain > 0.6 && borneo.snow == 0 && borneo.wet > 0.8 && borneo.flakes(14) == 0 && borneo.storm == 0 && borneo.sky == "overcast", borneo); check("it wets the runway but leaves it usable", (0.55...0.75).contains(borneo.grip(14)), borneo.grip(14))
check("snow in Quebec", quebec.snow > 0.4 && quebec.rain == 0 && quebec.flakes(0) > 0.9 && quebec.cover == 1 && quebec.line < -300 && quebec.grip(0) < 0.5, quebec)
let thunder = sky(#""precipitation":0.0,"weather_code":95,"temperature_2m":27,"cloud_cover":60"#, 100); check("thunder brings rain and cloud", thunder.storm == 1 && thunder.rain >= 0.65 && thunder.cloud > 0.9 && thunder.gloom > 0.7, thunder)
let drizzle = sky(#""precipitation":0.08,"snowfall":0.0,"weather_code":51,"temperature_2m":13,"cloud_cover":100"#, 3455); check("light rain, turning to snow higher up", drizzle.rain > 0.2 && drizzle.rain < 0.5 && drizzle.flakes(3455) == 0 && drizzle.flakes(6000) == 1 && drizzle.line > 5000 && drizzle.line < 6000, drizzle)
let frozen = sky(#""precipitation":0.0,"snowfall":0.0,"snow_depth":0.68,"weather_code":2,"temperature_2m":-2.9,"cloud_cover":79,"cloud_cover_low":20"#, 1862); check("old snow lies under a dry sky", frozen.falling == 0 && frozen.cover == 1 && frozen.gloom == 0 && frozen.wet == 0 && frozen.sky == "clouds" && frozen.line < 1862, frozen)
check("an ordinary day is dry", calmDay.falling == 0 && calmDay.wet == 0 && calmDay.cover == 0 && calmDay.grip(0) == 1 && calmDay.gloom == 0)
check("the menu's own rain, snow and storm", Weather.chosen("rain", ground: 300)!.flakes(300) == 0 && Weather.chosen("snow", ground: 300)!.flakes(300) == 1 && Weather.chosen("snow", ground: 300)!.grip(300) < 0.5 && Weather.chosen("storm", ground: 300)!.storm == 1 && ["clear", "clouds", "overcast", "mist", "live"].allSatisfy { Weather.chosen($0, ground: 0) == nil })
let easing = calmDay.towards(borneo, 0.5); check("rain comes on slowly", easing.rain > 0.2 && easing.rain < borneo.rain && abs(easing.warm - (calmDay.warm + borneo.warm) / 2) < 1e-9, easing)
func sunHeight(_ iso: String, _ lon: Double, _ lat: Double) -> Double { asin(dot(Renderer.sun(at: ISO8601DateFormatter().date(from: iso)!), Local(Earth.ecef(lon: lon, lat: lat, h: 0)).up)) / rad }
check("overhead in Aswan at noon in June", sunHeight("2026-06-21T09:53:00Z", 32.9, 23.4) > 88.5, sunHeight("2026-06-21T09:53:00Z", 32.9, 23.4)); check("sunset in London on 21 June at 21:21", abs(sunHeight("2026-06-21T20:21:00Z", -0.1, 51.5) + 0.8) < 0.8, sunHeight("2026-06-21T20:21:00Z", -0.1, 51.5)); check("dark in Chicago on a December evening", sunHeight("2026-12-29T00:00:00Z", -87.7, 41.8) < -12, sunHeight("2026-12-29T00:00:00Z", -87.7, 41.8))
// Wind that differs with height and place, without ever jumping.
do { let blow = Wind(from: 270, speed: 10, gust: 0.3, origin: SIMD2(10, 45)), home = SIMD2(10.0, 45.0); func w(_ h: Double, _ p: SIMD2<Double>) -> SIMD2<Double> { blow.at(p, agl: h, alt: h) }
    check("the chosen wind near the ground", abs(length(w(100, home)) - 7.2) < 0.2 && w(100, home).x > 7, w(100, home)); check("strongest near 10 km, gone in space", length(w(10_400, home)) > 30 && length(w(22_000, home)) < 10 && length(w(90_000, home)) < 0.01)
    let up = [200.0, 1500, 6000].map { atan2(w($0, home).x, w($0, home).y) / rad }; check("it turns with height", up[0] + 15 < up[1] && up[1] < up[2], up)
    let jump = stride(from: 0.0, to: 90_000, by: 50).map { length(w($0 + 50, home) - w($0, home)) }.max()!, sideways = stride(from: 0.0, to: 40, by: 0.01).map { length(w(3000, SIMD2($0 + 0.01, 45)) - w(3000, SIMD2($0, 45))) }.max()!; check("no jumps", jump < 0.9 && sideways < 0.6, (jump, sideways))
    let far = stride(from: 0.0, to: 40, by: 1).map { blow.ground(SIMD2($0, 45)) }; check("other places have other winds, none too strong to land in", far.map(\.speed).max()! <= 12.5 && far.map(\.speed).max()! - far.map(\.speed).min()! > 3 && far.contains { abs(Airport.off($0.from, 270)) > 25 }, far.map(\.speed)); check("calm is calm", Wind().at(home, agl: 9000, alt: 9000) == .zero)
    let real = Weather.read(Data(#"{"current":{"wind_speed_10m":1.12,"wind_direction_10m":33,"wind_speed_850hPa":1.48,"wind_direction_850hPa":127,"wind_speed_500hPa":10.14,"wind_direction_500hPa":196,"wind_speed_250hPa":20.92,"wind_direction_250hPa":217,"wind_speed_50hPa":9.36,"wind_direction_50hPa":280}}"#.utf8))!, r = Wind(from: real.from, speed: real.speed, gust: real.gust, high: real.high, real: true)
    check("real winds higher up", real.high.count == 4 && abs(length(r.at(home, agl: 10_200, alt: 10_400)) - 20.92) < 0.01 && length(r.at(home, agl: 100, alt: 300)) < 1.2); let mountain = r.at(home, agl: 500, alt: 5000); check("also over mountains", mountain.x.isFinite && length(mountain) < 11, mountain) }
// Prompts name the control in the player's hands.
let handy = Game(renderer: try! Renderer(resources: URL(fileURLWithPath: "Resources")), testing: true)
for on in [false, true] { handy.padConnected = on; let hint = handy.takeOffHint + handy.control("Press P", "Press both bumpers")
    check("prompts match the \(on ? "controller" : "keyboard")", hint.contains("Hold W") != on && hint.contains("RT") == on && hint.contains("bumpers") == on && hint.allSatisfy(\.isASCII), hint) }
// The slider between frames and picture.
do { let steps = stride(from: 0.0, through: 1.0, by: 0.05).map(Graphics.dial), pairs = Array(zip(steps, steps.dropFirst()))
    check("the slider never gets worse on the way up", pairs.allSatisfy { a, b in (b.lines == 0 ? .max : b.lines) >= (a.lines == 0 ? .max : a.lines) && b.ground <= a.ground && b.cityRange >= a.cityRange && b.cityDetail <= a.cityDetail && b.treeRange >= a.treeRange && b.clouds >= a.clouds && b.shadows >= a.shadows && b.light >= a.light && b.fps <= a.fps })
    do { // the globe
        var worst = 0.0, holes = 0
        for (lon, lat, r) in [(151.2, -33.8, 84.0), (-87.6, 41.8, 300), (179.9, 5, 84), (20, 78.2, 900), (-0.1, 51.5, 60_000), (0, 0, 84)] {
            let o = Orb(lon: lon, lat: lat, radius: r)
            for i in 0..<400 { let a = Double(i) * 2.4, k = sqrt(Double(i) / 400) * min(r * 0.98, 90), p = SIMD2(cos(a), sin(a)) * k
                guard let q = o.place(p) else { holes += 1; continue }
                worst = max(worst, length(o.at(q.x, q.y) - p)); if abs(q.x) > 180 || abs(q.y) > 90 { holes += 1 }
                if abs(q.y) < 84 { let z = r > 1000 ? 12 : 4, t = o.tiles(z, within: 90), g = Earth.mercator(lon: q.x, lat: q.y), n = 1 << z, x = Int(g.u * Double(n)); if !t.y.contains(Int(g.v * Double(n))) || !(t.x.contains(x) || t.x.contains(x + n) || t.x.contains(x - n)) { holes += 1 } } }
        }
        check("a place on the globe is found again where it was drawn", worst < 1e-6 && holes == 0, (worst, holes))
        let o = Orb(lon: 151, lat: -34, radius: 84); check("what is behind the globe is off the map", length(o.at(-29, 34)) > 1e5 && length(o.at(-20, 40)) > 1e5 && o.place(SIMD2(85, 0)) == nil)
        let w = Orb(lon: 151, lat: -34, radius: 84).at(151, -20); check("north is up", w.y < 0 && abs(w.x) < 1e-9)
        check("the sunny side is brighter", Orb.light(D3(1, 0, 0), D3(1, 0, 0)) > 1 && Orb.light(D3(-1, 0, 0), D3(1, 0, 0)) < 0.31)
    }
    let sinks = stride(from: 20.0, through: -30, by: -0.5).map { sin($0 * .pi / 180) }
    check("the lamps come on as the sun sets and stay on", zip(sinks, sinks.dropFirst()).allSatisfy { Game.lit($0) <= Game.lit($1) } && Game.lit(sin(5 * .pi / 180)) == 0 && Game.lit(sin(-2 * .pi / 180)) == 1)
    check("twilight begins at sunset, fades without a jump and ends", Game.after(sin(5 * .pi / 180)) == 0 && Game.after(sin(-3 * .pi / 180)) > 0.9 && Game.after(sin(-15 * .pi / 180)) == 0 && zip(sinks, sinks.dropFirst()).allSatisfy { abs(Game.after($0) - Game.after($1)) < 0.16 })
    check("its ends are the most frames and the best picture", steps[0].fps == 0 && steps[0].light == 0 && steps[20].lines == 0 && steps[20].light == 3)
    check("a 16:10 screen is offered 16:10 sizes", Graphics.sizes(1.6, using: 1200).map { $0.1 } == ["864 x 540", "1152 x 720", "1440 x 900", "1728 x 1080", "1920 x 1200", "2304 x 1440", "2560 x 1600", "Full window"])
    check("a 16:9 screen is offered 16:9 sizes", Graphics.sizes(16.0 / 9, using: 900).map { $0.1 } == ["960 x 540", "1280 x 720", "1600 x 900", "1920 x 1080", "2560 x 1440", "Full window"])
    check("the size in use stays listed", Graphics.sizes(16.0 / 9, using: 1200).contains { $0.0 == 1200 })
    var o = Options(); check("it starts at Balanced", o.slider == 0.4 && o.quality == "mid" && o.sliderName == "Balanced" && o.gfx == Graphics.presets[1].set, o.gfx)
    o.gfx.fov = 70; o.slider = 0; check("the fast end", o.quality == "low" && o.gfx.fps == 0 && o.gfx.fov == 70 && o.sliderName == "Fastest", o.sliderName)
    o.slider = 0.55; check("in between", o.quality == "custom" && o.sliderName == "55%" && o.slider == 0.55, o.sliderName); o.gfx.clouds = 0; check("changed by hand", o.sliderName == "Custom" && o.slider == 0.55)
    let old = handy.opts; handy.opts.slider = 1; check("the game takes it on", handy.opts.quality == "max" && handy.opts.slider == 1 && handy.city.range == 20_000, handy.opts.gfx); handy.opts = old }
// Other players on the same Wi-Fi.
do {
    let l = Local(Earth.ecef(lon: -74, lat: 40.7, h: 500)), v = l.north * 200
    func word(_ n: Int, _ t: Double, _ p: D3, _ v: D3, id: String = "abcd1234", state: String = "fly") -> Word { var w = Word(); w.id = id; w.n = n; w.t = t; w.name = "Sam"; w.state = state; w.craft = "jet"; w.p = [p.x, p.y, p.z]; w.m = [v.x, v.y, v.z]; w.f = [l.north.x, l.north.y, l.north.z]; w.u = [l.up.x, l.up.y, l.up.z]; return w }
    func packed(_ change: (inout Word) -> Void) -> Word? { var w = word(1, 5, Earth.ecef(lon: -74, lat: 40.7, h: 500), v); change(&w); return (try? JSONEncoder().encode(w)).flatMap(Word.read) }
    let whole = packed { $0.at = "Grand Canyon and a good deal more than fits"; $0.name = "WWWWWWWWWWWWWWWW"; $0.sun = [0.123456789012345678, 0.99234987123, 0.0012309128] }
    check("a message arrives as it was sent", packed { _ in }?.pos == word(1, 5, Earth.ecef(lon: -74, lat: 40.7, h: 500), v).pos && whole?.at.count == 40 && whole?.name.count == 16, whole as Any)
    let bad: [(String, (inout Word) -> Void)] = [("version", { $0.v = 2 }), ("id", { $0.id = "../../x" }), ("state", { $0.state = "boss" }), ("craft", { $0.craft = "/etc/passwd" }), ("short", { $0.p = [1, 2] }), ("inside the Earth", { $0.p = [1, 2, 3] }), ("far away", { $0.p = [1e7, 1e7, 0] }), ("speed", { $0.m = [1e6, 0, 0] }), ("nose", { $0.f = [0, 0, 0] }), ("top", { $0.u = $0.f }), ("sky", { $0.sky = "frogs" }), ("light", { $0.light = "x" }), ("sun", { $0.sun = [9, 9, 9] })]
    check("nonsense is turned away", bad.allSatisfy { packed($0.1) == nil }, bad.filter { packed($0.1) != nil }.map(\.0)); check("so is noise", Word.read(Data()) == nil && Word.read(Data([0xff, 0, 1])) == nil && Word.read(Data(repeating: 0x5b, count: 5000)) == nil && Word.read(Data(repeating: 0x5b, count: 1200)) == nil)
    check("names are made plain", Word.tidy("  Zoë\n\u{202E}  Ångström ") == "Zoe Angstrom" && Word.tidy("🛩️🛩️") == "" && packed { $0.name = "🛩️" }?.name == "Pilot" && Word.tidy(String(repeating: "x", count: 99)).count == 16, Word.tidy("  Zoë\n\u{202E}  Ångström "))
    // A jet in a hard turn, 20 messages a second, each held up by up to 60 ms and one in ten lost.
    var f: Friend?, worst = 0.0, jump = 0.0, was: (D3, Double)?, rng = SystemRandomNumberGenerator(); let r = 700.0, w = 200 / r
    func real(_ t: Double) -> (D3, D3) { let a: Double = sin(w * t), b: Double = cos(w * t); let p: D3 = l.up * 6_400_000 + l.north * (r * a) + l.east * (r * b), q: D3 = l.north * b - l.east * a; return (p, q * 200) }
    var post: [(at: Double, w: Word)] = []
    for n in 0..<400 where Int.random(in: 0..<10, using: &rng) > 0 { let t = Double(n) * 0.05, (p, q) = real(t); post.append((t + Double.random(in: 0.002...0.06, using: &rng), word(n + 1, 1000 + t, p, q))) }
    post.sort { $0.at < $1.at }
    for k in 0..<1200 { let t = Double(k) / 60
        while let x = post.first, x.at <= t { post.removeFirst(); if f == nil { f = Friend(x.w, x.at) } else { _ = f!.hear(x.w, x.at) } }
        guard t > 2, let p = f?.pos(t) else { continue }
        worst = max(worst, length(p - real(t).0)); if let (q, s) = was { jump = max(jump, abs(length(p - q) / (t - s) - 200)) }; was = (p, t) }
    check("a turning jet is drawn close to where it is", worst < 3, worst); check("and moves smoothly", jump < 60, jump)
    let hub = Friends(); var told: [String] = []; hub.news = { switch $0 { case .joined(let n): told.append("+" + n); case .left(let n): told.append("-" + n); case .crashed(let n): told.append("x" + n); case .struck(let n, _): told.append("*" + n); case .lost(let n): told.append("?" + n); case .back(let n): told.append("!" + n) } }
    let at = Earth.ecef(lon: -74, lat: 40.7, h: 500); hub.hear(word(1, 0, at, v), 100); hub.hear(word(5, 0.2, at, v, state: "down"), 100.2); hub.hear(word(3, 0.1, at, v), 100.21)
    check("a late message changes nothing", hub.all.count == 1 && hub.all[0].word.state == "down" && told == ["+Sam", "xSam"], told)
    hub.known = [hub.all[0].id]; hub.prune(103); check("a short silence is forgiven", hub.all.count == 1); hub.prune(109); check("so is one of a few seconds", hub.all.count == 1 && !hub.all[0].shown(109.5), told); hub.prune(113); check("someone silent whose game is gone has left", hub.all.isEmpty && told.last == "-Sam", told)
    do { let h = Friends(); h.hear(word(1, 0, at, v), 100); h.prune(113); check("someone joined by address is given longer", h.all.count == 1); h.prune(161); check("but not for ever", h.all.isEmpty) }
    do { // flying into each other
        let e = D3(1, 0, 0), n = D3(0, 1, 0), z = D3(0, 0, 1); func craft(_ p: D3, _ f: D3, _ r: D3, _ s: Double) -> Friends.Frame { .init(at: p, f: f, right: r, size: s) }
        let o = craft(.zero, n, e, 7.6), jet = 19.0
        check("wing over wing with room is no collision", !Friends.clash(craft(z * 3, n, e, 7.6), o, path: .zero)); check("beside each other is none", !Friends.clash(craft(e * 9, n, e, 7.6), o, path: .zero)); check("wingtips touching is one", Friends.clash(craft(e * 6.5, n, e, 7.6), o, path: .zero))
        check("head-on at 1500 m/s is not missed between two pictures", Friends.clash(craft(n * -30, -n, -e, jet), o, path: n * -60)); check("nor is crossing", Friends.clash(craft(e * 40, e, -n, jet), o, path: e * 70)); check("a pass 10 m above is a miss", !Friends.clash(craft(n * -30 + z * 10, -n, -e, jet), o, path: n * -60)); check("so is one that has not arrived", !Friends.clash(craft(n * 60, -n, -e, jet), o, path: n * -20))
        var bad = 0; for _ in 0..<300 { func r(_ m: Double) -> D3 { D3(.random(in: -m...m, using: &rng), .random(in: -m...m, using: &rng), .random(in: -m...m, using: &rng)) }
            let g = r(12), a = r(5), b = r(5); var m = 1e9; for i in -40...40 { for j in -40...40 { m = min(m, length(g + a * (Double(i) / 40) - b * (Double(j) / 40))) } }; let q = Friends.apart(g, a, b); if q > m + 1e-6 || q < m - 0.4 { bad += 1 } }
        check("distances between aircraft are right", bad == 0, bad)
        let h = Friends(); var t: [String] = []; h.news = { if case .struck(let n, let p) = $0 { t.append("*" + n); if length(p - at) > 300 { t.append("far") } } else if case .crashed(let n) = $0 { t.append("x" + n) } }
        h.hear(word(1, 0, at, v), 100); var w = word(2, 0.05, at, v, state: "down"); w.hit = String(h.me.prefix(8)); h.hear(w, 100.05); check("both sides learn of a collision", t == ["*Sam"], t)
        h.hear(word(3, 0.5, at, v), 100.5); w.n = 4; w.t += 1; w.hit = "someone1"; h.hear(w, 101); check("others hear only of the crash", t == ["*Sam", "xSam"], t)
do { // every letter of the on-screen writing is there, however sharp the screen
    let metal = MTLCreateSystemDefaultDevice()!, hud = Hud(device: metal, globe: Globe(device: metal))
    for s: Float in [1, 1.5, 2, 3] { let n = hud.lacking(s); check("no letters missing at \(s)x", n == 0, n) }
}
        w = Word(); w.id = "abcdef12"; w.state = "fly"; w.solid = true; w.p = [at.x, at.y, at.z]; w.m = [0, 0, 0]; let up = normalize(at), side = normalize(cross(up, D3(0, 0, 1))); w.f = [side.x, side.y, side.z]; w.u = [up.x, up.y, up.z]; check("being solid is passed on", Word.read(w.packed())?.solid == true)
    }
    for x in [Double.nan, .infinity] { var w = Word(); w.id = "abcdef12"; w.n = 7; w.name = "Sam"; w.state = "fly"; w.p = [x, 0, 0]; let r = Word.read(w.packed()); check("a bad number does not silence a player", r?.id == w.id && r?.n == 7 && r?.state == "menu") }
    do { var w = Word(); w.id = "abcdef12"; w.name = String(repeating: "long", count: 900); check("nor does a message that is too long", Word.read(w.packed())?.id == w.id); w.name = "Sam"; w.stuck = .infinity; check("nonsense about being frozen is ignored", Word.read(w.packed())?.id == w.id); w.stuck = 3; check("being frozen is passed on", Word.read(w.packed())?.stuck == 3) }
    let t = Friends.now; hub.hear(word(9, 0, at, v), t); hub.hear(word(10, 0, at, v, state: "gone"), t); hub.hear(word(8, 0, at, v), t); hub.hear(word(11, 0, at, v), t); check("goodbye is final", hub.all.isEmpty, told)
    for i in 0..<30 { hub.hear(word(1, 0, at, v, id: "abcd12\(i)"), t) }; check("no more than eight others", hub.all.count == Friends.most)
    for (s, h, up) in [("prop", 800.0, 500.0), ("jet", 5000, 500), ("airliner", 3, 2), ("prop", 25_000, 500)] {
        let q = Earth.ecef(lon: 10, lat: 45, h: h), m = Friend(word(1, 0, q, h < 10 ? .zero : Local(q).east * 230), 0), b = Game.beside(m, .named(s), now: 0, ground: h - up), a = Local(b.pos), spec = Spec.named(s), to = q - b.pos
        let ahead = dot(to, b.f) > 150, high = a.alt >= h - up + 290 && a.alt <= max(spec.ceiling, h - up + 310), quick = b.speed > spec.vs * 1.4 && b.speed <= spec.vmax, near = h > 20_000 || length(to) < 1700
        check("beside someone \(Int(h)) m up in the \(s)", ahead && high && quick && near && abs(dot(b.f, a.up)) < 1e-6, (dot(to, b.f), a.alt, b.speed))
    }
    let line = l.north, here = l.up * 6_371_000; func gap(_ at: [Double], _ size: Double = 38) -> Double? { Game.gap(from: here, line, size: 7.6, at.map { (here + line * $0, size) }) }
    check("nobody starts inside another player", gap([]) == 0 && gap([0]) == 60 && gap([0, 60]) == 120 && gap([500]) == 0 && gap([0], 7.6) == 40, [gap([0]), gap([0, 60]), gap([0], 7.6)])
    for (t, ok) in [("192.168.1.20", true), (" 10.0.0.5:5000 ", true), ("air.local", true), ("air.local:47474", true), ("[fd00::1]:47474", true), ("fe80::1", true), ("", false), ("192.168.1", false), ("300.1.1.1", false), ("10.0.0.5:99999", false), ("10.0.0.5:", false), ("a b", false), ("[fd00::1", false), ("http://x", false), ("..", false)] { check("address '\(t)'", (Friends.address(t) != nil) == ok) }
    check("the port can be left out", Friends.address("10.0.0.5")?.port == Friends.home && Friends.address("10.0.0.5:5000")?.port == 5000)
    do { var w = Word(); w.id = "abcd1234"; w.name = String(repeating: "W", count: 16); w.at = String(repeating: "W", count: 40); w.deaf = (0..<8).map { "abcdef0\($0)" }; w.state = "fly"; w.p = [-6378137.123456789, 1234567.123456789, -2345678.123456789]; w.m = [-123.123456789012, 123.123456789012, 1.1234567890123]; w.f = [-0.123456789012345, 0.123456789012345, 0.98]; w.u = w.f; w.sun = w.f; check("the longest message still fits, and tells who is not heard", Word.most > w.packed().count && String(data: w.packed(), encoding: .utf8)!.contains("deaf"), w.packed().count) }
#if !canImport(Skybound)
    pretendRouters()
#endif
    check("nor is playing over the internet on", !handy.wideOn)
    check("multiplayer is off until asked for", !Options().multi && !handy.friends.on)
}
do { // a quarter of an hour at an airport with two runways: arrivals and departures keep apart
    let t = Traffic(), mid = SIMD2(151.18, -33.95), wide = 1 / (111_320 * cos(-33.95 * Double.pi / 180)), tall = 1 / 110_900.0
    func strip(_ x: Double) -> Strip { Strip(a: mid + SIMD2(x * wide, -1500 * tall), b: mid + SIMD2(x * wide, 1500 * tall)) }
    let two = [strip(-600), strip(600)], me = Local(Earth.ecef(lon: mid.x, lat: mid.y - 0.02, h: 300)), eye = Camera(pos: me.up * 0 + Earth.ecef(lon: mid.x, lat: mid.y - 0.02, h: 300), dir: -me.north, up: me.up)
    var most = 0, near = 9e9, seen = Set<String>(), all = 0
    for _ in 0..<(900 * 10) {
        t.update(0.1, here: me, pos: eye.pos, eye: eye, strips: two, keep: []) { _ in 0 }
        let busy = t.craft.filter { $0.path != nil }; most = max(most, busy.count); all = max(all, t.craft.count); for c in t.craft { seen.insert(c.type) }
        for (i, a) in busy.enumerated() { for b in busy[(i + 1)...] where a.path!.strip == b.path!.strip { near = min(near, length(a.pos - b.pos)) } }
    }
    check("several aircraft use the airport at once", most >= 3 && most <= 4, most); check("the sky is busy", all >= 10 && all <= 14, all)
    check("aircraft on one runway keep apart", near > 250, near); check("real types fly", seen.count >= 6 && seen.allSatisfy { Spec.named($0).key == $0 }, seen)
}

// Open pictures only
do {
    let asked = Source.all.flatMap { $0.layers.map(\.url) } + [Source.still(0, 0, 1000, 1000, 64, 64).absoluteString]
    check("every map comes from a server listed in LEGAL.md", asked.allSatisfy { a in ["nationalmap.gov", "geoportail.lu", "eprostor.gov.si", "cuzk.gov.cz", "maaamet.ee", "geodaten", "bayern.de", "niedersachsen.de", "geobasis-bb.de", "geoportal-th.de", "hessen.de", "rlp.de", "lgl-bw.de", "geo.admin.ch", "wien.gv.at", "pdok.nl", "geopf.fr", "ign.es", "gsi.go.jp", "eox.at", "thelist.tas.gov.au", "linz.govt.nz"].contains { a.contains($0) } }, asked)
    check("every map falls back to Sentinel-2", Source.all.allSatisfy { $0.layers.last?.url == Source.sentinel.url && $0.credit.contains("EOxCloudless") })
    check("a map choice that no longer exists gives the default", Source.named("gone").id == "usgs")
    check("maps with your own key are secure addresses with a place for the key, and need one", Source.services.allSatisfy { Source.usable($0.address) && $0.address.contains("{key}") && Source.named($0.id).layers.map(\.url) == [Source.sentinel.url] })
}
func square(_ lon: Double, _ lat: Double, _ z: Int) -> TileKey { let m = Earth.mercator(lon: lon, lat: lat), n = Double(1 << z); return TileKey(z: z, x: Int(m.u * n), y: Int(m.v * n)) }
check("only Greenland uses its coarser heights", square(-40, 70, 13).sound.z == 10 && [(-19.0, 64.5), (-70.0, 68.0), (7.6, 46.0), (55.3, 25.2)].allSatisfy { square($0.0, $0.1, 13).sound.z == 13 })

// Level towns
check("small bumps shrink, hills stay, nothing jumps", abs(Town.ease(10)) < 1.1 && Town.ease(50) == 50 && Town.ease(-50) == -50 && stride(from: Float(-60), to: 60, by: 0.5).allSatisfy { let a = Town.ease($0), b = Town.ease($0 + 0.5); return b >= a && b - a < 1.2 })
do { // a dry lake gets one level, whatever its own square says
    var h = (0..<65536).map { Float(3659 + ($0 % 5) - 2) }; let lake = [UInt8](repeating: dryLake, count: 65536); flattenDryLakes(&h, lake, level: 3659.5); check("a dry lake is dead level", Set(h) == [3659.5], Set(h).count)
    h = (0..<65536).map { Float(1285 + ($0 % 3)) }; flattenDryLakes(&h, lake, level: 3659.5); check("a wrong level is not used", Set(h).count == 1 && h[0] < 1300, h[0])
}

// The tutorial
do {
    var l = Lesson(), seen: [Lesson.Step] = [.power]; while let n = l.next { l.go(to: n, view: 0); seen.append(n) }
    check("the tutorial has eleven steps in order", seen == Lesson.Step.allCases && seen.count == 11); l = Lesson(); l.resume = .right; l.go(to: .climb, view: 0); check("after a crash it carries on where it was", l.next == .right)
}

// Landing challenges
for light in [true, false] {
    var hard: [Double] = [], extreme: [Double] = []
    for _ in 0..<300 { for r in [0.0, 137, 355] {
        let a = Challenge.wind(.hard, runway: r, light: light)!, b = Challenge.wind(.extreme, runway: r, light: light)!
        hard.append(abs(a.speed * sin((a.from - r) * rad))); extreme.append(abs(b.speed * sin((b.from - r) * rad))); if !(0..<360).contains(a.from) || !(0..<360).contains(b.from) { hard.append(-1) }
    } }
    check("the harder the level, the stronger the crosswind", hard.min()! > 3 && extreme.min()! > hard.min()! && extreme.max()! <= 10.5, (hard.min()!, hard.max()!, extreme.min()!, extreme.max()!))
}
do { var d = Challenge(); check("no sinking air until it is due", d.push(10) == 0); d.sheared = 10; check("sinking air comes and goes smoothly", d.push(10) == 0 && d.push(12) == 1 && d.push(14.9) < 0.1 && d.push(16) == 0) }
check("Easy has no wind of its own", Challenge.wind(.easy, runway: 0, light: true) == nil)
do {
    func strip(_ km: Double, _ m: Double) -> Strip { let y = km * 1000 / 111_195; return Strip(a: SIMD2(0, y), b: SIMD2(m / 111_195, y), ref: "09/27") }
    let all = [strip(1, 3000), strip(3, 1200), strip(5, 700), strip(6, 500), strip(60, 600)], c = SIMD2(0.0, 0.0)
    check("Easy takes the closest runway", Challenge.order(.easy, all, from: c, least: 550).first == all[0]); check("Hard takes a short one nearby", Challenge.order(.hard, all, from: c, least: 550).first == all[2])
    check("Extreme takes a shorter one still", Challenge.order(.extreme, all, from: c, least: 550).first == all[3]); check("there is always a runway", Challenge.order(.extreme, [strip(2, 300)], from: c, least: 1800).count == 1)
    var l = Landing(); l.sink = 2; l.along = Approach.touch + 120; l.right = 5; l.off = 4; l.runway = "09"; let easy = l.total; l.strict = true; check("the same landing earns less on Hard", l.total < easy - 15, (easy, l.total))
    l.sink = 1; l.along = Approach.touch; l.right = 0; l.off = 0; check("a perfect landing still earns 100", l.total == 100, l.total)
}
// Offline areas
do {
    let at = FileManager.default.temporaryDirectory.appendingPathComponent("skybound-offline-test-\(ProcessInfo.processInfo.processIdentifier)"); defer { try? FileManager.default.removeItem(at: at) }
    for (n, lon, lat) in [("Gold Coast", 153.43, -28.0), ("Tromso", 18.95, 69.65), ("Fiji, across the date line", 179.99, -16.8), ("Canyon", -112.1, 36.1), ("Svalbard", 15.6, 78.2)] { for s in Offline.sizes {
        let p = Offline.plan(lon: lon, lat: lat, km: s.km)
        check("\(n) \(s.name) keeps to the map's limit", p.maps.count <= 3000 && Offline.mostMapBytes < 50_000_000, p.maps.count); check("\(n) \(s.name) has nothing twice or outside the world", Set(p.pictures).count == p.pictures.count && Set(p.heights).count == p.heights.count && Set(p.maps).count == p.maps.count && (p.pictures + p.heights + p.maps).allSatisfy { let m = 1 << $0.z; return $0.x >= 0 && $0.x < m && $0.y >= 0 && $0.y < m }, (p.pictures.count, p.heights.count))
        let m = Earth.mercator(lon: lon, lat: lat), have = Set(p.heights), maps = Set(p.maps), pics = Set(p.pictures)
        check("\(n) \(s.name) covers its middle at every level", (0...14).allSatisfy { z in let q = Double(1 << z), k = TileKey(z: z, x: Int(m.u * q), y: Int(m.v * q)); return pics.contains(k) && have.contains(k.sound) && (z < 3 || maps.contains(k)) })
        check("\(n) \(s.name) has heights under every picture", p.pictures.allSatisfy { have.contains($0.heightKey.sound) })
    } }
    let k = TileKey(z: 12, x: 5, y: 9), dir = at.appendingPathComponent("a"); try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var a = Offline.Area(id: "a", name: "A", lon: 1, lat: 2, km: 10); a.bytes = 5; try! JSONEncoder().encode(a).write(to: dir.appendingPathComponent("area.json"))
    let words = Data("some map".utf8); try! (words as NSData).compressed(using: .zlib).write(to: dir.appendingPathComponent(Offline.file(.map, k))); try! Data().write(to: dir.appendingPathComponent(Offline.file(.map, k.parent))); try! Data([1]).write(to: dir.appendingPathComponent(Offline.file(.picture, k)))
    let o = Offline(at); check("a saved area is found again", o.areas == [a] && o.any, o.areas); check("saved squares come back as they were", o.read(.map, k) == words && o.read(.map, k.parent) == Data() && o.read(.map, k.child(0)) == nil)
    check("a coarser picture stands in for finer ones", o.covers(k.child(1)) && o.covers(k.child(2).child(3)) && !o.covers(k) && !o.covers(TileKey(z: 13, x: 0, y: 0)))
    o.probing = false; for _ in 0..<4 { o.heard(false) }; let before = o.away; o.heard(true); for _ in 0..<4 { o.heard(false) }; let still = o.away; o.heard(false); let gone = o.away; o.heard(true); check("an old answer from the cache does not mean the internet is back", o.away); o.back(); check("and then it is back", !o.away); check("no answer five times in a row means no internet", !before && !still && gone, (before, still, gone))
    var bad = a; bad.id = "../a"; o.delete(bad); check("only its own areas can be deleted", o.areas.count == 1); o.delete(a); check("a deleted area is gone", o.areas.isEmpty && !o.any && !FileManager.default.fileExists(atPath: dir.path))
}
// Cockpits
do {
    var looks = Set<String>(), slowest = (0.0, "")
    for s in Spec.every {
        let t = ProcessInfo.processInfo.systemUptime, b = Builder.room(s), took = ProcessInfo.processInfo.systemUptime - t; if took > slowest.0 { slowest = (took, s.key) }
        let all = [b.k] + b.moving.map(\.shape), v = all.flatMap { $0.batches.values.flatMap(\.v) }, n = all.reduce(0) { $0 + $1.triangles }
        check("\(s.key)'s cockpit is sound", v.allSatisfy { $0.isFinite && abs($0) < 4 } && all.allSatisfy { $0.batches.values.allSatisfy { q in q.i.allSatisfy { Int($0) < q.v.count / 8 } } })
        check("\(s.key)'s surfaces face somewhere", stride(from: 0, to: v.count, by: 8).allSatisfy { abs(length(F3(v[$0 + 3], v[$0 + 4], v[$0 + 5])) - 1) < 0.02 })
        check("\(s.key)'s lettering fits on its sheet", !b.press.full); check("\(s.key)'s cockpit is not too heavy", n < 150_000, n); check("\(s.key) has a stick or wheel, and a throttle", b.moving.contains { if case .lever = $0.way { return true }; return false } && b.moving.contains { switch $0.way { case .stick, .yoke: return true; default: return false } })
        check("\(s.key) shows speed, height and the horizon", b.slots.contains { [.flight, .wide].contains($0.page) } || [0, 2].allSatisfy { w in b.hands.contains { $0.what == w } })
        check("\(s.key) has room for its screens", b.slots.count <= 4 && b.slots.allSatisfy { $0.w <= 640 && $0.h <= 512 && $0.w > 60 }); looks.insert(b.slots.map { "\($0.page)\(Int($0.w))\($0.style)" }.joined() + "\(b.hands.count) \(b.paint) \(b.lamps.count)")
    }
    check("no two cockpits are alike, but for the four that borrow one", looks.count == Spec.every.count - 4, looks.count) // A380, 777, F-15 and P-51 sit in the A320's, 787's, Hornet's and Spitfire's; print(String(format: "slowest cockpit to build: %@, %.0f ms", slowest.1, slowest.0 * 1000))
    if let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let x = Screens(d) { // every page, with ordinary and with absurd values
        let t = ProcessInfo.processInfo.systemUptime; for k in ["b789", "sr71"] { check("\(k)'s sheet prints", Builder.room(.named(k)).press.print(d, q) != nil) }; print(String(format: "printing two sheets: %.0f ms", (ProcessInfo.processInfo.systemUptime - t) * 1000))
        for pages in [[Screens.Page.flight, .navigation, .engines, .map], [.radar, .systems, .ball, .compass], [.wide, .flight]] { for style in [Screens.Style.boeing, .airbus, .garmin, .fighter, .future] {
            x.use(pages.map { Screens.Slot(page: $0, w: 512, h: 512, style: style) })
            for (a, b) in [(0.0, 0.0), (250, 12_000), (-50, -1500), (9000, 5e8), (Double.infinity, 100), (.nan, .infinity)] { var r = Readout(); r.ias = a.isFinite ? a : 5e4; r.tas = a; r.mach = a / 600; r.alt = b.isFinite ? b : 1e9; r.agl = b; r.climb = b.isFinite ? -b : 0; r.pitch = 89; r.bank = 179; r.heading = 359.8; r.left = b; r.fuel = 1.2; r.fields = [Readout.Spot(turn: 170, km: 9000, name: "A very long airport name", chosen: true)]; r.craft = [Readout.Spot(turn: -40, km: 12, name: "", chosen: false, up: -900)]; x.update(r, wait: true) }
        } }
        do { // as in play: off the main thread, a new picture each time
            var r = Readout(), seen = Set<ObjectIdentifier>(); for i in 0..<12 { r.alt = Double(i) * 100; x.update(r, wait: false); x.update(r, wait: false); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03)); if let t = x.texture { seen.insert(ObjectIdentifier(t)) } }
            check("the screens keep up while flying", seen.count == 3, seen.count)
        }
        check("the screens draw whatever they are given", x.texture != nil)
        x.use([.flight, .navigation, .engines, .systems].map { Screens.Slot(page: $0, w: 512, h: 512, style: .boeing) }); var r = Readout(); r.ias = 250; r.alt = 9000; let t2 = ProcessInfo.processInfo.systemUptime; for i in 0..<20 { r.alt += Double(i); x.update(r, wait: true) }; print(String(format: "all four screens: %.1f ms", (ProcessInfo.processInfo.systemUptime - t2) * 50))
    }
}
// photographed skies and the fire of a crash
do {
    let c = Skies.choose
    check("skies follow the weather", c(50, false, 0, 0, 1).1 == "sunrise" && c(50, false, 0.5, 0, 1).1 == "clouds" && c(50, false, 1.6, 0, 3).1 == "overcast" && c(50, false, 0.35, 0, 48).1 == "mist" && c(50, false, 0.5, 0.8, 1).1 == "overcast" && c(-20, true, 0, 0, 1).0 == "night")
    var was = c(-5, false, 0.5, 0, 1), jump = false; for i in -40...400 { let now = c(Double(i) / 8, false, 0.5, 0, 1); if now.0 != was.0, !(now.0 == was.1 && was.2 > 0.95 || now.2 > 0.95) { if !(was.2 > 0.95 && now.0 == was.1) { jump = true } }; was = now }
    check("skies cross over without a jump", !jump); check("every sky is there", ["sunrise", "clouds", "sunset", "dusk", "night", "overcast", "mist"].allSatisfy { FileManager.default.fileExists(atPath: "Resources/sky-\($0).heic") })
    let new = Game.flame(0, hot: true, day: 0.07, lit: 1), old = Game.flame(0.95, hot: true, day: 0.07, lit: 0), smoke = Game.flame(0.5, hot: false, day: 0.07, lit: 0)
    check("flames glow and cool, smoke is dark at night", new.x > 1.5 && new.x < 6 && new.x > new.y && new.y > new.z && old.x < 0.1 && smoke.x < 0.05)
}
// the landing card and the choice of runway
do {
    var l = Landing(); l.sink = 1.0; l.along = 412; l.right = -1.2; l.cross = 3.4; l.runway = "Sydney 16R"
    let c = LandingCard(l, metric: false, old: 70), again = LandingCard(l, metric: true, old: 100)
    check("the card tells the landing", c.rows.map(\.value) == ["197 fpm", "1.2 m", "1352 ft", "7 kt"] && c.rows[1].note.hasPrefix("Left") && c.rows[3].note == "From the left", c.rows)
    check("a better landing is a record", c.record && c.best == l.total && !again.record && again.best == 100 && again.medal == .gold)
    check("medals", Medal.of(90) == .gold && Medal.of(75) == .silver && Medal.of(60) == .bronze && Medal.of(59) == nil); var off = l; off.runway = ""; check("off the runway has no distances", LandingCard(off, metric: true, old: nil).rows[2].value == "None")
    let a = SIMD2(151.0, -33.0), long = Strip(a: a, b: Route.move(a, 0, 3000), ref: "18/36"), short = Strip(a: a, b: Route.move(a, 90, 1200), ref: "09/27"), ways = [long, short].flatMap { s in [Approach(strip: s, fromB: false), Approach(strip: s, fromB: true)] }
    func way(_ from: Double, _ speed: Double, _ least: Double) -> Double { Port.choose(ways, from: from, speed: speed, least: least)?.heading ?? -1 }
    check("lands into the wind", abs(Airport.off(way(180, 8, 550), 180)) < 2 && abs(Airport.off(way(2, 8, 550), 0)) < 2 && abs(Airport.off(way(88, 12, 550), 90)) < 2, way(88, 12, 550))
    check("an airliner keeps to the long runway", abs(Airport.off(way(90, 12, 1800), 90)) > 80); check("no runway, no approach", Port.choose([], from: 0, speed: 0, least: 550) == nil)
    check("airports are all different", Set(Port.all.map(\.code)).count == Port.all.count && Port.all.allSatisfy { abs($0.lat) < 80 && !$0.note.isEmpty })
}
do { // the glow of towns
    let g = CityGlow(), k = Earth.mercator(lon: 2.35, lat: 48.86), x = Int(k.u * 4096), y = Int(k.v * 4096)
    for j in -2...2 { for i in -2...2 { g.add(TileKey(z: 12, x: x + i, y: y + j), [Float](repeating: 0.7, count: 256)) } }
    func look(_ lon: Double, _ lat: Double) -> [Float] { var o: [Float] = []; for n in 0..<40 { o = g.seen(lon: lon, lat: lat, time: 100 + Double(n) * 0.5 + abs(lon) * 1000) }; return o }
    let over = look(2.35, 48.86), east = look(1.55, 48.86), far = look(-3, 48.86)
    check("a city glows overhead", over[8] > 0.3 && over.allSatisfy { $0.isFinite })
    check("a city to the east glows in the east", east[2] > 0.05 && east[2] > east[6] * 5 && east[2] == east[0..<8].max())
    check("open country far from it is dark", far.allSatisfy { $0 < 0.002 })
}
// Names over the world keep off the instruments
do {
    let box = [Hud.Panel(x0: 100, y0: 100, x1: 300, y1: 200)]
    check("a label in the open shows in full", Hud.veil(box, x: 600, y: 400, half: 40) == 1); check("one over a panel is gone", Hud.veil(box, x: 200, y: 150, half: 40) == 0 && Hud.veil(box, x: 335, y: 150, half: 40) == 0)
    var last = 0.0, smooth = true; for x in stride(from: 340.0, through: 420, by: 1) { let a = Hud.veil(box, x: x, y: 150, half: 40); if a < last || a - last > 0.08 { smooth = false }; last = a }; check("it fades on the way there", smooth && last == 1)
    var d = HudData(metric: false, ias: 80, alt: 500, agl: 400, climb: 0, heading: 0, pitch: 0, bank: 60, g: 2, throttle: 0.5, power: 0.5); d.stats = (0..<11).map { ("a\($0)", "b") }
    let w = 1600.0, h = 1000.0, all = Hud.panels(d, w, h, map: Hud.Area(x: w - 114, y: h - 124, hw: 90, hh: 90, round: true)); func seen(_ x: Double, _ y: Double) -> Bool { Hud.veil(all, x: x, y: y, half: 50) > 0 }
    check("the stats, the power and the map are all kept clear", !seen(w - 150, 100) && !seen(100, h - 100) && !seen(w - 114, h - 124) && !seen(w / 2, 40)); check("the middle of the view is free", seen(w / 2, h / 2) && seen(w / 2 + 200, 300))
}
// Airports on the ground
do {
    let runway = [(V2(-1500, 0), V2(1500, 0))]; var x = Layout.Piece(); func box(_ a: V2, _ b: V2) -> Layout.Poly { Layout.Poly([a, V2(b.x, a.y), b, V2(a.x, b.y)]) }
    x.aprons = [box(V2(-600, 250), V2(600, 480)), box(V2(-1400, 30), V2(-1200, 120))]; x.walls = [box(V2(-600, 480), V2(600, 540))]
    x.taxi = [[V2(-1500, 180), V2(1500, 180)], [V2(-600, 300), V2(600, 300)]]; for i in 0..<20 { let u = -570 + Double(i) * 60; x.taxi.append([V2(u, 300), V2(u, 460)]); x.ends.append((V2(u, 460), V2(0, 1), i + 2)) }
    x.ends.append((V2(-1300, 100), V2(0, 1), 90)); x.lamps = [V2(0, 5), V2(0, 180), V2(300, 180)]
    let l = Layout([x], runways: runway), planes = l.props.filter { $0.kind.plane }
    check("airliners stand at the terminal", planes.count >= 10, planes.count); check("every one of them well off the runway", planes.allSatisfy { $0.at.y > 200 }); check("noses in, clear of the wall", planes.allSatisfy { $0.at.y + $0.kind.nose < 477 && $0.dir.y > 0.9 })
    check("tails and wings clear of the taxi lane", planes.allSatisfy { $0.at.y - $0.kind.back > 300 + 13 }); var room = true; for (i, a) in planes.enumerated() { for b in planes[(i + 1)...] where length(a.at - b.at) < (a.kind.span + b.kind.span) / 2 { room = false } }; check("wings do not touch", room)
    check("vehicles come with them, off the taxi lane", l.props.contains { !$0.kind.plane } && l.props.allSatisfy { $0.at.y > 310 }); check("no taxi light on the runway", l.lamps.count == 2); check("apron lights and a beacon tower", !l.masts.isEmpty && l.masts.count == l.pools.count && abs(l.beacon?.y ?? 0) >= 200)
    check("an airport with nothing mapped is no trouble", Layout([], runways: runway).props.isEmpty && Layout([], runways: []).beacon == nil)
    check("parked shapes are light", Layout.Kind.allCases.allSatisfy { Aprons.triangles($0) < 1300 }, Layout.Kind.allCases.map(Aprons.triangles))
    var turns = "", was = ""; for i in 0..<100 { let b = Aprons.beacon(40, Double(i) * 0.1); let c = b.light > 0.5 ? b.green ? "g" : "w" : ""; if c != was { turns += c }; was = c }
    check("the beacon flashes green and white by turns", ["gwgw", "wgwg", "gwg", "wgw"].contains(turns), turns); check("nothing there is bright enough to flood the picture", Aprons.brightest <= 4.5 && Aprons.soft * 1.6 < 2.6)
}
// Vapour
do {
    let wet = Vapour.humid(alt: 1500, clouds: true, amount: 0.6, base: 1600, tall: 1500, falling: 0), dry = Vapour.humid(alt: 1500, clouds: false, amount: 0, base: 1600, tall: 1500, falling: 0)
    check("air by a cloud is damper than under a clear sky", wet > 0.8 && dry < 0.4, (wet, dry)); check("level flight leaves nothing", Vapour.ribbon(g: 1, humid: 1, most: 9) == 0 && Vapour.ribbon(g: 1, humid: 1, most: 2.5) == 0)
    check("a hard turn shows more in damp air", Vapour.ribbon(g: 5, humid: wet, most: 9) > 2 * Vapour.ribbon(g: 5, humid: dry, most: 9))
    var v = Vapour(), flashes = 0, most = 0.0; for i in 0..<600 { let m = 0.9 + Double(i) * 0.0005; if v.update(1 / 60.0, left: D3(Double(i) * 5, -5, 0), right: D3(Double(i) * 5, 5, 0), g: i < 200 ? 6 : 1, most: 9, quick: 1, mach: m, able: true, flying: true, humid: 1) { flashes += 1 }; most = max(most, v.coneStrength); if i == 100 { check("ribbons trail both wings", v.ribbons(D3(0, 0, 9), length: 15, light: 1).count > 60) } }
    check("one flash at the speed of sound, then it is gone", flashes == 1 && most > 0.7 && v.coneStrength == 0, (flashes, most)); check("ribbons fade away after the turn", v.ribbons(D3(0, 0, 9), length: 15, light: 1).isEmpty)
    var slow = Vapour(); var any = false; for i in 0..<100 { if slow.update(0.02, left: .zero, right: .zero, g: 1, most: 2.5, quick: 1, mach: 0.9 + Double(i) * 0.005, able: Vapour.fast.contains("b738"), flying: true, humid: 1) { any = true } }; check("an airliner makes no cone", !any)
}
// The player's runway is left alone
do {
    let mid = SIMD2(151.18, -33.95), wide = 1 / (111_320 * cos(-33.95 * Double.pi / 180)), tall = 1 / 110_900.0; func at(_ x: Double, _ y: Double) -> SIMD2<Double> { mid + SIMD2(x * wide, y * tall) }
    let mine = Strip(a: at(-600, -1500), b: at(-600, 1500)), other = Strip(a: at(900, -1500), b: at(900, 1500)), over = Strip(a: at(-1800, 300), b: at(600, 500)), three = [mine, other, over]
    func kept(_ p: SIMD2<Double>, _ agl: Double, guide: Strip? = nil, goal: SIMD2<Double>? = nil) -> [Strip] { Traffic.kept(three, here: p, agl: agl, guide: guide, goal: goal) }
    check("the runway you stand on is yours, with the one that crosses it", { let k = kept(at(-600, -1450), 0); return k.contains(mine) && k.contains(over) && !k.contains(other) }()); check("and still is just after take off", kept(at(-560, 3000), 200).contains(mine))
    check("the one you are led to is yours", kept(at(9000, 9000), 900, guide: other) == [other]); check("where a mission ends, all are until you are led to one", kept(at(9000, 9000), 900, goal: mid).count == 3); check("far up, none are", kept(at(-600, 0), 2000).isEmpty)
    let t = Traffic(), spot = at(-600, -1450), pos = Earth.ecef(lon: spot.x, lat: spot.y, h: 3), me = Local(pos), eye = Camera(pos: pos, dir: me.north, up: me.up); var close = 9e9, others = 0, rolling = 0
    for _ in 0..<(400 * 10) { t.update(0.1, here: me, pos: pos, eye: eye, strips: three, keep: []) { _ in 0 } } // busy first, with no runway kept
    for i in 0..<(600 * 10) { t.update(0.1, here: me, pos: pos, eye: eye, strips: three, keep: kept(spot, 0)) { _ in 0 }
        for c in t.craft where c.path != nil { if c.path!.strip == other { others += 1; continue }; if i > 50 { close = min(close, length(c.pos - pos)) }; if i > 600, c.onGround { rolling += 1 } } }
    check("nobody rolls on the player's runway or the one across it", rolling == 0, rolling)
    check("nor comes close to the player waiting there", close > 250, close); check("others carry on beside it", others > 100, others)
}
do { // every aircraft has instruments of its own
    let metal = MTLCreateSystemDefaultDevice()!, hud = Hud(device: metal, globe: Globe(device: metal))
    let kinds = (Spec.real + Spec.all).map { $0.type.isEmpty ? $0.id : $0.type }
    check("every aircraft has its own instruments", kinds.allSatisfy { !Hud.style($0).name.isEmpty }, kinds.filter { Hud.style($0).name.isEmpty })
    for kind in kinds { var d = HudData(metric: false, ias: 120, alt: 900, agl: 500, climb: 3, heading: 40, pitch: 2, bank: 5, g: 1.2, throttle: 0.7, power: 0.7); d.kind = kind
        check("\(kind): its panel draws", Hud.cluster(d, 1600, 1000) != nil && !hud.draw(d, width: 1600, height: 1000, scale: 2, credit: "", toast: nil, flash: 0).isEmpty) }
}
do { // airports are listed even with none in front
    let at = { (lon: Double) in Airport(name: "\(lon)", strips: [], at: SIMD2(lon, 0)) }, all = [at(0.3), at(-0.1), at(0.5), at(0.2)]
    check("with none in front, the closest come first", Airport.closest(all, to: .zero).map(\.name) == ["-0.1", "0.2", "0.3"])
}
do { // map servers that draw to order are told the square's edges
    check("the whole world's edges", TileKey(z: 0, x: 0, y: 0).mercator == "-20037508.34,-20037508.34,20037508.34,20037508.34", TileKey(z: 0, x: 0, y: 0).mercator)
    check("north-west quarter", TileKey(z: 1, x: 0, y: 0).mercator == "-20037508.34,0.00,0.00,20037508.34", TileKey(z: 1, x: 0, y: 0).mercator)
    let odd = Source.all.flatMap(\.layers).map(\.credit).joined().filter { !($0.isASCII || "°−·©←↑→↓–ČÚ".contains($0)) }
    check("every map's credit can be written on screen", odd.isEmpty, odd)
}
do { // a company is named only when its pictures are on screen
    for id in Source.services.map(\.id) + ["custom"] {
        let s = Source.named(id), none = s.shown(0, 0, arrived: false, refused: false), no = s.shown(0, 0, arrived: false, refused: true)
        check("no company named before its pictures arrive: " + id, none == "Imagery: " + Source.eoxCredit, none)
        check("a refused key is said: " + id, no.hasPrefix(none) && no.contains("refused"), no)
        check("named once they do: " + id, s.shown(0, 0, arrived: true, refused: false) == s.credit(0, 0))
    }
    check("open maps keep their credit", Source.named("usgs").shown(8, 47, arrived: false, refused: false) == Source.named("usgs").credit(8, 47))
}
print("\(count - failed)/\(count) passed"); exit(failed == 0 ? 0 : 1)

#if !canImport(Skybound) // internet play is not in the Linux and Windows version
/// Players behind routers of different kinds, on a pretend internet that loses one message in twenty and takes 40 ms.
func pretendRouters() {
    enum Kind { case open, home, strict } // home: lets in only those it has called. strict: also shows each of them a different port
    final class Node { let mesh: Mesh, kind: Kind, ip: UInt32; var ports: [Spot: UInt16] = [:], back: [UInt16: Set<Spot>] = [:], next: UInt16 = 50_000, got: [String: Int] = [:]
        init(_ n: String, _ k: Kind, _ ip: UInt32) { mesh = Mesh(me: n); kind = k; self.ip = ip; if k == .open { mesh.open = Spot(ip: ip, port: 47_475) } } }
    func run(_ kinds: [Kind], lose: Int? = nil, swap: [(Int, Int, Double)]? = nil, seed start: UInt64 = 9) -> (nodes: [Node], heard: [[Double]], worst: Double) {
        var seed = Seed(s: start), post: [(at: Double, from: Spot, to: Spot, d: Data)] = [], now = 100.0
        let nodes = kinds.enumerated().map { Node("player\($0)", $1, 0x0801_0101 + UInt32($0)) }, byIP = Dictionary(uniqueKeysWithValues: nodes.map { ($0.ip, $0) })
        for n in nodes {
            n.mesh.send = { d, to in
                var p: UInt16 = 47_475; if n.kind == .strict { if let q = n.ports[to] { p = q } else { n.next += 1; p = n.next; n.ports[to] = p } }
                n.back[p, default: []].insert(to); if Int.random(in: 0..<20, using: &seed) > 0 { post.append((now + 0.04, Spot(ip: n.ip, port: p), to, d)) } }
            n.mesh.word = { d in n.got[String(decoding: d.prefix(7), as: UTF8.self), default: 0] += 1 }
        }
        for n in nodes where n.kind == .home { n.mesh.seen = Spot(ip: n.ip, port: 47_475) }; for n in nodes where n.kind == .strict { n.mesh.seen = Spot(ip: n.ip, port: 49_999); n.mesh.strict = true }
        let codes = nodes.map { $0.mesh.code(now)! }; if swap == nil { for n in nodes.dropFirst() { n.mesh.join(Invite(codes[0])!, now) } } // swap: who puts whose code in, and when
        var after = [[Double]](repeating: [Double](repeating: 0, count: kinds.count), count: kinds.count), worst = 0.0
        for k in 0..<(lose == nil ? 700 : 1100) { now += 0.05
            for (who, whose, at) in swap ?? [] where k == Int(at * 20) { nodes[who].mesh.join(Invite(codes[whose])!, now) }
            let live = nodes.enumerated().filter { !($0.offset == lose && k > 600) }.map(\.element)
            let due = post.filter { $0.at <= now }; post.removeAll { $0.at <= now }
            for m in due { guard let n = byIP[m.to.ip], live.contains(where: { $0 === n }) else { continue }
                if n.kind == .open ? m.to.port == 47_475 : n.back[m.to.port]?.contains(m.from) == true { n.mesh.take(m.d, from: m.from, now) } }
            if k % 4 == 0 { for n in live { n.mesh.tick(now) } }
            if k == (lose == nil ? 500 : 900) { for n in nodes { n.got = [:] } }
            for n in live { n.mesh.broadcast(Data((n.mesh.me + String(repeating: "x", count: 500)).utf8), now) }
        }
        for (i, a) in nodes.enumerated() { for (j, b) in nodes.enumerated() where i != j { after[i][j] = Double(a.got[b.mesh.me] ?? 0) / 200 }; worst = max(worst, after[i].max()!) }
        return (nodes, after, worst)
    }
    func all(_ h: [[Double]], but: Int? = nil) -> Bool { h.indices.allSatisfy { i in i == but || h.indices.allSatisfy { j in j == i || j == but || h[i][j] > 0.8 } } }
    var r = run([.open, .home, .home, .home]); let t = r.nodes[1].mesh.reached(100 + 35)
    check("four players all hear each other from one code", all(r.heard), r.heard); check("straight, without going through anyone", t.straight == 3 && t.passed == 0 && r.worst < 1.05, (t, r.worst))
    r = run([.open, .home, .home, .home], lose: 0); check("the one who invited can leave and the rest fly on", all(r.heard, but: 0), r.heard)
    r = run([.open, .strict, .strict, .home]); check("strict routers: others pass it on", all(r.heard), r.heard); check("and only once", r.worst < 1.05, r.worst)
    r = run([.open, .open, .strict, .strict]); check("two could pass it on, one does", all(r.heard) && r.worst < 1.05, (r.heard, r.worst))
    check("a player who cannot be called hands out a code of one who can", Invite(r.nodes[2].mesh.code(100 + 35) ?? "")?.spot.port == 47_475)
    r = run([.home, .home], swap: [(0, 1, 0), (1, 0, 12)]); check("two ordinary homes meet by swapping codes, the second 12 s later", all(r.heard) && r.worst < 1.05, r.heard)
    r = run([.home, .home], swap: [(0, 1, 0)]); check("one code alone is not enough there", r.heard[0][1] == 0 && r.nodes[0].mesh.waiting(100 + 35) != nil, r.heard)
    r = run([.home, .open], swap: [(0, 1, 0)]); check("it is if the other can be called", all(r.heard), r.heard)
    r = run([.strict, .strict], swap: [(0, 1, 0), (1, 0, 1)]); check("two strict ones alone cannot meet, as the game says", !all(r.heard))
    do { // two in one home whose router sends no call back in, and a friend elsewhere who swaps codes with one of them
        let a = Mesh(me: "atdesk1"), b = Mesh(me: "atdesk2"), c = Mesh(me: "faraway"), H: UInt32 = 0x0801_0101, F: UInt32 = 0x0901_0101, all3 = [a, b, c]
        let inside = [Spot("10.0.0.5:47475")!, Spot("10.0.0.6:47475")!], out = [Spot(ip: H, port: 47_475), Spot(ip: H, port: 61_000), Spot(ip: F, port: 47_475)]; var let_in: [Set<Spot>] = [[], [], []], post: [(Int, Spot, Data)] = [], now = 100.0, got: [String: Int] = [:]
        for (i, m) in all3.enumerated() { m.seen = out[i]; if i < 2 { m.home = { [Spot("10.0.0.255:47475")!] } }
            m.word = { d in got["\(i)<" + String(decoding: d.prefix(7), as: UTF8.self), default: 0] += 1 }
            m.send = { d, to in
                if i < 2, to.ip >> 24 == 10 { if to == inside[1 - i] || to.ip & 255 == 255 { post.append((1 - i, inside[i], d)) }; return }
                let_in[i].insert(to); guard let j = out.firstIndex(of: to), !(i < 2 && j < 2) else { return }; post.append((j, out[i], d)) } }
        a.join(Invite(b.code(now)!)!, now); b.join(Invite(a.code(now)!)!, now); var early = false
        for k in 0..<700 { now += 0.05; let due = post; post = []
            for (j, from, d) in due where from.ip >> 24 == 10 || let_in[j].contains(from) { all3[j].take(d, from: from, now) }
            if k % 4 == 0 { all3.forEach { $0.tick(now) } }
            if k == 60 { early = a.reached(now).straight == 1 && b.reached(now).straight == 1; c.join(Invite(a.code(now)!)!, now); a.join(Invite(c.code(now)!)!, now) }
            if k == 500 { got = [:] }; all3.forEach { $0.broadcast(Data(($0.me + "xxxx").utf8), now) } }
        check("two in the same home meet by code", early); check("and nobody goes on calling", all3.allSatisfy { $0.waiting(now) == nil }); check("a friend elsewhere then reaches both straight", got.count == 6 && got.values.allSatisfy { $0 > 160 } && c.reached(now).straight == 2, (got, c.reached(now)))
    }
    var odd: [String] = []
    for s in 1...12 { let r1 = run([.home, .home, .home], swap: [(0, 1, 0), (1, 0, 1), (2, 0, 4), (0, 2, 5)], seed: UInt64(s)); if !all(r1.heard) || Set(r1.nodes.map(\.mesh.secret)).count != 1 { odd.append("third \(s)") }
        let r2 = run([.home, .home, .home, .home], swap: [(0, 1, 0), (1, 0, 0), (2, 3, 0), (3, 2, 0), (1, 2, 5), (2, 1, 6)], seed: UInt64(s)); if !all(r2.heard) || Set(r2.nodes.map(\.mesh.secret)).count != 1 { odd.append("two pairs \(s)") }
        let r3 = run([.open, .home, .strict, .home, .home], seed: UInt64(s)); if !all(r3.heard) { odd.append("five at once \(s)") } }
    check("a third joins with a code from before, two pairs become one group, five join at once", odd.isEmpty, odd)
    do { let q = Stun.ask(), id = [UInt8](q)[4..<20]; func says(_ body: [UInt8]) -> Data { Data([1, 1, 0, UInt8(body.count)] + id + body) }
        let x: [UInt8] = [0, 0x20, 0, 8, 0, 1, 0xB9 ^ 0x21, 0x73 ^ 0x12, 8 ^ 0x21, 8 ^ 0x12, 4 ^ 0xA4, 4 ^ 0x42], good = says([0x80, 0x22, 0, 3, 65, 66, 67, 0] + x)
        check("a lookup server's answer is read", Stun.read(good, to: q) == Spot("8.8.4.4:47475")); check("only if it answers this question", Stun.read(good, to: Stun.ask()) == nil)
        check("cut short answers are left alone", (0..<good.count).allSatisfy { let d = Data(good.prefix($0)); return Stun.read(d, to: q) == nil }) }
    let i = Invite(spot: Spot("8.8.4.4:47475")!, secret: Mesh.fresh8())
    check("a code can be read back", Invite(i.code) == i && Invite(i.code.lowercased().replacingOccurrences(of: "-", with: " ")) == i && i.code.count == 29, i.code)
    var wrong = 0; for k in 0..<24 { var c = Array(i.code.filter { $0 != "-" }); c[k] = c[k] == "7" ? "8" : "7"; if Invite(String(c)) != nil { wrong += 1 } }; check("a mistyped code is noticed", wrong <= 1 && Invite("") == nil && Invite("hello") == nil, wrong)
    for (a, ok) in [("8.8.8.8:1", true), ("10.0.0.1:1", false), ("192.168.1.1:1", false), ("172.20.0.1:1", false), ("100.64.1.1:1", false), ("127.0.0.1:1", false), ("239.1.1.1:1", false)] { check("\(a) \(ok ? "is" : "is not") on the internet", Spot(a)?.open == ok) }
    for s in ["1.2.3:4", "1.2.3.4", "1.2.3.400:5", "1.2.3.4:0", "1.2.3.4:70000"] { check("no address: \(s)", Spot(s) == nil) }
    // someone without the code, and nonsense
    let a = Mesh(me: "alice1"), b = Mesh(me: "mallory"), at = Spot("8.8.4.4:5")!; var sent: [Data] = []; b.send = { d, _ in sent.append(d) }; b.join(Invite(spot: at, secret: Mesh.fresh8()), 1); b.tick(1)
    for d in sent + [Data(), Data([0xB5]), Data(repeating: 0xB5, count: 60)] { a.take(d, from: at, 1) }; check("nobody gets in without the code", !sent.isEmpty && a.peers.isEmpty)
    var first: [Data] = []; let c = Mesh(me: "carol1", secret: a.secret); c.send = { d, _ in first.append(d) }; c.join(Invite(spot: at, secret: a.secret), 1); c.tick(1); a.take(first[0], from: at, 1); c.tick(2); a.take(first[0], from: Spot("9.9.9.9:9")!, 2)
    check("an old message sent again moves nobody", a.peers["carol1"]?.spot == at)
    check("a router's page is read", Door.part("LOCATION: http://10.0.0.1:5000/d.xml\r\n", "(?im)^location:\\s*http://(\\S+)") == "10.0.0.1:5000/d.xml" && Door.split("10.0.0.1:5000/d.xml").map { $0.0.port == 5000 && $0.1 == "/d.xml" } == true && Door.split("evil.example/x") == nil)
}
#endif
struct Seed: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return (s ^ s >> 29) &* 0x94D0_49BB_1331_11EB } }
