// The map is a ball seen from straight above you, so near you it looks flat and from far off it is the whole Earth.
import Foundation
import simd

struct Orb {
    let lon: Double, lat: Double, radius: Double // the place in the middle, in degrees; how big the ball is drawn
    private let sa: Double, ca: Double
    init(lon: Double, lat: Double, radius: Double) { self.lon = lon; self.lat = lat; self.radius = radius; sa = sin(lat * rad); ca = cos(lat * rad) }

    /// To the right, up, and towards the eye, each from -1 to 1. Behind the ball the last is below 0.
    func side(_ lon: Double, _ lat: Double) -> D3 {
        let d = (lon - self.lon) * rad, s = sin(lat * rad), c = cos(lat * rad), cd = cos(d)
        return D3(c * sin(d), ca * s - sa * c * cd, sa * s + ca * c * cd)
    }
    /// Points right of and below the middle. What is behind the ball ends up far outside, in the direction to fly.
    func at(_ lon: Double, _ lat: Double) -> SIMD2<Double> {
        let p = side(lon, lat); if p.z > 0 { return SIMD2(p.x, -p.y) * radius }
        let l = hypot(p.x, p.y); guard l > 1e-7 else { return SIMD2(0, -1e6) } // right across the Earth, where every way is as good
        return SIMD2(p.x, -p.y) / l * 1e6
    }
    /// The place under a point, unless that is beside the ball.
    func place(_ p: SIMD2<Double>) -> SIMD2<Double>? {
        let x = p.x / radius, y = -p.y / radius, r = x * x + y * y; guard r < 1 else { return nil }
        let z = (1 - r).squareRoot(), s = y * ca + z * sa, east = atan2(x, z * ca - y * sa) / rad + lon
        return SIMD2(east - 360 * ((east + 180) / 360).rounded(.down), asin(clamp(s, -1, 1)) / rad)
    }
    /// Which squares of the map show within this many points of the middle.
    func tiles(_ z: Int, within reach: Double) -> (x: ClosedRange<Int>, y: ClosedRange<Int>) {
        let n = Double(1 << z), a = asin(min(1, reach / radius)) / rad, top = min(85, lat + a), low = max(-85, lat - a)
        let v0 = Earth.mercator(lon: 0, lat: top).v * n, v1 = Earth.mercator(lon: 0, lat: low).v * n, y = clamp(Int(v0), 0, (1 << z) - 1)...clamp(Int(v1), 0, (1 << z) - 1)
        if abs(lat) + a > 84 || a > 80 { return (0...(1 << z) - 1, y) }
        let w = asin(min(1, sin(a * rad) / ca)) / rad, x0 = Int(((lon - w + 180) / 360 * n).rounded(.down)), x1 = Int(((lon + w + 180) / 360 * n).rounded(.down))
        return x1 - x0 >= 1 << z ? (0...(1 << z) - 1, y) : (x0...x1, y)
    }
    /// How brightly the sun lights a place: the night side is dim but still readable.
    static func light(_ up: D3, _ sun: D3) -> Double { let t = clamp((dot(up, sun) + 0.10) / 0.35, 0, 1); return 0.30 + 0.75 * t * t * (3 - 2 * t) }
}
