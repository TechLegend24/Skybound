// Packs pictures into BC7, which the graphics chip reads directly at a quarter of the memory.
// Only BC7's "mode 6" is used: one pair of colours per 4 by 4 block with 16 steps between them.
import Foundation
import Metal
import simd

enum Compress {
    private static let toLinear: [Float] = (0..<256).map { let c = Float($0) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    private static let toSRGB: [UInt8] = (0..<4096).map { let c = Float($0) / 4095; return UInt8((c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055) * 255 + 0.5) }

    /// Makes a texture with all its smaller sizes from opaque RGBA bytes. Sides must be a multiple of 4. Safe on any thread.
    static func texture(_ device: MTLDevice, _ px: [UInt8], _ w: Int, _ h: Int, srgb: Bool) -> MTLTexture? {
        guard w % 4 == 0, h % 4 == 0, px.count >= w * h * 4 else { return nil }
        let levels = Int(log2(Double(min(w, h)))) - 1 // down to 4 pixels across
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: srgb ? .bc7_rgbaUnorm_srgb : .bc7_rgbaUnorm, width: w, height: h, mipmapped: true)
        d.usage = .shaderRead; d.storageMode = .open; d.mipmapLevelCount = levels
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        var now = px, w = w, h = h
        for m in 0..<levels {
            let out = encode(now, w, h)
            out.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: m, withBytes: $0.baseAddress!, bytesPerRow: w / 4 * 16) }
            if m + 1 < levels { now = half(now, w, h, srgb); w /= 2; h /= 2 }
        }
        return t
    }

    static func half(_ px: [UInt8], _ w: Int, _ h: Int, _ srgb: Bool) -> [UInt8] {
        let W = w / 2, H = h / 2
        return [UInt8](unsafeUninitializedCapacity: W * H * 4) { out, n in
            px.withUnsafeBufferPointer { p in toLinear.withUnsafeBufferPointer { lin in toSRGB.withUnsafeBufferPointer { back in
                for y in 0..<H { for x in 0..<W {
                    let a = (y * 2 * w + x * 2) * 4, b = a + w * 4, o = (y * W + x) * 4
                    for c in 0..<3 {
                        let i = Int(p[a + c]), j = Int(p[a + 4 + c]), k = Int(p[b + c]), l = Int(p[b + 4 + c])
                        if srgb { let v: Float = lin[i] + lin[j] + lin[k] + lin[l]; out[o + c] = back[Int(v * 1023.75 + 0.5)] } else { let v: Int = i + j + k + l + 2; out[o + c] = UInt8(v >> 2) }
                    }
                    out[o + 3] = 255
                } }
            } } }
            n = W * H * 4
        }
    }

    /// A single channel, packed as BC4 at half a byte per pixel.
    static func single(_ device: MTLDevice, _ px: [UInt8], _ n: Int) -> MTLTexture? {
        let levels = Int(log2(Double(n))) - 1, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bc4_rUnorm, width: n, height: n, mipmapped: true)
        d.usage = .shaderRead; d.storageMode = .open; d.mipmapLevelCount = levels
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        var now = px, n = n
        for m in 0..<levels {
            var out = [UInt64](repeating: 0, count: n / 4 * (n / 4))
            now.withUnsafeBufferPointer { p in for by in 0..<n / 4 { for bx in 0..<n / 4 {
                var lo = 255, hi = 0
                for i in 0..<16 { let v = Int(p[(by * 4 + (i >> 2)) * n + bx * 4 + (i & 3)]); lo = min(lo, v); hi = max(hi, v) }
                var b = UInt64(hi) | UInt64(lo) << 8
                if hi > lo { for i in 0..<16 { let v = Int(p[(by * 4 + (i >> 2)) * n + bx * 4 + (i & 3)]), s = ((hi - v) * 14 + hi - lo) / (2 * (hi - lo)); b |= UInt64(s == 0 ? 0 : s >= 7 ? 1 : s + 1) << UInt64(16 + i * 3) } }
                out[by * (n / 4) + bx] = b
            } } }
            t.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: m, withBytes: out, bytesPerRow: n / 4 * 8)
            if m + 1 < levels { let w = n, h = n / 2; now = (0..<h * h).map { i in let o = i / h * 2 * w + i % h * 2; return UInt8((Int(now[o]) + Int(now[o + 1]) + Int(now[o + w]) + Int(now[o + w + 1]) + 2) >> 2) }; n = h }
        }
        return t
    }

    /// 16 bytes for each 4 by 4 block, row by row.
    static func encode(_ px: [UInt8], _ w: Int, _ h: Int) -> [UInt64] {
        let bw = w / 4, bh = h / 4
        return [UInt64](unsafeUninitializedCapacity: bw * bh * 2) { out, n in
            px.withUnsafeBytes { raw in
                let p = raw.bindMemory(to: UInt32.self).baseAddress!
                withUnsafeTemporaryAllocation(of: F3.self, capacity: 16) { c in
                    for by in 0..<bh { for bx in 0..<bw {
                        let at = p + (by * 4 * w + bx * 4), first = at[0]; var flat = true, sum = F3.zero
                        for i in 0..<16 { let v = at[(i >> 2) * w + (i & 3)]; if v != first { flat = false }; let q = F3(Float(v & 255), Float(v >> 8 & 255), Float(v >> 16 & 255)); c[i] = q; sum += q }
                        let b = flat ? solid(c[0]) : block(c.baseAddress!, sum / 16), o = (by * bw + bx) * 2
                        out[o] = b.0; out[o + 1] = b.1
                    } }
                }
            }
            n = bw * bh * 2
        }
    }
    private static func solid(_ c: F3) -> (UInt64, UInt64) { let q = quantise(c); return pack(q, q, 0) }
    /// To 7 bits, where the shared last bit is always 1 so that opaque stays exactly opaque.
    @inline(__always) private static func quantise(_ c: F3) -> SIMD3<UInt32> { let v = simd_clamp((c - 1) * 0.5 + 0.5, F3.zero, F3(repeating: 127)); return SIMD3(UInt32(v.x), UInt32(v.y), UInt32(v.z)) }
    @inline(__always) private static func pack(_ a: SIMD3<UInt32>, _ b: SIMD3<UInt32>, _ steps: UInt64) -> (UInt64, UInt64) {
        var lo: UInt64 = 64
        lo |= UInt64(a.x) << 7; lo |= UInt64(b.x) << 14; lo |= UInt64(a.y) << 21; lo |= UInt64(b.y) << 28; lo |= UInt64(a.z) << 35; lo |= UInt64(b.z) << 42
        lo |= 127 << 49; lo |= 127 << 56 // alpha takes bits 49 to 62
        lo |= 1 << 63                   // then one last bit for each colour
        return (lo, 1 | steps << 1)
    }
    @inline(__always) private static func block(_ c: UnsafeMutablePointer<F3>, _ mean: F3) -> (UInt64, UInt64) {
        // The main direction in which the colours spread.
        var xx: Float = 0, xy: Float = 0, xz: Float = 0, yy: Float = 0, yz: Float = 0, zz: Float = 0
        for i in 0..<16 { let d = c[i] - mean; xx += d.x * d.x; xy += d.x * d.y; xz += d.x * d.z; yy += d.y * d.y; yz += d.y * d.z; zz += d.z * d.z }
        var axis = xx >= yy && xx >= zz ? F3(xx, xy, xz) : yy >= zz ? F3(xy, yy, yz) : F3(xz, yz, zz)
        for _ in 0..<4 { let v = F3(xx * axis.x + xy * axis.y + xz * axis.z, xy * axis.x + yy * axis.y + yz * axis.z, xz * axis.x + yz * axis.y + zz * axis.z), m = max(abs(v.x), abs(v.y), abs(v.z)); if m < 1e-6 { break }; axis = v / m }
        axis /= max(length(axis), 1e-6)
        var lo = Float.infinity, hi = -Float.infinity
        for i in 0..<16 { let t = dot(c[i] - mean, axis); lo = min(lo, t); hi = max(hi, t) }
        var a = quantise(mean + axis * lo), b = quantise(mean + axis * hi)
        if a == b { return pack(a, b, 0) }
        func full(_ q: SIMD3<UInt32>) -> F3 { F3(Float(q.x * 2 + 1), Float(q.y * 2 + 1), Float(q.z * 2 + 1)) }
        let e0 = full(a), d = full(b) - e0, k = 15 / dot(d, d)
        var steps: UInt64 = 0, swap = false
        for i in 0..<16 { // the first pixel must use the lower half, so its top bit can be left out
            var s = UInt64(max(0, min(15, dot(c[i] - e0, d) * k + 0.5)))
            if i == 0 { swap = s > 7 }
            if swap { s = 15 - s }
            steps |= i == 0 ? s : s << UInt64(i * 4 - 1)
        }
        if swap { Swift.swap(&a, &b) }
        return pack(a, b, steps)
    }
}

extension MTLStorageMode {
    #if arch(x86_64) // the graphics chips in Intel Macs have neither kind that Apple's own chips do
    static let open = MTLStorageMode.managed, passing = MTLStorageMode.private
    #else
    /// For pictures filled in by the processor, and for ones that never outlive a drawing pass.
    static let open = MTLStorageMode.shared, passing = MTLStorageMode.memoryless
    #endif
}
