// Plans a flight between two airports anywhere, with places to pass on the way.
import Foundation
#if canImport(SwiftUI)
import SwiftUI
#else
import Combine // the menus below are Apple-only
#endif
import simd

/// Distances and directions along the shortest way over the globe.
enum Route {
    static func metres(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let p = Earth.up(lon: a.x, lat: a.y), q = Earth.up(lon: b.x, lat: b.y); return atan2(length(cross(p, q)), dot(p, q)) * 6_371_000
    }
    static func bearing(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let x = (b.x - a.x) * rad, s = sin(x) * cos(b.y * rad), c = cos(a.y * rad) * sin(b.y * rad) - sin(a.y * rad) * cos(b.y * rad) * cos(x)
        return (atan2(s, c) / rad + 360).truncatingRemainder(dividingBy: 360)
    }
    static let edge = 78.0 // the map has little to show nearer the poles than this
    /// The way to steer: the shortest, but along the edge of the map instead of over a pole.
    static func steer(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let h = bearing(a, b)
        guard abs(a.y) > edge, abs(b.y) < abs(a.y) + 0.5, cos(h * rad) * a.y > 0 else { return h }
        return sin(h * rad) >= 0 ? 90 : 270
    }
    static func move(_ a: SIMD2<Double>, _ hdg: Double, _ d: Double) -> SIMD2<Double> {
        let k = d / 6_371_000, y = asin(clamp(sin(a.y * rad) * cos(k) + cos(a.y * rad) * sin(k) * cos(hdg * rad), -1, 1))
        let x = a.x * rad + atan2(sin(hdg * rad) * sin(k) * cos(a.y * rad), cos(k) - sin(a.y * rad) * sin(y))
        return SIMD2((x / rad + 540).truncatingRemainder(dividingBy: 360) - 180, y / rad)
    }
    /// The way flown, as points no more than about 100 km apart.
    static func line(_ stops: [SIMD2<Double>]) -> [SIMD2<Double>] {
        guard var p = stops.first else { return [] }
        var out = [p]
        for q in stops.dropFirst() {
            let step = clamp(metres(p, q) / 60, 5000, 100_000); var n = 0
            while metres(p, q) > step * 1.2, n < 600 { p = move(p, steer(p, q), step); out.append(p); n += 1 }
            p = q; out.append(p)
        }
        return out
    }
    static func total(_ line: [SIMD2<Double>]) -> Double { zip(line, line.dropFirst()).reduce(0) { $0 + metres($1.0, $1.1) } }

    /// How high and how fast to cruise on a trip this long. Speed is over the ground, in metres a second.
    static func cruise(_ aircraft: String, _ metres: Double) -> (alt: Double, speed: Double) {
        let s = Spec.named(aircraft)
        if !s.type.isEmpty { let c = cruise(s.id, metres), top = min(c.alt, s.level); return (top, min(c.speed, s.pace)) }
        switch aircraft {
        case "airliner": return (clamp(metres * 0.03, 1800, 10_000), metres > 250_000 ? 235 : 190)
        case "hyper", "endless": return (clamp(metres * 0.03, 2500, 21_000), metres > 600_000 ? 950 : metres > 200_000 ? 450 : 270)
        case "jet": return (clamp(metres * 0.05, 2000, 11_000), metres > 200_000 ? 290 : 240)
        default: return (clamp(metres * 0.03, 700, 2600), 82)
        }
    }
}

