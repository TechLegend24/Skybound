// Photographed skies, from Poly Haven (free for any use), packed by Tools/skies.swift. Picks the ones that suit the sun and the weather.
import AppKit
import Metal
import simd

/// Must match `PhotoU` in the shader.
struct PhotoU { var a = F4.zero, b = F4.zero, meanA = F4(1, 1, 1, 0), meanB = F4(1, 1, 1, 0) } // a: height of the sun in the picture (0: leave as it is), its brightest, how much the pictures count, share of the second. b: the same, then the height of our sun

final class Skies {
    private struct About: Decodable { let cap, up, r, g, b: Double }
    private let device: MTLDevice, queue: MTLCommandQueue, home: URL, about: [String: About]
    private var held: [String: (picture: MTLTexture, used: Int)] = [:], busy: Set<String> = [], turn = 0
    private var shown = 0.0, pair = ("", "")
    init(_ home: URL, _ device: MTLDevice, _ queue: MTLCommandQueue) {
        self.home = home; self.device = device; self.queue = queue
        about = (try? JSONDecoder().decode([String: About].self, from: Data(contentsOf: home.appendingPathComponent("skies.json")))) ?? [:]
    }
    /// Two skies and the share of the second. `up`: how high the sun is, in degrees.
    static func choose(up: Double, night: Bool, cover: Double, dull: Double, haze: Double) -> (String, String, Double) {
        func part(_ a: Double, _ b: Double) -> Double { clamp((up - a) / (b - a), 0, 1) }
        if night { return ("night", "night", 0) }
        let day = dull > 0.35 || cover > 1 ? "overcast" : haze > 2.5 ? "mist" : cover > 0.05 ? "clouds" : "sunrise", low = day == "overcast" || day == "mist" ? day : cover > 0.05 ? "sunset" : "sunrise"
        if up < 3 { return ("dusk", low, part(-3, 3)) }
        return (low, day, part(9, 22))
    }
    private func picture(_ name: String, wait: Bool) -> MTLTexture? {
        if let h = held[name] { held[name]!.used = turn; return h.picture }
        guard busy.insert(name).inserted else { return nil }
        let url = home.appendingPathComponent("sky-\(name).heic"), d = device, q = queue
        if wait { let t = Self.read(url, d, q); busy.remove(name); if let t { held[name] = (t, turn) }; return t }
        DispatchQueue.global(qos: .userInitiated).async { let t = Self.read(url, d, q); DispatchQueue.main.async { [self] in if let t { busy.remove(name); held[name] = (t, turn)
            if held.count > 3, let old = held.min(by: { $0.value.used < $1.value.used }) { held[old.key] = nil } } } }
        return nil
    }
    private static func read(_ url: URL, _ d: MTLDevice, _ q: MTLCommandQueue) -> MTLTexture? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), let c = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        let w = c.width, h = c.height; var px = [UInt16](repeating: 0, count: w * h * 4)
        guard let x = CGContext(data: &px, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue) else { return nil }
        x.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h))
        let small = [UInt32](unsafeUninitializedCapacity: w * h) { o, n in for i in 0..<w * h { o[i] = UInt32(px[i * 4] >> 6) | UInt32(px[i * 4 + 1] >> 6) << 10 | UInt32(px[i * 4 + 2] >> 6) << 20 | 3 << 30 }; n = w * h }
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgb10a2Unorm, width: w, height: h, mipmapped: true); t.usage = [.shaderRead, .renderTarget]
        guard let out = d.makeTexture(descriptor: t) else { return nil }
        small.withUnsafeBytes { out.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4) }
        if let cb = q.makeCommandBuffer(), let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: out); b.endEncoding(); cb.commit(); cb.waitUntilCompleted() }
        return out
    }
    /// The pictures for now, and how to use them. Nothing while they are still being read or are not wanted.
    func now(on: Bool, up: Double, night: Bool, cover: Double, dull: Double, haze: Double, alt: Double, step: Double, wait: Bool) -> (PhotoU, MTLTexture, MTLTexture)? {
        turn += 1; let high = 1 - clamp((alt - 3000) / 11_000, 0, 1)
        guard on, high > 0, !about.isEmpty else { shown = 0; return nil }
        let (a, b, k) = Self.choose(up: up, night: night, cover: cover, dull: dull, haze: haze)
        if pair != (a, b), !((a == pair.0 || a == pair.1) && (b == pair.0 || b == pair.1 || k == 0)) { shown = 0 }; pair = (a, b) // another weather fades in
        let plain = b == "sunrise" ? 1 - clamp((up - 14) / 20, 0, 1) : 1 // a blue sky with the sun high up is best worked out
        guard plain > 0 else { shown = 0; return nil }
        guard let pa = picture(a, wait: wait), let pb = a == b ? pa : picture(b, wait: wait), let ia = about[a], let ib = about[b] else { shown = 0; return nil }
        shown = wait ? 1 : min(1, shown + step)
        func sun(_ n: String, _ i: About) -> Float { ["overcast", "mist", "night", "dusk"].contains(n) ? 0 : Float(i.up * rad) }
        func tint(_ n: String) -> Float { n == "mist" ? 1 : n == "overcast" ? 0.85 : 0.55 }
        return (PhotoU(a: F4(sun(a, ia), Float(ia.cap), Float(high * shown * plain * (night ? 0.45 : 0.88)), Float(k)), b: F4(sun(b, ib), Float(ib.cap), Float(up * rad), 0),
                       meanA: F4(Float(ia.r), Float(ia.g), Float(ia.b), tint(a)), meanB: F4(Float(ib.r), Float(ib.g), Float(ib.b), tint(b))), pa, pb)
    }
}
