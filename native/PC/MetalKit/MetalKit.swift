@_exported import Metal
import Foundation
/// Waits for the picture decoder, like ImageIO: every picture comes out as one white pixel.
public final class MTKTextureLoader {
    public struct Option: Hashable { let name: String
        public static let SRGB = Option(name: "srgb"), generateMipmaps = Option(name: "mips"), textureUsage = Option(name: "usage"), textureStorageMode = Option(name: "storage") }
    struct Failed: Error {}
    private let device: MTLDevice
    public init(device: MTLDevice) { self.device = device }
    public func newTexture(URL: Foundation.URL, options: [Option: Any]?) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 1, height: 1, mipmapped: false); d.usage = [.shaderRead]
        guard let t = device.makeTexture(descriptor: d) else { throw Failed() }
        var white: [UInt8] = [255, 255, 255, 255]
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &white, bytesPerRow: 4)
        return t
    }
}