/// Finds a place by name or airport code, or takes coordinates written as latitude, longitude.
enum Finder {
    struct Spot { var name, region: String, lon, lat: Double, airport = false }
    struct Trouble: Error { let text: String }
    struct Hit: Decodable {
        let lat, lon, display_name: String; var category: String?, type: String?, namedetails: [String: String]?
        var airport: Bool { category == "aeroway" && type == "aerodrome" }
        func coded(_ c: String) -> Bool { airport && ["iata", "icao", "faa", "ref"].contains { namedetails?[$0]?.uppercased() == c } }
    }
    @MainActor private static var known: [String: Spot] = [:], asked = Date.distantPast
    static func code(_ q: String) -> String? { let c = q.trimmingCharacters(in: .whitespaces).uppercased(); return (3...4).contains(c.count) && c.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } && c.first!.isLetter ? c : nil }
    /// The best of what the search found: an airport with exactly this code, or else the first.
    static func choose(_ hits: [Hit], _ q: String) -> Hit? { code(q).flatMap { c in hits.first { $0.coded(c) } } ?? hits.first }

    private static func search(_ q: String) async -> [Hit]? {
        let wait = await MainActor.run { () -> Double in let w = max(0, 1.1 - Date().timeIntervalSince(asked)); asked = Date().addingTimeInterval(w); return w } // the service allows one search a second
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
        var c = URLComponents(string: "https://nominatim.openstreetmap.org/search")!
        c.queryItems = ["format": "jsonv2", "limit": "8", "namedetails": "1", "accept-language": "en", "q": q].map { URLQueryItem(name: $0, value: $1) }
        var r = URLRequest(url: c.url!, timeoutInterval: 15); r.setValue("Skybound/2.0", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode([Hit].self, from: d)
    }
    static func locate(_ q: String) async -> Result<Spot, Trouble> {
        let n = q.split(whereSeparator: { ", ".contains($0) }).map { Double($0) }
        if n.count == 2, let a = n[0], let b = n[1] {
            if abs(a) > 85 || abs(b) > 180 { return .failure(Trouble(text: "Latitude goes to 85, longitude to 180")) }
            return .success(Spot(name: "Your coordinates", region: q, lon: b, lat: a))
        }
        let key = q.lowercased().trimmingCharacters(in: .whitespaces)
        if let s = await MainActor.run(body: { known[key] }) { return .success(s) }
        guard var hits = await search(q) else { return .failure(Trouble(text: "Search is unavailable. Try coordinates instead")) }
        if let c = code(q), !hits.contains(where: { $0.coded(c) }), let more = await search("\(c) airport") { hits = more.filter { $0.coded(c) } + hits }
        guard let h = choose(hits, q), let a = Double(h.lat), let b = Double(h.lon) else { return .failure(Trouble(text: "Nothing found for \"\(q)\"")) }
        let parts = h.display_name.components(separatedBy: ", "), s = Spot(name: parts[0], region: parts.last!, lon: b, lat: clamp(a, -84, 84), airport: h.airport)
        await MainActor.run { known[key] = s }; return .success(s)
    }
}

final class Planner: ObservableObject {
    struct Port: Equatable { var name: String, at: SIMD2<Double>, length: Double }
    struct Leg: Identifiable {
        let id = UUID(); var query = "", asked = "", note = "", busy = false, ports: [Port] = [], pick = 0, spot: Finder.Spot?
        var strips: [Strip] = [], chosen: SIMD2<Double>? // the runways around, and the airport picked by hand
        var blank: Bool { query.trimmingCharacters(in: .whitespaces).isEmpty }
        var port: Port? { ports.indices.contains(pick) ? ports[pick] : nil }
        var at: SIMD2<Double>? { blank ? nil : port?.at ?? spot.map { SIMD2($0.lon, $0.lat) } }
        var waiting: Bool { !blank && query != asked }
    }
    struct Saved: Codable, Equatable {
        var stops: [String], picks: [[Double]]? = nil // where a picked airport is, or empty
        var title: String {
            guard let a = stops.first, let b = stops.last else { return "" }
            if stops.count < 3 { return "\(a) to \(b)" }
            return stops.count == 3 ? "\(a) to \(b) past \(stops[1])" : "\(a) to \(b) past \(stops[1]) and \(stops.count - 3) more"
        }
    }
    @Published var legs = [Leg(), Leg()] // the first is where it starts, the last where it lands, any others are passed on the way
    @Published var recent: [Saved] = []
    private var working = false
    static let ideas = [["Los Angeles", "San Francisco"], ["Innsbruck", "Nice"], ["Sydney", "Queenstown"], ["London", "New York"]]

