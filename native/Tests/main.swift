#if canImport(Skybound)
@testable import Skybound // on Linux and Windows the game is built as a library
#endif
import Foundation
import simd
var l = Local(); l.up = D3(0, 0, 1); l.north = D3(0, 1, 0); l.east = D3(1, 0, 0)
let dt = 1.0 / 120
var failed = 0, count = 0
func check(_ name: String, _ ok: Bool, _ info: Any = "") { count += 1; if !ok { failed += 1; print("FAIL \(name) \(info)") } }
func start(_ s: Spec, _ alt: Double, speed: Double? = nil, throttle: Double = 0.6, ground: Bool = false, u: D3 = D3(0, 0, 1)) -> (Aircraft, Surroundings) {
    var a = Aircraft(spec: s, pos: D3(0, 0, alt), f: l.north, u: u, speed: speed ?? s.cruise, throttle: throttle, onGround: ground)
    a.tame = true // these check flying by the air's rules. Infinity's own way of flying is checked with the game's tests
    return (a, Surroundings(up: l.up, alt: alt, ground: 0))
}
func run(_ a: inout Aircraft, _ e: inout Surroundings, _ secs: Double, assist: Bool = true, _ f: (inout Aircraft, Surroundings) -> Stick = { _, _ in Stick() }) {
    var t = 0.0
    while t < secs && a.crashed == nil { let s = f(&a, e); a.step(s, dt, &e, assist: assist); t += dt }
}
// Tail strike: the nose held too high with the wheels on the ground
do {
    func roll(_ s: Spec, _ pull: Double) -> Bool {
        var (a, e) = start(s, s.gearHeight, speed: s.vs * 0.95, throttle: 1, ground: true), struck = false
        run(&a, &e, 8) { a, _ in struck = struck || a.tailStrike; return Stick(pitch: a.onGround ? pull : 0) }
        return struck
    }
    let big = Spec.named("b77w")
    check("a long airliner pulled up hard strikes its tail", roll(big, 1))
    check("a gentle rotation does not", !roll(big, 0.45))
    check("a tail-wheel aircraft never does", Spec.named("p51").tailClearance == nil)
}
for s in Spec.every {
    var (a, e) = start(s, 1500); run(&a, &e, 60); check("\(s.key) holds altitude", abs(e.alt - 1500) < 90 && !a.stall, e.alt)
    (a, e) = start(s, 300, throttle: 1); run(&a, &e, 240); check("\(s.key) top speed", abs(length(a.vel) / s.vmax - 1) < 0.12, length(a.vel))
    (a, e) = start(s, 2000); run(&a, &e, 14) { a, _ in Stick(roll: a.attitude(l).bank < 45 ? 0.6 : 0) }
    let h = a.attitude(l).heading; check("\(s.key) turns", h > 10 && h < 300 && abs(e.alt - 2000) < 200, (h, e.alt))
    run(&a, &e, 12); check("\(s.key) levels", abs(a.attitude(l).bank) < 3)
    (a, e) = start(s, s.gearHeight, speed: 0, throttle: 1, ground: true)
    var roll: Double?
    run(&a, &e, 60) { a, _ in if roll == nil && !a.onGround { roll = a.pos.y }; return Stick(pitch: a.onGround ? 1 : a.attitude(l).pitch < 9 ? 0.25 : 0) }
    check("\(s.key) takes off", a.crashed == nil && (roll ?? 9e9) < 2400 && e.alt > 100, (roll as Any, e.alt, a.crashed as Any))
    (a, e) = start(s, 60, speed: s.vs * 1.35, throttle: 0.35); a.gear = true; a.gearPos = 1; a.flaps = 1; a.flapPos = 1
    var landed = false
    run(&a, &e, 120) { a, e in
        landed = landed || a.touchdown != nil
        a.throttle = a.onGround ? 0 : length(a.vel) < s.vs * 1.25 ? 0.8 : 0.2
        return Stick(pitch: a.onGround ? 0 : clamp(((e.alt > 14 ? -3.0 : -1) - a.vel.z) * 0.06, -0.4, 0.4), brake: true)
    }
    check("\(s.key) lands and stops", a.crashed == nil && landed && length(a.vel) < 0.5, (a.crashed as Any, length(a.vel)))
    // Dropping onto the runway: the air takes some of the sink out, but never stops it.
    do { (a, e) = start(s, s.gearHeight + s.length, speed: s.vs * 1.3, throttle: 0.2); a.vel.z = -4; a.gear = true; a.gearPos = 1; run(&a, &e, 30) { a, _ in Stick(pitch: a.vel.z < -4 ? 0.1 : -0.05) }; check("\(s.key) settles onto the runway", a.onGround || a.crashed != nil, (a.pos.z, a.vel.z)) }
}
var (a, e) = start(Spec.named("prop"), 2000); run(&a, &e, 20) { _, _ in Stick(roll: 1) }
check("assist limits bank", a.attitude(l).bank > 40 && a.attitude(l).bank < 70, a.attitude(l).bank)
(a, e) = start(Spec.named("jet"), 3000, u: D3(0.1, 0, -1)); run(&a, &e, 8); check("assist rights an upset", abs(a.attitude(l).bank) < 8)
for id in ["prop", "jet"] { (a, e) = start(Spec.named(id), 3000, throttle: 1); var inv = false; run(&a, &e, 40, assist: false) { a, _ in inv = inv || a.u.z < -0.9; return Stick(pitch: 1) }; check("\(id) loops", inv && a.crashed == nil) }
(a, e) = start(Spec.named("prop"), 2500, throttle: 0); run(&a, &e, 40, assist: false) { _, _ in Stick(pitch: 0.7) }; check("stall loses height", e.alt < 2400, e.alt)
(a, e) = start(Spec.named("jet"), 400); run(&a, &e, 30) { _, _ in Stick(pitch: -0.6) }; check("dive crashes", a.crashed != nil)
(a, e) = start(Spec.named("prop"), 500); e.ground = 520; e.slope = 0.6; run(&a, &e, 1); check("mountain crashes", a.crashed == "You flew into terrain")
for spec in Spec.every { // rolling over rough ground: humps of three metres every forty, and a bank too steep to climb at speed
    var worst: String?, most = 0.0
    for speed in [6.0, 14, 22] {
        (a, e) = start(spec, 100); a.onGround = true; a.vel = a.f * speed; var way = 0.0; e.ground = 100 - spec.gearHeight
        for _ in 0..<(120 * 20) {
            a.throttle = length(a.vel) < speed ? 0.4 : 0; way += length(a.vel) / 120
            e.ground = 100 - spec.gearHeight + 1.5 * sin(way * 2 * Double.pi / 40); e.slope = way > 150 && way < 160 ? 0.7 : 1.5 * 2 * Double.pi / 40 * cos(way * 2 * Double.pi / 40)
            a.step(Stick(), 1 / 120, &e, assist: true); most = max(most, e.alt - e.ground! - spec.gearHeight); if a.crashed != nil { worst = a.crashed; break }
        }
    }
    check("\(spec.id) taxis over bumps", worst == nil && most < 3, (worst as Any, most))
}
for spec in Spec.every { // on the ground: a steady speed, turning on the spot, stopping and backing up
    (a, e) = start(spec, spec.gearHeight, speed: 0, throttle: 0.1, ground: true); run(&a, &e, 20); let v1 = length(a.vel); run(&a, &e, 30); let v2 = length(a.vel)
    a.throttle = 0.3; run(&a, &e, 20); let v3 = length(a.vel); a.throttle = 0; run(&a, &e, 12); let v4 = length(a.vel)
    check("\(spec.id) holds a steady taxi speed", abs(v1 - 5) < 0.3 && abs(v2 - 5) < 0.3 && abs(v3 - 15) < 0.5 && v4 < 0.05, (v1, v2, v3, v4))
    let f0 = a.f, p0 = a.pos; run(&a, &e, 8) { _, _ in Stick(yaw: 1) }; check("\(spec.id) turns on the spot", dot(a.f, f0) < 0.1 && length(a.pos - p0) < 1 && a.onGround, (dot(a.f, f0), length(a.pos - p0)))
    let p1 = a.pos, f1 = a.f; run(&a, &e, 8) { _, _ in Stick(back: true) }; let far = dot(a.pos - p1, f1); run(&a, &e, 3); check("\(spec.id) backs up and stops", far < -12 && far > -22 && length(a.vel) < 0.05 && a.crashed == nil, (far, length(a.vel)))
    a.throttle = 1; var t = 0.0; while length(a.vel) < spec.vs, t < 90 { run(&a, &e, 0.5) { a, _ in a.throttle = 1; return Stick() }; t += 0.5 }; check("\(spec.id) still speeds up for take-off", t < 60 && a.crashed == nil, t)
}
(a, e) = start(Spec.named("prop"), 100); a.onGround = true; a.vel = a.f * 5; e.ground = 100 - 1.45; e.wind = a.f * -14; a.throttle = 1; run(&a, &e, 12) { a, _ in a.throttle = 1; return Stick(pitch: 0.4) }; check("takes off into a strong wind", a.crashed == nil && !a.onGround && e.alt > 105, (a.crashed as Any, a.onGround, e.alt))
(a, e) = start(Spec.named("jet"), 100); a.onGround = true; a.vel = a.f * 70; e.ground = 100 - 2.15; e.slope = 0.6; run(&a, &e, 0.5); check("a fast slope still crashes", a.crashed == "You ran into a slope", a.crashed as Any)
(a, e) = start(Spec.named("jet"), 20, speed: 80, throttle: 0.2); run(&a, &e, 60) { a, _ in Stick(pitch: (-1 - a.vel.z) * 0.05) }; check("gear up crashes", a.crashed == "You landed with the gear up", a.crashed as Any)
(a, e) = start(Spec.named("airliner"), 3.7, speed: 0, throttle: 0, ground: true); run(&a, &e, 20); check("parked stays put", length(a.vel) < 0.01 && a.onGround)
let p = Earth.ecef(lon: 7.658, lat: 45.976, h: 4478), back = Earth.geodetic(p); check("geodesy round trip", abs(back.lon - 7.658) < 1e-9 && abs(back.lat - 45.976) < 1e-9 && abs(back.h - 4478) < 1e-3, back)
let m = Earth.mercator(lon: 7.658, lat: 45.976), q = Earth.lonLat(u: m.u, v: m.v); check("mercator round trip", abs(q.lat - 45.976) < 1e-9)

