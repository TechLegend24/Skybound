// Vapour an aircraft leaves in damp air: ribbons off the wingtips in hard turns, and the cone that flashes around it at the speed of sound.
import Foundation
import simd

/// One stretch of ribbon for the graphics chip: both ends with their half widths, which way the ribbon runs there, and how thick it is.
struct RibbonU { var a, b, along, blong, look: F4 }
struct ConeU { var model: float4x4, look: F4 }

struct Vapour {
    /// The aircraft that can pass the speed of sound.
    static let fast: Set<String> = ["jet", "f16", "f18", "f22", "f15", "sr71", "conc", "hyper", "endless"]
    static let life = 1.15, coneLife = 1.3
    struct Point { var left, right: D3, strength, age: Double }
    private(set) var points: [Point] = [], cone = 9.0, damp = 0.5 // cone: seconds since the speed of sound was passed
    private var mach = 0.0, rest = 0.0

    /// How damp the air is, from 0 to 1: near and in cloud and in rain the most, high up and under a clear sky the least.
    static func humid(alt: Double, clouds: Bool, amount: Double, base: Double, tall: Double, falling: Double) -> Double {
        let sky = clouds ? 0.40 + 0.35 * clamp(amount, 0, 1) : 0.22, off = max(base - alt, alt - (base + tall), 0), near = clouds && amount > 0.05 ? clamp(1 - off / 700, 0, 1) : 0
        return clamp(max(sky * clamp(1 - (alt - 5000) / 9000, 0.35, 1), near, falling > 0.05 ? 0.9 : 0), 0, 1)
    }
    /// How thick the ribbons are. Damp air shows them from a gentler turn on.
    static func ribbon(g: Double, humid: Double, most: Double) -> Double {
        let from = most < 4 ? 2.1 - 0.7 * humid : 4.2 - 1.9 * humid; return clamp((g - from) / (most < 4 ? 0.7 : 2.4), 0, 1) * (0.25 + 0.75 * humid)
    }
    /// How strongly the cone shows this long after the speed of sound was passed.
    static func flash(_ age: Double) -> Double { age < 0 || age > coneLife ? 0 : min(age / 0.10, 1) * pow(1 - age / coneLife, 1.4) }

    mutating func clear() { points = []; cone = 9; mach = 0 }
    /// Gives whether the speed of sound was passed just now.
    @discardableResult mutating func update(_ dt: Double, left: D3, right: D3, g: Double, most: Double, quick: Double, mach now: Double, able: Bool, flying: Bool, humid: Double) -> Bool {
        damp = humid; cone += dt; rest -= dt
        for i in points.indices { points[i].age += dt }; points.removeAll { $0.age > Self.life }
        let s = flying ? Self.ribbon(g: g, humid: humid, most: most) * quick : 0
        if s > 0.01 || (points.last?.strength ?? 0) > 0 { points.append(Point(left: left, right: right, strength: s, age: 0)) }
        if points.count > 160 { points.removeFirst(points.count - 160) }
        let passed = able && flying && mach > 0.5 && rest < 0 && (mach < 1) != (now < 1); mach = now
        if passed { cone = 0; rest = 4 }; return passed
    }
    /// The ribbons as seen from an eye. light: how bright white is now.
    func ribbons(_ eye: D3, length L: Double, light: Float) -> [RibbonU] {
        guard points.count > 1 else { return [] }; var out: [RibbonU] = []; out.reserveCapacity(points.count * 2)
        func look(_ p: Point) -> Float { let t = p.age / Self.life; return Float(0.72 * p.strength * pow(1 - t, 1.6)) }
        func wide(_ p: Point) -> Float { Float(0.07 + 0.005 * L + p.age * 0.75) }
        for i in 1..<points.count { let p = points[i - 1], q = points[i]; if p.strength <= 0 && q.strength <= 0 { continue }
            let before = i > 1 ? points[i - 2] : p, after = i + 1 < points.count ? points[i + 1] : q
            for side in [\Point.left, \Point.right] {
                let a = p[keyPath: side], b = q[keyPath: side]; if length(b - a) < 0.01 || length(b - a) > 60 { continue }
                out.append(RibbonU(a: F4(F3(a - eye), wide(p)), b: F4(F3(b - eye), wide(q)), along: F4(F3(normalize(b - before[keyPath: side])), 0), blong: F4(F3(normalize(after[keyPath: side] - a)), 0), look: F4(look(p), look(q), light, 0)))
            } }
        return out
    }
    var coneStrength: Double { Self.flash(cone) * (0.35 + 0.65 * damp) }
}