    /// The legs that count: an empty place to pass is left out, and so is one right beside the airport before or after it.
    var used: [Leg] {
        var out: [Leg] = []; let end = legs.last?.at
        for (i, l) in legs.enumerated() {
            if i > 0, i < legs.count - 1 {
                if l.blank { continue }
                if let p = l.at { let beside = [out.last?.at, end].compactMap { $0 }; if beside.contains(where: { Route.metres($0, p) < 9000 }) { continue } }
            }
            out.append(l)
        }
        return out
    }
    var ready: Bool { trouble == nil }
    /// What is still missing before this can be flown.
    var trouble: String? {
        guard let a = legs.first, let b = legs.last else { return "" }
        if busy { return "Finding airports" }
        if a.blank || b.blank { return "Type where to start and where to land, then press Return. Airport codes work too." }
        if let l = legs.first(where: \.waiting) { return "Press Return to look up \"\(l.query)\"." }
        if let l = legs.first(where: { !$0.blank && $0.at == nil }) { return "\"\(l.query)\" was not found. Try another name." }
        for l in [a, b] where l.port == nil { return "There is no runway near \(l.spot?.name ?? l.query) for this aircraft." }
        if let p = a.port, let q = b.port, Route.metres(p.at, q.at) < 3000 { return "This starts and lands at the same airport. Choose another for one of them." }
        return nil
    }
    var busy: Bool { legs.contains(where: \.busy) }
    var line: [SIMD2<Double>] { Route.line(used.compactMap(\.at)) }
    var saved: Saved {
        let l = legs.filter { !$0.blank }, picks: [[Double]] = l.map { x in if let c = x.chosen { return [c.x, c.y] }; return [] }
        return Saved(stops: l.map(\.asked), picks: picks)
    }
    static func need(_ aircraft: String) -> Double { ["jet": 1500, "airliner": 1600, "hyper": 1800, "endless": 1800][Spec.kind(aircraft)] ?? 550 } // as for the runway guide

    func add() { legs.insert(Leg(), at: legs.count - 1) }
    func remove(_ id: UUID) { if legs.count > 2, id != legs.first?.id, id != legs.last?.id { legs.removeAll { $0.id == id } } }
    func swap() { legs.reverse() }
    func choose(_ id: UUID, _ k: Int) { if let i = legs.firstIndex(where: { $0.id == id }), legs[i].ports.indices.contains(k) { legs[i].pick = k; legs[i].chosen = legs[i].ports[k].at } }

    /// The airports to offer near a place: close ones first, with long runways counting for a city's main airport. An airport asked for by name comes before all others.
    static func ranked(_ strips: [Strip], near p: SIMD2<Double>, need: Double, asked: Bool = false) -> [Port] {
        let all = Airport.grouped(strips.filter { $0.length >= need }).map { a in Port(name: a.name, at: a.at, length: a.strips.map(\.length).max() ?? 0) }
        func cost(_ x: Port) -> Double { let d = Strip.metres(x.at, p); return d < (asked ? 5000 : 3000) ? d - 1e6 : d - min(x.length, 4000) * 12 + (x.name.isEmpty ? 15_000 : 0) }
        return Array(all.sorted { cost($0) < cost($1) }.prefix(6))
    }
    /// Fits the airports on offer to an aircraft, keeping one picked by hand if it is long enough.
    func fit(_ aircraft: String) {
        for i in legs.indices where !legs[i].strips.isEmpty {
            guard let s = legs[i].spot else { continue }
            let p = SIMD2(s.lon, s.lat), need = Self.need(aircraft); legs[i].ports = Self.ranked(legs[i].strips, near: p, need: need, asked: s.airport)
            legs[i].pick = legs[i].chosen.flatMap { c in legs[i].ports.firstIndex { Strip.metres($0.at, c) < 3000 } } ?? 0; legs[i].note = ""
            let own = legs[i].strips.filter { Strip.metres(($0.a + $0.b) / 2, p) < 4000 }.map { $0.length }.max() ?? 0
            if legs[i].ports.isEmpty { legs[i].note = "No runway near here is long enough for this aircraft" }
            else if s.airport, own < need { legs[i].note = "\(s.name) is too short for this aircraft. These are the closest that fit." }
        }
    }

