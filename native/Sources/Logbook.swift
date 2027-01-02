// The logbook: every flight flown, its totals, and the routes drawn on a globe.
import AppKit
#if canImport(SwiftUI)
import SwiftUI
#else
import Combine // the menus below are Apple-only
#endif
import simd

/// One flight in the book.
struct Trip: Codable, Identifiable, Equatable {
    var id = UUID(), date = Date(), aircraft = "", from = "", to = "", ending = "air" // "landed", "crashed" or "air"
    var seconds = 0.0, metres = 0.0, landings = 0, score: Int?, path: [[Double]] = [] // longitude and latitude
    var ports: [String] = [] // airports stood on
    var style: Style? // how it was flown. Flights written down before badges have none
}

/// Seconds of a flight spent in each way of flying, by your clock rather than the fast forward's.
struct Style: Codable, Equatable {
    var all = 0.0, night = 0.0, high = 0.0, fast = 0.0, low = 0.0, hand = 0.0, turbo = 0.0, hard = 0.0
    struct Now { var night = false, height = 0.0, agl = 0.0, mach = 0.0, hand = true, turbo = false, g = 1.0 } // height and agl in metres
    mutating func add(_ n: Now, _ dt: Double) {
        all += dt
        if n.night { night += dt }; if n.height > 9000 { high += dt }; if n.mach > 2 { fast += dt }; if n.agl < 150 { low += dt }
        if n.hand { hand += dt }; if n.turbo { turbo += dt }; if abs(n.g) > 3.5 { hard += dt }
    }
    static func + (a: Style, b: Style) -> Style { Style(all: a.all + b.all, night: a.night + b.night, high: a.high + b.high, fast: a.fast + b.fast, low: a.low + b.low, hand: a.hand + b.hand, turbo: a.turbo + b.turbo, hard: a.hard + b.hard) }
    /// The few words that fit one flight, in its row in the book.
    var words: [String] {
        guard all > 0 else { return [] }
        return [(night > all / 2, "night"), (high > all / 2, "high"), (fast > all / 3, "fast"), (low > all / 3, "low"), (hand > all * 0.8, "by hand"), (hand < all * 0.3, "autopilot"), (hard > 10, "hard turns")].filter(\.0).map(\.1)
    }
}

/// A badge for a way of flying. `done` runs from 0 to 1, where 1 is earned. None is lost for changing your mind about where to go.
struct Badge: Identifiable, Equatable {
    let id: String, name: String, symbol: String, how: String, done: Double
    var earned: Bool { done >= 1 }
    static func all(_ trips: [Trip]) -> [Badge] {
        let s = trips.compactMap(\.style).reduce(Style(), +), t = Logbook.totals(trips)
        /// A habit: enough flying to tell, and enough of it done this way.
        func habit(_ part: Double, _ share: Double) -> Double { s.all > 0 ? min(1, s.all / 1200) * min(1, part / s.all / share) : 0 }
        func count(_ have: Double, _ want: Double) -> Double { min(1, have / want) }
        return [
            Badge(id: "night", name: "Night owl", symbol: "moon.stars.fill", how: "Fly half your time at night", done: habit(s.night, 0.5)),
            Badge(id: "high", name: "High flyer", symbol: "arrow.up.to.line", how: "Fly half your time above 30,000 ft", done: habit(s.high, 0.5)),
            Badge(id: "low", name: "Treetop", symbol: "tree.fill", how: "Fly a quarter of your time below 500 ft", done: habit(s.low, 0.25)),
            Badge(id: "hands", name: "Hands on", symbol: "hand.raised.fill", how: "Fly four fifths of your time without autopilot", done: habit(s.hand, 0.8)),
            Badge(id: "auto", name: "Long hauler", symbol: "airplane.circle.fill", how: "Leave autopilot on for seven tenths of your time", done: habit(s.all - s.hand, 0.7)),
            Badge(id: "fast", name: "Speed demon", symbol: "gauge.with.needle.fill", how: "10 minutes above Mach 2", done: count(s.fast, 600)),
            Badge(id: "turbo", name: "Afterburner", symbol: "flame.fill", how: "3 minutes on turbo", done: count(s.turbo, 180)),
            Badge(id: "aero", name: "Aerobat", symbol: "arrow.triangle.2.circlepath", how: "1 minute of turns over 3.5 g", done: count(s.hard, 60)),
            Badge(id: "globe", name: "Globetrotter", symbol: "globe.asia.australia.fill", how: "Fly 5,000 km", done: count(t.metres, 5_000_000)),
            Badge(id: "ports", name: "Collector", symbol: "mappin.and.ellipse", how: "Stand on 10 airports", done: count(Double(t.airports), 10)),
            Badge(id: "butter", name: "Butter", symbol: "star.fill", how: "Score 90 for a landing", done: count(Double(t.best ?? 0), 90)),
        ]
    }
}

