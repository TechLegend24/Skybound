// Today's real weather for the "Live" sky, from Open-Meteo, which is free and needs no key. Only the place is sent.
import Foundation
import simd

/// The wind at any place and height. It turns and grows stronger on the way up to the fast winds near 10 km, dies away above them, and changes across the map.
struct Wind {
    var from = 0.0, speed = 0.0, gust = 0.0, origin = SIMD2(0.0, 0.0) // as felt low down where the flight began
    var high: [SIMD3<Double>] = [], real = false // measured winds higher up: altitude, and metres a second towards the east and north
    static func towards(_ from: Double, _ speed: Double) -> SIMD2<Double> { SIMD2(-sin(from * rad), -cos(from * rad)) * speed }

    /// Slow waves over the map, a few hundred kilometres long, from -1 to 1.
    private static func wave(_ p: SIMD2<Double>, _ k: Double) -> Double { (sin(p.x * 1.1 + k) * cos(p.y * 1.4 - k * 2) + sin(p.x * 0.45 - p.y * 0.8 + k * 3)) / 2 }
    private func differs(_ p: SIMD2<Double>, _ k: Double) -> Double { Self.wave(p, k) - Self.wave(origin, k) }
    /// Low down, where a runway might be. Never stronger than can be landed in.
    func ground(_ p: SIMD2<Double>) -> (from: Double, speed: Double) {
        if real || speed == 0 { return (from, speed) }
        return ((from + differs(p, 1) * 55 + 720).truncatingRemainder(dividingBy: 360), min(speed * exp(differs(p, 2) * 0.45), 12.5))
    }
    func at(_ p: SIMD2<Double>, agl: Double, alt: Double) -> SIMD2<Double> {
        let g = ground(p), low = clamp(0.55 + agl / 600, 0.55, 1.2)
        if agl < 390 || speed == 0 && !real { return Self.towards(g.from, g.speed * low) }
        func between(_ h: Double, _ steps: [(Double, SIMD2<Double>)]) -> SIMD2<Double> {
            guard let i = steps.firstIndex(where: { $0.0 > h }) else { return steps.last!.1 }; if i == 0 { return steps[0].1 }
            let (a, b) = (steps[i - 1], steps[i]); return a.1 + (b.1 - a.1) * ((h - a.0) / (b.0 - a.0))
        }
        if real {
            let first = alt - agl + 390 // where the wind near the ground ends
            return between(alt, [(first, Self.towards(g.from, g.speed * 1.2))] + high.filter { $0.x > first + 200 }.map { ($0.x, SIMD2($0.y, $0.z)) } + [(60_000, .zero)])
        }
        let side = p.y < 0 ? -1.0 : 1 // it turns right with height in the north, left in the south
        return between(agl, [(390, 1.2, 0), (1500, 1.6, 22), (5600, 2.4, 32), (10_400, 3.4, 38), (16_000, 2, 40), (22_000, 0.8, 40), (40_000, 0.5, 40), (80_000, 0, 40)].map { ($0.0, Self.towards(g.from + $0.2 * side, g.speed * $0.1)) })
    }
}

struct Weather: Equatable {
    var high: [SIMD3<Double>] = [] // the wind higher up, as in Wind
    var from = 0.0, speed = 0.0, gust = 0.0, cloud = 0.0, sight = 24_000.0 // wind in degrees and metres a second, gusts as a share of it; cloud from 0 to 1; how far one can see in metres
    var rain = 0.0, snow = 0.0, storm = 0.0 // how hard it falls and how much it thunders, from 0 to 1
    var depth = 0.0, warm = 15.0, height = 0.0 // snow lying in metres; degrees Celsius, and the height above the sea where that was measured
    static let credit = "Weather: Open-Meteo.com"