    @MainActor private func find(_ id: UUID, _ globe: Globe, _ aircraft: () -> String) async {
        guard let i = legs.firstIndex(where: { $0.id == id }) else { return }
        let text = legs[i].query, q = text.trimmingCharacters(in: .whitespaces), end = i == 0 || i == legs.count - 1
        func set(_ f: (inout Leg) -> Void) { if let k = legs.firstIndex(where: { $0.id == id }) { f(&legs[k]) } }
        set { if !$0.asked.isEmpty, $0.asked != text { $0.chosen = nil }; $0.busy = true; $0.note = ""; $0.ports = []; $0.strips = []; $0.pick = 0; $0.spot = nil; $0.asked = text }
        switch await Finder.locate(q) {
        case .failure(let t): set { $0.busy = false; $0.note = t.text }
        case .success(let s):
            guard end else { set { $0.busy = false; $0.spot = s; $0.note = s.name == "Your coordinates" ? "" : "\(s.name), \(s.region)" }; return }
            let scout = Airfields(globe); let c = SIMD2(s.lon, s.lat)
            var settled = false
            for _ in 0..<130 { scout.update(lon: c.x, lat: c.y, heading: 0); if scout.settled { settled = true; break }; try? await Task.sleep(nanoseconds: 150_000_000) }
            set { $0.busy = false; $0.spot = s; $0.strips = scout.strips; $0.note = settled ? "No runway near here" : "The airport map did not arrive. Press Find to try again" }
            fit(aircraft())
        }
    }
    /// Looks up everything typed but not found yet, one after another. Anything typed meanwhile is looked up too.
    @MainActor func findAll(_ globe: Globe, _ aircraft: @escaping () -> String) async {
        guard !working else { return }
        working = true; defer { working = false }
        var tried: Set<String> = []
        func due(_ l: Leg) -> Bool {
            if l.blank || tried.contains(l.id.uuidString + l.query) { return false }
            if l.waiting || l.at == nil { return true }
            return l.strips.isEmpty && (l.id == legs.first?.id || l.id == legs.last?.id) // it was a place to pass, and is an end now
        }
        while let l = legs.first(where: due) { tried.insert(l.id.uuidString + l.query); await find(l.id, globe, aircraft) }
    }
    func use(_ s: Saved) {
        legs = s.stops.enumerated().map { i, q in var l = Leg(query: q); if let p = s.picks, p.indices.contains(i), p[i].count == 2 { l.chosen = SIMD2(p[i][0], p[i][1]) }; return l }
        while legs.count < 2 { legs.append(Leg()) }
    }
    func use(_ stops: [String]) { use(Saved(stops: stops)) }

    func mission(_ pick: Pick) -> Mission? {
        let legs = used
        guard ready, let a = legs.first?.port, let b = legs.last?.port else { return nil }
        func stop(_ l: Leg, _ p: Port?) -> Mission.Stop { Mission.Stop(name: p.map { $0.name.isEmpty ? l.spot?.name ?? "the airfield" : $0.name } ?? l.spot!.name, lon: l.at!.x, lat: l.at!.y, near: 6000) }
        let stops = legs.dropFirst().dropLast().map { stop($0, nil) } + [stop(legs.last!, b)], from = stop(legs.first!, a)
        var m = Mission(id: "route", name: "\(from.name) to \(stops.last!.name)", brief: "", kind: .route, aircraft: pick.aircraft, light: pick.light, sky: pick.sky, wind: pick.wind, stops: stops, from: from)
        m.length = Route.total(line); return m
    }
}

