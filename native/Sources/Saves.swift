// Putting a flight away and carrying on later. There is one place to keep one.
import Foundation
import simd

struct SavedFlight: Codable, Equatable {
    var date = Date(), near = "", pick = Pick()
    var pos: [Double] = [], f: [Double] = [], u: [Double] = [], vel: [Double] = []
    var throttle = 0.0, flaps = 0.0, fuel = 1.0, airTime = 0.0, gear = true, onGround = false, sun: [Double]?
    var route: Trail? // a planned route being flown
    var byHand: Bool? // put away with "Save and quit", so quitting later must not write over it

    struct Point: Codable, Equatable { var name: String, lon, lat, near: Double }
    struct Trail: Codable, Equatable { var id, name, brief, aircraft, light, sky, wind: String, stops: [Point], from: Point?, length: Double, next: Int, time: Double, helped: Bool }

    var sound: Bool { pos.count == 3 && f.count == 3 && u.count == 3 && vel.count == 3 && (pos + f + u + vel).allSatisfy(\.isFinite) && (route.map { $0.next >= 0 && $0.next < $0.stops.count } ?? true) }

    static func read(_ at: URL = Logbook.folder) -> SavedFlight? {
        (try? Data(contentsOf: at.appendingPathComponent("flight.json"))).flatMap { try? JSONDecoder().decode(SavedFlight.self, from: $0) }.flatMap { $0.sound ? $0 : nil }
    }
    func write(_ at: URL = Logbook.folder) -> Bool {
        try? FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(self) else { return false }
        Logbook.setAside("flight", at, unless: SavedFlight.self)
        return (try? d.write(to: at.appendingPathComponent("flight.json"), options: .atomic)) != nil
    }
    /// Whether quitting may write over what is saved: not over a flight put away by hand, unless that is the one being flown.
    static func mayReplace(_ old: SavedFlight?, carried: Bool) -> Bool { carried || old?.byHand != true }
    static func discard(_ at: URL = Logbook.folder) { try? FileManager.default.removeItem(at: at.appendingPathComponent("flight.json")) }
}

extension Game {
    /// Free flights and planned routes can be put away. Races, lessons and marked missions start again.
    var canSave: Bool {
        guard let p = showing?.plane ?? plane, p.crashed == nil, mode == .fly || mode == .paused, race == nil, lesson == nil, !pick.landing, short == nil else { return false }
        return mission == nil || mission!.kind == .route
    }

    func snapshot() -> SavedFlight? {
        guard canSave, let p = plane else { return nil }
        func list(_ v: D3) -> [Double] { [v.x, v.y, v.z] }
        func point(_ s: Mission.Stop) -> SavedFlight.Point { .init(name: s.name, lon: s.lon, lat: s.lat, near: s.near) }
        var s = SavedFlight(near: mission?.name ?? nearestName(), pick: pick, pos: list(p.pos), f: list(p.f), u: list(p.u), vel: list(p.vel), throttle: p.throttle, flaps: p.flaps, fuel: p.fuel, airTime: p.airTime, gear: p.gear, onGround: p.onGround)
        s.sun = sunNow.map(list)
        if let m = mission { s.route = .init(id: m.id, name: m.name, brief: m.brief, aircraft: m.aircraft, light: m.light, sky: m.sky, wind: m.wind, stops: m.stops.map(point), from: m.from.map(point), length: m.length, next: quest.next, time: quest.time, helped: quest.helped) }
        return s
    }

    /// From the pause panel.
    func saveAndQuit() {
        guard var s = snapshot() else { return }
        s.byHand = true
        if testing || s.write() { saved = s; leave(); showPlanner = false } else { say("Could not save this flight", 3) }
    }

    /// On quitting the app part way through a flight.
    func saveOnQuit() {
        guard !testing else { return }
        if showing != nil { closeShowing() }
        if let p = plane, p.airTime > 20 || mission != nil, SavedFlight.mayReplace(SavedFlight.read(), carried: carried), var s = snapshot() { s.byHand = carried && saved?.byHand == true; _ = s.write() }
        endLeg()
    }

    func resumeSaved() {
        guard let s = saved, s.sound else { return }
        if let r = s.route {
            func stop(_ p: SavedFlight.Point) -> Mission.Stop { .init(name: p.name, lon: p.lon, lat: p.lat, near: p.near) }
            var m = Mission(id: r.id, name: r.name, brief: r.brief, kind: .route, aircraft: r.aircraft)
            m.light = r.light; m.sky = r.sky; m.wind = r.wind; m.stops = r.stops.map(stop); m.from = r.from.map(stop); m.length = r.length
            begin(m)
        }
        pick = s.pick; resuming = s; startFlight(); carried = true
    }
    func discardSaved() { saved = nil; if !testing { SavedFlight.discard() } }
}