/// The flight being flown, before it goes into the book.
struct Leg {
    var trip: Trip
    var last: SIMD2<Double>
    init(_ aircraft: String, from: String, at: SIMD2<Double>) { trip = Trip(aircraft: aircraft, from: from, path: [[at.x, at.y]]); last = at }
    /// Counts time and distance in the air, and notes the way flown.
    mutating func fly(_ here: SIMD2<Double>, _ dt: Double, _ now: Style.Now? = nil, real: Double? = nil) {
        trip.seconds += dt
        if let now { var s = trip.style ?? Style(); s.add(now, real ?? dt); trip.style = s }
        let d = Strip.metres(last, here)
        guard d > 500 else { return }
        trip.metres += d; last = here; trip.path.append([here.x, here.y])
        if trip.path.count > 200 { trip.path = trip.path.enumerated().filter { $0.offset % 2 == 0 || $0.offset == trip.path.count - 1 }.map(\.element) }
    }
}

enum Logbook {
    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Skybound") }
    static func read(_ at: URL = folder) -> [Trip] { (try? Data(contentsOf: at.appendingPathComponent("logbook.json"))).flatMap { try? JSONDecoder().decode([Trip].self, from: $0) } ?? [] }
    /// A file this version cannot make sense of is renamed, not written over, so nothing is lost.
    static func setAside<T: Decodable>(_ name: String, _ at: URL, unless type: T.Type) {
        let file = at.appendingPathComponent(name + ".json")
        guard FileManager.default.fileExists(atPath: file.path), (try? JSONDecoder().decode(type, from: Data(contentsOf: file))) == nil else { return }
        try? FileManager.default.moveItem(at: file, to: at.appendingPathComponent("\(name)-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
    }
    static func write(_ trips: [Trip], _ at: URL = folder) {
        try? FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        setAside("logbook", at, unless: [Trip].self)
        if let d = try? JSONEncoder().encode(Array(trips.prefix(500))) { try? d.write(to: at.appendingPathComponent("logbook.json"), options: .atomic) }
    }
    struct Totals { var flights = 0, hours = 0.0, metres = 0.0, landings = 0, airports = 0, best: Int? }
    static func totals(_ trips: [Trip]) -> Totals {
        Totals(flights: trips.count, hours: trips.reduce(0) { $0 + $1.seconds } / 3600, metres: trips.reduce(0) { $0 + $1.metres }, landings: trips.reduce(0) { $0 + $1.landings },
               airports: Set(trips.flatMap(\.ports)).count, best: trips.compactMap(\.score).max())
    }
}

#if canImport(SwiftUI)
/// The Earth seen from far off, turned so that `centre` faces you.
struct BallView: View {
    let trips: [Trip], chosen: UUID?
    @Binding var centre: SIMD2<Double>
    @State private var world: (px: [UInt8], w: Int, h: Int)?
    @State private var from: SIMD2<Double>?
    private static let size = 360

    var body: some View {
        Canvas { c, size in
            let R = min(size.width, size.height) / 2
            if let picture = picture() { c.draw(Image(decorative: picture, scale: 1), in: CGRect(x: 0, y: 0, width: 2 * R, height: 2 * R)) } else { c.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: 2 * R, height: 2 * R)), with: .color(Color(0x1b3a5c))) }
            for t in trips.sorted(by: { a, _ in a.id != chosen }) {
                var line = Path(), down = false
                for p in t.path where p.count == 2 {
                    guard let q = Self.project(SIMD2(p[0], p[1]), centre) else { down = false; continue }
                    let at = CGPoint(x: R + q.x * R, y: R - q.y * R)
                    if down { line.addLine(to: at) } else { line.move(to: at) }; down = true
                }
                c.stroke(line, with: .color(t.id == chosen ? Color.brand : Color(0x7ee0a1)), lineWidth: t.id == chosen ? 3 : 1.5)
                if let p = t.path.last, p.count == 2, let q = Self.project(SIMD2(p[0], p[1]), centre) { c.fill(Path(ellipseIn: CGRect(x: R + q.x * R - 3, y: R - q.y * R - 3, width: 6, height: 6)), with: .color(t.id == chosen ? Color.brand : Color(0x7ee0a1))) }
            }
        }
        .frame(width: CGFloat(Self.size), height: CGFloat(Self.size)).contentShape(Circle())
        .gesture(DragGesture().onChanged { v in
            let start = from ?? centre; from = start
            centre = SIMD2(start.x - v.translation.width * 0.4, clamp(start.y + v.translation.height * 0.4, -85, 85))
        }.onEnded { _ in from = nil })
        .task { if world == nil { world = await Self.fetch() } }
    }

    /// Where a place falls on the disc, or nil round the back.
    static func project(_ p: SIMD2<Double>, _ centre: SIMD2<Double>) -> SIMD2<Double>? {
        let lat = p.y * rad, c = centre.y * rad, d = (p.x - centre.x) * rad
        guard sin(c) * sin(lat) + cos(c) * cos(lat) * cos(d) > 0 else { return nil }
        return SIMD2(cos(lat) * sin(d), cos(c) * sin(lat) - sin(c) * cos(lat) * cos(d))
    }

    private func picture() -> CGImage? {
        guard let world else { return nil }
        let n = Self.size * 2, c = centre.y * rad, sc = sin(c), cc = cos(c)
        var out = [UInt8](repeating: 0, count: n * n * 4)
        for j in 0..<n { let y = 1 - (Double(j) + 0.5) / Double(n) * 2
            for i in 0..<n { let x = (Double(i) + 0.5) / Double(n) * 2 - 1, r2 = x * x + y * y
                guard r2 < 1 else { continue }
                let z = (1 - r2).squareRoot(), lat = asin(clamp(z * sc + y * cc, -1, 1)), lon = centre.x * rad + atan2(x, z * cc - y * sc)
                var u = (lon / (2 * .pi) + 0.5).truncatingRemainder(dividingBy: 1); if u < 0 { u += 1 }
                let k = (min(world.h - 1, Int((0.5 - lat / .pi) * Double(world.h))) * world.w + min(world.w - 1, Int(u * Double(world.w)))) * 4, o = (j * n + i) * 4, shade = 0.45 + 0.55 * z
                let ice = lat < -1.45 && Int(world.px[k]) + Int(world.px[k + 1]) + Int(world.px[k + 2]) < 60 // the pictures stop short of the South Pole
                for n in 0..<3 { out[o + n] = UInt8(Double(ice ? 225 : world.px[k + n]) * shade) }
                out[o + 3] = 255
            }
        }
        guard let data = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func fetch() async -> (px: [UInt8], w: Int, h: Int)? {
        let url = URL(string: "https://tiles.maps.eox.at/wms?service=WMS&version=1.1.1&request=GetMap&layers=s2cloudless-2025&styles=&srs=EPSG:4326&bbox=-180,-90,180,90&width=1440&height=720&format=image/jpeg")!
        var r = URLRequest(url: url); r.setValue("Skybound/2.0", forHTTPHeaderField: "User-Agent")
        guard let (d, _) = try? await URLSession.shared.data(for: r), let s = CGImageSourceCreateWithData(d as CFData, nil), let img = CGImageSourceCreateImageAtIndex(s, 0, nil), img.width <= 4096, img.height <= 4096 else { return nil }
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height)); return true
        }
        return ok ? (px, img.width, img.height) : nil
    }
}