#if canImport(SwiftUI)
/// A flat map of the whole way, made of the same satellite pictures.
struct RouteMap: View {
    let line: [SIMD2<Double>], stops: [(at: SIMD2<Double>, name: String)]
    private struct Tile: Identifiable { let id: String, url: URL, x, y: CGFloat }
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, v = view(w, h)
            ZStack(alignment: .topLeading) {
                Color(0x16283f)
                ForEach(tiles(v, w, h)) { t in
                    AsyncImage(url: t.url) { $0.resizable() } placeholder: { Color.clear }.frame(width: v.size + 0.6, height: v.size + 0.6).offset(x: t.x, y: t.y)
                }
                Path { p in for (i, q) in flat.enumerated() { let c = spot(q, v, w, h); if i == 0 { p.move(to: c) } else { p.addLine(to: c) } } }.stroke(Color.black.opacity(0.5), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                Path { p in for (i, q) in flat.enumerated() { let c = spot(q, v, w, h); if i == 0 { p.move(to: c) } else { p.addLine(to: c) } } }.stroke(Color.brand, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                ForEach(Array(stops.enumerated()), id: \.offset) { i, s in
                    let c = spot(near(s.at), v, w, h), right = c.x > w * 0.7
                    Circle().fill(Color.paper).overlay(Circle().stroke(Color.ink, lineWidth: 2)).frame(width: 11, height: 11).position(c)
                    Text(s.name).font(.system(size: 13, weight: .semibold)).shadow(color: .black, radius: 3).fixedSize().frame(width: 200, alignment: right ? .trailing : .leading).position(x: c.x + (right ? -110 : 110), y: c.y)
                }
            }.frame(width: w, height: h).clipped()
        }.accessibilityElement().accessibilityLabel("Map of the route")
    }
    /// Positions on the flat map, 0 to 1 and beyond, without a jump at the date line.
    private var flat: [SIMD2<Double>] {
        var out: [SIMD2<Double>] = []
        for p in line { let m = Earth.mercator(lon: p.x, lat: p.y); var u = m.u; if let l = out.last { u += (l.x - u).rounded() }; out.append(SIMD2(u, m.v)) }
        return out
    }
    private func near(_ p: SIMD2<Double>) -> SIMD2<Double> { // the same turn of the globe as the line
        let m = Earth.mercator(lon: p.x, lat: p.y); return flat.min { abs($0.x - m.u - ($0.x - m.u).rounded()) + abs($0.y - m.v) < abs($1.x - m.u - ($1.x - m.u).rounded()) + abs($1.y - m.v) } ?? SIMD2(m.u, m.v)
    }
    private func view(_ w: CGFloat, _ h: CGFloat) -> (mid: SIMD2<Double>, zoom: Int, size: CGFloat) {
        let f = flat; guard let a = f.first else { return (SIMD2(0.5, 0.4), 1, 256) }
        var lo = a, hi = a; for p in f { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        let whole = min(Double(max(w - 150, 60)) / max(hi.x - lo.x, 1e-5), Double(max(h - 70, 60)) / max(hi.y - lo.y, 1e-5), 256 * 2048) // points across the whole world
        let fit = max(whole, Double(h)), z = clamp(Int(log2(fit / 200).rounded()), 0, 12)
        var mid = (lo + hi) / 2; let half = Double(h) / fit / 2; mid.y = clamp(mid.y, half, 1 - half)
        return (mid, z, CGFloat(fit / Double(1 << z)))
    }
    private func spot(_ p: SIMD2<Double>, _ v: (mid: SIMD2<Double>, zoom: Int, size: CGFloat), _ w: CGFloat, _ h: CGFloat) -> CGPoint {
        let k = v.size * CGFloat(1 << v.zoom); return CGPoint(x: w / 2 + CGFloat(p.x - v.mid.x) * k, y: h / 2 + CGFloat(p.y - v.mid.y) * k)
    }
    private func tiles(_ v: (mid: SIMD2<Double>, zoom: Int, size: CGFloat), _ w: CGFloat, _ h: CGFloat) -> [Tile] {
        guard w > 1, h > 1 else { return [] }
        let n = 1 << v.zoom, o = spot(.zero, v, w, h), x0 = Int(floor(-o.x / v.size)), x1 = Int(floor((w - o.x) / v.size)), y0 = max(0, Int(floor(-o.y / v.size))), y1 = min(n - 1, Int(floor((h - o.y) / v.size)))
        guard x1 >= x0, y1 >= y0, (x1 - x0) * (y1 - y0) < 200 else { return [] }
        return (y0...y1).flatMap { y in (x0...x1).map { x in
            Tile(id: "\(v.zoom)/\(x)/\(y)", url: URL(string: Source.sentinel.url.replacingOccurrences(of: "{z}", with: "\(v.zoom)").replacingOccurrences(of: "{y}", with: "\(y)").replacingOccurrences(of: "{x}", with: "\(((x % n) + n) % n)"))!, x: o.x + CGFloat(x) * v.size, y: o.y + CGFloat(y) * v.size) } }
    }
}

struct PlannerView: View {
    @ObservedObject var game: Game
    @ObservedObject var plan: Planner
    @FocusState private var typing: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Plan a route").font(.system(size: 26, weight: .bold)); Spacer()
                Button("Done") { game.showPlanner = false }.buttonStyle(Push()).keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    ScrollView { VStack(alignment: .leading, spacing: 12) { ForEach($plan.legs) { $l in leg($l) } }.padding(.trailing, 8) }
                    HStack(spacing: 8) {
                        Button("Add a place to pass") { plan.add() }.buttonStyle(Push()).disabled(plan.legs.count > 7)
                        Button("Swap") { plan.swap() }.buttonStyle(Push())
                    }
                    HStack(spacing: 10) {
                        Text("Aircraft").font(.system(size: 13)).foregroundStyle(Color.dim)
                        Picker("", selection: $game.pick.aircraft) { ForEach(Spec.every, id: \.key) { Text($0.name).tag($0.key) } }.labelsHidden().fixedSize()
                    }
                }.frame(width: 340)
                VStack(alignment: .leading, spacing: 12) {
                    RouteMap(line: plan.line, stops: plan.used.compactMap { l in l.at.map { ($0, l.port?.name ?? l.spot?.name ?? "") } }).clipShape(RoundedRectangle(cornerRadius: 10))
                    HStack(alignment: .center) {
                        Text(summary).font(.system(size: 14)).foregroundStyle(Color(0xd3dce0)).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 16)
                        Button("Fly") { game.flyRoute() }.buttonStyle(Push(primary: true, big: true)).disabled(!plan.ready).opacity(plan.ready ? 1 : 0.45)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(plan.recent.isEmpty ? "Try one" : "Recent").font(.system(size: 13)).foregroundStyle(Color.dim)
                        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { ForEach(plan.recent.isEmpty ? Planner.ideas.map { Planner.Saved(stops: $0) } : plan.recent, id: \.stops) { s in
                            Button(s.title) { plan.use(s); look() }.buttonStyle(Push()).disabled(plan.busy)
                        } } }
                    }
                }
            }.padding(.top, 16)
        }.padding(28).frame(maxWidth: 1120, maxHeight: 760).background(Color.ink, in: RoundedRectangle(cornerRadius: 14)).padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ink.opacity(0.6))
            .onAppear { plan.fit(game.pick.aircraft) }.onChange(of: game.pick.aircraft) { _, a in plan.fit(a) } // other aircraft need other runways
            .onChange(of: typing) { was, _ in if was != nil { look() } }
    }
    private func look() { Task { await plan.findAll(game.globe) { game.pick.aircraft } } }
    @ViewBuilder private func leg(_ l: Binding<Planner.Leg>) -> some View {
        let i = plan.legs.firstIndex { $0.id == l.wrappedValue.id } ?? 0, last = i == plan.legs.count - 1
        VStack(alignment: .leading, spacing: 6) {
            Text(i == 0 ? "From" : last ? "To" : "Fly past").font(.system(size: 13)).foregroundStyle(Color.dim)
            HStack(spacing: 8) {
                TextField("", text: l.query, prompt: Text(i == 0 || last ? "City, airport or code" : "Any place, without landing").foregroundColor(.dim)).textFieldStyle(.plain).font(.system(size: 15)).padding(.vertical, 8).padding(.horizontal, 10)
                    .background(Color.paper.opacity(0.08), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.paper.opacity(0.16))).focused($typing, equals: l.wrappedValue.id).onSubmit(look)
                Button("Find", action: look).buttonStyle(Push()).disabled(l.wrappedValue.busy || l.wrappedValue.blank)
                if i > 0 && !last { Button { plan.remove(l.wrappedValue.id) } label: { Image(systemName: "xmark") }.buttonStyle(Push()).accessibilityLabel("Remove this stop") }
            }
            if l.wrappedValue.busy { Text("Looking").font(.system(size: 13)).foregroundStyle(Color.dim) }
            else if !l.wrappedValue.ports.isEmpty, i == 0 || last {
                Picker("", selection: Binding { l.wrappedValue.pick } set: { plan.choose(l.wrappedValue.id, $0) }) { ForEach(Array(l.wrappedValue.ports.enumerated()), id: \.offset) { k, p in Text("\(p.name.isEmpty ? "Unnamed airfield" : p.name), \(long(p.length)) runway").tag(k) } }.labelsHidden()
            }
            if !l.wrappedValue.busy, !l.wrappedValue.note.isEmpty { Text(l.wrappedValue.note).font(.system(size: 13)).foregroundStyle(Color(0xd3dce0)).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private func long(_ m: Double) -> String { game.opts.units == "metric" ? "\((Int(m / 10) * 10).formatted(.number.locale(Locale(identifier: "en_US")))) m" : "\((Int(m * 0.0328084) * 100).formatted(.number.locale(Locale(identifier: "en_US")))) ft" }
    private var summary: String {
        if let t = plan.trouble { return t }
        let d = Route.total(plan.line), c = Route.cruise(game.pick.aircraft, d), t = d / c.speed + 420
        let s = Spec.named(game.pick.aircraft), far = s.range * 1000 * 0.92, short = game.opts.fuel && far > 0 && d > far ? "This is further than the \(s.name) goes on one tank, about \(game.distance(far)). Land at an airport on the way to refuel. " : ""
        return short + "\(game.distance(d)), about \(Game.span(t)) at \(game.height(c.alt)). You take off and land. In between, let the autopilot fly and press \(game.control("X", "D-pad up")) to fast-forward, or \(game.control("J", "D-pad down")) to skip ahead to the approach."
    }
}
#endif
