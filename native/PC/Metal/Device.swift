// The graphics chip and what lives in its memory. The Vulkan side comes next: until then there is no device to be had,
// and the game says so instead of starting.
import Foundation

public final class MTLTexture {
    public let width, height, depth, mipmapLevelCount: Int, pixelFormat: MTLPixelFormat, device: MTLDevice
    init(_ d: MTLTextureDescriptor, _ device: MTLDevice) { width = d.width; height = d.height; depth = d.depth; mipmapLevelCount = d.mipmapLevelCount; pixelFormat = d.pixelFormat; self.device = device }
    public func replace(region: MTLRegion, mipmapLevel: Int, withBytes: UnsafeRawPointer, bytesPerRow: Int) { fatalError("no graphics yet") }
}
public final class MTLDevice {
    init() {}
    public func makeTexture(descriptor: MTLTextureDescriptor) -> MTLTexture? { nil }
}
public func MTLCreateSystemDefaultDevice() -> MTLDevice? { nil }
