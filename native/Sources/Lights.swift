// Lights that show from far away: runways, the red and white glide path lights, and the aircraft's own.
import Foundation
import simd

/// One light. size is its real width in metres; from far off it is drawn a little larger than a pixel so it never flickers.
struct Lamp { var pos: D3, size: Float, color: F4 } // colour w: how large it looks from afar, in pixels

final class RunwayLights {
    private struct Row { var pos: D3, color: F3, facing: D3 } // facing: where it shines, or zero for all round
    private struct Site { var strip: Strip, rows: [Row], papi: [(units: [D3], out: D3, up: D3, slope: Double)], made: Double }
    private var sites: [String: Site] = [:]
    private var next = 0.0
    static let white = F3(1, 0.86, 0.62), red = F3(1, 0.07, 0.03), green = F3(0.08, 1, 0.35), blue = F3(0.12, 0.25, 1), amber = F3(1, 0.55, 0.1), cold = F3(0.85, 0.93, 1)

    private static func key(_ s: Strip) -> String { String(format: "%.4f,%.4f,%.4f,%.4f", s.a.x, s.a.y, s.b.x, s.b.y) }

    /// Which of the four lights are white from an angle above the ground, for a path of a given slope: more white means too high.
    static func white(_ unit: Int, angle: Double, slope: Double) -> Bool { angle > atan(slope) / rad + [0.5, 0.17, -0.17, -0.5][unit] }

    /// guide: the approach being flown, whose path may be steeper than usual.
    func lamps(_ strips: [Strip], here: SIMD2<Double>, eye: D3, night: Bool, dull: Bool = false, now: Double, guide: Approach?, height: (SIMD2<Double>) -> Double?) -> [Lamp] {
        let near = strips.filter { Strip.metres(($0.a + $0.b) / 2, here) < (night ? 22_000 : 12_000) + $0.length / 2 }
        if now > next { // remake one at a time as better elevation arrives
            next = now + 0.1; let keys = Set(near.map(Self.key)); sites = sites.filter { keys.contains($0.key) }
            if let s = near.first(where: { sites[Self.key($0)] == nil }) ?? near.min(by: { sites[Self.key($0)]!.made < sites[Self.key($1)]!.made }), (sites[Self.key(s)]?.made ?? -99) < now - 4 {
                let g = guide.flatMap { Self.key($0.strip) == Self.key(s) ? $0 : nil }; if let made = make(s, g, now, height) { sites[Self.key(s)] = made }
            }
        }
        var out: [Lamp] = []
        for s in sites.values {
            if night || dull { for r in s.rows {
                let d = eye - r.pos, far = length(d); if far > 24_000 || (r.facing != .zero && dot(d, r.facing) < 0) { continue }
                out.append(Lamp(pos: r.pos, size: 0.5, color: F4(r.color * (night ? 5 : 12) * Float(1 / (1 + far / 6000)), 1.5)))
            } }
            for p in s.papi {
                let d = eye - p.units[1], far = length(d), flat = reject(d, p.up); guard far < 12_000, dot(normalize(flat), p.out) > 0.9 else { continue }
                let angle = atan2(dot(d, p.up), length(flat)) / rad
                for (i, u) in p.units.enumerated() { let w = Self.white(i, angle: angle, slope: p.slope); out.append(Lamp(pos: u, size: 1.1, color: F4((w ? F3(1, 0.95, 0.85) : Self.red) * (night ? 7 : 16), night ? 2.2 : 2.6))) }
            }
        }
        return out
    }

    private func make(_ s: Strip, _ guide: Approach?, _ now: Double, _ height: (SIMD2<Double>) -> Double?) -> Site? {
        guard let first = height(s.a), let last = height(s.b) else { return nil }
        var rows: [Row] = [], papi: [([D3], D3, D3, Double)] = []
        let len = s.length, half = len > 1500 ? 24.0 : 16
        for fromB in [false, true] {
            let a = Approach(strip: s, fromB: fromB), l = Local(Earth.ecef(lon: a.at.x, lat: a.at.y, h: 0)), out = -l.direction(a.heading), end = fromB ? last : first
            func at(_ o: Double, _ r: Double, _ up: Double) -> D3 { let p = a.point(out: o, right: r); let g = o > 0 ? max(end, height(p) ?? end) : height(p) ?? end; return Earth.ecef(lon: p.x, lat: p.y, h: g + up) }
            // Edge lights, once for both directions. The far ones turn amber to warn that the runway is running out.
            for o in stride(from: 0.0, through: len, by: 60) { for side in [-half, half] { rows.append(Row(pos: at(-o, side, 1.0), color: len - o < 600 && len > 1200 ? Self.amber : Self.white, facing: out)) } }
            for r in stride(from: -half, through: half, by: half / 5) { rows.append(Row(pos: at(1, r, 1.0), color: Self.green, facing: out)); rows.append(Row(pos: at(-1, r, 1.0), color: Self.red, facing: -out)) }
            if len > 900 {
                for o in stride(from: 60.0, through: len > 1500 ? 780 : 420, by: 60) { for r in stride(from: -4.0, through: 4, by: 2) { rows.append(Row(pos: at(o, r, 1.5), color: Self.cold, facing: out)) } }
                if len > 1500 { for r in stride(from: -27.0, through: 27, by: 6) { rows.append(Row(pos: at(300, r, 1.5), color: Self.cold, facing: out)) } }
            }
            let slope = guide?.fromB == fromB ? guide!.slope : 0.0524
            papi.append(((0..<4).map { at(-Approach.touch, -half - 14 - Double($0) * 9, 1.8) }, out, l.up, slope))
        }
        return Site(strip: s, rows: rows, papi: papi.map { (units: $0.0, out: $0.1, up: $0.2, slope: $0.3) }, made: now)
    }
}
