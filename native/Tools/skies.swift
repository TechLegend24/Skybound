// Turns photographed skies (.hdr, a full turn wide) into the small pictures the game ships.
//   swiftc -O Tools/skies.swift -o skies && ./skies folder-with-hdr Resources
// Each keeps only what is above the horizon, turned so that its sun stands in the middle, without the sun itself: the game has its own.
import AppKit
import ImageIO
import simd
import UniformTypeIdentifiers

let from = URL(fileURLWithPath: CommandLine.arguments[1]), to = URL(fileURLWithPath: CommandLine.arguments[2])
let list = [("sunrise", "qwantani_sunrise"), ("clear", "kloofendal_43d_clear"), ("clouds", "kloofendal_48d_partly_cloudy"), ("sunset", "table_mountain_2"), ("dusk", "qwantani_dusk_2"), ("night", "qwantani_night"), ("overcast", "kloofendal_overcast"), ("mist", "kloofendal_misty_morning")]
/// Radiance pictures: a few lines of text, then rows whose bytes are packed one colour at a time.
func read(_ u: URL) -> (w: Int, h: Int, p: [SIMD3<Float>]) {
    let d = [UInt8](try! Data(contentsOf: u)); var i = 0
    func line() -> String { var s: [UInt8] = []; while d[i] != 10 { s.append(d[i]); i += 1 }; i += 1; return String(decoding: s, as: UTF8.self) }
    while !line().isEmpty {}
    let size = line().split(separator: " "); precondition(size[0] == "-Y" && size[2] == "+X"); let h = Int(size[1])!, w = Int(size[3])!
    var out = [SIMD3<Float>](repeating: .zero, count: w * h), row = [UInt8](repeating: 0, count: w * 4)
    for y in 0..<h {
        precondition(d[i] == 2 && d[i + 1] == 2); i += 4
        for c in 0..<4 { var x = 0; while x < w { let n = Int(d[i]); i += 1; if n > 128 { for _ in 0..<n - 128 { row[c * w + x] = d[i]; x += 1 }; i += 1 } else { for _ in 0..<n { row[c * w + x] = d[i]; x += 1; i += 1 } } } }
        for x in 0..<w { let e = row[3 * w + x]; if e > 0 { let k = powf(2, Float(e) - 136); out[y * w + x] = SIMD3(Float(row[x]), Float(row[w + x]), Float(row[2 * w + x])) * k } }
    }
    return (w, h, out)
}
func lum(_ c: SIMD3<Float>) -> Float { c.x * 0.3 + c.y * 0.6 + c.z * 0.1 }
var about: [String: [String: Double]] = [:]
for (name, file) in list {
    let (w, h, p) = read(from.appendingPathComponent(file + ".hdr")), half = h / 2
    // The sun: the middle of the brightest light above the horizon, found on a coarse copy so that one hot pixel does not count.
    let k = 16; var best: Float = 0, bx = 0, by = 0, mean = SIMD3<Double>.zero, weight = 0.0
    for y in stride(from: 0, to: half, by: k) { let el = (0.5 - (Double(y) + Double(k) / 2) / Double(h)) * .pi
        for x in stride(from: 0, to: w, by: k) { var s = SIMD3<Float>.zero; for v in y..<y + k { for u in x..<x + k { s += p[v * w + u] } }; s /= Float(k * k)
            if lum(s) > best { best = lum(s); bx = x + k / 2; by = y + k / 2 } } ; _ = el }
    var all: [Float] = []; for y in stride(from: 0, to: half, by: 8) { for x in stride(from: 0, to: w, by: 8) { all.append(lum(p[y * w + x])) } }; all.sort()
    let cap = all[Int(Double(all.count) * 0.985)] * 1.6 // the sun and the glare right around it
    let W = 4096, H = 1024; var px = [UInt16](repeating: 0, count: W * H * 4)
    for y in 0..<H { let el = (0.5 - (Double(y) + 0.5) / Double(h)) * .pi
        for x in 0..<W { var c = p[min(y, half - 1) * w + (x + bx - W / 2 + 2 * w) % w]; let l = lum(c); if l > cap { c *= cap * (1 + 0.25 * log(l / cap)) / l }
            c = simd_max(c, .zero); let area = cos(el); mean += SIMD3<Double>(c) * area; weight += area; let o = (y * W + x) * 4; px[o + 3] = 65535
            for q in 0..<3 { px[o + q] = UInt16(min(max(log2(c[q] / cap * 256 + 1) / 9, 0), 1) * 65535) } } } // brightness steps as the eye sees them
    mean /= weight
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!, ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 16, bytesPerRow: W * 8, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)!
    let out = to.appendingPathComponent("sky-\(name).heic"), dst = CGImageDestinationCreateWithURL(out as CFURL, UTType.heic.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary); precondition(CGImageDestinationFinalize(dst))
    let sunUp = (0.5 - Double(by) / Double(h)) * 180
    about[name] = ["cap": Double(cap), "up": sunUp, "r": mean.x, "g": mean.y, "b": mean.z]
    print(name, "sun", String(format: "%.1f", sunUp), "peak", best, "cap", cap, "mean", mean, (try! Data(contentsOf: out)).count / 1024, "KB")
}
try! JSONSerialization.data(withJSONObject: about, options: [.sortedKeys, .prettyPrinted]).write(to: to.appendingPathComponent("skies.json"))