// Building outlines: triangles must cover exactly the outline's area, holes included.
func size(_ r: [[P2]]) -> Float { r.reduce(0) { s, r in var a: Float = 0, p = r.last!; for q in r { a += p.x * q.y - q.x * p.y; p = q }; return s + a / 2 } }
func covered(_ r: [[P2]]) -> Float { let p = r.flatMap { $0 }, t = triangulate(r); return stride(from: 0, to: t.count, by: 3).reduce(0) { s, i in let a = p[t[i]], b = p[t[i + 1]], c = p[t[i + 2]]; return s + ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2 } }
func box(_ x: Float, _ y: Float, _ w: Float, _ h: Float) -> [P2] { [P2(x, y), P2(x + w, y), P2(x + w, y + h), P2(x, y + h)] }
let shapes: [(String, [[P2]])] = [("square", [box(0, 0, 10, 10)]), ("L", [[P2(0, 0), P2(10, 0), P2(10, 4), P2(4, 4), P2(4, 10), P2(0, 10)]]), ("courtyard", [box(0, 0, 10, 10), box(3, 3, 4, 4).reversed()]),
    ("three holes", [box(0, 0, 30, 10), box(2, 2, 4, 4).reversed(), box(12, 3, 4, 4).reversed(), box(22, 2, 5, 6).reversed()]),
    ("star", [(0..<24).map { let a = Float($0) / 24 * 2 * .pi, r: Float = $0 % 2 == 0 ? 10 : 4; return P2(cos(a) * r, sin(a) * r) }])]
