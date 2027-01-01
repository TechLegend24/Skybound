// Missions: sightseeing tours, deliveries between real airports, and landings without an engine. Add your own to `all`.
import Foundation
import simd

struct Mission: Identifiable, Equatable {
    enum Kind: String, CaseIterable { case tour = "Sightseeing tours", delivery = "Deliveries", glide = "Engine failures", route = "Routes" } // routes come from Planner.swift
    struct Stop: Equatable { let name: String, lon, lat, near: Double; var at: SIMD2<Double> { SIMD2(lon, lat) } } // near: how close counts, in metres over the ground
    /// What is on board, and the pull it stands before it suffers.
    struct Load: Equatable { let name: String, most: Double }

    let id, name, brief: String, kind: Kind, aircraft: String
    var light = "midday", sky = "clear", wind = "calm"
    var stops: [Stop] = [] // a tour's sights in order, or the one airport to land at
    var from: Stop? // the airport a delivery leaves from
    var load = Load(name: "Cargo", most: 2)
    var landing: Double? // the only direction to land in, where the other one ends at a mountain
    var length = 0.0 // metres, for a route
    var gap = 9000.0, height = 1400.0, aside = 50.0 // an engine failure: how far from the runway and how high above it, and how many degrees off its line

    static func == (a: Mission, b: Mission) -> Bool { a.id == b.id }
    var key: String { "mission/" + id }
    var starKey: String { "stars/" + id }
    var goal: Stop? { kind == .tour ? nil : stops.last }

    private static func sight(_ id: String) -> Stop { let s = Sight.all.first { $0.id == id }!; return Stop(name: s.name, lon: s.lon, lat: s.lat, near: s.natural ? 2000 : 700) }
    private static func spot(_ name: String, _ lon: Double, _ lat: Double, near: Double = 700) -> Stop { Stop(name: name, lon: lon, lat: lat, near: near) }
    private static func port(_ name: String, _ lon: Double, _ lat: Double) -> Stop { Stop(name: name, lon: lon, lat: lat, near: 4000) }

    static let all: [Mission] = [
        Mission(id: "nyc", name: "New York in five minutes", brief: "Up the harbour, past Liberty and into Manhattan", kind: .tour, aircraft: "prop", stops: [sight("verrazzano"), sight("liberty"), sight("brooklyn"), sight("empire")]),
        Mission(id: "bay", name: "Bridges of the bay", brief: "Two great bridges and the island between them", kind: .tour, aircraft: "prop", light: "morning", stops: [sight("golden"), spot("Alcatraz", -122.4230, 37.8267), spot("Coit Tower", -122.4058, 37.8024), sight("baybridge")]),
        Mission(id: "london", name: "Down the Thames", brief: "From Wembley to the towers of Canary Wharf", kind: .tour, aircraft: "prop", sky: "clouds", stops: [spot("Wembley Stadium", -0.2796, 51.5560), sight("bigben"), sight("towerbridge"), spot("Canary Wharf", -0.0196, 51.5049)]),
        Mission(id: "rio", name: "Rio at sunset", brief: "Beach, mountains and the Maracana", kind: .tour, aircraft: "prop", light: "sunset", stops: [spot("Copacabana", -43.1822, -22.9711), sight("sugarloaf"), sight("christ"), spot("Maracana", -43.2302, -22.9121)]),
        Mission(id: "sydney", name: "Sydney Harbour", brief: "In over Bondi Beach to the bridge and Olympic Park", kind: .tour, aircraft: "prop", stops: [spot("Bondi Beach", 151.2743, -33.8915), sight("opera"), sight("harbour"), spot("Olympic Park", 151.0634, -33.8471)]),
        Mission(id: "dubai", name: "Dubai by night", brief: "Along the lit coast to the tallest tower on Earth", kind: .tour, aircraft: "prop", light: "night", stops: [sight("palm"), spot("Burj Al Arab", 55.1853, 25.1412), sight("burj"), spot("Dubai Creek", 55.3270, 25.2480)]),
        Mission(id: "tokyo", name: "Tokyo lights", brief: "Rainbow Bridge and both of the city's towers", kind: .tour, aircraft: "prop", light: "night", stops: [spot("Rainbow Bridge", 139.7636, 35.6366), sight("tokyotower"), spot("Tokyo Dome", 139.7519, 35.7056), sight("skytree")]),
        Mission(id: "yosemite", name: "Yosemite Valley", brief: "Granite walls on both sides, so mind your wingtips", kind: .tour, aircraft: "prop", light: "morning", stops: [spot("El Capitan", -119.6378, 37.7339, near: 1500), spot("Yosemite Falls", -119.5968, 37.7566, near: 1500), spot("Half Dome", -119.5332, 37.7460, near: 1500)]),
        Mission(id: "alps", name: "Three great peaks", brief: "Eiger, Matterhorn and Mont Blanc in a fighter jet", kind: .tour, aircraft: "jet", stops: [spot("Eiger", 8.0053, 46.5776, near: 2600), spot("Matterhorn", 7.6586, 45.9764, near: 2600), spot("Mont Blanc", 6.8652, 45.8326, near: 2600)]),

        Mission(id: "stbarths", name: "Island post", brief: "A short hop to one of the shortest runways in the Caribbean", kind: .delivery, aircraft: "prop", sky: "clouds", wind: "breeze", stops: [port("St Barths", -62.8436, 17.9044)], from: port("St Maarten", -63.1089, 18.0410), load: Load(name: "Post", most: 2.5), landing: 280),
        Mission(id: "catalina", name: "Eggs for Catalina", brief: "Eggs, to a runway on top of a hill. Fly gently", kind: .delivery, aircraft: "prop", stops: [port("Catalina", -118.4159, 33.4049)], from: port("Long Beach", -118.1516, 33.8177), load: Load(name: "Eggs", most: 1.5)),
        Mission(id: "lukla", name: "Medicine for Lukla", brief: "Into the Himalayas. Land uphill, and there is no second try", kind: .delivery, aircraft: "prop", light: "morning", stops: [port("Lukla", 86.7297, 27.6869)], from: port("Phaplu", 86.5847, 27.5178), load: Load(name: "Medicine", most: 2), landing: 60),
        Mission(id: "scilly", name: "Night mail", brief: "Over dark sea to the Isles of Scilly", kind: .delivery, aircraft: "prop", light: "night", sky: "clouds", wind: "breeze", stops: [port("St Mary's", -6.2917, 49.9133)], from: port("Land's End", -5.6706, 50.1028), load: Load(name: "Mail", most: 2.5)),
        Mission(id: "wanaka", name: "Over to Wanaka", brief: "Climbers' supplies, across the Southern Alps", kind: .delivery, aircraft: "prop", sky: "clouds", stops: [port("Wanaka", 169.2456, -44.7222)], from: port("Queenstown", 168.7392, -45.0211), load: Load(name: "Supplies", most: 2.5)),
        Mission(id: "macau", name: "Evening flight to Macau", brief: "A full airliner. Keep the passengers comfortable", kind: .delivery, aircraft: "airliner", light: "sunset", wind: "breeze", stops: [port("Macau", 113.5919, 22.1496)], from: port("Hong Kong", 113.9146, 22.3089), load: Load(name: "Comfort", most: 1.5)),
        Mission(id: "sion", name: "Fast to Sion", brief: "An urgent part by fighter jet, up the Rhone valley", kind: .delivery, aircraft: "jet", stops: [port("Sion", 7.3267, 46.2192)], from: port("Geneva", 6.1089, 46.2381), load: Load(name: "Part", most: 5)),

        Mission(id: "gliderq", name: "Quiet over Queenstown", brief: "The propeller has stopped. The airport is in reach", kind: .glide, aircraft: "prop", stops: [port("Queenstown", 168.7392, -45.0211)], gap: 5000, height: 800, aside: 40),
        Mission(id: "azores", name: "Out of fuel over the Azores", brief: "An airliner, an ocean and one long runway", kind: .glide, aircraft: "airliner", sky: "clouds", stops: [port("Lajes", -27.0908, 38.7618)], gap: 16_000, height: 2000, aside: 40),
        Mission(id: "desert", name: "Flameout in the desert", brief: "A silent fighter jet and the long runways at Edwards", kind: .glide, aircraft: "jet", light: "morning", stops: [port("Edwards", -117.8837, 34.9054)], gap: 12_000, height: 1900, aside: 40),
    ]
    static func named(_ id: String) -> Mission? { all.first { $0.id == id } }

