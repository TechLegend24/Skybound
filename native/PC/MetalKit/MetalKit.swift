@_exported import Metal
import Foundation
/// Waits for the picture decoder, like ImageIO.
public final class MTKTextureLoader {
    public struct Option: Hashable { let name: String
        public static let SRGB = Option(name: "srgb"), generateMipmaps = Option(name: "mips"), textureUsage = Option(name: "usage"), textureStorageMode = Option(name: "storage") }
    struct Missing: Error {}
    public init(device: MTLDevice) {}
    public func newTexture(URL: Foundation.URL, options: [Option: Any]?) throws -> MTLTexture { throw Missing() }
}
