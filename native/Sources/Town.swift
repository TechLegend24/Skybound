// Flat towns and main roads without the false humps that buildings leave in the elevation data.
import CoreGraphics
import Foundation

/// How built-up a large map square is, and its broad lie of the land. Every finer square inside uses the same, so they meet without a step.
struct Town {
    let key: TileKey, amount: [Float], wide: HeightTile
    static let side = 256
    init?(_ key: TileKey, _ data: Data, _ wide: HeightTile) {
        let n = Self.side, s = Double(n) / 4096
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: n, height: n)); c.setStrokeColor(gray: 1, alpha: 1); c.setLineWidth(3.5); c.setLineCap(.round); var any = false
        MapTile.read(data, ["transportation", "landuse"]) { f in
            let kind = f.tags["class"]?.text ?? "", road = f.kind == 2 && ["motorway", "trunk", "primary", "secondary"].contains(kind) && f.tags["brunnel"]?.text != "tunnel", area = f.kind == 3 && ["residential", "commercial", "retail", "industrial"].contains(kind)
            guard road || area else { return }
            any = true; c.beginPath(); for p in f.paths { c.addLines(between: p.map { CGPoint(x: $0.x * s, y: Double(n) - $0.y * s) }); if area { c.closePath() } }
            if road { c.strokePath() } else { c.setFillColor(gray: 1, alpha: 1); c.fillPath() }
        }
        guard any, let raw = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var a = (0..<n * n).map { Float(raw[$0]) / 255 }
        for _ in 0..<2 { // soft edges
            var b = a
            for y in 0..<n { for x in 0..<n { var t: Float = 0; for j in -1...1 { for i in -1...1 { t += a[clamp(y + j, 0, n - 1) * n + clamp(x + i, 0, n - 1)] } }; b[y * n + x] = t / 9 } }
            a = b
        }
        self.key = key; amount = a.map { min(1, $0 * 1.4) }; self.wide = wide
    }
    private static func read(_ a: [Float], _ x: Double, _ y: Double) -> Float {
        let px = clamp(x - 0.5, 0, Double(side) - 1.001), py = clamp(y - 0.5, 0, Double(side) - 1.001), i = Int(px), j = Int(py), fx = Float(px - Double(i)), fy = Float(py - Double(j)), o = j * side + i
        let top: Float = a[o] + (a[o + 1] - a[o]) * fx, low: Float = a[o + side] + (a[o + side + 1] - a[o + side]) * fx
        return top + (low - top) * fy
    }
    /// A height this far from the broad lie of the land, with most of a small bump taken out and a real hill left alone.
    static func ease(_ d: Float) -> Float {
        let a = abs(d), low: Float = 14, high: Float = 36, left: Float = 0.10
        return a >= high ? d : (a <= low ? d * left : (d < 0 ? -1 : 1) * (low * left + (a - low) * (high - low * left) / (high - low)))
    }
    /// Levels the heights of a finer square. water: where not to touch them.
    func level(_ h: inout [Float], _ k: TileKey, _ water: [UInt8]?) {
        let n = 256, d = Double(1 << (k.z - key.z)), x0 = Double(k.x) / d - Double(key.x), y0 = Double(k.y) / d - Double(key.y), world = Double(1 << k.z), metres = wide.key.metres / 256
        func broad(_ x: Double, _ y: Double) -> Double { wide.sample((Double(k.x) + x / 256) / world, (Double(k.y) + y / 256) / world) }
        // Steepness changes slowly, so it is worked out on a coarse grid.
        let g = 9, gap = 32.0, reach = 256 * metres / k.metres; var flat = [Float](repeating: 0, count: g * g)
        for j in 0..<g { for i in 0..<g {
            let x = Double(i) * gap, y = Double(j) * gap, sx = broad(x + reach, y) - broad(x - reach, y), sy = broad(x, y + reach) - broad(x, y - reach)
            flat[j * g + i] = 1 - Float(smooth(0.012, 0.035, hypot(sx, sy) / (2 * metres)))
        } }
        if (flat.max() ?? 0) < 0.01 { return }
        for y in 0..<n { for x in 0..<n {
            let o = y * n + x; if let water, water[o] != 0 { continue }
            let px = Double(x) + 0.5, py = Double(y) + 0.5, town = Self.read(amount, (x0 + px / 256 / d) * 256, (y0 + py / 256 / d) * 256); if town < 0.01 { continue }
            let gx = px / gap, gy = py / gap, i = min(Int(gx), g - 2), j = min(Int(gy), g - 2), fx = Float(gx - Double(i)), fy = Float(gy - Double(j)), q = j * g + i
            let top: Float = flat[q] + (flat[q + 1] - flat[q]) * fx, low: Float = flat[q + g] + (flat[q + g + 1] - flat[q + g]) * fx, w: Float = town * (top + (low - top) * fy)
            if w < 0.01 { continue }
            let b = Float(broad(px, py)), off = h[o] - b
            h[o] += (Self.ease(off) - off) * w
        } }
    }
    private func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t) }
}