for (n, r) in shapes { check("fills \(n)", abs(covered(r) - size(r)) < 0.01, (covered(r), size(r))) }
var feet = Footprints(half: 100); feet.add(shapes[2].1, base: 5, top: 50)
func top(_ x: Float, _ y: Float) -> Float { var t: Float = 0; feet.at(P2(x, y)) { t = max(t, $1) }; return t }
check("building is solid", top(1, 1) == 50); check("courtyard is open", top(5, 5) == 0); check("outside is open", top(20, 5) == 0)
let half = MapTile.clip([SIMD2(-100, 10), SIMD2(100, 10), SIMD2(100, 50), SIMD2(-100, 50)]); check("cut at tile edge", abs(MapTile.area(half) - 4000) < 1e-6, half)
check("straight wall simplified", MapTile.tidy([SIMD2(0, 0), SIMD2(5, 0), SIMD2(10, 0), SIMD2(10, 10), SIMD2(0, 10)], 0.1).count == 4)
check("junk is ignored", MapTile.buildings(Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 73 &+ $0 >> 3) })).isEmpty)
var land = [Float](repeating: 2, count: 65536); for y in 0..<256 { for x in 0..<256 { land[y * 256 + x] = max(-60, 396 - hypot(Float(x - 100), Float(y - 100)) * 110) } } // a steep real island
let island = land; despike(&land); check("steep island kept", land == island)
for m in [96.0, 48, 24, 12] { // a false tower as in Patagonia, and a real sheer peak beside it, at several levels of detail
    let real = { (x: Int, y: Int, h: Double, w: Double) in Float(h * exp(-pow(hypot(Double(x - 90), Double(y - 128)) * m / w, 2))) }
    var a = (0..<65536).map { i in 1700 + real(i % 256, i / 256, 1100, 420) }; let before = a
    for i in 0..<65536 { let d = hypot(Double(i % 256 - 170), Double(i / 256 - 128)) * m; if d < 200 { a[i] += Float(3600 * (1 - d / 200)) } }
    despike(&a, metres: m); check("false tower cut down at \(Int(m)) m", a[128 * 256 + 170] < 2300); check("sheer peak kept at \(Int(m)) m", a[128 * 256 + 90] == before[128 * 256 + 90])
}
var pan = (0..<65536).map { Float(1080 + ($0 &* 7919) % 9) }, bed = [UInt8](repeating: 0, count: 65536); for i in 0..<65536 where i % 256 > 60 { bed[i] = dryLake }
let shore = pan[300 * 256 / 2 + 20]; flattenDryLakes(&pan, bed); check("a dry lake is level and its shore is left alone", Set((0..<65536).filter { $0 % 256 > 60 }.map { pan[$0] }).count == 1 && pan[300 * 256 / 2 + 20] == shore)
let flats: [Double] = [3653, 3655, 3652.5, 3654, 3655.5, 3653, 3654.5, 3652.8], bank = (0..<8).map { Double($0) * 6 }, ledge: [Double] = [10, 10, 10, 10, 25, 25, 25, 25]
check("a bumpy salt flat counts as flat", plainSlope(flats, step: 40).map { abs($0) < 0.01 } ?? false); check("a hillside does not", plainSlope(bank, step: 40) == nil && plainSlope(ledge, step: 40) == nil)

