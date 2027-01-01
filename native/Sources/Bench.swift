// Checks used while developing. Neither touches saved settings.
//   Skybound --shot out-folder "name=canyon,aircraft=jet,light=sunset,secs=3,view=1" ...   pictures without a window
//   Skybound --bench out-folder                                                            menu pictures and frame rate in a real window
import AppKit
import SwiftUI
import AppKit
import Metal
import simd

enum Bench {
    static func values(_ s: String) -> [String: String] { Dictionary(s.split(separator: ",").map { let p = $0.split(separator: "=", maxSplits: 1); return (String(p[0]), p.count > 1 ? String(p[1]) : "") }, uniquingKeysWith: { $1 }) }

    static func save(_ t: MTLTexture, _ q: MTLCommandQueue, _ url: URL) {
        let row = t.width * 4, b = q.device.makeBuffer(length: row * t.height, options: .storageModeShared)!, cb = q.makeCommandBuffer()!, e = cb.makeBlitCommandEncoder()!
        e.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: t.width, height: t.height, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * t.height)
        e.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        let c = CGContext(data: b.contents(), width: t.width, height: t.height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        try? NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])?.write(to: url)
    }

    static func shots(_ args: [String]) -> Never {
        let out = URL(fileURLWithPath: args[0]), r = try! Renderer(resources: Bundle.main.resourceURL!), g = Game(renderer: r, testing: true); Inbox.limit = 48
        g.viewSize = SIMD2(1200, 728); g.scale = 2
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 2400, height: 1456, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        let target = r.device.makeTexture(descriptor: d)!
        var track: FileHandle?, due = 0.0, crowd: Int?, crowdTick = 0, clean = false // clean: pictures without instruments, for the website. with other players the clock has to be the real one
        func tick(_ dt: Double) -> Double { autoreleasepool { if g.friends.on { while CACurrentMediaTime() < due { RunLoop.main.run(until: Date(timeIntervalSinceNow: min(0.002, max(0.0002, due - CACurrentMediaTime())))) }; due = max(due + dt, CACurrentMediaTime() - 0.1) }
            defer { if let track, g.mode == .fly, let p = g.plane { let t = Friends.now, l = [("me", p.pos)] + g.friends.all.filter { $0.word.seen }.map { ("mate", $0.pos(t)) }; for (n, q) in l { track.write(Data(String(format: "%@ %.5f %.3f %.3f %.3f\n", n, t, q.x, q.y, q.z).utf8)) } } }
            if let n = crowd, let p = g.plane { crowdTick += 1; for i in 0..<n { // made-up players flying alongside
                var w = Word(); w.id = "crowd\(i)"; w.n = crowdTick; w.t = Friends.now; w.name = "Player \(i)"; w.state = "fly"; w.craft = Spec.all[i % 5].id; w.at = "here"
                let out: Double = 120 + Double(i / 2) * 50, aside: Double = Double(i % 2) * 90 - 45; var q: D3 = p.pos + p.f * out; q += p.right * aside; q += p.u * 8
                w.p = [q.x, q.y, q.z]; w.m = [p.vel.x, p.vel.y, p.vel.z]; w.f = [p.f.x, p.f.y, p.f.z]; w.u = [p.u.x, p.u.y, p.u.z]
                if let d = try? JSONEncoder().encode(w), let x = Word.read(d) { g.friends.hear(x, Friends.now) } } }
            var s = g.frame(dt); if clean { s.hud = [] }; let z = g.renderSize(2400, 1456); let c = r.render(s, width: z.0, height: z.1, to: target, wait: true); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001)); return c } }
        for (n, a) in args.dropFirst().enumerated() {
            let v = values(a); clean = v["clean"] != nil
            g.openMenu(); g.spy = nil; g.showOffline = false
            if let at = v["at"]?.split(separator: ":").compactMap({ Double($0) }), at.count == 2 { g.custom = Place(id: "custom", name: "Test", region: "", lon: at[0], lat: at[1], hdg: Double(v["hdg"] ?? "0")!, agl: Double(v["agl"] ?? "450")!) }
            if let km = v["save"].flatMap(Double.init) { // saves the area around the place for offline use, then goes on
                if v["at"] != nil { g.pick.place = "custom" } else if let n = v["name"] { g.pick.place = n }
                let p = Offline.plan(lon: g.place.lon, lat: g.place.lat, km: km), t = g.globe.now, o = Offline.shared; print("  plan: \(p.pictures.count) pictures, \(p.heights.count) heights, \(p.maps.count) maps, about \(Int(Offline.megabytes(p))) MB\(p.fewer ? ", fewer" : "")")
                o.save(name: g.place.name, lon: g.place.lon, lat: g.place.lat, km: km, g.globe.vectors); while o.job != nil, g.globe.now - t < (v["for"].flatMap(Double.init) ?? 90) { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
                if o.job != nil { o.stop(); while o.job != nil { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) } }
                print(String(format: "  saved in %.0f s: %@ %@", g.globe.now - t, o.note, o.areas.map { "\($0.name) \($0.bytes / 1_000_000) MB, \($0.left) left, fewer \($0.fewer)" }.joined(separator: "; ")))
                if v["only"] != nil { continue }
            }
            if let part = v["sights"].flatMap(Int.init) { // starts a flight to every third sight, hands off, and sees whether it is found
                for (k, x) in Sight.all.enumerated() where v["only"].map({ $0 == x.id }) ?? (k % 3 == part) {
                    g.openMenu(); g.pick.aircraft = "prop"; g.opts.quality = "mid"; g.opts.buildings = true; let w0 = g.globe.now
                    while g.mode == .loading || g.mode == .menu, g.globe.now - w0 < 25 { if g.mode == .menu, g.custom?.name != x.name { g.fly(to: x) }; for _ in 0..<30 { _ = tick(1 / 60) } }
                    let agl = g.env.alt - (g.env.ground ?? 0); var t = 0.0, low = agl
                    while g.mode == .fly, g.best[x.key] == nil, t < 170 { _ = g.frame(1 / 60); t += 1 / 60; if Int(t * 60) % 20 == 0 { _ = tick(1 / 60); t += 1 / 60; low = min(low, g.env.alt - (g.env.ground ?? 0)) } }
                    if let n = v["snap"], n == x.id { for _ in 0..<40 { _ = tick(1 / 60) }; save(target, r.queue, out.appendingPathComponent("sight-\(n).png")) }
                    print("\(g.best[x.key] != nil && g.mode == .fly ? "ok  " : "MISS") \(x.id): mode \(g.mode), start \(Int(agl)) m up, lowest \(Int(low)) m, \(Int(t)) s, found \(g.found) \(g.mode == .fly ? "" : g.panel.text)"); fflush(stdout)
                }
                continue
            }
            if let u = v["guest"] { // stands a FlightGear aircraft in for one of ours
                do { let t0 = CACurrentMediaTime(), (c, m) = try r.guest(FlightGear.find(URL(fileURLWithPath: u)).first ?? URL(fileURLWithPath: u)); g.hangar = [c]; g.looks = [c.base: c.path]; r.keep(m, as: c.path)
                    print("\(c.name): flies like the \(c.base), \(String(format: "%.1f", c.length)) m long, stands \(String(format: "%.2f", c.height)) m, \(m.parts.count) parts, \(m.parts.reduce(0) { $0 + $1.count } / 3) triangles, \(m.parts.filter { $0.texture != nil }.count) with pictures, read in \(Int((CACurrentMediaTime() - t0) * 1000)) ms") } catch { print("could not read \(u): \(error.localizedDescription)") }
            } else { g.looks = [:] }
            g.pick = Pick(place: v["name"] ?? "canyon", aircraft: v["aircraft"] ?? "prop", race: v["race"] != nil, runway: v["runway"] != nil, light: v["light"] ?? "midday", landing: v["land"] != nil, sky: v["sky"] ?? "clouds", wind: v["wind"] ?? "calm")
            g.opts.quality = v["quality"] ?? "mid"; if v["mine"] != nil, let d = UserDefaults.standard.data(forKey: "options"), let o = try? JSONDecoder().decode(Options.self, from: d) { var x = g.opts; x.gfx = o.gfx; x.quality = "custom"; g.opts = x }; if let x = v["lines"].flatMap(Int.init) { g.opts.gfx.lines = x }; for (k, set) in ["blur": \Graphics.motion, "shafts": \.shafts, "mirrors": \.mirrors, "cloudq": \.clouds, "light3": \.light, "msaa": \.smooth] { if let x = v[k].flatMap(Int.init) { g.opts.gfx[keyPath: set] = x } }; if let x = v["shade"].flatMap(Int.init) { g.opts.gfx.shadows = x }; if let x = v["fov"].flatMap(Double.init) { g.opts.gfx.fov = x }; if let x = v["bright"].flatMap(Double.init) { g.opts.gfx.bright = x }; if let x = v["colour"].flatMap(Double.init) { g.opts.gfx.colour = x }; g.opts.gfx.skies = v["skies"] != "0"; if let x = v["blur"].flatMap(Int.init) { g.opts.gfx.motion = x }; if let x = v["shafts"].flatMap(Int.init) { g.opts.gfx.shafts = x }; if let x = v["mirrors"].flatMap(Int.init) { g.opts.gfx.mirrors = x }; if let x = v["cloudq"].flatMap(Int.init) { g.opts.gfx.clouds = x }; if let x = v["light3"].flatMap(Int.init) { g.opts.gfx.light = x }; if let x = v["cityr"].flatMap(Double.init) { g.opts.gfx.cityRange = x }; if let x = v["treer"].flatMap(Double.init) { g.opts.gfx.treeRange = x }; if let x = v["ground"].flatMap(Double.init) { g.opts.gfx.ground = x }; if let x = v["cityd"].flatMap(Double.init) { g.opts.gfx.cityDetail = x }
            g.opts.imagery = v["imagery"] ?? "usgs"; g.opts.refine = v["raw"] == nil; g.opts.clouds = v["noclouds"] == nil; g.opts.buildings = v["flat"] == nil; g.opts.trees = v["notrees"] == nil; g.city.onlyShadows = v["shadows"] != nil; g.opts.google = ProcessInfo.processInfo.environment["SKYBOUND_GOOGLE"] != nil && v["google"] != nil ? "test" : ""; g.view = Int(v["view"] ?? "0")!; g.opts.traffic = v["check"] == nil && v["traffic"] != "0"; if let x = v["lod"] { g.city.smallest = Double(x)! }
            if let m = v["mission"].flatMap(Mission.named) { g.begin(m); g.best = [:] }
            if let n = v["grade"].flatMap(Int.init) { g.pick.grade = n }; g.pick.runway = g.pick.runway && v["land"] == nil
            if v["tutorial"] != nil { g.beginTutorial() }
            if v["saved"] != nil { g.showOffline = true; if v["saved"] == "2" { Offline.shared.save(name: g.place.name, lon: 144.96, lat: -37.81, km: 10, g.globe.vectors); let t = g.globe.now; while g.globe.now - t < 6 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) } } }
            if v["lose"] != nil { for _ in 0..<5 { Offline.shared.heard(false) } } // the internet seems gone, until the check a few seconds later
            if v["menu"] != nil { // the menu by itself, drawn without a window
                if let x = v["page"] { if x == "logbook" { g.showLogbook = true; var t = Trip(aircraft: "Airliner", from: "Sydney", to: "Auckland", ending: "landed"); t.seconds = 10_800; t.metres = 2_160_000; t.landings = 1; t.score = 88; t.path = Route.line([SIMD2(151.18, -33.95), SIMD2(174.79, -37.01)]).map { [$0.x, $0.y] }; var u = Trip(aircraft: "Prop plane", from: "Queenstown", to: "", ending: "air"); u.seconds = 600; u.metres = 40_000; u.path = [[168.74, -45.02], [169.25, -44.72]]; g.trips = [t, u] }; if x == "saved" { g.saved = SavedFlight(near: "Sydney", pick: Pick(), pos: [1, 1, 1], f: [1, 0, 0], u: [0, 1, 0], vel: [0, 0, 0]) } } ; if let x = v["page"], x != "logbook", x != "saved" { if x == "chart" { g.pick.mode = "free"; if let i = v["end"].flatMap(Int.init) { g.openChart(); let t = g.globe.now; while g.chart?.loading != false, g.globe.now - t < 40 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }; if let e = g.chart?.ends, e.indices.contains(i) { g.start(on: g.runway(at: e[i])) } } else { g.openChart() }; let t = g.globe.now; while g.chart?.loading != false, g.globe.now - t < 40 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }; print("  chart: \(g.chart?.name ?? "") \(g.chart?.strips.count ?? 0) runways, \(g.chart?.taxi.count ?? 0) taxiways, \(g.chart?.aprons.count ?? 0) aprons, starts on \(g.startsOn?.name ?? "air")") } else if x == "ports" || x == "sights" { g.showSights = true; g.jumpPorts = x == "ports" } else if x == "card" { var l = Landing(); l.sink = 0.9; l.along = 412; l.right = -1.2; l.off = 1; l.cross = 3.4; l.runway = "Sydney 16R"; g.landed = LandingCard(l, metric: false, old: 88); g.short = Port.all[0]; g.present(.finished, "\(l.total) of 100", "New best. The old one was 88.") } else { g.showOptions = true; g.graphicsPage = x == "graphics" } }
                let o = NSHostingView(rootView: RootView(game: g)); o.sizingOptions = []; o.appearance = NSAppearance(named: .darkAqua); o.frame = NSRect(x: 0, y: 0, width: Double(v["menu"]!) ?? 1440, height: 860); o.layoutSubtreeIfNeeded()
                let w = g.globe.now; while g.globe.now - w < 4 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
                if let b = o.bitmapImageRepForCachingDisplay(in: o.bounds) { o.cacheDisplay(in: o.bounds, to: b); try? b.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(v["as"] ?? "menu").png")) }
                continue
            }
            if let r = v["route"] { // two or more places with : between them, found the way the planner does it
                final class Flag { var done = false }; let f = Flag(), at = g.globe.now
                g.planner.use(r.split(separator: ":").map { $0.replacingOccurrences(of: "+", with: " ") })
                Task { await g.planner.findAll(g.globe) { g.pick.aircraft }; await MainActor.run { f.done = true } }
                while !f.done, g.globe.now - at < 90 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
                for l in g.planner.legs { print("  \(l.asked): \(l.ports.map { "\($0.name) \(Int($0.length))" }) \(l.note)") }
                guard let m = g.planner.mission(g.pick) else { print("\(v["as"] ?? "") NO ROUTE"); fflush(stdout); continue }
                print("  \(m.name), \(Int(m.length / 1000)) km"); g.begin(m)
            }
            if let q = v["find"] { // typed into the menu's search box, then perhaps another runway picked: find=mdw,start=2
                final class Flag { var done = false, note = "" }; let f = Flag(), at = g.globe.now
                Task { let m = await g.search(q.replacingOccurrences(of: "+", with: " ")); await MainActor.run { f.note = m ?? ""; f.done = true } }
                while !f.done, g.globe.now - at < 60 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
                if let i = v["start"].flatMap(Int.init), g.starts.indices.contains(i) { g.start(on: g.starts[i]) }
                print("  \(q): \(g.place.name), \(g.place.region). \(f.note) Starts on \(g.startsOn.map { "\($0.name) \($0.lon) \($0.lat) \($0.hdg)" } ?? "air") of \(g.starts.map { "\($0.name.components(separatedBy: "unway ").last!) \(Int($0.length))" })")
            }
            if let name = v["multi"] { // multi=Sam:4101:4102 flies with another test copy on this Mac, from one port to the other
                let a = name.split(separator: ":").map(String.init); g.opts.callsign = a[0]
                if a.count == 3, let x = UInt16(a[1]), let y = UInt16(a[2]) { g.friends.direct = (x, y); g.opts.multi = true }
            }
            crowd = v["crowd"].flatMap(Int.init)
            track = v["track"].flatMap { n in let u = out.appendingPathComponent(n + ".txt"); FileManager.default.createFile(atPath: u.path, contents: nil); return try? FileHandle(forWritingTo: u) } // where everyone is at each picture, to compare the two copies
            if v["join"] != nil { // waits for them to be flying, then joins
                let w = g.globe.now; while !g.friends.all.contains(where: { $0.word.seen }), g.globe.now - w < 60 { _ = tick(1 / 60) }
                guard let f = g.friends.all.first(where: { $0.word.seen }) else { print("nobody to join"); continue }
                g.join(f.id)
            }
            let t0 = g.globe.now
            if v["join"] == nil { if let c = v["final"], let p = Port.all.first(where: { $0.code == c }) { g.final(at: p) } else { g.startFlight() } }
            while g.mode == .loading && g.globe.now - t0 < 20 { _ = tick(1 / 60) }
            let load = g.globe.now - t0
            if let x = v["gas"].flatMap(Double.init) { g.plane?.fuel = x } // how full the tank is
            if let x = v["ram"] { // ram=1 flies head-on into the other test copy, ram=2 passes 30 m above, ram=0 waits to be hit
                func until(_ secs: Double, _ done: () -> Bool) { let t = g.globe.now; while g.globe.now - t < secs, !done() { _ = tick(1 / 60) } }
                until(40) { g.shield <= 0 && g.friends.all.first?.word.solid == true }
                print("  ram \(x): shield \(g.shield), the other is solid \(g.friends.all.first?.word.solid == true)"); var left = 500.0, near = 1e9, was = g.globe.now
                if x != "0" { until(8) { // held on course: straight at them, whatever the wind and the wings do
                    guard g.mode == .fly, let f = g.friends.all.first, f.word.seen, var p = g.plane else { return true }
                    let at = f.pos(Friends.now), up = normalize(at), way = normalize(reject(f.word.vel, up)); near = min(near, length(p.pos - at))
                    left -= (120 + length(f.word.vel)) * (g.globe.now - was); was = g.globe.now; p.pos = at + way * left + up * (x == "2" ? 30 : 0); p.f = -way; p.u = up; p.vel = -way * 120; g.plane = p; return left < -200 }; print(String(format: "  nearest %.1f m", near)) }
                until(x == "0" ? 30 : 5) { g.mode == .crashed }; print("  ram \(x): \(g.mode), \(g.plane?.crashed ?? "no crash")"); until(2) { false }
            }
            if let x = v["peek"] { g.peek(x == "1") }
            if let x = v["sunup"].flatMap(Double.init) { g.putSun(x) } // the sun so many degrees above the western horizon
            if let q = v["turn"]?.split(separator: ":").compactMap({ Double($0) }), q.count == 2 { g.drag(-q[0] * .pi / 180 / 0.005, 0); g.gaze(down: q[1] * .pi / 180) } else { g.dragEnd() } // looks this far to the left and down, in degrees
            if let dive = v["dive"], g.plane != nil { g.plane!.f = normalize(g.plane!.f - g.local.up * Double(dive)!) ; g.plane!.vel = g.plane!.f * length(g.plane!.vel); g.opts.assist = false; g.keys = [Game.Key.up] }
            g.autopilot = nil
            if let x = v["pose"], g.plane != nil { pose(g, x, Double(v["for"] ?? "1.2")!) { _ = tick(1 / 60) } }
            if v["check"] == "course", let rings = g.race?.rings { // lowest clearance flying straight from ring to ring
                var pts: [(Double, Double)] = [], alts: [Double] = []
                for (x, y) in zip(rings, rings.dropFirst()) { for k in 0...24 { let l = Local(x.pos + (y.pos - x.pos) * (Double(k) / 24)); pts.append((l.lon, l.lat)); alts.append(l.alt) } }
                final class Box { var h: [Double]?, roofs: [Double?] = [] }
                let box = Box(), spots = pts
                Task { let r = await g.globe.sample(spots, level: 13), b = await g.city.roofs(spots); await MainActor.run { box.roofs = b; box.h = r } }
                while box.h == nil { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
                let gap = zip(alts, box.h!).map { $0 - $1 }, low = gap.min()!, roof = zip(alts, box.roofs).compactMap { a, r in r.map { a - $0 } }.min(), at = gap.firstIndex(of: low)!
                print("\(g.pick.place) \(g.pick.aircraft): lowest clearance \(Int(low)) m on leg \(at / 25 + 1), over rooftops \(roof.map { "\(Int($0)) m" } ?? "none")"); fflush(stdout); continue
            }
            setvbuf(stdout, nil, _IOLBF, 0) // keeps what was printed if a check is cut short
            if let kind = v["check"] { // fly a whole race or takeoff on autopilot, faster than real time
                var taxiFrom = SIMD2<Double>.zero, taxiWay = 0.0, taxiHigh = 0.0, taxiHops = 0, taxiFar = 0.0
                var said = 0, off = 0.0, last: Approach?, begun = false; hand = Hand(); let began = g.scene.time
                g.autopilot = { g in
                    if kind == "touch" { // glides straight down to whatever is there
                        g.plane!.gear = true; g.plane!.flaps = 1;
                        let p = g.plane!, l = g.local, up = asin(clamp(dot(normalize(p.vel + p.f * 0.01), l.up), -1, 1)) / rad, h = g.env.alt - p.spec.gearHeight - (g.env.ground ?? 0)
                        if p.onGround { g.plane!.throttle = 0; g.keys = [Game.Key.space]; return Stick(brake: true) }
                        g.plane!.throttle = h < 8 ? 0 : clamp(0.35 + (p.spec.vs * 1.3 - length(p.vel)) * 0.06, 0, 1)
                        return Stick(pitch: clamp(((h < 9 ? -1.0 : -4) - up) * 0.07, -0.4, 0.6), roll: clamp(-p.attitude(l).bank * 0.03, -1, 1))
                    }
                    if kind == "taxi" { // rolls off the runway and wanders over the airport's grass, taxiways and aprons
                        let p = g.plane!, l = g.local, at = p.attitude(l), t = g.scene.time - began, V = length(p.vel), here = SIMD2(l.lon, l.lat)
                        if !begun { begun = true; taxiFrom = here; taxiWay = at.heading }
                        let turns: [Double] = [60, 100, 10, -70, -120, 150, 40, -30], n = Int(t / 9) % turns.count
                        var want = taxiWay + turns[n] * (v["left"] != nil ? -1 : 1); if Strip.metres(taxiFrom, here) > 900 { want = Strip.bearing(here, taxiFrom) }
                        let off = (want - at.heading + 540).truncatingRemainder(dividingBy: 360) - 180, goal = Double(v["speed"] ?? "14")!
                        taxiHigh = max(taxiHigh, abs(g.env.slope)); if !p.onGround { taxiHops += 1 }; taxiFar = max(taxiFar, Strip.metres(taxiFrom, here))
                        g.plane!.throttle = clamp((goal - V) * 0.15, 0, 0.5)
                        return Stick(yaw: clamp(off * 0.05, -1, 1), brake: V > goal + 2)
                    }
                    if kind == "tutorial" { return pupil(g, crash: v["crash"] != nil, began) }
                    if kind == "landing" {
                        if let n = Int(v["pick"] ?? ""), g.picked == nil, g.scene.time - began > 3, g.ahead.count >= n { print("  picked", g.ahead[n - 1].name, "from", g.ahead.map { "\($0.name) \(Int(Strip.metres(SIMD2(g.local.lon, g.local.lat), $0.at) / 1000)) km" }); g.choose(n - 1) }
                        let s = Autopilot.land(g); if v["trace"] != nil, let a = g.guide, Int(g.scene.time / 5) != said { said = Int(g.scene.time / 5); let q = a.place(SIMD2(g.local.lon, g.local.lat)); print(String(format: "%@ out %.0f right %.0f high %.0f v %.0f slope %.3f reach %.0f", a.number, q.out, q.right, g.env.alt - g.guideEnd - a.height(out: q.out), length(g.plane!.vel), a.slope, a.reach)) }
                        if v["flare"] != nil, let a = g.guide, !g.plane!.onGround, Int(g.scene.time * 2) != said { said = Int(g.scene.time * 2); let q = a.place(SIMD2(g.local.lon, g.local.lat)), p = g.plane!, h = g.env.alt - (g.env.ground ?? 0) - p.spec.gearHeight; if h < 25, q.out < 600 { print(String(format: "  flare out %.0f right %.1f h %.1f vs %.2f v %.0f pitch %.1f bank %.1f off %.1f slope %.3f stick %.2f %.2f", q.out, q.right, h, dot(p.vel, g.local.up), length(p.vel), p.attitude(g.local).pitch, p.attitude(g.local).bank, Airport.off(a.heading, p.attitude(g.local).heading), g.env.slope, s.pitch, s.roll)) } }
                        if let a = g.guide { let q = a.place(SIMD2(g.local.lon, g.local.lat)); if q.out < 1500 && q.out > 1000 { off = max(off, abs(q.right)) }; last = a }
                        return s
                    }
                    if kind == "mission" { // flown as if by hand, so that it earns the full marks
                        if g.mission?.kind == .glide { return glide(g, v["trace"] != nil) }
                        if v["helped"] != nil { if !g.auto && !g.plane!.onGround && g.autoLanding { g.toggleAuto() } } else if !g.autoLanding, !g.plane!.onGround, g.mission?.kind == .tour { g.autoLanding = true }
                        let s = Autopilot.test(g); if g.mission?.kind == .tour, v["helped"] == nil { g.plane!.throttle = 1 }
                        if let x = v["trace"].flatMap(Double.init), Int(g.scene.time / x) != said { said = Int(g.scene.time / x); let q = g.guide?.place(SIMD2(g.local.lon, g.local.lat)); print(String(format: "  \(g.spiral == nil ? "" : g.joining ? "joining" : "circling") reach \(Int(g.guide?.reach ?? 0)) above end %.0f slope %.3f around %d t %.0f next %d agl %.0f alt %.0f v %.0f load %.0f %@ out %.0f right %.0f", g.env.alt - g.guideEnd, g.guide?.slope ?? 0, g.around.count, g.quest.time, g.quest.next, g.env.alt - (g.env.ground ?? 0), g.env.alt, length(g.plane!.vel), g.quest.condition, g.guide.map { $0.strip.airport + " " + $0.number } ?? "-", q?.out ?? 0, q?.right ?? 0)) }
                        return s
                    }
                    if kind == "route" { // as a player would: autopilot, fast forward, and skipping ahead if asked to
                        if !g.auto && g.autoLanding && !g.plane!.onGround && g.env.alt - (g.env.ground ?? 0) > 400 { g.toggleAuto() }
                        if g.auto, g.autoLanding, g.guide.map({ $0.place(SIMD2(g.local.lon, g.local.lat)).out > 5000 }) ?? true { g.haste = g.most } else { g.haste = 1 }
                        if v["skip"] != nil, g.quest.time > 60, g.env.alt - (g.env.ground ?? 0) > 400, g.remaining > 150_000, g.mode == .fly { g.skip() }
                        let s = Autopilot.test(g), p = g.plane!, x = v["trace"].flatMap(Double.init) ?? 1e9
                        if Int(g.quest.time / x) != said { said = Int(g.quest.time / x); print(String(format: "  t %.0f next %d left %.0f km alt %.0f want %.0f v %.0f ias %.0f thr %.2f climb %.1f at %.2f,%.2f hdg %.0f way %.0f x%d g %.2f %@", g.quest.time, g.quest.next, g.remaining / 1000, g.env.alt, g.profile(g.remaining), length(p.vel), p.ias, p.throttle, asin(dot(normalize(p.vel), g.local.up)) / rad, g.local.lat, g.local.lon, p.attitude(g.local).heading, g.wanted ?? -1, g.rush, p.g, g.guide.map { $0.strip.airport + " " + $0.number } ?? "-")); fflush(stdout) }
                        return s
                    }
                    if kind == "auto" {
                        if !begun { begun = true; g.autoLanding = !g.plane!.onGround; g.toggleAuto() }; if g.holding != nil, v["hold"] == nil { g.toggleAuto() }; if v["haste"] != nil, g.auto, g.autoLanding, g.haste == 1, g.guide.map({ $0.place(SIMD2(g.local.lon, g.local.lat)).out > 5000 }) ?? true { g.haste = 4 } else if g.guide != nil { g.haste = 1 }; let s = Autopilot.test(g), p = g.plane!
                        if v["trace"] != nil, Int(g.scene.time / (Double(v["trace"]!) ?? 12)) != said { said = Int(g.scene.time / (Double(v["trace"]!) ?? 12)); let here = SIMD2(g.local.lon, g.local.lat), at = p.attitude(g.local), q = g.guide?.place(here)
                            print(String(format: "t %.0f %@ out %.0f right %.0f slope %.3f above end %.0f agl %.0f v %.0f hdg %.0f bank %.0f climb %.1f way %.0f need %.0f high %d", g.scene.time - began, g.guide.map { $0.strip.airport + " " + $0.number } ?? "-", q?.out ?? 0, q?.right ?? 0, g.guide?.slope ?? 0, g.env.alt - g.guideEnd, g.env.alt - (g.env.ground ?? 0), length(p.vel), at.heading, at.bank, asin(dot(normalize(p.vel), g.local.up)) / rad, g.detour?.hdg ?? -1, g.detour?.climb ?? -1, g.guide.map { $0.tooHigh(here, height: g.env.alt - g.guideEnd) } ?? false ? 1 : 0)) }
                        return s
                    }
                    if kind == "handover" { return handover(g, v) }
                    let s = pilot(g), p = g.plane!
                    if v["trace"] != nil, let r = g.race, r.next < r.rings.count, Int(g.scene.time * 1) != said { said = Int(g.scene.time * 1); let to = r.rings[r.next].pos - p.pos, l = g.local, at = p.attitude(l)
                        print(String(format: "ring %d dist %.0f off %.0f° ringAlt %.0f alt %.0f agl %.0f v %.0f bank %.0f pitch %.0f g %.1f stick %.2f thr %.2f", r.next, length(to), ((atan2(dot(to, l.east), dot(to, l.north)) / rad - at.heading + 540).truncatingRemainder(dividingBy: 360)) - 180, Local(r.rings[r.next].pos).alt, g.env.alt, g.env.alt - (g.env.ground ?? 0), length(p.vel), at.bank, at.pitch, p.g, s.pitch, p.throttle)) }
                    return s
                }; g.keys = kind == "takeoff" ? [Game.Key.w] : []
                var t = 0.0
                func again() -> Bool { // the tutorial after a crash: once more, from the same step
                    guard kind == "tutorial", v["crash"] != nil, g.mode == .crashed, pupilFell == 0 else { return false }
                    pupilFell = 1; pupilStep = -1; print("  crashed: \(g.plane?.crashed ?? "")"); g.startFlight(); return true
                }
                while (g.mode == .fly || (kind == "route" || kind == "tutorial") && g.mode == .loading || again()) && t < (kind == "route" ? 4000 : kind == "race" ? 400 : kind == "mission" || kind == "handover" ? 2400 : kind == "auto" ? 1600 : kind == "landing" || kind == "tutorial" ? 900 : 120) && !((kind == "landing" || kind == "touch" || (kind == "mission" || kind == "handover") && g.lastLanding != nil || kind == "auto" && g.autoLanding) && g.plane!.onGround && length(g.plane!.vel) < 1) { if g.mode == .loading { _ = tick(1 / 60); continue }; _ = g.frame(1 / 60); t += 1 / 60; if Int(t * 60) % (g.rush > 4 ? 2 : 20) == 0 { _ = tick(1 / 60); t += 1 / 60 } }
                if kind == "taxi" { print(String(format: "  taxi: steepest %.2f, %d frames off the ground, went %.0f m from the start", taxiHigh, taxiHops, taxiFar)) }
                if let x = g.lastLanding { print("  score", x.total, x.parts.map { "\($0.0) \($0.1)/\($0.2)" }) }; print("\(v["as"] ?? "") \(kind): buzzes=\(Pad.asked) mode=\(g.mode) after \(Int(t))s, ring \(g.race?.next ?? 0), title \(g.panel.title) \(g.panel.text.replacingOccurrences(of: "\n", with: " ")), crashed \(g.plane?.crashed ?? "no"), height \(Int(g.env.alt - (g.env.ground ?? 0)))"); fflush(stdout)
                if let last { let q = last.place(SIMD2(g.local.lon, g.local.lat)); print(String(format: "  runway %@ %@ (%.0f m): stopped %.0f m along, %.0f m off the centreline; at most %.0f m off at 1.5 km", last.strip.airport, last.number, last.strip.length, -q.out, abs(q.right), off)) }
                g.autopilot = nil; continue
            }
            if let mins = v["soak"].flatMap(Double.init) { soak(g, mins * 60, v, tick); continue }
            if let k = v["pull"].flatMap(Double.init) { g.opts.assist = false; g.autopilot = { g in g.plane!.throttle = 1; return Stick(pitch: k, roll: g.plane!.attitude(g.local).bank < 60 ? 0.5 : 0) } } else { g.autopilot = nil; g.opts.assist = true }
            if let what = v["spy"] { // a close look at a boat (its kind, 0 to 3) or at other aircraft
                let gap = Double(v["gap"] ?? "0")!, side = Double(v["side"] ?? "60")!, lift = Double(v["lift"] ?? "0.25")!; var last: Camera?
                g.spy = { g in
                    guard let me = g.plane?.pos else { return nil }
                    var at: D3?, f = D3.zero, size = 20.0
                    if what == "me" { let p = g.plane!; at = p.pos; f = p.f; size = p.spec.length }
                    else if let k = Int(what) { if let b = g.boats.craft.filter({ $0.kind.rawValue == k }).min(by: { length($0.pos - me) < length($1.pos - me) }) { at = b.pos; f = b.f; size = Boats.length[k] } }
                    else if let c = g.traffic.craft.first(where: { "\($0.kind)" == what }) { at = c.pos; f = c.f; size = 38 }
                    guard let at else { return last }
                    let l = Local(at), away = normalize(rotate(reject(-f, l.up), l.up, side * rad) + l.up * lift), eye = at + away * (gap > 0 ? gap : size * 2.2), d = normalize(at - eye)
                    last = Camera(pos: eye, dir: d, up: normalize(reject(l.up, d))); return last
                }
            } else { g.spy = nil }
            if let q = v["fuel"].flatMap(Double.init) { g.plane?.fuel = q; g.plane?.throttle = 0 }
            if v["throttle"] != nil { g.keys = [Game.Key.w] }
            g.hudHidden = v["nohud"] != nil
            g.bigMap = v["map"] != nil; if let z = v["map"].flatMap(Double.init) { g.zoomMap(z - g.mapLevel) }
            if let near = v["until"].flatMap(Double.init) { // flies an approach to this many metres out, listing the advice given on the way
                var last = "", t = 0.0, changes = 0; g.autopilot = { Autopilot.land($0) }
                while t < 300, g.mode == .fly, !g.plane!.onGround, g.guide.map({ $0.place(SIMD2(g.local.lon, g.local.lat)).out > near }) ?? true {
                    _ = g.frame(1 / 60.0); t += 1 / 60.0; if Int(t * 60) % 4 == 0 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001)) }
                    let c = g.advice; if c.text != last { last = c.text; changes += 1; if v["trace"] != nil { print(String(format: "  %.0fs %@", t, c.text)) } }
                }
                print("  advice changed \(changes) times in \(Int(t)) s"); if v["off"] == nil { g.autopilot = nil }
            }
            if v["drive"] != nil { drive(g, v) } // taxis with nothing but key presses
            if let p = v["tap"]?.split(separator: ":").compactMap({ Double($0) }), p.count == 2 { // opens the big map with a click on the small one, zooms with the keys, then clicks a point on it
                for _ in 0..<60 { _ = tick(1 / 60) }
                g.bigMap = false; _ = tick(1 / 60); g.click(SIMD2(600, 300)); let still = g.bigMap; g.click(SIMD2(1086, 604)); let opened = g.bigMap; _ = tick(1 / 60)
                let z = g.mapLevel; _ = g.keyDown(24, repeated: false); let near = g.mapLevel; _ = g.keyDown(27, repeated: false); let back = g.mapLevel
                g.click(SIMD2(p[0], p[1])); print("  click away leaves it shut \(!still), opens \(opened), zoom \(z) \(near) \(back), picked \(g.picked.map { "\($0)" } ?? "nothing")")
                _ = g.keyDown(45, repeated: false); print("  N shuts it \(!g.bigMap)"); _ = g.keyDown(45, repeated: false)
            }
            var cpu: [Double] = [], gpu: [Double] = [], secs = Double(v["secs"] ?? "2")!
            var fastest = 1
            if let x = v["sun"].flatMap(Double.init) { g.opts.sunRate = x }; let mps = v["mps"].flatMap(Double.init); if let mps, g.plane != nil { g.plane!.vel = g.plane!.f * mps } // flat out from the start
            if v["ap"] != nil { g.toggleAuto(); if g.holding != nil, v["ap"] != "hold" { g.toggleAuto() } }
            while secs > 0 { if mps != nil { g.plane?.throttle = 1 }; if v["turbo"] != nil { g.keys.insert(Game.Key.e) }; if v["rush"] != nil, g.mode == .fly { if !g.auto && !g.autoLanding { g.toggleAuto() }; g.haste = g.most; if g.haste > fastest { fastest = g.haste; cpu = []; gpu = [] } }; cpu.append(tick(1 / 60)); gpu.append(r.lastGpuMs); secs -= 1 / 60 }
            if v["resume"] != nil, g.mode == .fly { // puts the flight away, takes it up again and says how far off it came back
                let was = g.plane!, fuel = was.fuel; g.togglePause(); let can = g.canSave; g.saveAndQuit(); let kept = g.saved, mode = g.mode; g.resumeSaved(); let t0 = g.globe.now
                while g.mode != .fly, g.globe.now - t0 < 30 { _ = tick(1 / 60) }
                let p = g.plane!; print(String(format: "  resume: can %@, then %@, back to %@, %.0f m and %.0f m/s from where it was, fuel %.3f was %.3f, %@", "\(can)", "\(mode)", "\(g.mode)", length(p.pos - was.pos), length(p.vel - was.vel), p.fuel, fuel, kept?.near ?? "nothing kept"))
                g.discardSaved()
            }
            if let c = v["replay"].flatMap(Int.init), g.mode == .fly { // watches it again from this camera
                g.togglePause(); g.startReplay(); g.replayCamera(c); g.replaySeek(g.tape.start + g.tape.length * 0.6); for _ in 0..<90 { _ = tick(1 / 60) }
                print(String(format: "  replay: %@, recorded %.0f s, at %.1f, camera %@, %.0f m from the aircraft", "\(g.mode)", g.tape.length, g.showing?.t ?? -1, Showing.cameras[g.showing?.camera ?? 0], length(g.scene.camera.pos - g.plane!.pos)))
                if v["photo"] == nil, v["keep"] == nil { let end = g.plane!.pos; g.closeShowing(); _ = tick(1 / 60); print(String(format: "  after closing: view %@, camera %.0f m from the aircraft, cockpit %@", Game.views[g.view], length(g.scene.camera.pos - g.plane!.pos), "\(g.scene.cockpit)")); print(String(format: "  replay closed: %@, aircraft back %.0f m ahead of the replay", "\(g.mode)", length(g.plane!.pos - end))) }
            }
            if let kind = v["photo"] { // stops the flight and takes a picture
                if g.mode == .fly { g.togglePause() }; g.startPhoto(); if kind == "cockpit" { g.photoInside(true) } else { g.photoInside(false); g.movePhoto(yaw: 140, pitch: 0.05, closer: 0.6) }; for _ in 0..<30 { _ = tick(1 / 60) }
                print("  photo: \(g.mode), from \(g.showing?.back ?? .menu)")
            }
            if let w = v["ui"] { // the panel or controls over a flight, drawn by themselves
                if g.mode == .fly { g.togglePause() }; if w == "replay" { g.startReplay() }; if w == "photo" { g.startPhoto() }
                let o = NSHostingView(rootView: RootView(game: g)); o.sizingOptions = []; o.appearance = NSAppearance(named: .darkAqua); o.frame = NSRect(x: 0, y: 0, width: 1200, height: 760); o.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
                if let r = o.bitmapImageRepForCachingDisplay(in: o.bounds) { o.cacheDisplay(in: o.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("ui-\(w).png")) }
            }
            if let b = v["bolt"]?.split(separator: ":").compactMap({ Double($0) }), b.count == 2 { g.strike(b[0], aside: b[1]); _ = tick(1 / 60); gpu.append(r.lastGpuMs) }
            if v["rush"] != nil { print("fast-forwarded up to \(fastest) times, \(cpu.count) pictures at that speed, \(Int(g.remaining / 1000)) km left") }
            save(target, r.queue, out.appendingPathComponent("\(v["as"] ?? "\(n)").png"))
            func q(_ x: [Double], _ p: Double) -> Double { let s = x.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * p))] }
            let l = Local(g.plane?.pos ?? D3(Earth.a, 0, 0))
            if v["probe"] != nil { // what the collision check sees around the start point
                let q = v["at"]!.split(separator: ":").map { Double($0)! }
                for dy in stride(from: 60.0, through: -60, by: -20) { print(stride(from: -100.0, through: 100, by: 20).map { dx in var s = ""; g.city.parts(q[0] + dx / 84300, q[1] + dy / 111000) { s += "\(Int($0))-\(Int($1)) " }; return s.isEmpty ? "." : s }.joined(separator: "| ")) }
            }
            if v["mem"] != nil { print("memory MB", g.city.memory, "device", r.device.currentAllocatedSize >> 20) }
            print(String(format: "puffs %d ", g.scene.puffs.count), terminator: ""); print(String(format: "%@ mode=%@ load=%.1fs bld=%d groves=%d tiles=%d due=%d nodes=%d gpu=%.1f/%.1fms cpu=%.1f/%.1fms agl=%.0f speed=%.0f size=%dx%d draws=%d%@", v["as"] ?? "\(n)", "\(g.mode)", load, g.city.showing, g.city.groves.count, g.globe.drawn.count, g.globe.pending, g.globe.nodeCount, q(gpu, 0.5), q(gpu, 0.99), q(cpu, 0.5), q(cpu, 0.99), l.alt - (g.env.ground ?? 0), length(g.plane?.vel ?? .zero), r.renderSize.0, r.renderSize.1, r.calls, g.plane?.crashed.map { " crashed: " + $0 } ?? ""))
            if v["google"] != nil { print("  google", g.photo.state, "drawn", g.photo.drawn.count, "due", g.photo.pending, "MB", g.photo.memory >> 20, "shift", g.photo.shift, "ground", g.photo.ground(lon: l.lon, lat: l.lat, below: l.alt) ?? -999, "credit", g.photo.credit) }
            fflush(stdout)
        }
        exit(0)
    }

    /// The game's own autopilot between a takeoff and a landing by the test pilot: asks for it on the ground, where it must refuse,
    /// leaves it waiting near the airport for `wait` seconds, and then takes over and lands.
    private struct Hand { var asked = false, calls = 0, was = false, since = -1.0, low = Double.infinity, done = false }
    private static var hand = Hand()
    static func handover(_ g: Game, _ v: [String: String]) -> Stick {
        let p = g.plane!, agl = g.env.alt - (g.env.ground ?? 0), q = g.guide?.place(SIMD2(g.local.lon, g.local.lat))
        if !hand.asked { hand.asked = true; g.toggleAuto(); print("  on the ground: \(p.onGround), autopilot on: \(g.auto), says: \(g.toast.text)"); if g.auto { g.toggleAuto(); g.toggleAuto() } }
        if hand.done { return Autopilot.test(g) }
        if !g.auto {
            guard !p.onGround, agl > 250 else { return Autopilot.test(g) }
            g.toggleAuto(); if g.holding != nil { g.toggleAuto() }; g.autoLanding = true; print("  autopilot on at \(Int(agl)) m: \(g.auto), says: \(g.toast.text)")
        }
        let s = Autopilot.fly(g)
        if g.nearing { hand.low = min(hand.low, agl) }
        if g.yours, !hand.was {
            hand.calls += 1; if hand.since < 0 { hand.since = g.scene.time }
            print(String(format: "  call %d at %.0f s: out %.0f right %.0f above %.0f speed %.0f ias %.0f, wheels down \(p.gear), says: \(g.toast.text)", hand.calls, g.scene.time, q?.out ?? 0, q?.right ?? 0, g.env.alt - g.guideEnd, length(p.vel), p.ias))
        }
        hand.was = g.yours
        if let x = v["trace"].flatMap(Double.init), g.scene.time.truncatingRemainder(dividingBy: x) < 1 / 60.0 { print(String(format: "    t %.0f out %.0f right %.0f above %.0f agl %.0f ias %.0f x%d round \(g.around.now)", g.scene.time, q?.out ?? 0, q?.right ?? 0, g.env.alt - g.guideEnd, agl, p.ias, g.rush)) }
        if g.yours, g.scene.time - hand.since >= Double(v["wait"] ?? "0")! {
            g.toggleAuto(); hand.done = true; print("  took over after \(hand.calls) calls, lowest near the airport \(Int(hand.low)) m above the ground, autopilot on: \(g.auto)")
        } else if v["haste"] != nil, !g.nearing { g.haste = g.most }
        return s
    }

    /// Flies along in real time at a steady height, and reports slow frames with what caused them, and memory.