    // MARK: distances and times

    /// A tour begins in the air, in line with its first two sights.
    var opening: (at: SIMD2<Double>, hdg: Double) {
        let a = stops[0].at, hdg = stops.count > 1 ? Strip.bearing(a, stops[1].at) : 0, p = Earth.move(a.x, a.y, heading: hdg + 180, by: Spec.kind(aircraft) == "prop" ? 4500 : 14_000)
        return (SIMD2(p.0, p.1), hdg)
    }
    var distance: Double {
        var pts: [SIMD2<Double>] = stops.map(\.at), sum = 0.0
        if kind == .tour { pts.insert(opening.at, at: 0) } else if let from { pts.insert(from.at, at: 0) }
        for (a, b) in zip(pts, pts.dropFirst()) { sum += Strip.metres(a, b) }
        return sum
    }
    /// Seconds for full marks.
    var par: Double {
        let like = Spec.kind(aircraft), v: Double = like == "hyper" || like == "endless" ? 380 : like == "jet" ? 240 : like == "airliner" ? 170 : kind == .tour ? 88 : 75
        if kind == .tour { return (distance / v + 5 * Double(stops.count)).rounded() }
        let whole: Double = distance / v * 1.15 + 200
        return (whole / 10).rounded() * 10
    }

    // MARK: marks

    /// How fast the load suffers at this pull, in percent a second.
    func harm(_ g: Double) -> Double { max(0, g - load.most, 0.3 - g) * 30 }
    /// Harm done by touching down this hard, in percent.
    static func knock(_ sink: Double) -> Double { max(0, sink - 2) * 18 }

    func parts(_ l: Landing, condition: Double, time: Double) -> [(String, Int, Int)] {
        if kind == .glide || kind == .route { return l.parts }
        let late = clamp((time - par) / par, 0, 1)
        let landed = Int((Double(l.total) * 0.6).rounded()), kept = Int((clamp(condition, 0, 100) * 0.25).rounded()), quick = Int(((1 - late) * 15).rounded())
        return [("Landing", landed, 60), (load.name, kept, 25), ("Time", quick, 15)]
    }
    func stars(points: Int) -> Int { points >= 80 ? 3 : points >= 60 ? 2 : 1 }
    func stars(time: Double) -> Int { time <= par ? 3 : time <= par * 1.4 ? 2 : 1 }
}

/// How a mission is going.
struct Progress { var next = 0, time = 0.0, condition = 100.0, helped = false, told = false, pull = 1.0, ground = 0.0 } // helped: the autopilot flew some of a tour; pull: the g-load, smoothed a little; ground: how high the airport to land at lies