// Real aircraft: top speed, range, weight and an empty tank.
for spec in Spec.every where spec.range > 0 {
    var (a, e) = start(spec, spec.level, speed: spec.pace, throttle: spec.needed)
    let first = a.fuel; run(&a, &e, 300) { a, _ in a.throttle = clamp(spec.needed + (spec.pace - length(a.vel)) * 0.03, 0, 1); return Stick() }
    let far = length(a.vel) * 300 / max(first - a.fuel, 1e-9) / 1000
    check("\(spec.key) goes about as far as it should", abs(far / spec.range - 1) < 0.2, (Int(far), spec.range, length(a.vel)))
    if spec.mach > 0 { (a, e) = start(spec, spec.level, speed: spec.pace, throttle: 1); run(&a, &e, 400) { a, _ in a.throttle = 1; a.fuel = 0.6; return Stick() }
        let m = length(a.vel) / Aircraft.sound(e.alt); check("\(spec.key) tops out near Mach \(spec.mach)", m > spec.mach * 0.85 && m < spec.mach * 1.08, (m, e.alt)) }
    (a, e) = start(spec, 2500, throttle: 1); a.fuel = 0; run(&a, &e, 30) { a, _ in a.throttle = 1; return Stick(turbo: true) }
    check("\(spec.key) glides with an empty tank", a.power < 0.01 && a.boost < 0.01 && a.fuel == 0 && e.alt < 2500 && a.crashed == nil, (a.power, e.alt))
    a.fuel = 0.2; let light = a.weight; a.fuel = 1; check("\(spec.key) is lighter with less fuel", light < a.weight)
}
do { var (a, e) = start(Spec.named("a320"), 3000, throttle: 1); a.endless = true; run(&a, &e, 60) { a, _ in a.throttle = 1; return Stick() }; check("fuel can be switched off", a.fuel == 1)
    check("names", Spec.named("f22").name == "F-22 Raptor" && Spec.kind("sr71") == "hyper" && Spec.named("jet").type.isEmpty && Set(Spec.every.map(\.key)).count == Spec.every.count) }

// Water is level: the sea at zero, a lake at its own height, a river running downhill.
var wet = [Float](repeating: 30, count: 65536), kind = [UInt8](repeating: 0, count: 65536)
for y in 0..<256 { for x in 0..<256 { let i = y * 256 + x
    if x < 60 { kind[i] = 255; wet[i] = Float((x * 7 + y) % 40) } // sea with buildings in the data
    else if x > 100 && x < 140 && y < 100 { kind[i] = 128; wet[i] = x % 9 == 0 ? 45 : 12 } // lake with humps
    else if x > 200 && x < 206 { kind[i] = 128; wet[i] = Float(256 - y) + (x == 203 ? 6 : 0) } } }
flattenWater(&wet, kind)
check("sea is flat", (0..<256).allSatisfy { wet[$0 * 256 + 30] == 0 }); check("lake is flat", (101..<140).allSatisfy { wet[50 * 256 + $0] == 12 }); check("land beside water kept", wet[50 * 256 + 80] == 30)
check("river runs downhill", wet[20 * 256 + 203] > wet[200 * 256 + 203] + 100 && wet[100 * 256 + 203] < 157, wet[100 * 256 + 203])
let cut = MapTile.clipLine([SIMD2(-10, 5), SIMD2(10, 5), SIMD2(10, -5), SIMD2(20, -5), SIMD2(20, 5)]); check("roads cut at tile edge", cut.count == 2 && cut[0] == [SIMD2(0, 5), SIMD2(10, 5), SIMD2(10, 0)] && cut[1] == [SIMD2(20, 0), SIMD2(20, 5)], cut)