/// Leaves the runway, turns by the keys, runs into whatever is in the way, backs up, turns round on the spot and takes off.
    @_optimize(none) static func drive(_ g: Game, _ v: [String: String]) {
        var t = 0.0, bumps = 0, told = ""
        func go(_ secs: Double, _ keys: Set<UInt16>, until: () -> Bool = { false }) { var n = 0.0; while n < secs, g.mode == .fly, !until() { g.keys = keys; _ = g.frame(1 / 60.0); n += 1 / 60.0; t += 1 / 60.0; if Int(t * 60) % 4 == 0 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001)) }; if g.message != told { told = g.message; if told.contains("in the way") { bumps += 1 }; print(String(format: "  %.0fs says: %@", t, told)) } } }
        func heading() -> Double { g.plane!.attitude(g.local).heading }
        func speed() -> Double { dot(g.plane!.vel, g.plane!.f) * 1.944 }
        func note(_ what: String) { print(String(format: "  %.0fs %@: %.0f kt, heading %.0f, throttle %.0f%%, %@", t, what, speed(), heading(), g.plane!.throttle * 100, g.plane!.crashed ?? (g.plane!.onGround ? "on the ground" : "in the air"))) }
        func turn(_ by: Double) { let want = (heading() + by + 360).truncatingRemainder(dividingBy: 360), from = t; func off() -> Double { (want - heading() + 540).truncatingRemainder(dividingBy: 360) - 180 }; while abs(off()) > 4, t - from < 30, g.mode == .fly { go(0.05, [off() > 0 ? Game.Key.d : Game.Key.a]) }; note(String(format: "turned %.0f in %.0f s", by, t - from)) }
        go(1, []); note("at the start"); go(0.7, [Game.Key.w]); go(8, []); note("after a tap of W"); go(10, []); note("ten seconds later")
        turn(90); go(5, []); turn(-90); go(5, []); turn(90); go(150, [], until: { bumps > 0 }); if bumps > 0 { go(3, []) }; note(bumps > 0 ? "met something" : "nothing in the way")
        go(20, [Game.Key.s], until: { abs(speed()) < 0.1 && g.plane!.throttle < 0.001 }); note("stopped"); go(1, [Game.Key.s]); note("still holding S"); go(1, []); go(5, [Game.Key.s]); note("backing up"); go(2, []); note("let go")
        turn(170); go(3, []); note("still"); g.keys = []
        if let r = g.guide?.heading ?? v["way"].flatMap(Double.init) { _ = r }
        go(40, [Game.Key.w], until: { g.plane!.ias > g.plane!.spec.vs * 1.2 }); note("fast"); go(20, [Game.Key.w, Game.Key.down], until: { !g.plane!.onGround && g.env.alt - (g.env.ground ?? 0) > 30 }); note("take-off"); g.keys = []
    }
    static func soak(_ g: Game, _ secs: Double, _ v: [String: String], _ tick: (Double) -> Double) {
        func mb() -> (Int, Int) {
            var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
            _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
            return (Int(i.phys_footprint) >> 20, g.renderer.device.currentAllocatedSize >> 20)
        }
        let want = Double(v["agl"] ?? "400")!, veer = Double(v["veer"] ?? "0")!, speed = Double(v["speed"] ?? "0")!; var smooth = g.env.alt
        g.autopilot = { g in
            let s = g.plane!, a = s.attitude(g.local), climb = asin(clamp(dot(normalize(s.vel), g.local.up), -1, 1)) / rad
            let ahead = [0.0, 6, 12, 20].compactMap { t -> Double? in let q = Earth.geodetic(s.pos + s.vel * t); return g.globe.ground(lon: q.lon, lat: q.lat) }.max() ?? 0
            smooth += clamp(ahead + want - smooth, -0.6, 1.2)
            g.plane!.throttle = speed > 0 ? (length(s.vel) < speed ? 1 : 0.2) : 0.7
            return Stick(pitch: clamp((clamp((smooth - g.env.alt) * 0.08, -12, 15) - climb) * 0.07, -0.5, 0.8), roll: clamp((veer - a.bank) * 0.05, -1, 1))
        }
        Perf.on = true; let start = mb(), t0 = g.globe.now; var cpu: [Double] = [], gpu: [Double] = [], slow: [(Double, Double, String)] = [], due = t0, last = t0, peak = start
        while g.globe.now - t0 < secs && g.mode == .fly {
            due += 1 / 60; let now = g.globe.now, dt = min(0.05, now - last); last = now
            Perf.parts = [:]; let c0 = Perf.cpu
            _ = Perf.time("frame") { tick(max(dt, 1 / 240)) }
            let left = due - g.globe.now; if left > 0 { RunLoop.main.run(until: Date(timeIntervalSinceNow: left)) } else if left < -0.1 { due = g.globe.now }
            let c = Perf.cpu - c0; cpu.append(c); gpu.append(g.renderer.lastGpuMs)
            if c > 8 || g.renderer.lastGpuMs > 16 { slow.append((now - t0, c, Perf.parts.filter { $0.value > 0.7 }.sorted { $0.value > $1.value }.map { String(format: "%@ %.1f", $0.key, $0.value) }.joined(separator: ", ") + String(format: " | gpu %.1f", g.renderer.lastGpuMs))) }
            if cpu.count % 60 == 0 { let m = mb(); peak = (max(peak.0, m.0), max(peak.1, m.1)) }
        }
        func q(_ x: [Double], _ p: Double) -> Double { let s = x.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * p))] }
        let end = mb()
        print(String(format: "%@ soak %.0fs mode=%@ frames=%d cpu p50 %.1f p99 %.1f max %.1f | gpu p50 %.1f p99 %.1f max %.1f | memory MB (all, graphics) start %d %d end %d %d peak %d %d | nodes %d%@", v["as"] ?? "", g.globe.now - t0, "\(g.mode)", cpu.count, q(cpu, 0.5), q(cpu, 0.99), cpu.max() ?? 0, q(gpu, 0.5), q(gpu, 0.99), gpu.max() ?? 0, start.0, start.1, end.0, end.1, peak.0, peak.1, g.globe.nodeCount, g.plane?.crashed.map { " crashed: " + $0 } ?? ""))
        print("  over 8 ms cpu:", cpu.filter { $0 > 8 }.count, " over 16.7 ms gpu:", gpu.filter { $0 > 16.7 }.count)
        if v["when"] != nil { let sec = Dictionary(grouping: gpu.indices, by: { $0 / 60 }); print("  gpu by second:", sec.keys.sorted().map { k in let x = sec[k]!.map { gpu[$0] }; return String(format: "%.0f/%.0f", q(x, 0.5), x.max()!) }.joined(separator: " ")) } // middle/worst
        for s in slow.sorted(by: { $0.1 > $1.1 }).prefix(12) { print(String(format: "  at %.1fs cpu %.1f: %@", s.0, s.1, s.2)) }
        fflush(stdout); Perf.on = false; g.autopilot = nil
    }

    /// Glides to the runway: holds its speed with the nose, and sheds extra height with the airbrake.
    static func glide(_ g: Game, _ talk: Bool) -> Stick {
        let s = g.plane!, l = g.local, at = s.attitude(l), v = max(length(s.vel), 20), climb = asin(clamp(dot(normalize(s.vel), l.up), -1, 1)) / rad
        guard let a = g.guide else { return Stick(roll: clamp(-at.bank * 0.03, -1, 1)) }
        if s.onGround { return Stick(yaw: clamp(Airport.off(a.heading, at.heading) * 0.1, -1, 1), brake: true) }
        let here = SIMD2(l.lon, l.lat), q = a.place(here), high = g.env.alt - s.spec.gearHeight - g.guideEnd, big = s.spec.id != "prop"
        let lined = abs(q.right) < max(150, q.out * 0.1), join = clamp(q.out * 0.6, big ? 5000 : 1500, 9000), aim = lined ? a.point(out: q.out - max(800, v * 8)) : a.point(out: join)
        let left = lined ? q.out + 300 : Strip.metres(here, aim) + join, flat = reject(s.vel, l.up), track = atan2(dot(flat, l.east), dot(flat, l.north)) / rad, turn = Airport.off(Strip.bearing(here, aim), track)
        let near = q.out < (big ? 5000 : 1200) && lined, low = min(high, g.env.alt - s.spec.gearHeight - (g.env.ground ?? 0)), flare = low < max(big ? 14 : 6, -dot(s.vel, l.up) * (big ? 2.6 : 2.2)) && q.out < 300
        let jet = s.spec.fast; if near && high > left * (jet ? 0.23 : 0.09) { g.plane!.gear = true; g.plane!.flaps = 0.5 }; if high < (jet ? 160 : 120) { g.plane!.gear = true }
        let shed = !flare && high > left * (near ? (jet ? 0.26 : 0.115) : jet ? 0.18 : 0.14) + 20 && s.ias > s.spec.vs * 1.25; g.plane!.airbrake = shed
        let want = flare ? -(big ? 0.7 + low * 0.45 : 0.55 + low * 0.4) / v / rad : clamp((s.ias - s.spec.vs * (near ? (s.spec.fast ? 1.5 : 1.35) : 1.6)) * 0.6 - (shed ? 11 : near ? (jet && s.gear ? 11 : 7) : 5), -18, 1)
        if talk, Int(g.quest.time * 60) % 300 == 0 { print(String(format: "  t %.0f out %.0f right %.0f high %.0f ias %.0f climb %.1f brake %d lined %d", g.quest.time, q.out, q.right, high, s.ias, climb, shed ? 1 : 0, lined ? 1 : 0)) }
        var roll = clamp((clamp(turn * 1.8, -30, 30) - at.bank) * 0.05, -1, 1); if abs(roll) < 0.055 { roll = roll < 0 ? -0.055 : 0.055 }
        return Stick(pitch: clamp((want - climb) * (flare && big ? 0.2 : 0.07) + abs(at.bank) * 0.002, -0.4, 0.6), roll: roll)
    }

    /// Steers at the next ring, or climbs straight ahead.
    static func pilot(_ g: Game) -> Stick {
        let s = g.plane!, l = g.local, a = s.attitude(l), climb = asin(clamp(dot(normalize(s.vel + s.f * 0.01), l.up), -1, 1)) / rad
        if s.onGround { return Stick(pitch: 1) }
        guard let r = g.race, r.next < r.rings.count else { return Stick(pitch: clamp((8 - climb) * 0.06, -0.4, 0.5), roll: clamp(-a.bank * 0.03, -1, 1)) }
        let to = r.rings[r.next].pos - s.pos, e = atan2(dot(to, l.east), dot(to, l.north)) / rad - a.heading, turn = e - 360 * (e / 360).rounded()
        let want = asin(clamp(dot(normalize(to), l.up), -1, 1)) / rad
        g.plane!.throttle = length(s.vel) > s.spec.cruise ? 0.15 : 0.8
        if s.spec.fast { // bank so the pull holds both the turn and the climb
            let side = clamp(turn * 0.35, -5, 5), lift = clamp(1 + (want - climb) * 0.35, 0.3, 5), bank = atan2(side, lift) / rad, need = hypot(side, lift), off = a.bank - bank
            return Stick(pitch: clamp((need * max(0, cos(off * rad)) - s.g) * 0.10 + (need - 1) * 0.11, -0.4, 0.9), roll: clamp(-off * 0.03, -1, 1))
        }
        return Stick(pitch: clamp((want - climb) * 0.09 + min(abs(turn), 40) * 0.012 * abs(a.bank) / 57, -0.5, 0.9), roll: clamp((clamp(turn * 3, -58, 58) - a.bank) * 0.05, -1, 1))
    }

    // Real frames in a real window: SKYBOUND_PACE="as=a,name=sydney,...;as=b,..." with --bench
    static var pacing = false, beats: [(gap: Double, gpu: Double, cpu: Double, parts: String)] = []
    static func beat(_ gap: Double, _ gpu: Double, _ cpu: Double) { beats.append((gap, gpu, cpu, cpu > 6 ? Perf.parts.filter { $0.value > 1 }.sorted { $0.value > $1.value }.prefix(4).map { String(format: "%@ %.1f", $0.key, $0.value) }.joined(separator: ", ") : "")) }
    static func pace(_ g: Game, _ specs: [String]) {
        var left = specs
        func next() {
            guard !left.isEmpty else { fflush(stdout); exit(0) }
            let v = values(left.removeFirst()); func n(_ k: String) -> Int? { v[k].flatMap(Int.init) }
            g.openMenu(); if let at = v["at"]?.split(separator: ":").compactMap({ Double($0) }), at.count == 2 { g.custom = Place(id: "custom", name: "Test", region: "", lon: at[0], lat: at[1], hdg: Double(v["hdg"] ?? "0")!, agl: Double(v["agl"] ?? "450")!) }
            g.pick = Pick(place: v["name"] ?? "custom", aircraft: v["aircraft"] ?? "jet", light: v["light"] ?? "midday", sky: v["sky"] ?? "clouds")
            g.opts.quality = v["quality"] ?? "mid"
            if v["mine"] != nil, let d = UserDefaults.standard.data(forKey: "options"), let o = try? JSONDecoder().decode(Options.self, from: d) { var x = g.opts; x.gfx = o.gfx; x.quality = "custom"; g.opts = x } // the graphics settings saved on this Mac, and nothing else
            g.opts.gfx.adapt = v["fixed"] == nil; g.view = n("view") ?? 0
            if let x = n("lines") { g.opts.gfx.lines = x }; if let x = n("blur") { g.opts.gfx.motion = x }; if let x = n("shafts") { g.opts.gfx.shafts = x }; if let x = n("mirrors") { g.opts.gfx.mirrors = x }; if let x = n("cloudq") { g.opts.gfx.clouds = x }
            let veer = Double(v["veer"] ?? "0")!, want = Double(v["agl"] ?? "450")!, secs = Double(v["secs"] ?? "12")!; var high: Double?
            g.autopilot = { g in // level, over whatever is coming
                let p = g.plane!, a = p.attitude(g.local), climb = asin(clamp(dot(normalize(p.vel), g.local.up), -1, 1)) / rad
                let ground = [0.0, 6, 12, 20].compactMap { t -> Double? in let q = Earth.geodetic(p.pos + p.vel * t); return g.globe.ground(lon: q.lon, lat: q.lat) }.max() ?? 0
                high = (high ?? g.env.alt) + clamp(ground + want - (high ?? g.env.alt), -0.6, 1.2); g.plane!.throttle = 0.7
                return Stick(pitch: clamp((clamp((high! - g.env.alt) * 0.08, -12, 15) - climb) * 0.07, -0.5, 0.8), roll: clamp((veer - a.bank) * 0.05, -1, 1))
            }
            if let r = v["runway"] { g.pick.runway = r != "0" }; g.startFlight(); let asked = g.globe.now
            func begun() { if g.mode != .fly { if g.globe.now - asked > 40 { print(v["as"] ?? "", "never started:", g.mode); next(); return }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: begun); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { beats = []; pacing = true; Perf.on = true
                    if v["runway"] != nil { g.autopilot = { g in let p = g.plane!; g.plane!.throttle = 1; if !p.onGround { g.plane!.gear = false }; let c = asin(clamp(dot(normalize(p.vel + p.f * 0.01), g.local.up), -1, 1)) / rad; return Stick(pitch: p.onGround ? (p.ias > p.spec.vs * 1.15 ? 0.5 : 0) : clamp((9 - c) * 0.06, -0.4, 0.5), roll: clamp(-p.attitude(g.local).bank * 0.03, -1, 1)) } }
                    if let every = v["cams"].flatMap(Double.init) { for k in 1...max(1, Int(secs / every)) { DispatchQueue.main.asyncAfter(deadline: .now() + Double(k) * every - 0.2) { _ = g.keyDown(Game.Key.c, repeated: false); print("   to \(Game.views[g.view]) at beat \(beats.count), due \(g.globe.pending)") } } }
                    DispatchQueue.main.asyncAfter(deadline: .now() + secs) { pacing = false; Perf.on = false; let b = beats
                        func q(_ x: [Double], _ p: Double) -> Double { let s = x.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * p))] }
                        let gap = b.map(\.gap), gpu = b.map(\.gpu), cpu = b.map(\.cpu), worst = gap.sorted().suffix(max(1, gap.count / 100))
                        print(String(format: "%@ fps %.1f low1 %.1f late %d of %d | gpu %.1f/%.1f/%.1f cpu %.1f/%.1f/%.1f | %dx%d scale %.2f draws \(g.renderer.calls) queue \(Inbox.waiting) %@%@", v["as"] ?? "", 1000 * Double(gap.count) / gap.reduce(0, +), 1000 * Double(worst.count) / worst.reduce(0, +), gap.filter { $0 > 20 }.count, gap.count, q(gpu, 0.5), q(gpu, 0.99), gpu.max() ?? 0, q(cpu, 0.5), q(cpu, 0.99), cpu.max() ?? 0, g.renderer.renderSize.0, g.renderer.renderSize.1, g.renderScale, "\(g.mode)", g.plane?.crashed.map { " " + $0 } ?? ""))
                        if v["cams"] != nil { print("    late beats:", b.indices.filter { b[$0].gap > 20 }.map { "\($0): \(Int(b[$0].gap)) ms gpu \(Int(b[$0].gpu)) cpu \(Int(b[$0].cpu))" }.prefix(14).joined(separator: ", ")) }
                        for x in b.filter({ $0.cpu > 8 }).sorted(by: { $0.cpu > $1.cpu }).prefix(4) { print(String(format: "    cpu %.1f gap %.0f: %@", x.cpu, x.gap, x.parts)) }
                        fflush(stdout); next() } } }
            begun()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: next)
    }

    static func run(_ g: Game, _ overlay: NSView) {
        if let list = ProcessInfo.processInfo.environment["SKYBOUND_PACE"] { return pace(g, list.split(separator: ";").map(String.init)) }
        let out = URL(fileURLWithPath: CommandLine.arguments[CommandLine.arguments.firstIndex(of: "--bench")! + 1])
        func snap(_ name: String) {
            guard let r = overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds) else { return }
            overlay.cacheDisplay(in: overlay.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
        func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
        func fps(_ name: String) {
            let t = g.times.sorted(); guard t.count > 30 else { print(name, "no frames"); return }
            print(String(format: "%@ fps=%.1f low1=%.0f worst=%.1fms cpu=%.1f gpu=%.1f size=%dx%d frames=%d", name, 1000 / (t.reduce(0, +) / Double(t.count)), 1000 / t[Int(Double(t.count) * 0.99)], t.last!, g.cpuMs, g.renderer.gpuMs, g.renderer.renderSize.0, g.renderer.renderSize.1, t.count)); fflush(stdout)
        }
        after(4) {
            snap("menu"); g.showOptions = true
            after(0.6) { snap("options"); g.graphicsPage = true
            after(0.6) { snap("graphics"); g.graphicsPage = false; g.showOptions = false; g.showSights = true
            after(0.6) { snap("sights"); g.showSights = false; g.showMissions = true
            after(0.6) { snap("missions"); g.showMissions = false; Task { _ = await g.search("mdw") }
            after(9) { snap("runway"); g.start(on: nil); g.showPlanner = true; g.planner.use(["London", "Reykjavik", "New York"]); Task { await g.planner.findAll(g.globe) { "airliner" } }
            after(12) { snap("planner"); g.showPlanner = false; g.pick.place = CommandLine.arguments.last!.hasPrefix("place=") ? String(CommandLine.arguments.last!.dropFirst(6)) : "queenstown"; g.startFlight()
                func wait(_ f: @escaping () -> Void) { if g.mode == .loading { after(0.1) { wait(f) } } else { f() } }
                after(0.2) { wait {
                    after(7) { fps("straight"); g.keys = [Game.Key.right]
                        after(6) { fps("turning"); g.keys = []; g.togglePause()
                            after(1) { snap("pause"); g.padConnected = true; after(0.5) { snap("pausepad"); g.padConnected = false };  let n = g.renderer.frames; after(4) { print("paused: drew \(g.renderer.frames - n) pictures in 4 s")
                                g.begin(Mission.all.first { $0.id == "catalina" }!); g.stars = 2; g.present(.finished, "74 of 100", "First time.\n\nLanding: 40 of 60\nEggs: 21 of 25\nTime: 13 of 15"); after(1) { snap("finish"); fflush(stdout); exit(0) } } } } }} } } } } }
            } }
        }
    }
}
/// Does what the tutorial's card says, with the player's own keys.
private var pupilStep = -1, pupilFell = 0
@_optimize(none) private func pupil(_ g: Game, crash: Bool, _ began: Double) -> Stick {
    guard let l = g.lesson, let p = g.plane else { return Stick() }
    if l.step.rawValue != pupilStep {
        pupilStep = l.step.rawValue; let c = g.card(), agl: Double = g.env.alt - (g.env.ground ?? 0)
        print(String(format: "  %4.0f s, step %d, %.0f m up, power %.0f%%: ", g.scene.time - began, pupilStep + 1, agl, p.throttle * 100) + (c?.text ?? "") + " | " + (c?.more ?? "")); g.stopAuto()
    }
    let at = p.attitude(g.local), way: D3 = normalize(p.vel + p.f * 0.01), up: Double = asin(clamp(dot(way, g.local.up), -1, 1)) / rad
    g.keys = []
    if crash, l.step == .left, pupilFell == 0 { return Stick(pitch: clamp((-40 - up) * 0.05, -1, 1)) }
    switch l.step {
    case .power: g.keys = [Game.Key.w]; return Stick()
    case .liftoff: return Stick(pitch: p.ias > p.spec.vs * 1.15 ? 0.4 : 0)
    case .climb: return Stick(pitch: clamp((8 - up) * 0.06, -0.4, 0.5), roll: clamp(-at.bank * 0.03, -1, 1))
    case .level: if p.throttle > 0.7 { g.keys = [Game.Key.s] }; return Stick(pitch: clamp(-up * 0.06, -0.4, 0.4))
    case .left: return Stick(roll: -0.85)
    case .right: return Stick(roll: 0.85)
    case .view: _ = g.keyDown(Game.Key.c, repeated: false); return Stick()
    case .auto: if !g.auto { _ = g.keyDown(Game.Key.p, repeated: false) }; return Autopilot.test(g)
    case .back: g.stopAuto(); return Stick()
    case .slow:
        if p.throttle > 0.5 { g.keys = [Game.Key.s] }; if p.flaps < 0.5 { _ = g.keyDown(Game.Key.f, repeated: false) }; return Stick(pitch: clamp(-up * 0.06, -0.4, 0.4))
    case .land:
        if p.onGround { g.plane!.throttle = 0; g.keys = [Game.Key.space]; return Stick(brake: true) }
        g.autoLanding = true; return Autopilot.land(g)
    }
}