    /// The skies in the menu that something falls from.
    static func chosen(_ sky: String, ground: Double) -> Weather? {
        switch sky {
        case "rain": return Weather(cloud: 1, sight: 11_500, rain: 0.6, warm: 11, height: ground)
        case "snow": return Weather(cloud: 1, sight: 8000, snow: 0.7, depth: 0.2, warm: -6, height: ground)
        case "storm": return Weather(cloud: 1, sight: 9500, rain: 1, storm: 1, warm: 19, height: ground)
        default: return nil
        }
    }
    var falling: Double { max(rain, snow) }
    /// How much of it comes down as snow at a height above the sea. It gets 6.5 degrees colder with every kilometre.
    func flakes(_ alt: Double) -> Double { clamp((1.8 - (warm - (alt - height) * 0.0065)) / 2, 0, 1) }
    /// How wet the ground is, how much of it lies under snow, and the height above the sea where that snow begins.
    var wet: Double { rain > 0.02 && warm > 0 ? clamp(0.45 + rain * 0.6, 0, 1) : 0 }
    var cover: Double { depth > 0.005 || snow > 0.02 ? clamp(max(depth / 0.06, snow > 0.02 ? 0.55 : 0), 0, 1) : rain > 0.02 ? 0.9 : 0 }
    var line: Double { depth > 0.005 || snow > 0.02 ? height - 700 : height + max(warm, 0) / 0.0065 }
    /// How well wheels hold: 1 on a dry runway, which is swept of most of its snow.
    func grip(_ alt: Double) -> Double { cover * clamp((alt - line) / 250, 0, 1) > 0.3 ? 0.42 : 1 - 0.4 * wet }
    /// How dark it is below the clouds.
    var gloom: Double { falling < 0.02 ? 0 : clamp(0.25 + 0.35 * falling + 0.3 * storm - 0.25 * snow, 0, 0.9) }

