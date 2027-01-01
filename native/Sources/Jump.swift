// Jumping straight to a famous landmark, or onto final approach at any real airport with the weather it has now. And the card that sums up a landing.
import Foundation
import simd

struct Port: Identifiable, Equatable {
    let code, name, region: String, lon, lat: Double, note: String
    var id: String { code + name }
    static let final = 3 * 1852.0 // metres from the runway's end
    static let all: [Port] = [
        Port(code: "SYD", name: "Sydney", region: "Australia", lon: 151.177, lat: -33.946, note: "Over Botany Bay"), Port(code: "ZQN", name: "Queenstown", region: "New Zealand", lon: 168.739, lat: -45.021, note: "Between mountains"),
        Port(code: "WLG", name: "Wellington", region: "New Zealand", lon: 174.805, lat: -41.327, note: "Known for its wind"), Port(code: "HKG", name: "Hong Kong", region: "China", lon: 113.915, lat: 22.309, note: "Built on the sea"),
        Port(code: "HND", name: "Tokyo Haneda", region: "Japan", lon: 139.781, lat: 35.553, note: "On Tokyo Bay"), Port(code: "SIN", name: "Singapore Changi", region: "Singapore", lon: 103.990, lat: 1.359, note: "Long and flat"),
        Port(code: "PBH", name: "Paro", region: "Bhutan", lon: 89.425, lat: 27.403, note: "Deep in a valley"), Port(code: "LUA", name: "Lukla", region: "Nepal", lon: 86.730, lat: 27.687, note: "Short, steep and high"),
        Port(code: "DXB", name: "Dubai", region: "United Arab Emirates", lon: 55.364, lat: 25.253, note: "Beside the city"), Port(code: "MLE", name: "Malé", region: "Maldives", lon: 73.529, lat: 4.192, note: "An island of its own"),
        Port(code: "CPT", name: "Cape Town", region: "South Africa", lon: 18.602, lat: -33.965, note: "Near Table Mountain"), Port(code: "LCY", name: "London City", region: "United Kingdom", lon: 0.055, lat: 51.505, note: "Short, among towers"),
        Port(code: "LHR", name: "London Heathrow", region: "United Kingdom", lon: -0.461, lat: 51.471, note: "Two long runways"), Port(code: "GIB", name: "Gibraltar", region: "Gibraltar", lon: -5.350, lat: 36.151, note: "Under the Rock"),
        Port(code: "INN", name: "Innsbruck", region: "Austria", lon: 11.344, lat: 47.260, note: "Among the Alps"), Port(code: "FNC", name: "Madeira", region: "Portugal", lon: -16.774, lat: 32.698, note: "Between cliff and sea"),
        Port(code: "NCE", name: "Nice", region: "France", lon: 7.215, lat: 43.658, note: "On the Riviera"), Port(code: "CDG", name: "Paris Charles de Gaulle", region: "France", lon: 2.553, lat: 49.010, note: "Four long runways"),
        Port(code: "KEF", name: "Keflavik", region: "Iceland", lon: -22.606, lat: 63.985, note: "Wild weather"), Port(code: "JFK", name: "New York Kennedy", region: "New York, USA", lon: -73.779, lat: 40.640, note: "On Jamaica Bay"),
        Port(code: "LGA", name: "New York LaGuardia", region: "New York, USA", lon: -73.873, lat: 40.777, note: "Water all round"), Port(code: "DCA", name: "Washington National", region: "Virginia, USA", lon: -77.038, lat: 38.852, note: "Along the Potomac"),
        Port(code: "MDW", name: "Chicago Midway", region: "Illinois, USA", lon: -87.752, lat: 41.786, note: "Inside the city"), Port(code: "ORD", name: "Chicago O'Hare", region: "Illinois, USA", lon: -87.905, lat: 41.979, note: "Eight runways"),
        Port(code: "ASE", name: "Aspen", region: "Colorado, USA", lon: -106.869, lat: 39.223, note: "High and hemmed in"), Port(code: "SFO", name: "San Francisco", region: "California, USA", lon: -122.375, lat: 37.619, note: "Over the bay"),
        Port(code: "LAX", name: "Los Angeles", region: "California, USA", lon: -118.408, lat: 33.942, note: "Out to the ocean"), Port(code: "JNU", name: "Juneau", region: "Alaska, USA", lon: -134.576, lat: 58.355, note: "Fjords and glaciers"),
        Port(code: "HNL", name: "Honolulu", region: "Hawaii, USA", lon: -157.922, lat: 21.319, note: "Beside a reef"), Port(code: "SXM", name: "Sint Maarten", region: "Caribbean", lon: -63.109, lat: 18.041, note: "Low over the beach"),
        Port(code: "SDU", name: "Rio Santos Dumont", region: "Brazil", lon: -43.163, lat: -22.911, note: "Beside Sugarloaf"), Port(code: "UIO", name: "Quito", region: "Ecuador", lon: -78.358, lat: -0.129, note: "2400 m up"),
    ]
    /// Which way to land: into the wind, and otherwise on the longest. from: where the wind comes from, in degrees. speed: metres a second.
    static func choose(_ all: [Approach], from: Double, speed: Double, least: Double) -> Approach? {
        let fit = all.filter { $0.strip.length >= least }, pool = fit.isEmpty ? all.filter { $0.strip.length >= least * 0.55 } : fit
        func worth(_ a: Approach) -> Double { let off = Airport.off(a.heading, from) * rad; return speed * cos(off) - speed * abs(sin(off)) * 0.4 + min(a.strip.length, 4000) / 1200 - (a.slope > 0.06 ? (a.slope - 0.06) * 150 : 0) }
        return pool.max { worth($0) < worth($1) }
    }
}

