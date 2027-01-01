// The landing challenge's levels: what makes each one hard.
import Foundation

struct Challenge {
    enum Level: Int, CaseIterable { case easy, hard, extreme
        var name: String { ["Easy", "Hard", "Extreme"][rawValue] }
        var about: String { ["Lined up with a runway, with the full landing guide.", "A gusty crosswind, sinking air near the ground, a shorter runway and a start well off to one side. Fewer guides and stricter marks.",
            "A strong crosswind, low cloud, the shortest runway that will do and something broken. No landing guide at all."][rawValue] }
    }
    enum Fault: CaseIterable { case flaps, power, brakes
        var says: String { switch self { case .flaps: return "The flaps are jammed"; case .power: return "Half engine power"; case .brakes: return "Weak brakes" } }
    }
    var level = Level.easy, cross = 0.0, length = 0.0, runway = "", fault: Fault?
    var shear = Double.random(in: 50...110), sheared: Double? // the height at which the air suddenly sinks and the wind drops, and when it did
    /// How strongly, from 0 to 1: it comes on within a second and is over after five.
    func push(_ now: Double) -> Double { guard let t = sheared.map({ now - $0 }), t > 0, t < 5 else { return 0 }; return min(1, t) * min(1, (5 - t) / 1.5) }

    /// How far to the side, how high above the usual path, and how many degrees off the runway's direction a flight begins.
    static func opening(_ l: Level, far: Double) -> (aside: Double, above: Double, turned: Double) {
        let s = Bool.random() ? 1.0 : -1
        switch l {
        case .easy: return (.random(in: 150...450) * s, 30, 0)
        case .hard: return (far * .random(in: 0.18...0.28) * s, far * 0.012 + 40, .random(in: 10...25) * s)
        case .extreme: return (far * .random(in: 0.26...0.36) * s, far * 0.016 + 50, .random(in: 15...35) * s)
        }
    }
    /// Across the runway, and from slightly ahead or behind it. No stronger than each aircraft can be held straight in.
    static func wind(_ l: Level, runway: Double, light: Bool) -> Wind? {
        if l == .easy { return nil }
        let s = Bool.random() ? 1.0 : -1, most = light ? 7.5 : 10.5
        let from = runway + s * (l == .hard ? .random(in: 50...75) : .random(in: 65...95)), speed = most * (l == .hard ? .random(in: 0.65...0.8) : .random(in: 0.85...1))
        return Wind(from: (from + 720).truncatingRemainder(dividingBy: 360), speed: speed, gust: l == .hard ? 0.35 : 0.5)
    }
    /// The order in which to try runways: the closest, or from Hard on the shortest that is still long enough.
    static func order(_ l: Level, _ strips: [Strip], from c: SIMD2<Double>, least: Double) -> [Strip] {
        func far(_ s: Strip) -> Double { min(Strip.metres(s.a, c), Strip.metres(s.b, c)) }
        let near = strips.sorted { far($0) < far($1) }; guard l != .easy, let first = near.first else { return near }
        let floor = least * (l == .hard ? 1 : 0.8), local = near.filter { far($0) < far(first) + 25_000 && $0.length >= floor }
        return local.isEmpty ? near : local.sorted { $0.length < $1.length }
    }
    func words(metric: Bool) -> String {
        var t: [String] = []
        if cross > 1 { t.append("\(metric ? "\(Int((cross * 3.6).rounded())) km/h" : "\(Int((cross * 1.94384).rounded())) kt") crosswind") }
        t.append(metric ? "\(Int(length / 10) * 10) m long" : "\(Int(length * 0.0328084) * 100) ft long")
        if let f = fault { t.append(f.says.lowercased()) }
        return t.joined(separator: ", ")
    }
}
