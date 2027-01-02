@_exported import Metal
import Foundation
import skypicture
/// Loads a PNG or JPEG into a texture with all its smaller copies, colours as stored.
public final class MTKTextureLoader {
    public struct Option: Hashable { let name: String
        public static let SRGB = Option(name: "srgb"), generateMipmaps = Option(name: "mips"), textureUsage = Option(name: "usage"), textureStorageMode = Option(name: "storage") }
    struct Failed: LocalizedError { var errorDescription: String? { "The picture could not be read." } }
    private let device: MTLDevice
    public init(device: MTLDevice) { self.device = device }
    public func newTexture(URL: Foundation.URL, options: [Option: Any]?) throws -> MTLTexture {
        let data = try Data(contentsOf: URL)
        var w: Int32 = 0, h: Int32 = 0
        guard let p = data.withUnsafeBytes({ sky_picture_read($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &w, &h) }) else { throw Failed() }
        defer { sky_picture_free(p) }
        let srgb = options?[.SRGB] as? Bool ?? true, mips = options?[.generateMipmaps] as? Bool ?? false
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: srgb ? .rgba8Unorm_srgb : .rgba8Unorm, width: Int(w), height: Int(h), mipmapped: mips); d.usage = [.shaderRead, .renderTarget]
        guard let t = device.makeTexture(descriptor: d) else { throw Failed() }
        t.replace(region: MTLRegionMake2D(0, 0, Int(w), Int(h)), mipmapLevel: 0, withBytes: p, bytesPerRow: Int(w) * 4)
        if mips, let q = device.makeCommandQueue(), let cb = q.makeCommandBuffer(), let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding(); cb.commit(); cb.waitUntilCompleted() }
        return t
    }
}