struct LogbookView: View {
    @ObservedObject var game: Game
    @State private var centre = SIMD2(0.0, 25.0)
    @State private var chosen: UUID?
    var body: some View {
        let t = Logbook.totals(game.trips)
        Card(width: 900) {
            HStack { Text("Logbook").font(.system(size: 26, weight: .bold)); Spacer(); Button("Done") { game.showLogbook = false }.buttonStyle(Push(primary: true)).keyboardShortcut(.cancelAction) }
            HStack(spacing: 28) {
                figure("\(t.flights)", "flights"); figure(String(format: "%.1f", t.hours), "hours in the air"); figure(game.distance(t.metres), "flown"); figure("\(t.landings)", "landings"); figure("\(t.airports)", "airports"); figure(t.best.map { "\($0)" } ?? "–", "best landing")
            }.padding(.top, 14)
            badges.padding(.top, 14)
            HStack(alignment: .top, spacing: 22) {
                VStack(spacing: 8) { BallView(trips: game.trips, chosen: chosen, centre: $centre); Text("Drag to turn. Imagery: EOxCloudless by EOX, modified Copernicus Sentinel data 2025").font(.system(size: 11)).foregroundStyle(Color.dim) }
                if game.trips.isEmpty { Text("Nothing here yet. A flight is written down once you have been in the air for half a minute.").font(.system(size: 14)).foregroundStyle(Color.dim).frame(maxWidth: .infinity, alignment: .leading) } else {
                    ScrollView { LazyVStack(alignment: .leading, spacing: 6) { ForEach(game.trips) { row($0) } } }.frame(height: 300)
                }
            }.padding(.top, 18)
        }.onAppear { if let p = game.trips.first?.path.last, p.count == 2 { centre = SIMD2(p[0], p[1]); chosen = game.trips.first?.id } }
    }
    private var badges: some View {
        let all = Badge.all(game.trips), mine = all.filter(\.earned)
        return VStack(alignment: .leading, spacing: 8) {
            Text(mine.isEmpty ? "Your style: still finding out" : "Your style: " + mine.prefix(3).map(\.name).joined(separator: " · ")).font(.system(size: 14, weight: .semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 6) {
                ForEach(all) { b in
                    HStack(spacing: 6) {
                        Image(systemName: b.symbol).font(.system(size: 14)).frame(width: 18).foregroundStyle(b.earned ? Color.brand : Color.dim)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).foregroundStyle(b.earned ? Color.paper : Color.dim)
                            if !b.earned { ProgressView(value: b.done).controlSize(.mini).tint(Color.dim) }
                        }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 7).frame(height: 36).background(Color.paper.opacity(b.earned ? 0.14 : 0.04), in: RoundedRectangle(cornerRadius: 8))
                        .help(b.how).accessibilityElement(children: .ignore).accessibilityLabel("\(b.name), \(b.earned ? "earned" : "\(Int(b.done * 100)) percent"). \(b.how)")
                }
            }
            Text("Point at a badge to see how it is earned.").font(.system(size: 11)).foregroundStyle(Color.dim)
        }
    }
    private func figure(_ n: String, _ what: String) -> some View { VStack(alignment: .leading) { Text(n).font(.system(size: 20, weight: .bold).monospacedDigit()); Text(what).font(.system(size: 12)).foregroundStyle(Color.dim) } }
    private func row(_ t: Trip) -> some View {
        let end = t.ending == "crashed" ? "crashed" : t.ending == "landed" ? t.to : "ended in the air"
        return Button { chosen = t.id; if !t.path.isEmpty, t.path[t.path.count / 2].count == 2 { let p = t.path[t.path.count / 2]; centre = SIMD2(p[0], clamp(p[1], -85, 85)) } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(t.from) → \(end)").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text("\(t.date.formatted(date: .abbreviated, time: .shortened)) · \(t.aircraft) · \(Game.span(t.seconds)) · \(game.distance(t.metres))\(t.score.map { " · \($0) of 100" } ?? "")\((t.style?.words ?? []).map { " · \($0)" }.joined())").font(.system(size: 12)).foregroundStyle(Color.dim).lineLimit(1)
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color.paper.opacity(chosen == t.id ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
#endif