/// Puts the aircraft where an effect shows: in a hard turn, passing the speed of sound, or just touching down.
private func pose(_ g: Game, _ kind: String, _ secs: Double, _ tick: () -> Void) {
    let up = g.local.up; var p = g.plane!, stick = Stick()
    switch kind {
    case "turn": let r = p.right; p.u = normalize(up * 0.30 + r * 0.95); p.vel = p.f * p.spec.cruise * 1.25; p.throttle = 1; stick = Stick(pitch: 1)
    case "sonic": p.vel = p.f * (Aircraft.sound(g.env.alt) * 0.985); p.throttle = 1; stick = Stick(turbo: true)
    default: p.vel = p.f * (p.spec.vs * 1.05) - up * 1.6; p.pos += up * 1.2; p.onGround = false; p.airTime = 60; p.throttle = 0; p.power = 0.1; p.gear = true; p.gearPos = 1; p.flaps = 1; p.flapPos = 1; stick = Stick(brake: true)
    }
    g.plane = p; g.autopilot = { _ in stick }; let start = g.scene.time; var began = kind == "turn"
    while g.scene.time - start < 12, g.mode == .fly { tick()
        if !began { began = kind == "sonic" ? length(g.plane!.vel) / Aircraft.sound(g.env.alt) > 1 : g.plane!.onGround; if began { let t = g.scene.time; while g.scene.time - t < secs, g.mode == .fly { tick() }; break } } else if g.scene.time - start > secs { break } }
    print(String(format: "  pose %@: %.1f g, mach %.3f, reverse %.2f, ribbons %d, cone %.2f, puffs %d", kind, g.plane!.g, length(g.plane!.vel) / Aircraft.sound(g.env.alt), g.plane!.reverse, g.scene.ribbons.count, g.scene.cone, g.scene.puffs.count))
}