    static func read(_ d: Data) -> Weather? {
        struct Now: Decodable { let wind_speed_10m, wind_direction_10m: Double?; let wind_gusts_10m, cloud_cover, cloud_cover_low, visibility: Double?
            let interval, precipitation, snowfall, snow_depth, weather_code, temperature_2m: Double?
            let wind_speed_850hPa, wind_direction_850hPa, wind_speed_500hPa, wind_direction_500hPa, wind_speed_250hPa, wind_direction_250hPa, wind_speed_50hPa, wind_direction_50hPa: Double? }
        struct Answer: Decodable { let current: Now; let elevation: Double? }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: d), case let n = answer.current, let v = n.wind_speed_10m, let a = n.wind_direction_10m else { return nil }
        // Storms are held to what the runways here can be landed on in.
        let low = (n.cloud_cover_low ?? n.cloud_cover ?? 0) / 100, all = (n.cloud_cover ?? 0) / 100
        let high = [(1500.0, n.wind_speed_850hPa, n.wind_direction_850hPa), (5600, n.wind_speed_500hPa, n.wind_direction_500hPa), (10_400, n.wind_speed_250hPa, n.wind_direction_250hPa), (20_500, n.wind_speed_50hPa, n.wind_direction_50hPa)] // the usual heights of those pressures
            .compactMap { h, v, a -> SIMD3<Double>? in guard let v, let a else { return nil }; let w = Wind.towards(a, min(v, 60)); return SIMD3(h, w.x, w.y) }
        // Amounts are for the last quarter of an hour, so they are turned into amounts an hour. The code says what kind of weather it is, even when too little fell to measure.
        let hours = max(n.interval ?? 900, 60) / 3600, code = Int(n.weather_code ?? 0), flakes = (n.snowfall ?? 0) / hours, drops = max((n.precipitation ?? 0) / hours - flakes / 0.7, 0) // 7 cm of snow melt to 10 mm of water
        let storm = code >= 95 ? 1.0 : 0
        var rain = drops > 0.08 ? 0.25 + 0.75 * sqrt(min(drops / 10, 1)) : 51...67 ~= code || 80...82 ~= code ? 0.25 : 0, snow = flakes > 0.05 ? 0.3 + 0.7 * sqrt(min(flakes / 3, 1)) : 71...77 ~= code || 85...86 ~= code ? 0.3 : 0
        if storm > 0, snow == 0 { rain = max(rain, 0.65) }; if rain < snow * 0.4 { rain = 0 } else if snow < rain * 0.4 { snow = 0 }
        let sight = max(n.visibility ?? 24_000, 200), cover = clamp(max(low, all * 0.6), 0, 1)
        return Weather(high: high, from: a, speed: min(v, 15), gust: clamp(((n.wind_gusts_10m ?? v) - v) / max(v, 3) * 0.5, 0.05, 0.4), cloud: max(rain, snow) > 0 ? max(cover, 0.92) : cover, sight: max(rain, snow) > 0 ? min(sight, 19_000) : sight,
                       rain: rain, snow: snow, storm: storm, depth: max(n.snow_depth ?? 0, 0), warm: n.temperature_2m ?? 15, height: answer.elevation ?? 0)
    }
    static func fetch(lon: Double, lat: Double) async -> Weather? {
        #if !canImport(Darwin)
        return nil // Linux and Windows have no live weather, only the game's own
        #else
        guard let u = URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f&current=wind_speed_10m,wind_direction_10m,wind_gusts_10m,cloud_cover,cloud_cover_low,visibility,precipitation,snowfall,snow_depth,weather_code,temperature_2m,wind_speed_850hPa,wind_direction_850hPa,wind_speed_500hPa,wind_direction_500hPa,wind_speed_250hPa,wind_direction_250hPa,wind_speed_50hPa,wind_direction_50hPa&wind_speed_unit=ms", lat, lon)),
              let (d, r) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 12)), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return read(d)
        #endif
    }
    var sky: String { cloud < 0.06 ? "clear" : cloud > 0.85 ? "overcast" : sight < 4000 ? "mist" : "clouds" }
    var amount: Double { 0.2 + cloud * cloud * 1.4 + 0.12 * clamp(falling * 4, 0, 1) }
    var haze: Double { sight >= 20_000 ? 1 : clamp(3.2e5 / sight - 12, 1, 90) }
    /// The two kinds of wind, a little of the way from this one to another, turning the short way.
    func towards(_ w: Weather, _ k: Double) -> Weather {
        var o = self; let turn = (w.from - from + 540).truncatingRemainder(dividingBy: 360) - 180
        o.from = (from + turn * k + 360).truncatingRemainder(dividingBy: 360); o.speed += (w.speed - speed) * k; o.gust += (w.gust - gust) * k; o.cloud += (w.cloud - cloud) * k; o.sight += (w.sight - sight) * k
        o.rain += (w.rain - rain) * k; o.snow += (w.snow - snow) * k; o.storm += (w.storm - storm) * k; o.depth += (w.depth - depth) * k; o.warm += (w.warm - warm) * k; o.height += (w.height - height) * k
        o.high = high.count == w.high.count ? zip(high, w.high).map { $0 + ($1 - $0) * k } : w.high; return o
    }
}

extension Renderer {
    /// Where the sun really is at a moment, good to about a degree.
    static func sun(at t: Date) -> D3 {
        let d = t.timeIntervalSince1970 / 86_400 - 10_957.5, g = (357.529 + 0.98560028 * d) * rad, l = (280.459 + 0.98564736 * d) * rad + (1.915 * sin(g) + 0.020 * sin(2 * g)) * rad, e = 23.439 * rad
        let right = atan2(cos(e) * sin(l), cos(l)), dec = asin(sin(e) * sin(l)), turn = (280.46062 + 360.98564737 * d).truncatingRemainder(dividingBy: 360) * rad, lon = right - turn
        return D3(cos(dec) * cos(lon), cos(dec) * sin(lon), sin(dec))
    }
}