enum Medal: String { case gold = "Gold", silver = "Silver", bronze = "Bronze"
    static func of(_ points: Int) -> Medal? { points >= 90 ? .gold : points >= 75 ? .silver : points >= 60 ? .bronze : nil }
}
/// What is shown about a landing once standing still.
struct LandingCard {
    struct Row: Identifiable { let id, value, note: String }
    var rows: [Row], points: Int, best: Int, record: Bool, runway: String
    var medal: Medal? { Medal.of(best) }
    init(_ l: Landing, metric: Bool, old: Int?) {
        points = l.total; best = max(l.total, old ?? 0); record = l.total > (old ?? -1); runway = l.runway; let on = !l.runway.isEmpty, fpm = Int((l.sink * 196.85).rounded())
        func far(_ m: Double) -> String { metric ? "\(Int(m.rounded())) m" : "\(Int((m * 3.28084).rounded())) ft" }
        let side = abs(l.right) < 0.5 ? "On the centreline" : l.right > 0 ? "Right of the centreline" : "Left of the centreline", long = l.along - Approach.touch
        rows = [Row(id: "Touchdown speed", value: "\(fpm) fpm", note: (metric ? String(format: "%.1f m/s", l.sink) + (l.bounces > 0 ? ", " : "") : "") + (l.bounces > 0 ? "\(l.bounces) bounce\(l.bounces > 1 ? "s" : "")" : metric ? "" : fpm < 120 ? "Very smooth" : l.sink <= Landing.gentle ? "Smooth" : fpm < 600 ? "Firm" : "Hard")),
                Row(id: "Off the centreline", value: on ? String(format: "%.1f m", abs(l.right)) : "Off the runway", note: on ? side : ""),
                Row(id: "Past the threshold", value: on ? far(l.along) : "None", note: on ? abs(long) < 60 ? "In the touchdown zone" : "\(far(abs(long))) \(long > 0 ? "past" : "short of") the aim point" : ""),
                Row(id: "Crosswind", value: metric ? "\(Int((abs(l.cross) * 3.6).rounded())) km/h" : "\(Int((abs(l.cross) * 1.94384).rounded())) kt", note: !on || abs(l.cross) < 0.5 ? "" : l.cross > 0 ? "From the left" : "From the right")]
    }
}

extension Game {
    /// Starts three miles from a runway, lined up, in the weather there now.
    func final(at p: Port) {
        if usual == nil { usual = pick }
        showSights = false; custom = Place(id: "custom", name: p.name, region: p.region, lon: p.lon, lat: p.lat, hdg: 0, agl: 700); pick.place = "custom"; pick.mode = "free"; pick.runway = false; pick.sky = "live"; short = p; startFlight()
    }
    /// For the search field: an airport starts on final approach, any other place in the air beside it.
    func jump(_ q: String) async -> String? {
        let q = q.trimmingCharacters(in: .whitespaces); if q.isEmpty { return nil }
        switch await Finder.locate(q) {
        case .failure(let t): return t.text
        case .success(let s): return await MainActor.run {
            if s.airport { final(at: Port(code: "", name: s.name, region: s.region, lon: s.lon, lat: s.lat, note: "")) }
            else { showSights = false; short = nil; custom = Place(id: "custom", name: s.name, region: s.region, lon: s.lon, lat: s.lat - 0.03, hdg: 0, agl: 700); pick.place = "custom"; pick.mode = "free"; pick.runway = false; startFlight() }
            return nil
        } }
    }
    /// The runway to land on, where to begin, and the weather.
    func finalStart(_ p: Port, _ spec: Spec) async -> (at: Approach, lon: Double, lat: Double, alt: Double, turned: Double, weather: Weather?)? {
        async let sky = Weather.fetch(lon: p.lon, lat: p.lat)
        for _ in 0..<80 { let ready = await MainActor.run { () -> Bool in self.airfields.update(lon: p.lon, lat: p.lat, heading: 0); return self.airfields.settled }; if ready { break }; try? await Task.sleep(nanoseconds: 150_000_000) }
        let c = SIMD2(p.lon, p.lat), every = await MainActor.run { Airport.grouped(self.airfields.strips) }
        guard let port = every.min(by: { Strip.metres($0.at, c) < Strip.metres($1.at, c) }), Strip.metres(port.at, c) < 9000 else { return nil }
        let steps = stride(from: 400.0, through: Port.final + 400, by: 400).map { $0 }; var ways: [Approach] = []
        for s in port.strips { for b in [false, true] {
            var a = Approach(strip: s, fromB: b); let pts = [a.at] + steps.map { a.point(out: $0) }, h = await globe.sample(pts.map { ($0.x, $0.y) }, level: 12)
            a.slope = max(0.0524, min(0.13, zip(steps, h.dropFirst()).map { ($1 + min(60, 10 + $0 * 0.03) - h[0]) / ($0 + Approach.touch) }.max()!)); ways.append(a)
        } }
        let w = await sky, least: Double = ["jet": 1500, "airliner": 1800, "hyper": 1800, "endless": 1800][spec.id] ?? 550
        guard let a = Port.choose(ways, from: w?.from ?? 0, speed: w?.speed ?? 0, least: least) else { return nil }
        let q = a.point(out: Port.final), h = await globe.sample([(a.at.x, a.at.y), (q.x, q.y)], level: 12)
        return (a, q.x, q.y, max(h[0] + (Port.final + Approach.touch) * a.slope, h[1] + 120), 0, w)
    }
}