// Runways: pieces cut at a map edge become one, parallel ones stay apart, and the end you meet first is offered.
let east = Strip(a: SIMD2(10, 50), b: SIMD2(10.02, 50), ref: "09/27"), more = Strip(a: SIMD2(10.0199, 50), b: SIMD2(10.04, 50), ref: "09/27"), twin = Strip(a: SIMD2(10, 50.01), b: SIMD2(10.04, 50.01), ref: "09L/27R")
let runways = Strip.joined([east, twin, more, more]); check("runway pieces joined", runways.count == 2 && runways.allSatisfy { abs($0.length - 2859) < 15 }, runways.map(\.length))
func along(_ m0: Double, _ m1: Double, _ ref: String, side: Double = 0) -> Strip { func p(_ m: Double) -> SIMD2<Double> { let q = Earth.move(-87.75, 41.78, heading: 135, by: m), r = Earth.move(q.0, q.1, heading: 45, by: side); return SIMD2(r.0, r.1) }; return Strip(a: p(m0), b: p(m1), ref: ref) }
let midway = Strip.joined([along(146, 1776, "13L/31R"), along(0, 146, "13L"), along(1776, 1987, "31R"), along(300, 1400, "13R/31L", side: 210), along(200, 300, "13R", side: 210)]) // as the map has it
check("runway with parts before moved thresholds", midway.count == 2 && abs(midway.map(\.length).max()! - 1987) < 15 && midway.contains { $0.ref == "13L/31R" } && midway.contains { $0.ref == "13R/31L" && $0.length < 1250 }, midway.map { "\($0.ref) \($0.length)" })
check("runway names that match", Strip.alike("4R", "04R/22L") && !Strip.alike("04L/22R", "04R/22L") && Strip.alike("", "09"), 0)
let fromWest = east.approach(from: SIMD2(9.9, 50)), fromEast = east.approach(from: SIMD2(10.2, 50)); check("nearer runway end", fromWest.number == "09" && fromWest.at.x == 10 && fromEast.number == "27" && abs(fromEast.heading - 270) < 0.1, (fromWest, fromEast))
let final = Approach(strip: east, fromB: false), beside = final.place(final.point(out: 3000, right: 200)), closeIn = final.aim(final.point(out: 800, right: 2000), turn: 500)
check("place beside the centreline", abs(beside.out - 3000) < 2 && abs(beside.right - 200) < 2, beside); check("path height", abs(final.height(out: 9700) - 524) < 1 && final.height(out: -400) == 0)
check("too close to line up goes back out", final.place(closeIn).out > 3400, final.place(closeIn)); check("aims at the line", abs(final.place(final.aim(final.point(out: 5000, right: -300), turn: 500)).right) < 1)
check("too high goes back out", final.place(final.aim(final.point(out: 300), turn: 500, height: 600)).out > 9000 && !final.tooHigh(final.point(out: 3000), height: 170) && !final.tooHigh(final.point(out: -200), height: 8))
do { // unpack what the encoder packed and compare
    var px = [UInt8](repeating: 255, count: 64 * 64 * 4)
    for y in 0..<64 { for x in 0..<64 { let o = (y * 64 + x) * 4; px[o] = UInt8(40 + x * 2 + (y % 3) * 6); px[o + 1] = UInt8(90 + y); px[o + 2] = UInt8(30 + (x + y) / 2) } }
    let b = Compress.encode(px, 64, 64), w = [0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64]; var worst = 0, sum = 0, opaque = true
    for by in 0..<16 { for bx in 0..<16 {
        let lo = b[(by * 16 + bx) * 2], hi = b[(by * 16 + bx) * 2 + 1]
        func bits(_ at: Int, _ n: Int) -> Int { var v = 0; for i in 0..<n { let k = at + i; v |= Int((k < 64 ? lo >> UInt64(k) : hi >> UInt64(k - 64)) & 1) << i }; return v }
        if bits(0, 7) != 64 { opaque = false }
        for i in 0..<16 { let s = w[i == 0 ? bits(65, 3) : bits(64 + i * 4, 4)], o = ((by * 4 + i / 4) * 64 + bx * 4 + i % 4) * 4
            for c in 0..<4 { let a = bits(7 + c * 14, 7) * 2 + bits(63, 1), z = bits(14 + c * 14, 7) * 2 + bits(64, 1), v = (a * (64 - s) + z * s + 32) >> 6, e = abs(v - Int(px[o + c])); if c == 3 { opaque = opaque && v == 255 } else { worst = max(worst, e); sum += e } } }
    } }
    check("packed pictures unpack closely", opaque && worst < 14 && Double(sum) / (64 * 64 * 3) < 2.5, (worst, Double(sum) / (64 * 64 * 3), opaque))
}
for s in Spec.every { // braking from landing speed on a dry, a wet and a snowy runway
    let far = [1.0, 0.64, 0.42].map { grip -> Double in var (a, e) = start(s, s.gearHeight, speed: s.vs * 1.1, throttle: 0, ground: true); e.grip = grip; run(&a, &e, 60) { _, _ in Stick(brake: true) }; return a.onGround && length(a.vel) < 0.5 ? a.pos.y : 9e9 }
    check("\(s.id) needs more room on a wet runway, but not too much", far[1] > far[0] * 1.2 && far[2] > far[1] * 1.15 && far[2] < (s.id == "prop" ? 400 : 1450), far)
}
for s in Spec.every { // wind carries the aircraft along without changing how it flies
    var (a, e) = start(s, 1500); e.wind = l.east * 10; a.vel += e.wind; let v0 = a.ias; run(&a, &e, 40)
    check("\(s.id) drifts with the wind", abs(a.pos.x - 400) < 60 && abs(e.alt - 1500) < 90 && abs(a.attitude(l).bank) < 3 && a.ias > v0 * 0.8, (a.pos.x, e.alt))
}
do { // the air shakes the wings before they let go, and carries them more easily close to the ground
    let up = D3(0, 0, 1); func slow(_ v: Double) -> Double { var p = Aircraft(spec: Spec.named("prop"), pos: .zero, f: D3(1, 0, 0), u: up, speed: v, throttle: 0.4, onGround: false), e = Surroundings(up: up, alt: 1000, ground: 0), most = 0.0; for _ in 0..<240 { p.step(Stick(), 1 / 120, &e, assist: true); most = max(most, p.edge) }; return most }
    let vs = Spec.named("prop").vs; check("no shaking in ordinary flight, some near a stall", slow(vs * 1.8) == 0 && slow(vs * 1.08) > 0.2, (slow(vs * 1.8), slow(vs * 1.08)))
    func lost(_ agl: Double) -> Double { var p = Aircraft(spec: Spec.named("prop"), pos: .zero, f: D3(1, 0, 0), u: up, speed: vs * 1.4, throttle: 0, onGround: false), e = Surroundings(up: up, alt: agl + p.spec.gearHeight, ground: 0); for _ in 0..<60 { p.step(Stick(), 1 / 120, &e, assist: true) }; return vs * 1.4 - length(p.vel) }
    check("less drag close to the ground", lost(1) < lost(200) && lost(1) > lost(200) * 0.5, (lost(1), lost(200)))
}
check("landing scores", Landing(sink: 1.5, along: 310, right: 1, off: 1, runway: "x").total == 100 && Landing(sink: 5, along: 900, right: 20, off: 20, runway: "x").total == 0 && Landing(sink: 0.4).total == 40 && Landing(sink: 0.5, along: 300, bounces: 2, runway: "x").total == 84 && (15...30).contains(Landing(sink: 3).total))
do { // a sloping runway with a hump and noise
    var h = [Float](repeating: 0, count: 65536); for y in 0..<256 { for x in 0..<256 { h[y * 256 + x] = Float(20 + Double(x) * 0.05 + sin(Double(x * 7 + y * 3)) * 0.2) + (x > 110 && x < 125 ? 6 : 0) } }
    let was = h, a = SIMD2(20.0, 100), b = SIMD2(230.0, 140), z = (0...100).map { k -> Double in let p = a + (b - a) * (Double(k) / 100); return Double(was[Int(p.y) * 256 + Int(p.x)]) }
    let c = RunwayCurve(a: a, b: b, metres: 1500, heights: z)!; c.level(&h, origin: .zero, scale: 1, size: 7)
    let worst = (25..<225).map { x -> Double in let y = 100 + Double(x - 20) * 40 / 210; return abs(Double(h[Int(y) * 256 + x]) - 20 - Double(x) * 0.05) }.max()!
    check("runways lose their humps", worst < 0.8 && h[200 * 256 + 117] == was[200 * 256 + 117], worst)
}
do { // an airport on noisy ground: two crossing runways, water on one side, a real hill inside the fence, and a map square ending in the middle
    let metre = 1.0 / 33_000_000, o = SIMD2(0.7, 0.6); func at(_ x: Double, _ y: Double) -> SIMD2<Double> { o + SIMD2(x, y) * metre }
    func noise(_ x: Double, _ y: Double) -> Double { let i = Int((x / 30).rounded(.down)), j = Int((y / 30).rounded(.down)); var h = UInt32(truncatingIfNeeded: i &* 73_856_093 ^ j &* 19_349_663); h ^= h >> 13; h = h &* 0x5bd1e995; h ^= h >> 15; return Double(h % 2000) / 100 - 10 }
    func raw(_ x: Double, _ y: Double) -> Double { 8 + x * 0.002 + noise(x, y) + 30 * exp(-(pow(x - 2600, 2) + pow(y - 700, 2)) / 160_000) }
    let g = AirfieldGroup.make([(at(0, 1500), at(3000, 1500), 3000), (at(1500, 300), at(1800, 2700), 2419)], [[at(-300, 0), at(3300, 0), at(3300, 3000), at(-300, 3000)]], metre: metre)
    let made = g[0].level { p in let q = (p - o) / metre; return raw(q.x, q.y) }
    func tile(_ x0: Double, _ water: Bool = false) -> [Float] { // 256 squares of 14 m
        var h = [Float](repeating: 0, count: 65536), wet = [UInt8](repeating: 0, count: 65536); for y in 0..<256 { for x in 0..<256 { h[y * 256 + x] = Float(raw(x0 + (Double(x) + 0.5) * 14, -300 + (Double(y) + 0.5) * 14)); if water, y > 240 { wet[y * 256 + x] = 255; h[y * 256 + x] = 0 } } }
        let org = at(x0, -300), scale = 1 / (14 * metre); made.ground!.level(&h, origin: org, scale: scale, water: wet); for r in made.runways { r.level(&h, origin: org, scale: scale, size: 14) }; return h
    }
    let h = tile(-300, true); func z(_ x: Double, _ y: Double) -> Double { Double(h[Int((y + 300) / 14) * 256 + Int((x + 300) / 14)]) }
    var steep = 0.0, off = 0.0; for x in stride(from: 0.0, to: 2100, by: 14) { for y in stride(from: 750.0, to: 2250, by: 14) { steep = max(steep, abs(z(x + 14, y) - z(x, y)) / 14, abs(z(x, y + 14) - z(x, y)) / 14); off = max(off, abs(z(x, y) - 8 - x * 0.002)) } }
    check("an airport lies flat with its runways", g.count == 1 && steep < 0.05 && off < 3.5, (g.count, steep, off))
    check("runways meet at one height", abs(made.runways[0].height(made.runways[0].along(at(1650, 1500)).t) - made.runways[1].height(made.runways[1].along(at(1650, 1500)).t)) < 0.02)
    check("a real hill stays", z(2600, 700) > 24, z(2600, 700)); check("water is left alone", h[250 * 256 + 100] == 0)
    let right = tile(-300 + 100 * 14); check("and squares meet without a step", (0..<256).allSatisfy { y in (0..<150).allSatisfy { x in y > 238 || abs(right[y * 256 + x] - h[y * 256 + x + 100]) < 0.02 } })
    check("no fence, no change beyond the runways", AirportGround(made.runways, [], metre: metre) { _ in 0 } == nil)
}
do { // every place on Earth lies inside the map squares that cover it, also near the equator
    var bad: [String] = []
    for lat in stride(from: -84.0, through: 84, by: 3) { for lon in stride(from: -179.5, through: 179.5, by: 3.5) { for z in 1...8 {
        let m = Earth.mercator(lon: lon, lat: lat), n = Double(1 << z), x = Int(m.u * n), y = Int(m.v * n), c = Earth.lonLat(u: (Double(x) + 0.5) / n, v: (Double(y) + 0.5) / n)
        if length(Earth.ecef(lon: lon, lat: lat, h: 0) - Earth.ecef(lon: c.lon, lat: c.lat, h: 0)) > Earth.reach(z: z, x: x, y: y) + 9500 { bad.append("\(z) \(lon) \(lat)") }
    } } }
    check("map squares hold every place on Earth", bad.isEmpty, (bad.count, bad.prefix(3)))
}
do { // turbo: a real push, that runs out, waits to be let go of, and fills up again
    for id in ["prop", "airliner", "endless"] {
        var (a, e) = start(.named(id), 1500, throttle: 1), (b, eb) = start(.named(id), 1500, throttle: 1)
        run(&a, &e, 20) { _, _ in Stick(turbo: true) }; run(&b, &eb, 20); let held = a.charge, gain = length(a.vel) / length(b.vel)
        check("\(id) turbo runs out", a.boost == 0 && a.spent && held < 0.55 && gain > 1.01, (held, gain))
        run(&a, &e, 0.5); run(&a, &e, 1) { _, _ in Stick(turbo: true) }; check("\(id) turbo works again once let go of", a.boost > 0.9); run(&a, &e, 26); check("\(id) turbo fills up", a.charge == 1 && a.boost == 0)
    }
    var (a, e) = start(.named("jet"), 1500), (b, eb) = start(.named("jet"), 1500); run(&a, &e, 8) { _, _ in Stick(turbo: true) }; run(&b, &eb, 8); check("turbo pushes hard", length(a.vel) - length(b.vel) > 40, length(a.vel) - length(b.vel))
}
check("easier end faces your way", final.effort(final.point(out: 4000), heading: 90) < Approach(strip: east, fromB: true).effort(final.point(out: 4000), heading: 90))
do { // two runways crossing in the middle, whichever comes first in the list
    let m = SIMD2(10.0, 0.0), w = Strip(a: SIMD2(9.99, 0), b: SIMD2(10.01, 0), ref: "09/27", airport: "X"), n = Strip(a: SIMD2(10, -0.01), b: SIMD2(10, 0.01), ref: "18/36", airport: "X")
    check("scored on the runway landed on", [[w, n], [n, w]].allSatisfy { Approach.landed(on: $0, m, heading: 92)?.0.strip.ref == "09/27" && Approach.landed(on: $0, m, heading: 358)?.0.strip.ref == "18/36" && Approach.landed(on: $0, SIMD2(10.005, 0.005), heading: 90) == nil })
}
func field(_ n: String, _ x: Double, _ y: Double) -> Strip { Strip(a: SIMD2(x, y), b: SIMD2(x + 0.02, y), ref: "09/27", airport: n) }
let ports = Airport.grouped([field("A", 10, 50.1), field("A", 10, 50.11), field("B", 10.1, 50.3), field("C", 10, 49.9), field("D", 9.9, 50.5), field("E", 10, 50.6), field("", 11, 50)])
let north = Airport.ahead(ports, from: SIMD2(10.01, 50), heading: 0); check("airports grouped", ports.count == 6 && ports[0].strips.count == 2, ports.map(\.name))
check("three closest ahead, none behind", north.map(\.name) == ["A", "B", "D"], north.map(\.name)); check("across north", abs(Airport.off(10, 350) - 20) < 1e-9 && abs(Airport.off(350, 10) + 20) < 1e-9)
check("runway end facing you", ports[0].best(from: SIMD2(9.9, 50.1), heading: 80)?.number == "09")
do { // an airport with crossing runways: whoever flies along one of them is sent to that one, also if the guide had picked the other before
    let x = Strip(a: SIMD2(10, 50), b: SIMD2(10.04, 50), ref: "09/27", airport: "X"), y = Strip(a: SIMD2(10.02, 49.987), b: SIMD2(10.02, 50.013), ref: "18/36", airport: "X")
    let port = Airport.grouped([x, y])[0]; var wrong: [String] = [], stuck: [String] = [], tried = 0
    for (s, fromB) in [(x, false), (x, true), (y, false), (y, true)] { let a = Approach(strip: s, fromB: fromB), cross = s.ref == x.ref ? y : x
        for out in stride(from: 3000.0, through: 25_000, by: 1000) { for side in stride(from: -0.4, through: 0.4, by: 0.1) { for off in [-20.0, 0, 20] { for turn in [600.0, 1500, 2800] where out > turn * 2.5 {
            let p = a.point(out: out, right: out * side), h = a.heading + off, best = port.best(from: p, heading: h, turn: turn)!; tried += 1
            if best != a { wrong.append("\(a.number) out \(out) side \(side) off \(off) turn \(turn) got \(best.number)") }
            if abs(side) < 0.25, abs(off) < 5 { for b in [false, true] where !Approach(strip: cross, fromB: b).beaten(by: a, from: p, heading: h, turn: turn) { stuck.append("\(a.number) out \(out) side \(side) turn \(turn)") } }
        } } } } }
    check("the runway you are lined up with is picked", wrong.isEmpty, (wrong.count, tried, wrong.prefix(4)))
    check("a crossing runway picked earlier is dropped", stuck.isEmpty, (stuck.count, stuck.prefix(4)))
    var most = 0, many = 0, lost = 0, flown = 0 // fly from all round, steering where the guide says: it must settle on one runway and get there
    for from in stride(from: 0.0, to: 360, by: 24) { for h0 in stride(from: 0.0, to: 360, by: 45) { for far in [4000.0, 9000, 18_000] { for turn in [600.0, 1500, 2800] {
        var p = SIMD2(10.02 + far * sin(from * rad) / (111_195 * cos(50 * rad)), 50 + far * cos(from * rad) / 111_195), h = h0, now = port.best(from: p, heading: h, turn: turn)!, swaps = 0, home = false; flown += 1
        for _ in 0..<1500 {
            let q = now.place(p); if q.out < 500, q.out > -300, abs(q.right) < 150, abs(Airport.off(now.heading, h)) < 20 { home = true; break }
            let best = port.best(from: p, heading: h, turn: turn)!; if q.out > 6000 || abs(q.right) > 400 || q.out < -now.strip.length, best != now, now.beaten(by: best, from: p, heading: h, turn: turn) { now = best; swaps += 1 }
            let step = 70.0, t = clamp(Airport.off(Strip.bearing(p, now.aim(p, turn: turn)), h), -step / turn / rad, step / turn / rad); h = (h + t + 720).truncatingRemainder(dividingBy: 360)
            p = SIMD2(p.x + step * sin(h * rad) / (111_195 * cos(p.y * rad)), p.y + step * cos(h * rad) / 111_195)
        }
        if turn < 1000 { most = max(most, swaps) }; if swaps > 1 { many += 1 }; if !home { lost += 1 }
    } } } }
    check("the guide settles on one runway", most <= 1 && many * 20 < flown, (most, many, flown)); check("following it reaches the runway", lost == 0, (lost, flown))
}
check("unnumbered runway", Strip(a: SIMD2(5, 5), b: SIMD2(5, 5.01)).approach(from: SIMD2(5, 4)).number == "36"); check("across the date line", abs(Strip.metres(SIMD2(179.99, 0), SIMD2(-179.99, 0)) - 2224) < 2)
land[60 * 256 + 200] = 4109; land[60 * 256 + 201] = 2031; land[61 * 256 + 200] = -3606; despike(&land); check("broken needle removed", land[60 * 256 + 200] < 60 && land[60 * 256 + 201] < 60, land[60 * 256 + 200])
do { // the other broken shapes, beside a real spire with a ridge
    var h = [Float](repeating: 0, count: 65536)
    for i in h.indices { h[i] = 40 + Float(i % 256 % 7) }
    let calm = h, a = 90 * 256 + 90, b = 90 * 256 + 89, c = 150 * 256 + 60, d = 200 * 256 + 60, top = 60 * 256 + 180
    h[a] = 613; h[b] = -85; h[c] = 900; h[d] = -700 // a needle by a small hole, one on its own, and a hole on its own
    for y in 0..<256 { for x in 0..<256 { let e = Double(x - 180), n = Double(y - 60) * 0.4, z = Float(900 - (e * e + n * n).squareRoot() * 45), k = y * 256 + x; h[k] = max(h[k], z) } }
    let spire = h[top]; despike(&h, metres: 32)
    let gone = [a, b, c, d].allSatisfy { abs(h[$0] - calm[$0]) < 10 }
    check("needles and holes in dry land go, and a spire stays", gone && h[top] == spire, [h[a], h[b], h[c], h[d], h[top]])
}
if CommandLine.arguments.count > 1 { for f in CommandLine.arguments.dropFirst() { // real map tiles, given by hand
    let t0 = Date(), o = MapTile.buildings(try! Data(contentsOf: URL(fileURLWithPath: f))); var bad = 0, total: Float = 0, off: Float = 0
    for b in o { let r = b.rings.map { MapTile.tidy(MapTile.clip($0), 0.5).reversed().map { P2(Float($0.x), Float(4096 - $0.y)) } }.filter { !$0.isEmpty }; if r.isEmpty { continue }; let e = abs(covered(r) - size(r)); total += size(r); off += e; if e > size(r) * 0.02 + 2 { bad += 1 } }
    print("\(f.split(separator: "/").last!): \(o.count) buildings, tallest \(o.map(\.height).max() ?? 0), \(bad) roofs off, area error \(off / max(total, 1) * 100)%, \(Int(Date().timeIntervalSince(t0) * 1000)) ms") } }
do { // engine sleeves slide open after an airliner lands, and only then
    let up = D3(0, 0, 1); func roll(_ type: String, landed: Bool, throttle: Double, _ secs: Double) -> (most: Double, end: Double, v: Double) {
        var p = Aircraft(spec: Spec.named(type), pos: .zero, f: D3(1, 0, 0), u: up, speed: 68, throttle: throttle, onGround: true), e = Surroundings(up: up, alt: 0, ground: 0), most = 0.0; e.alt = p.spec.gearHeight; p.slowing = landed
        for _ in 0..<Int(secs * 120) { p.step(Stick(brake: true), 1 / 120, &e, assist: true); most = max(most, p.reverse) }; return (most, p.reverse, length(p.vel)) }
    let a = roll("b738", landed: true, throttle: 0, 3), b = roll("b738", landed: true, throttle: 0, 40); check("reversers open on landing", a.most > 0.99, a); check("and close before taxiing", b.end == 0 && b.v < 30, b)
    check("they stay shut on take off", roll("b738", landed: false, throttle: 1, 3).most == 0); check("full power shuts them", roll("a320", landed: true, throttle: 1, 3).most < 0.05)
    check("the six that have them", Aircraft.reversers == ["b738", "a320", "b789", "b744", "a388", "b77w"])
}
print("\(count - failed)/\(count) passed"); exit(failed == 0 ? 0 : 1)
